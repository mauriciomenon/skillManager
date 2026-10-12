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
    /// `hashes` = skillFolderHash do lock por nome de pasta (base da restauracao verificada).
    /// ponytail: origem/hash casam por nome de pasta; skills de plugin homonimas herdam a origem do lock. Chavear por real_path se incomodar.
    func ingest(_ infos: [SkillInfo], origins: [String: String], hashes: [String: String] = [:], themes: [String: String] = [:]) throws {
        let now = isoStamp()
        try transaction {
            try exec("DELETE FROM skill")  // cascade limpa issue
            var tokens = 0, broken = 0, bad = 0
            for i in infos {
                let health = Lint.health(i.issues)
                if health == "bad" { bad += 1 }
                if i.realPath == nil { broken += 1 } else { tokens += Budget.tokens(name: i.name, description: i.description) }
                try exec("""
                    INSERT INTO skill(name,path,real_path,tool,origin,kind,theme,description,desc_chars,body_chars,folder_hash,health,scanned_at)
                    VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)
                    """, [.text(i.name), .text(i.path), i.realPath.map { .text($0) } ?? .null, .text(i.tool),
                          origins[i.dirName].map { .text($0) } ?? .null, .text(i.kind.rawValue),
                          themes[i.dirName].map { .text($0) } ?? .null, .text(i.description),
                          .int(Int64(i.description.count)), .int(Int64(i.bodyChars)),
                          hashes[i.dirName].map { .text($0) } ?? .null, .text(health), .text(now)])
                for iss in i.issues {
                    try exec("INSERT INTO issue(skill_id,code,severity,detail) VALUES((SELECT id FROM skill WHERE path=?),?,?,?)",
                              [.text(i.path), .text(iss.code), .text(iss.severity.rawValue), .text(iss.detail)])
                }
            }
            try exec("INSERT INTO stat_snapshot VALUES(?,?,?,?,?)",
                      [.text(now), .int(Int64(infos.count)), .int(Int64(broken)), .int(Int64(bad)), .int(Int64(tokens))])
        }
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
