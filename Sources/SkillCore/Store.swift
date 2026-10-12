import Foundation

/// Operacoes de dominio sobre o SQLite. Tudo passa por aqui; a UI nunca monta SQL.
public extension Database {
    // MARK: Log ciclico (anel de `logCap` linhas, acessivel por menu)
    func log(_ level: String, _ msg: String, cap: Int = 2000) throws {
        try exec("INSERT INTO log(ts,level,msg) VALUES(?,?,?)", [.text(isoStamp()), .text(level), .text(msg)])
        try exec("DELETE FROM log WHERE id <= (SELECT MAX(id) FROM log) - ?", [.int(Int64(cap))])
    }

    func recentLog(_ n: Int = 200) throws -> [Row] {
        try query("SELECT ts,level,msg FROM log ORDER BY id DESC LIMIT ?", [.int(Int64(n))])
    }

    // MARK: Settings (intervalo/quantidade de backup, tema, fuzziness, orcamento...)
    func setting(_ key: String) throws -> String? {
        try query("SELECT value FROM setting WHERE key=?", [.text(key)]).first?["value"]?.string
    }

    func set(_ key: String, _ value: String) throws {
        try exec("INSERT INTO setting(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value",
                 [.text(key), .text(value)])
    }

    // MARK: Ingestao de scan (substitui o estado inteiro numa transacao + snapshot p/ graficos)
    /// `origins`/`hashes` (source e skillFolderHash do lock, por nome de pasta) so valem para skills do DEPOSITO canonico
    /// (`tool == "agents"`): uma skill de plugin homonima nao herda origem do lock.
    /// `lock` != nil (so quando `integrity() == .ok`) grava a evidencia + `lock_count` NA MESMA transacao do inventario.
    /// Temas ja atribuidos sobrevivem ao re-scan (chave: path); `themes` sobrescreve.
    func ingest(_ infos: [SkillInfo], origins: [String: String], hashes: [String: String] = [:],
                themes: [String: String] = [:], lock: LockFile.Snapshot? = nil) throws {
        let now = isoStamp()
        let kept = Dictionary(uniqueKeysWithValues: try query("SELECT path, theme FROM skill WHERE theme IS NOT NULL")
            .compactMap { r in r["path"]?.string.flatMap { p in r["theme"]?.string.map { (p, $0) } } })
        try transaction {
            try exec("DELETE FROM skill")  // cascade limpa issue
            var tokens = 0, broken = 0, bad = 0
            for i in infos {
                let health = Lint.health(i.issues)
                if health == "bad" { bad += 1 }
                if i.realPath == nil { broken += 1 } else { tokens += Budget.tokens(name: i.name, description: i.description) }
                let canonical = i.tool == "agents"
                let theme = themes[i.dirName] ?? kept[i.path]
                try exec("""
                    INSERT INTO skill(name,path,real_path,tool,origin,kind,theme,description,desc_chars,body_chars,folder_hash,health,scanned_at)
                    VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)
                    """, [.text(i.name), .text(i.path), i.realPath.map { .text($0) } ?? .null, .text(i.tool),
                          (canonical ? origins[i.dirName] : nil).map { .text($0) } ?? .null, .text(i.kind.rawValue),
                          theme.map { .text($0) } ?? .null, .text(i.description),
                          .int(Int64(i.description.count)), .int(Int64(i.bodyChars)),
                          (canonical ? hashes[i.dirName] : nil).map { .text($0) } ?? .null, .text(health), .text(now)])
                for iss in i.issues {
                    try exec("INSERT INTO issue(skill_id,code,severity,detail) VALUES((SELECT id FROM skill WHERE path=?),?,?,?)",
                              [.text(i.path), .text(iss.code), .text(iss.severity.rawValue), .text(iss.detail)])
                }
            }
            try exec("INSERT INTO stat_snapshot VALUES(?,?,?,?,?)",
                      [.text(now), .int(Int64(infos.count)), .int(Int64(broken)), .int(Int64(bad)), .int(Int64(tokens))])
            if let lock {
                // Evidencia: upsert da entrada completa; quem saiu do lock vira in_lock=0 mas NUNCA e apagado.
                try exec("UPDATE lock_evidence SET in_lock=0")
                for (name, json) in lock.entries {
                    try exec("""
                        INSERT INTO lock_evidence(name,entry_json,lock_version,first_seen,last_seen,in_lock) VALUES(?,?,?,?,?,1)
                        ON CONFLICT(name) DO UPDATE SET entry_json=excluded.entry_json, lock_version=excluded.lock_version,
                          last_seen=excluded.last_seen, in_lock=1
                        """, [.text(name), .text(json), .int(Int64(lock.version)), .text(now), .text(now)])
                }
                try exec("INSERT INTO setting(key,value) VALUES('lock_count',?) ON CONFLICT(key) DO UPDATE SET value=excluded.value",
                         [.text(String(lock.entries.count))])
            }
        }
    }

