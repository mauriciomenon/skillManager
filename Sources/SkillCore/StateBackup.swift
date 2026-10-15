import Foundation

/// Backup em JSON do que o `skills.db` guarda e NAO se reconstroi do disco: evidencia do lock, historico de recuperacao,
/// regra "so estas ferramentas" (`skill_compat`), temas e aprovacoes. Apagar o banco nao perde skill nem lock (invariante 3f),
/// mas perderia estas decisoes do usuario; este arquivo (pequeno, validado, via `Backup.snapshot`) permite recupera-las.
/// Tabelas DERIVADAS (skill, exposure, issue, stat_snapshot) ficam de fora: o proximo scan as refaz.
public enum StateBackup {
    public enum Invalid: Error, Equatable { case notState, newerVersion(Int), unknownTable(String), unknownColumn(table: String, column: String) }

    static let version = 1

    /// Pasta do app (`skills.db`, backups). Unico lugar que sabe o caminho: app e `skillctl` usam o mesmo banco.
    public static var appSupport: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("SkillManager")
    }
    public static var databaseURL: URL { appSupport.appendingPathComponent("skills.db") }
    public static var stateFile: URL { appSupport.appendingPathComponent("state.json") }
    public static var backupRoot: URL { appSupport.appendingPathComponent("backups-state") }
    public static var skillArchive: URL { appSupport.appendingPathComponent("skill-archive") }

    /// JSON do snapshot MAIS RECENTE de `backup` (o snapshot guarda o arquivo pelo caminho relativo ao HOME), ou nil.
    public static func latestSnapshotFile(_ backup: Backup = Backup(root: backupRoot), original: URL = stateFile) -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        guard let last = try? backup.list().last, original.path.hasPrefix(home + "/") else { return nil }
        return last.url.appendingPathComponent(String(original.path.dropFirst(home.count + 1)))
    }
    /// Allowlist de tabelas E colunas: o JSON de importacao e entrada nao confiavel, nada dele vira nome de SQL sem passar por aqui.
    static let tables: [String: [String]] = [
        "lock_evidence": ["name", "entry_json", "lock_version", "first_seen", "last_seen", "in_lock"],
        "recovery_history": ["id", "ts", "kind", "skill", "source_path", "dest_path", "evidence", "backup", "before_state", "after_state", "result", "error", "batch"],
        "skill_compat": ["skill_name", "kind", "tools"],
        "skill_theme": ["dir_name", "kind", "theme"],
        "skill_favorite": ["dir_name", "kind", "added_at"],
        "tool_exclusion": ["dir_name", "kind", "tool", "added_at"],
        "skill_protected": ["dir_name", "added_at"],
        "approved_root": ["path", "kind", "tool", "added_at"],
    ]

    /// Para `Backup.snapshot(validate:)`: so aceita um JSON de estado inteiro, de versao conhecida.
    public static func isValid(_ data: Data) -> Bool {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any], (o["version"] as? Int) == version,
              let t = o["tables"] as? [String: Any] else { return false }
        return t.keys.allSatisfy { tables[$0] != nil }
    }
}

public extension Database {
    /// Estado do usuario em JSON (somente leitura).
    func exportState() throws -> Data {
        var out: [String: Any] = [:]
        for (table, cols) in StateBackup.tables {
            out[table] = try query("SELECT \(cols.joined(separator: ", ")) FROM \(table)").map { r in
                r.mapValues { v -> Any in switch v { case .int(let i): i; case .text(let s): s; case .null: NSNull() } }
            }
        }
        return try JSONSerialization.data(withJSONObject: ["version": StateBackup.version, "tables": out], options: [.sortedKeys, .prettyPrinted])
    }

    /// Backup diario: so escreve/copia se o ultimo snapshot de `backup` for mais velho que `backup.interval`. Use uma raiz PROPRIA
    /// (`StateBackup.backupRoot`): dividir a pasta do backup do lock faria um esconder o outro do "ja fez hoje".
    @discardableResult
    func backupStateIfDue(to backup: Backup, file: URL, now: Date = Date()) throws -> URL? {
        if let last = try backup.list().last, now.timeIntervalSince(last.date) < backup.interval { return nil }
        return try backupState(to: backup, file: file)
    }

    /// Grava o JSON em `file` (atomico) e o entrega ao `Backup` (copia datada, validada). Devolve a pasta do snapshot.
    @discardableResult
    func backupState(to backup: Backup, file: URL) throws -> URL {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try exportState().write(to: file, options: .atomic)
        return try backup.snapshot([file], reason: "state", validate: StateBackup.isValid)
    }

