import Foundation
import CryptoKit

/// Timestamp ISO-8601 seguro para nome de arquivo (sem ':'), ex.: 2026-10-12T13-45-02Z
public func isoStamp(_ d: Date = Date()) -> String {
    ISO8601DateFormatter().string(from: d).replacingOccurrences(of: ":", with: "-")
}

/// Backups com timestamp ISO. Regra de ouro: TODA escrita em arquivo de terceiros passa por `safeEdit`.
public struct Backup: Sendable {
    public enum BackupError: Error { case changedDuringEdit(String), missing(String), invalidContent(String) }

    public let root: URL          // ex.: ~/Library/Application Support/SkillManager/backups
    public let keep: Int          // quantidade maxima mantida (>= 1: com 0 o proprio backup recem-feito seria podado)
    public let interval: TimeInterval // minimo entre backups automaticos (configuravel, padrao 24h)

    public init(root: URL, keep: Int = 30, interval: TimeInterval = 86_400) {
        self.root = root; self.keep = max(1, keep); self.interval = interval
    }

    /// Copia `files` (ex.: lock do npx skills, configs principais de outras ferramentas) para uma pasta datada.
    /// Preserva o caminho relativo ao HOME para permitir restore exato. Grava os BYTES do destino (segue symlink),
    /// em pasta temporaria + rename: nunca fica snapshot parcial, e dois snapshots no mesmo segundo nao colidem.
    @discardableResult
    public func snapshot(_ files: [URL], reason: String, now: Date = Date(), validate: ((Data) -> Bool)? = nil) throws -> URL {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let safeReason = String(reason.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "-" })
        let tmp = root.appendingPathComponent(".tmp-\(UUID().uuidString)")
        let final = root.appendingPathComponent("\(isoStamp(now))_\(safeReason)-\(UUID().uuidString.prefix(6))")
        do {
            // Arquivo pedido e ausente = falha explicita; snapshot "vazio" parece backup mas nao recupera nada.
            if let missing = files.first(where: { !fm.fileExists(atPath: $0.path) }) { throw BackupError.missing(missing.path) }
            if files.isEmpty { throw BackupError.missing("(nenhum arquivo)") }
            for (i, f) in files.enumerated() {
                // Caminho de restore: relativo ao HOME (com separador!); fora dele, "_outside/<i>-<nome>" (basenames iguais nao colidem).
                let rel = f.path.hasPrefix(home + "/") ? String(f.path.dropFirst(home.count + 1)) : "_outside/\(i)-\(f.lastPathComponent)"
                let dest = tmp.appendingPathComponent(rel)
                try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                let src = f.resolvingSymlinksInPath() // symlink -> BYTES do destino (arquivo ou diretorio), nunca o link
                if (try? src.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { try fm.copyItem(at: src, to: dest) }
                else {
                    let bytes = try Data(contentsOf: src)
                    // Valida os bytes que ESTAO sendo copiados (nao uma leitura anterior): lock torn pela escrita nao atomica do npx skills nao vira backup.
                    if let validate, !validate(bytes) { throw BackupError.invalidContent(f.path) }
                    try bytes.write(to: dest)
                    // config pode ter chave de API (ex.: OpenClaw): a copia e so do usuario, nunca 0644 pelo umask (revisao 11)
                    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dest.path)
                }
            }
            try Self.writeManifest(in: tmp)        // hash de cada arquivo ANTES de publicar: um snapshot sem manifesto nunca e "bom"
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            try fm.moveItem(at: tmp, to: final)
        } catch { try? fm.removeItem(at: tmp); throw error }
        try prune(keeping: final)
        return final
    }

    /// Backup diario: so cria se o mais recente for mais velho que `interval`.
    public func dailyIfDue(_ files: [URL], now: Date = Date(), validate: ((Data) -> Bool)? = nil) throws -> URL? {
        // Vence pelo prazo OU porque o ultimo backup nao PROVA estar completo (antigo, sem manifesto, ou alterado). O intervalo minimo de
        // 60 s evita refazer a cada scan se a verificacao falhar por um motivo sistematico.
        // so o ultimo DIARIO conta: edicoes (SKILL.md, configs) gravam na mesma pasta e o pulavam para sempre (caca de 15/10)
        if let last = try list().last(where: { Self.reason(of: $0.url) == "auto" }) {
            let age = now.timeIntervalSince(last.date)
            if age < 60 || (age < interval && verify(last.url).isOK) { return nil }
        }
        return try snapshot(files, reason: "auto", now: now, validate: validate)
    }

    /// Edita `file` com seguranca: backup ISO antes; recusa gravar se o arquivo mudou durante a edicao
    /// (outro processo, ex.: `npx skills`); escrita atomica depois.
    /// ponytail: ainda ha janela minima entre a checagem e o rename; fechar com flock se virar problema real.
    public func safeEdit(_ file: URL, reason: String = "edit", validate: ((Data) -> Bool)? = nil, _ transform: (Data) throws -> Data) throws {
        // Escreve no ALVO resolvido: gravar atomico sobre um symlink (dotfiles/stow) o substituiria por arquivo regular.
        let target = file.resolvingSymlinksInPath()
        let old = try Data(contentsOf: target)
        try snapshot([file], reason: reason, validate: validate)   // backup so de conteudo valido (lock rasgado nunca vira "ultimo backup bom")
        let new = try transform(old)
        guard try Data(contentsOf: target) == old else { throw BackupError.changedDuringEdit(file.path) }
        let mode = try FileManager.default.attributesOfItem(atPath: target.path)[.posixPermissions] as? NSNumber   // sem o modo, nao grava (0600 viraria 0644)
        try new.write(to: target, options: .atomic)
        // write(.atomic) recria o arquivo com permissoes padrao: devolve o modo original (ex.: lock 0600).
        if let mode { try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: target.path) }
    }

    /// Cria um arquivo de terceiros que AINDA NAO EXISTE (nao ha o que guardar em backup): escreve num temporario ao lado e publica
    /// com `renamex_np(RENAME_EXCL)`, atomico e sem sobrescrever. Se outro processo criou o arquivo no meio, falha com EEXIST e nada
    /// muda; nunca fica um arquivo vazio ou parcial no lugar do real.
    public static func createNew(_ file: URL, _ data: Data) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let tmp = file.deletingLastPathComponent().appendingPathComponent(".\(file.lastPathComponent).tmp-\(UUID().uuidString)")
        try data.write(to: tmp, options: .withoutOverwriting)
        guard renamex_np(tmp.path, file.path, UInt32(RENAME_EXCL)) == 0 else {
            let err = POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            try? fm.removeItem(at: tmp)   // limpeza do NOSSO temporario; o erro real e o do rename
            throw err
        }
    }

    public func list() throws -> [(url: URL, date: Date)] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path) else { return [] }
        let f = ISO8601DateFormatter()
        return try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .compactMap { u -> (URL, Date)? in
                // "2026-10-12T13-45-02Z_auto-ab12cd" -> data; ignora ".tmp-*"
                guard !u.lastPathComponent.hasPrefix(".") else { return nil }
                let stamp = String(u.lastPathComponent.split(separator: "_").first ?? "")
                guard let t = stamp.firstIndex(of: "T") else { return nil }
                let fixed = stamp[..<t] + "T" + stamp[stamp.index(after: t)...].replacingOccurrences(of: "-", with: ":")
                return f.date(from: fixed).map { (u, $0) }
            }
            .sorted { $0.1 < $1.1 }
    }

    /// Poda os mais antigos alem de `keep` POR MOTIVO, mas NUNCA o snapshot recem-criado (timestamps iguais deixam a ordem ambigua).
    /// Por motivo: 30 edicoes de SKILL.md apagavam todos os backups do lock, que dividem a pasta (caca de 15/10, P1).
    private func prune(keeping current: URL) throws {
        for (_, group) in Dictionary(grouping: try list(), by: { Self.reason(of: $0.url) }) {
            for old in group.dropLast(keep) where old.url.lastPathComponent != current.lastPathComponent {
                try FileManager.default.removeItem(at: old.url)
            }
        }
    }
    /// "2026-10-12T13-45-02Z_claude-off-ab12cd" -> "claude-off" (o sufixo de 6 do UUID sai).
    static func reason(of url: URL) -> String {
        let n = url.lastPathComponent
        guard let u = n.firstIndex(of: "_") else { return "" }
        let r = n[n.index(after: u)...]
        return r.count > 7 && r[r.index(r.endIndex, offsetBy: -7)] == "-" ? String(r.dropLast(7)) : String(r)
    }
}