    // MARK: Evidencia do lock (ultimo estado BOM conhecido; base para exibir/restaurar com lock ausente ou corrompido)
    /// source e skillFolderHash conhecidos por nome de pasta, lidos da evidencia (inclui entradas que sairam do lock).
    func knownProvenance() throws -> (origins: [String: String], hashes: [String: String]) {
        var o: [String: String] = [:], h: [String: String] = [:]
        for r in try query("SELECT name, entry_json FROM lock_evidence") {
            guard let n = r["name"]?.string, let j = r["entry_json"]?.string,
                  let d = try? JSONSerialization.jsonObject(with: Data(j.utf8)) as? [String: Any] else { continue }
            if let s = d["source"] as? String { o[n] = s }
            if let x = d["skillFolderHash"] as? String { h[n] = x }
        }
        return (o, h)
    }

    /// Entradas que o lock perdeu mas a evidencia lembra: candidatas a restauracao/reconstrucao (ciclos D/E).
    func lostFromLock() throws -> [String] {
        try query("SELECT name FROM lock_evidence WHERE in_lock=0 ORDER BY name").compactMap { $0["name"]?.string }
    }

    // MARK: Historico duravel de recuperacao (o log ciclico NAO serve para isso: e podado)
    func recordRecovery(kind: String, skill: String, source: String? = nil, dest: String? = nil, evidence: String? = nil,
                        backup: String? = nil, before: String? = nil, after: String? = nil, result: String, error: String? = nil) throws {
        func v(_ s: String?) -> Value { s.map { .text($0) } ?? .null }
        try exec("""
            INSERT INTO recovery_history(ts,kind,skill,source_path,dest_path,evidence,backup,before_state,after_state,result,error)
            VALUES(?,?,?,?,?,?,?,?,?,?,?)
            """, [.text(isoStamp()), .text(kind), .text(skill), v(source), v(dest), v(evidence), v(backup), v(before), v(after), .text(result), v(error)])
    }

    func recoveries(limit: Int = 200) throws -> [Row] {
        try query("SELECT * FROM recovery_history ORDER BY id DESC LIMIT ?", [.int(Int64(limit))])
    }

    // MARK: Consultas paginadas (lazy: a UI pede janelas, nunca a tabela inteira)
    func skills(groupBy col: String = "origin", limit: Int = 200, offset: Int = 0) throws -> [Row] {
        let allowed: Set<String> = ["origin", "tool", "theme", "kind", "health"]
        let order = allowed.contains(col) ? col : "origin"
        return try query("SELECT * FROM skill ORDER BY \(order), name LIMIT ? OFFSET ?",
                         [.int(Int64(limit)), .int(Int64(offset))])
    }

    func history(limit: Int = 90) throws -> [Row] {
        try query("SELECT * FROM stat_snapshot ORDER BY ts DESC LIMIT ?", [.int(Int64(limit))])
    }
}
