import Foundation
import CryptoKit

/// Ciclo C: backup VERIFICAVEL. Cada snapshot leva `.manifest.json` com SHA-256, tamanho e permissao de cada arquivo (e o destino de
/// cada symlink). `verify` recalcula e acusa arquivo faltando, alterado ou sobrando: um backup incompleto ou corrompido e achado ANTES
/// de ser a unica copia boa. `rehearse` ensaia a restauracao numa pasta isolada, sem tocar no lock real.
public struct BackupVerification: Equatable, Sendable {
    public var hasManifest = false
    /// O arquivo de manifesto EXISTE mas nao le (truncado/adulterado): isso nao e "backup antigo", e backup suspeito.
    public var manifestCorrupt = false
    public var files = 0
    public var missing: [String] = []
    public var changed: [String] = []
    public var extra: [String] = []
    public var isOK: Bool { hasManifest && files > 0 && missing.isEmpty && changed.isEmpty && extra.isEmpty }
    public var summary: String {
        if manifestCorrupt { return "MANIFESTO ILEGÍVEL (truncado ou adulterado): não confie neste backup" }
        if !hasManifest { return "sem manifesto (backup antigo: não dá para provar que está completo)" }
        if isOK { return "verificado: \(files) arquivo(s) conferem" }
        return "INCOMPLETO/ALTERADO: \(missing.count) faltando, \(changed.count) alterado(s), \(extra.count) a mais"
    }
}

public extension Backup {
    static let manifestName = ".manifest.json"

    private struct Entry: Codable { var path: String; var sha256: String?; var bytes: Int?; var mode: Int?; var link: String? }
    private struct Manifest: Codable { var version: Int; var created: String; var entries: [Entry] }

    /// Todos os itens de `dir` (arquivos e symlinks), sem seguir links, com caminho relativo, em ordem estavel.
    private static func entries(in dir: URL) throws -> [Entry] {
        let fm = FileManager.default
        var out: [Entry] = []
        for rel in try fm.subpathsOfDirectory(atPath: dir.path).sorted() where (rel as NSString).lastPathComponent != manifestName {
            let u = dir.appendingPathComponent(rel)
            let a = try fm.attributesOfItem(atPath: u.path)
            switch a[.type] as? FileAttributeType {
            case .typeSymbolicLink: out.append(Entry(path: rel, link: try fm.destinationOfSymbolicLink(atPath: u.path)))
            case .typeRegular:
                let d = try Data(contentsOf: u)
                out.append(Entry(path: rel, sha256: SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined(), bytes: d.count, mode: (a[.posixPermissions] as? NSNumber)?.intValue))
            default: continue   // diretorios: implicitos pelos caminhos
            }
        }
        return out
    }

    /// Publica um arquivo NOVO sem nunca sobrescrever e sem estado intermediario: grava num temporario ao lado e faz `link(2)` (falha com
    /// EEXIST se algo apareceu no meio). Crash no meio deixa so o temporario, nunca um JSON rasgado no caminho final.
    static func publishNew(_ data: Data, at url: URL) throws {
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".sm-new-\(UUID().uuidString)")
        try data.write(to: tmp, options: .atomic)
        defer { unlink(tmp.path) }
        guard link(tmp.path, url.path) == 0 else { throw BackupError.changedDuringEdit(url.path) }
    }

    static func writeManifest(in dir: URL) throws {
        let m = Manifest(version: 1, created: isoStamp(), entries: try entries(in: dir))
        let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys, .prettyPrinted]
        try enc.encode(m).write(to: dir.appendingPathComponent(manifestName))
    }

    /// Recalcula tudo e compara com o manifesto. Somente leitura.
    func verify(_ snapshot: URL) -> BackupVerification {
        var v = BackupVerification()
        let mf = snapshot.appendingPathComponent(Self.manifestName)
        guard FileManager.default.fileExists(atPath: mf.path) else { return v }            // sem arquivo: backup antigo (legado)
        guard let data = try? Data(contentsOf: mf), let m = try? JSONDecoder().decode(Manifest.self, from: data), m.version == 1 else {
            v.manifestCorrupt = true; return v                                              // existe mas nao le: suspeito, NAO legado
        }
        v.hasManifest = true; v.files = m.entries.count
        guard let now = try? Self.entries(in: snapshot) else { v.missing = ["(snapshot ilegível)"]; return v }
        let have = Dictionary(uniqueKeysWithValues: now.map { ($0.path, $0) })
        for e in m.entries {
            guard let h = have[e.path] else { v.missing.append(e.path); continue }
            if h.sha256 != e.sha256 || h.link != e.link || h.bytes != e.bytes { v.changed.append(e.path) }
        }
        v.extra = Set(have.keys).subtracting(m.entries.map(\.path)).sorted()
        return v
    }

    /// O snapshot mais recente que PASSA na verificacao (nunca um incompleto), ou nil.
    func latestVerified() throws -> URL? { try list().reversed().first { verify($0.url).isOK }?.url }

    /// Ensaio: copia o snapshot para uma pasta temporaria, confere o manifesto la e aplica `validate` ao arquivo pedido. Nada real muda.
    func rehearse(_ snapshot: URL, fileNamed name: String, validate: (Data) -> Bool) -> (verification: BackupVerification, restorable: Bool) {
        let fm = FileManager.default
        let scratch = fm.temporaryDirectory.appendingPathComponent("sm-rehearse-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: scratch) }
        do { try fm.copyItem(at: snapshot, to: scratch) } catch { return (BackupVerification(), false) }
        let v = verify(scratch)
        // mesma regra do `LockFile.restore`: caminho relativo ao HOME, ou `_outside/<i>-<nome>` para arquivo fora dele
        guard v.isOK, let rel = (try? fm.subpathsOfDirectory(atPath: scratch.path))?.first(where: {
            ($0 as NSString).lastPathComponent == name || ($0.hasPrefix("_outside/") && ($0 as NSString).lastPathComponent.hasSuffix("-" + name)) }),
              let bytes = try? Data(contentsOf: scratch.appendingPathComponent(rel)) else { return (v, false) }
        return (v, validate(bytes))
    }
}