    /// Reimporta um estado salvo. NUNCA sobrescreve: linha que ja existe (mesma chave) vence, so entra o que falta -- o que o usuario
    /// decidiu depois do backup nao e desfeito. Devolve quantas linhas entraram. Tudo ou nada (transacao).
    @discardableResult
    func importState(_ data: Data, lock: LockFile = .standard(), home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> Int {
        guard StateBackup.isValid(data) else {
            if let v = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["version"] as? Int, v > StateBackup.version { throw StateBackup.Invalid.newerVersion(v) }
            throw StateBackup.Invalid.notState
        }
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any], let tbls = root["tables"] as? [String: Any] else { throw StateBackup.Invalid.notState }
        // Valida TUDO antes de tocar no banco (nome de coluna vem do arquivo): um arquivo adulterado nao entra pela metade.
        var plan: [(sql: String, args: [Value])] = []
        for (table, rowsAny) in tbls.sorted(by: { $0.key < $1.key }) {
            guard let allowed = StateBackup.tables[table] else { throw StateBackup.Invalid.unknownTable(table) }
            for row in (rowsAny as? [[String: Any]]) ?? [] {
                let cols = row.keys.sorted()
                if let bad = cols.first(where: { !allowed.contains($0) }) { throw StateBackup.Invalid.unknownColumn(table: table, column: bad) }
                // Pasta aprovada vinda de um arquivo e ENTRADA NAO CONFIAVEL: so volta se for caminho absoluto, sem `..`, que existe como pasta
                // e nao e a raiz do disco nem o HOME. (Limite conhecido: revogar apaga a linha; importar um backup antigo reativa uma
                // aprovacao revogada depois dele. O que importa aqui e nunca abrir caminho que o usuario nunca aprovou.)
                // MESMO portao de `approveProject`/`approveCandidates` (deposito contido/contendo, formato de candidata) e grava o caminho
                // que o portao devolve (projeto = resolvido), nao o texto cru do arquivo: reapontar um symlink depois nao muda o alvo.
                var canonicalPath: String?
                if table == "approved_root" {
                    guard let p = row["path"] as? String, let k = row["kind"] as? String,
                          let c = Self.canonicalApprovedRoot(kind: k, path: p, lock: lock, home: home) else { continue }
                    canonicalPath = c
                }
                var args: [Value] = cols.map { c in
                    switch row[c] { case let n as NSNumber: .int(n.int64Value); case let s as String: .text(s); default: .null }
                }
                if let c = canonicalPath, let pi = cols.firstIndex(of: "path") { args[pi] = .text(c) }
                // Historico importado e INFORMATIVO: um passo de link `applied` forjado viraria acao desfazivel (criaria link num destino
                // escolhido pelo arquivo). Vira `imported`, que `undoableLinkSteps` nao considera.
                // QUALQUER `applied` importado (link-*, trash-*, o que vier a existir) vira `imported`: so o que o proprio app gravou nesta
                // maquina pode ser desfeito. (Antes so `link-*` era neutralizado e um `trash-*` forjado virava um `moveItem` arbitrario.)
                if table == "recovery_history", let ri = cols.firstIndex(of: "result"), row["result"] as? String == "applied" {
                    args[ri] = .text("imported")
                }
                if table == "recovery_history", let idi = cols.firstIndex(of: "id") {
                    // SEM o id antigo: num banco recriado os ids 1..k ja sao de eventos novos e o OR IGNORE descartava o historico antigo
                    // em silencio (caca de 15/10). Duplicata = mesmo (ts, kind, skill, source_path, dest_path, batch).
                    var c = cols, a = args; c.remove(at: idi); a.remove(at: idi)
                    let key = ["ts", "kind", "skill", "source_path", "dest_path", "batch"].filter(c.contains)
                    let same = key.map { "\($0) IS ?" }.joined(separator: " AND ")
                    plan.append(("INSERT INTO recovery_history (\(c.joined(separator: ","))) SELECT \(c.map { _ in "?" }.joined(separator: ",")) WHERE NOT EXISTS (SELECT 1 FROM recovery_history WHERE \(same))",
                                 a + key.map { a[c.firstIndex(of: $0)!] }))
                    continue
                }
                plan.append(("INSERT OR IGNORE INTO \(table) (\(cols.joined(separator: ","))) VALUES (\(cols.map { _ in "?" }.joined(separator: ",")))", args))
            }
        }
        return try transaction {
            var added = 0
            for p in plan {
                try exec(p.sql, p.args)
                added += Int(try query("SELECT changes() AS n").first?["n"]?.int ?? 0)
            }
            return added
        }
    }
}
