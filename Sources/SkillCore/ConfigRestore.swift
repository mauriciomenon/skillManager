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
    }
    public static let maxDiffLines = 400

    /// O que o snapshot mudaria. Arquivo igual ao atual nao entra. Somente leitura.
    public static func plan(snapshot: URL, home: URL) throws -> [Entry] {
        var out: [Entry] = []
        for rel in ToolConfig.mainConfigPaths {
            let snap = snapshot.appendingPathComponent(rel)
            guard FileManager.default.fileExists(atPath: snap.path) else { continue }
            let new = try String(contentsOf: snap, encoding: .utf8)
            let cur = home.appendingPathComponent(rel)
            let missing = !FileManager.default.fileExists(atPath: cur.path)
            let old = missing ? "" : try String(contentsOf: cur, encoding: .utf8)
            guard old != new else { continue }
            let d = TextDiff.lines(from: old, to: new, max: maxDiffLines)
            out.append(Entry(rel: rel, snapshotFile: snap, removed: d.removed, added: d.added, diff: d.lines, currentMissing: missing))
        }
        return out
    }

    /// Grava o conteudo do snapshot por cima do atual (um arquivo por vez, backup do atual antes). Arquivo atual ausente: recusa
    /// (o app nao cria config de ferramenta que nao existe mais). Devolve quantos foram restaurados.
    @discardableResult
    public static func apply(_ entries: [Entry], home: URL, backup: Backup) throws -> Int {
        var n = 0
        for e in entries {
            guard ToolConfig.mainConfigPaths.contains(e.rel) else { throw ToolConfig.EditError.unexpectedFormat(e.rel) }
            let target = home.appendingPathComponent(e.rel)
            guard FileManager.default.fileExists(atPath: target.path) else { throw ToolConfig.EditError.unexpectedFormat("\(e.rel) não existe mais") }
            let new = try Data(contentsOf: e.snapshotFile)
            if e.rel.hasSuffix(".json") {   // nunca gravar JSON quebrado numa ferramenta
                guard (try? JSONSerialization.jsonObject(with: new)) != nil else { throw ToolConfig.EditError.verifyFailed(e.rel) }
            }
            try backup.safeEdit(target, reason: "config-restore") { _ in new }
            n += 1
        }
        return n
    }
}
