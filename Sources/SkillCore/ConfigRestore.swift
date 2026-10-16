import Foundation

/// Restaurar configs PRINCIPAIS das ferramentas (settings.json, config.toml...) a partir de um snapshot de backup, com previa do diff.
/// So arquivos da allowlist `ToolConfig.mainConfigPaths`; JSON tem de continuar JSON valido; escrita via `Backup.safeEdit` (o estado
/// atual e guardado antes, entao restaurar tambem e desfazivel).
public enum ConfigRestore {
    public struct Entry: Identifiable, Sendable, Equatable {
        public var id: String { rel }
        public let rel: String              // relativo ao HOME (ex.: .claude/settings.json)
        public let snapshotFile: URL
        public let removed: Int, added: Int // linhas que saem / entram (diff do atual para o do backup)
        public let diff: [String]           // "- linha" / "+ linha" (no maximo `maxDiffLines`)
        public let currentMissing: Bool
        /// Texto do arquivo ATUAL quando a previa foi feita: aplicar recusa se ele mudou desde entao (a previa estaria mentindo).
        public var currentAtPreview: String = ""
        /// Texto do BACKUP que a previa mostrou: aplicar so grava esses bytes (o arquivo do snapshot trocado depois nunca foi aprovado).
        public var snapshotAtPreview: String = ""
    }
    public static let maxDiffLines = 400

    /// O que o snapshot mudaria. Arquivo igual ao atual nao entra. Somente leitura.
    public static func plan(snapshot: URL, home: URL) throws -> [Entry] {
        var out: [Entry] = []
        for rel in ToolConfig.mainConfigPaths {
            let snap = snapshot.appendingPathComponent(rel)
            guard FileManager.default.fileExists(atPath: snap.path) else { continue }
            // backup e copia de arquivo: atalho ali dentro levaria o conteudo de OUTRO arquivo para a config (como LockFile.restore)
            guard (try FileManager.default.attributesOfItem(atPath: snap.path)[.type] as? FileAttributeType) == .typeRegular else {
                throw ToolConfig.EditError.unexpectedFormat("\(rel) no backup não é um arquivo comum")
            }
            let new = try String(contentsOf: snap, encoding: .utf8)
            let cur = home.appendingPathComponent(rel)
            let missing = !FileManager.default.fileExists(atPath: cur.path)
            let old = missing ? "" : try String(contentsOf: cur, encoding: .utf8)
            guard old != new else { continue }
            let d = TextDiff.lines(from: old, to: new, max: maxDiffLines)
            out.append(Entry(rel: rel, snapshotFile: snap, removed: d.removed, added: d.added, diff: d.lines, currentMissing: missing, currentAtPreview: old, snapshotAtPreview: new))
        }
        return out
    }

    /// Grava o conteudo do snapshot por cima do atual (um arquivo por vez, backup do atual antes). Arquivo atual ausente: recusa
    /// (o app nao cria config de ferramenta que nao existe mais). Devolve quantos foram restaurados.
    @discardableResult
    public static func apply(_ entries: [Entry], home: URL, backup: Backup) throws -> Int {
        // 1) valida TUDO antes de gravar qualquer um: um arquivo ruim nao pode deixar as ferramentas meio restauradas
        var ready: [(target: URL, data: Data, old: Data)] = []
        for e in entries {
            guard ToolConfig.mainConfigPaths.contains(e.rel) else { throw ToolConfig.EditError.unexpectedFormat(e.rel) }
            let target = home.appendingPathComponent(e.rel)
            guard FileManager.default.fileExists(atPath: target.path) else { throw ToolConfig.EditError.unexpectedFormat("\(e.rel) não existe mais") }
            let new = try Data(contentsOf: e.snapshotFile)
            guard String(data: new, encoding: .utf8) != nil else { throw ToolConfig.EditError.verifyFailed("\(e.rel) (não é texto UTF-8)") }
            guard String(data: new, encoding: .utf8) == e.snapshotAtPreview else {
                throw ToolConfig.EditError.verifyFailed("\(e.rel): o backup mudou desde a prévia (reabra a restauração)")
            }
            // vazio no lugar de uma config com conteudo = copia truncada (TOML/YAML nao tem validador aqui): recusa
            // backup VAZIO nunca e restaurado (nem quando o atual nao pode ser lido para comparar)
            if new.isEmpty { throw ToolConfig.EditError.verifyFailed("\(e.rel) (backup vazio)") }
            if e.rel.hasSuffix(".json") || e.rel.hasSuffix(".jsonc") {   // nunca gravar JSON quebrado numa ferramenta (JSONC vale)
                let json5 = ToolConfig.jsonFamilies.first { $0.file == e.rel }?.format == .json5   // OpenClaw
                guard (try? JSONText([UInt8](new), json5: json5)) != nil else { throw ToolConfig.EditError.verifyFailed(e.rel) }
            }
            guard ToolConfig.readable(e.rel, [UInt8](new)) else { throw ToolConfig.EditError.verifyFailed("\(e.rel) (formato que o app não entende)") }
            // a previa mostrou o diff contra o arquivo DAQUELE momento: se a ferramenta mexeu nele depois, refazer a previa
            let old = try Data(contentsOf: target)
            guard String(data: old, encoding: .utf8) == e.currentAtPreview else {
                throw ToolConfig.EditError.verifyFailed("\(e.rel) mudou desde a prévia (reabra a restauração)")
            }
            ready.append((target, new, old))
        }
        // 2) grava (backup do atual antes de cada um). Falhou no meio: devolve os ja gravados ao conteudo de antes (tudo ou nada).
        //    ponytail: compensacao, nao transacao -- se a propria volta falhar, o erro lista quais ficaram restaurados (cada um tem backup).
        for (n, r) in ready.enumerated() {
            // mudou entre a validacao e a escrita = conflito: a mudanca da ferramenta fica
            do { try backup.safeEdit(r.target, reason: "config-restore") { cur in
                guard cur == r.old else { throw ToolConfig.EditError.verifyFailed("\(r.target.lastPathComponent) mudou durante a restauração") }
                return r.data
            } }
            catch {
                let stuck = rollBack(ready[..<n].reversed().map { (target: $0.target, wrote: $0.data, old: $0.old) }, backup: backup)
                let tail = stuck.isEmpty ? "nada foi alterado" : "ficaram restaurados (desfaça pelos backups): \(stuck.joined(separator: ", "))"
                throw ToolConfig.EditError.verifyFailed("\(r.target.lastPathComponent): \(error); \(tail)")
            }
        }
        return ready.count
    }

    /// Devolve cada arquivo ao `old`, mas SO se ele ainda e exatamente o que gravamos (`wrote`): se a ferramenta mexeu depois,
    /// e conflito e a mudanca dela fica. Retorna os que nao voltaram.
    static func rollBack(_ done: [(target: URL, wrote: Data, old: Data)], backup: Backup) -> [String] {
        var stuck: [String] = []
        for d in done {
            do { try backup.safeEdit(d.target, reason: "config-restore-undo") { cur in
                guard cur == d.wrote else { throw ToolConfig.EditError.verifyFailed("\(d.target.lastPathComponent) mudou depois de restaurado") }
                return d.old
            } }
            catch { stuck.append(d.target.lastPathComponent) }
        }
        return stuck
    }
}
