import Foundation

public enum CompatError: Error, Equatable, Sendable { case unknownTool(String, suggestion: String?) }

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
    /// Temas vivem em `skill_theme` (por nome de pasta) e sobrevivem a qualquer re-scan; `themes` grava/atualiza.
    /// Recusa substituir um inventario NAO vazio por um scan vazio (deposito ausente/renomeado): isso apagaria o catalogo.
    /// Recusa tambem queda >50% (>= 10 skills) sem aprovacao. O limite vale para o inventario TOTAL e, separadamente, para o
    /// DEPOSITO CANONICO (`tool == "agents"`): perder as 130 skills do deposito com 1200 de plugin intactos nao pode passar.
    /// `shrinkApprovedTo`: o usuario aprovou ESPECIFICAMENTE chegar a esta contagem; qualquer outra contagem e recusada de novo. `shrinkApprovedAlso`: a aprovacao anterior da MESMA cadeia (total e deposito sao dois guards; cada aceite cobre um numero).
    /// Lacunas do lock (ex.: entrada `{}`) sao preenchidas com a ultima evidencia boa DAS ENTRADAS AINDA NO LOCK, e o hash so
    /// vem da MESMA evidencia da origem (origem B nunca herda o hash de A).
    func ingest(_ infos: [SkillInfo], origins suppliedOrigins: [String: String], hashes suppliedHashes: [String: String] = [:],
                themes: [String: String] = [:], lock: LockFile.Snapshot? = nil, exposures: [Exposure]? = nil,
                shrinkApprovedTo: Int? = nil, shrinkApprovedAlso: Int? = nil, acceptEmpty: Bool = false) throws {
        let now = isoStamp()
        let existing = Int(try query("SELECT COUNT(*) AS n FROM skill").first?["n"]?.int ?? 0)
        let existingDepot = Int(try query("SELECT COUNT(*) AS n FROM skill WHERE tool='agents'").first?["n"]?.int ?? 0)
        let newDepot = infos.filter { $0.tool == "agents" }.count
        // `acceptEmpty`: o usuario confirmou que a pasta global ficou vazia DE PROPOSITO (desinstalou a ultima). Sem isso nao havia
        // saida: o scan era recusado para sempre e a skill removida ficava na lista (caca de 15/10).
        if (infos.isEmpty && existing > 0) || (newDepot == 0 && existingDepot > 0), !acceptEmpty { throw ScanRefused.empty }
        // o aceite vale SO para o deposito vazio que o usuario viu (invariante 3e): outro encolhimento do total pede de novo
        // Com o deposito vazio aceito, o resto (plugins, ferramentas) continua sob o guard proprio: sumir junto pede confirmacao.
        let accepted = acceptEmpty && newDepot == 0
        let (before, after) = accepted ? (existing - existingDepot, infos.count) : (existing, infos.count)
        if before >= 10, after * 2 < before, shrinkApprovedTo != after, shrinkApprovedAlso != after {
            throw ScanRefused.shrink(from: before, to: after)
        }
        // Guard do deposito: a aprovacao tem de ser do NUMERO DO DEPOSITO (aprovar "52 -> 44 no total" nao libera "12 -> 4 no deposito").
        if existingDepot >= 10, newDepot * 2 < existingDepot, shrinkApprovedTo != newDepot, shrinkApprovedAlso != newDepot, !(acceptEmpty && newDepot == 0) {
            throw ScanRefused.shrink(from: existingDepot, to: newDepot)
        }
        var origins = suppliedOrigins, hashes = suppliedHashes
        if let lock {
            let known = try knownProvenance()
            for (n, s) in known.origins where lock.entries[n] != nil && origins[n] == nil { origins[n] = s }
            // hash da evidencia so combina com a MESMA origem (evidencia source=A hash=H + lock source=B sem hash => sem hash)
            for (n, h) in known.hashes where lock.entries[n] != nil && hashes[n] == nil && origins[n] == known.origins[n] { hashes[n] = h }
        }
        // Proveniencia: vale para o deposito canonico; se o deposito perdeu a skill (incidente), as copias PURAS em outros
        // harnesses herdam a origem por nome de pasta. Skills de plugin homonimas nunca herdam.
        let canonicalNames = Set(infos.filter { $0.tool == "agents" }.map(\.dirName))
        let equivalents = try lockHashEquivalents()     // commit / arvore com metadata.json -> arvore local provada (LockHashProof)
        try transaction {
            for (dir, t) in themes {   // `themes` (por pasta) vale para skills PURAS; plugin homonimo tem tema proprio
                try exec("INSERT INTO skill_theme(dir_name,kind,theme) VALUES(?,'pure',?) ON CONFLICT(dir_name,kind) DO UPDATE SET theme=excluded.theme",
                         [.text(dir), .text(t)])
            }
            try exec("DELETE FROM skill")  // cascade limpa issue
            var tokens = 0, broken = 0, bad = 0
            for i in infos {
                let health = Lint.health(i.issues)
                if health == "bad" { bad += 1 }
                if i.realPath == nil { broken += 1 } else { tokens += Budget.tokens(name: i.name, description: i.description) }
                let canonical = i.tool == "agents" || (i.kind == .pure && !canonicalNames.contains(i.dirName))
                // folder_hash = tree SHA do lock para a skill CANONICA (deposito, ou copia pura quando o deposito a perdeu).
                // `verified` so e 1 se o conteudo LOCAL reproduz esse hash: uma copia homonima de outro conteudo fica "nao verificada"
                // (e uma copia que confere e exatamente a candidata de restauracao).
                let lockHash = canonical ? hashes[i.dirName] : nil
                let origin = canonical ? origins[i.dirName] : nil
                let inherited = origin != nil && i.tool != "agents"          // origem por nome de pasta: restaurar exige confirmacao
                let verified = contentMatches(local: i.localHash, lock: lockHash, equivalents: equivalents)   // reproduz o upstream do lock
                try exec("""
                    INSERT INTO skill(name,path,real_path,tool,origin,kind,theme,description,desc_chars,body_chars,folder_hash,health,scanned_at,
                                      local_hash,origin_inherited,verified)
                    VALUES(?,?,?,?,?,?,(SELECT theme FROM skill_theme WHERE dir_name=? AND kind=?),?,?,?,?,?,?,?,?,?)
                    """, [.text(i.name), .text(i.path), i.realPath.map { .text($0) } ?? .null, .text(i.tool),
                          origin.map { .text($0) } ?? .null, .text(i.kind.rawValue),
                          .text(i.dirName), .text(i.kind.rawValue), .text(i.description),
                          .int(Int64(i.description.count)), .int(Int64(i.bodyChars)),
                          lockHash.map { .text($0) } ?? .null, .text(health), .text(now),
                          i.localHash.map { .text($0) } ?? .null, .int(inherited ? 1 : 0), .int(verified ? 1 : 0)])
                for iss in i.issues {
                    try exec("INSERT INTO issue(skill_id,code,severity,detail) VALUES((SELECT id FROM skill WHERE path=?),?,?,?)",
                              [.text(i.path), .text(iss.code), .text(iss.severity.rawValue), .text(iss.detail)])
                }
            }
            try exec("INSERT INTO stat_snapshot VALUES(?,?,?,?,?)",
                      [.text(now), .int(Int64(infos.count)), .int(Int64(broken)), .int(Int64(bad)), .int(Int64(tokens))])
            if let exposures {  // nil = nao re-escaneou exposicoes: mantem as existentes
                try recordGoneExposures(exposures, infos: infos, now: now)   // o que saiu de uma ferramenta desde o ultimo scan: avisar
                try exec("DELETE FROM exposure")
                for e in exposures {
                    try exec("""
                        INSERT OR REPLACE INTO exposure(path,skill_dir,target_dir,tool,scope,project_root,kind,mode,real_path,content_hash,scanned_at)
                        VALUES(?,?,?,?,?,?,?,?,?,?,?)
                        """, [.text(e.path), .text(e.skillDir), .text(e.targetDir.isEmpty ? e.skillDir : e.targetDir), .text(e.tool), .text(e.scope),
                              e.projectRoot.map { .text($0) } ?? .null, .text(e.kind.rawValue), .text(e.mode),
                              e.realPath.map { .text($0) } ?? .null, e.contentHash.map { .text($0) } ?? .null, .text(now)])
                }
            }
            if let lock {
                // Evidencia: upsert da entrada completa; quem saiu do lock vira in_lock=0 mas NUNCA e apagado.
                // Quem estava no lock e saiu: a transicao fica registrada (a evidencia fica, in_lock=0).
                for r in try query("SELECT name FROM lock_evidence WHERE in_lock=1") {
                    if let n = r["name"]?.string, lock.entries[n] == nil { try recordRecovery(kind: "left-lock", skill: n, result: "evidence-kept") }
                }
                try exec("UPDATE lock_evidence SET in_lock=0")
                for (name, json) in lock.entries {
                    let old = try query("SELECT entry_json FROM lock_evidence WHERE name=?", [.text(name)]).first?["entry_json"]?.string
                    guard let old else {
                        try exec("INSERT INTO lock_evidence(name,entry_json,lock_version,first_seen,last_seen,in_lock) VALUES(?,?,?,?,?,1)",
                                 [.text(name), .text(json), .int(Int64(lock.version)), .text(now), .text(now)])
                        continue
                    }
                    // Evidencia boa NAO e degradada: a nova so substitui se tem `source` e nao perdeu o hash que a antiga tinha.
                    let (o, n) = (Self.evidenceFields(old), Self.evidenceFields(json))
                    let replace = !n.source.isEmpty && (!n.hash.isEmpty || o.hash.isEmpty)
                    try exec("UPDATE lock_evidence SET entry_json=?, lock_version=?, last_seen=?, in_lock=1 WHERE name=?",
                             [.text(replace ? json : old), .int(Int64(lock.version)), .text(now), .text(name)])
                    // Rastro duravel (antes/depois) quando muda algo RELEVANTE PARA RECUPERAR (source, hash, ref, pluginName, skillPath,
                    // sourceUrl, sourceType); campos volateis (updatedAt, installedAt) mudam a cada update e inundariam o historico.
                    if Self.recoveryKey(old) != Self.recoveryKey(json) {
                        try recordRecovery(kind: "evidence-change", skill: name, before: old, after: json, result: replace ? "replaced" : "kept-previous")
                    }
                }
                try exec("INSERT INTO setting(key,value) VALUES('lock_count',?) ON CONFLICT(key) DO UPDATE SET value=excluded.value",
                         [.text(String(lock.entries.count))])
            }
        }
    }

    /// Campos da entrada que importam para recuperar/restaurar (comparacao canonica, ordem estavel).
    private static func recoveryKey(_ json: String) -> String {
        let d = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
        return ["source", "skillFolderHash", "ref", "pluginName", "skillPath", "sourceUrl", "sourceType"]
            .map { "\($0)=\((d[$0] as? String) ?? "")" }.joined(separator: "\u{1F}")
    }

    /// source/skillFolderHash aparados de um `entry_json` (vazios se ausentes ou ilegiveis).
    private static func evidenceFields(_ json: String) -> (source: String, hash: String) {
        let d = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
        func f(_ k: String) -> String { ((d[k] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        return (f("source"), f("skillFolderHash"))
    }

    // MARK: Sequencia decisiva do scan (no core, para ser testavel; a UI so exibe o resultado)
    enum ScanOutcome: Equatable, Sendable {
        case applied(count: Int)
        case suspectLock(LockFile.Integrity, count: Int)  // inventario aplicado; origens vieram da evidencia; NAO rodar npx skills
        case aborted(unreadable: [String])                // nada foi alterado
    }

    /// Ordem importa: (1) root ilegivel/obrigatorio ausente aborta ANTES de tocar no banco; (2) so lock `.ok` escreve
    /// evidencia/baseline; (3) lock suspeito ainda atualiza o inventario, com origem da ultima evidencia boa.
    func applyScan(_ scan: SkillScanner.Result, lock: LockFile.Inspection, shrinkApprovedTo: Int? = nil, shrinkApprovedAlso: Int? = nil, acceptEmpty: Bool = false) throws -> ScanOutcome {
        if !scan.unreadable.isEmpty {
            let paths = scan.unreadable.map(\.url.path)
            try log("error", "scan abortado, roots ilegiveis: \(paths)")
            return .aborted(unreadable: paths)
        }
        if case .ok = lock.integrity, let snap = lock.snapshot {
            try ingest(scan.infos, origins: lock.origins, hashes: lock.hashes, lock: snap, exposures: scan.exposures, shrinkApprovedTo: shrinkApprovedTo, shrinkApprovedAlso: shrinkApprovedAlso, acceptEmpty: acceptEmpty)
            return .applied(count: scan.infos.count)
        }
        // Sem lock confiavel, a ultima evidencia das entradas AINDA NO LOCK preenche a origem. Entradas removidas de proposito
        // (in_lock=0) NAO voltam: uma skill recriada com o mesmo nome nao herda o artefato antigo (`includeLost` so para restauracao).
        let k = try knownProvenance()
        try ingest(scan.infos, origins: k.origins, hashes: k.hashes, exposures: scan.exposures, shrinkApprovedTo: shrinkApprovedTo, shrinkApprovedAlso: shrinkApprovedAlso, acceptEmpty: acceptEmpty)
        try log("error", "lock suspeito: \(lock.integrity); origens vieram da evidencia")
        return .suspectLock(lock.integrity, count: scan.infos.count)
    }

    // MARK: Evidencia do lock (ultimo estado BOM conhecido; base para exibir/restaurar com lock ausente ou corrompido)
    /// source e skillFolderHash conhecidos por nome de pasta, lidos da evidencia (inclui entradas que sairam do lock).
    /// Por padrao SO entradas ainda presentes no ultimo lock bom (`in_lock=1`): uma skill removida de proposito e recriada
    /// depois com o mesmo nome NAO herda origem/hash do artefato antigo. `includeLost` e para candidatos de restauracao (ciclo D).
    func knownProvenance(includeLost: Bool = false) throws -> (origins: [String: String], hashes: [String: String]) {
        var o: [String: String] = [:], h: [String: String] = [:]
        for r in try query(includeLost ? "SELECT name, entry_json FROM lock_evidence" : "SELECT name, entry_json FROM lock_evidence WHERE in_lock=1") {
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

    /// Aceita conscientemente o lock atual como nova baseline (ex.: o usuario removeu >50% de skills de proposito).
    /// Sem isso o guard `shrunk` travaria para sempre. A UI deve pedir confirmacao antes.
    func acceptLockBaseline(count: Int) throws {
        try set("lock_count", String(count))
    }

    /// Tema por (pasta, tipo): a skill do deposito e o plugin homonimo tem temas independentes.
    func setTheme(_ dirName: String, kind: SkillKind = .pure, _ theme: String?) throws {
        guard let theme else { return try exec("DELETE FROM skill_theme WHERE dir_name=? AND kind=?", [.text(dirName), .text(kind.rawValue)]) }
        try exec("INSERT INTO skill_theme(dir_name,kind,theme) VALUES(?,?,?) ON CONFLICT(dir_name,kind) DO UPDATE SET theme=excluded.theme",
                 [.text(dirName), .text(kind.rawValue), .text(theme)])
    }

    /// Favorita por (pasta, tipo). Liga ou desliga.
    func setFavorite(_ dirName: String, kind: SkillKind = .pure, _ on: Bool) throws {
        if on { try exec("INSERT OR IGNORE INTO skill_favorite(dir_name,kind,added_at) VALUES(?,?,?)", [.text(dirName), .text(kind.rawValue), .text(isoStamp())]) }
        else { try exec("DELETE FROM skill_favorite WHERE dir_name=? AND kind=?", [.text(dirName), .text(kind.rawValue)]) }
    }

    /// Protege (ou libera) uma skill pelo nome da pasta: protegida nao sai de ferramenta nem e desinstalada por nenhuma acao do app.
    func setProtected(_ dirName: String, _ on: Bool) throws {
        if on { try exec("INSERT OR IGNORE INTO skill_protected(dir_name, added_at) VALUES(?,?)", [.text(dirName), .text(isoStamp())]) }
        else { try exec("DELETE FROM skill_protected WHERE dir_name=?", [.text(dirName)]) }
    }
    func protectedDirs() throws -> Set<String> { Set(try query("SELECT dir_name FROM skill_protected").compactMap { $0["dir_name"]?.string }) }

    /// Lembra que o usuario tirou `dir` de `tools` (ou esquece, quando ele religa).
    func setExcluded(_ dirName: String, kind: SkillKind = .pure, tools: Set<String>, _ excluded: Bool) throws {
        for t in tools {
            if excluded {
                try exec("INSERT OR IGNORE INTO tool_exclusion(dir_name,kind,tool,added_at) VALUES(?,?,?,?)", [.text(dirName), .text(kind.rawValue), .text(t), .text(isoStamp())])
            } else {
                try exec("DELETE FROM tool_exclusion WHERE dir_name=? AND kind=? AND tool=?", [.text(dirName), .text(kind.rawValue), .text(t)])
            }
        }
    }

    // MARK: Compatibilidade por ferramenta (skill que so funciona em algumas: ex. .clawness = so claude)
    /// `tools` vazio/nil remove a restricao (volta a "todas").
    /// Chave: (nome da pasta do conteudo, tipo): restringir a skill pura `x` nao restringe um plugin homonimo `x`.
    func setCompat(_ skill: String, kind: SkillKind = .pure, tools: [String]?, validateAgainstCatalog: Bool = false) throws {
        // Normaliza (trim + minusculas + sem vazios/virgulas): "Claude, codex" casaria errado no instr() do join.
        let clean = (tools ?? []).map { $0.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: ",", with: "") }.filter { !$0.isEmpty }
        // A UI valida contra o catalogo: "claude" nunca casaria "claude-code" e a skill apareceria incompativel em TODAS as ferramentas, em silencio.
        if validateAgainstCatalog {
            let known = Set((Harnesses.all + Harnesses.supplement).map(\.id))
            if let bad = clean.first(where: { !known.contains($0) }) {
                throw CompatError.unknownTool(bad, suggestion: known.sorted().first { $0.hasPrefix(bad) || bad.hasPrefix($0) })
            }
        }
        guard !clean.isEmpty else { return try exec("DELETE FROM skill_compat WHERE skill_name=? AND kind=?", [.text(skill), .text(kind.rawValue)]) }
        try exec("INSERT INTO skill_compat(skill_name,kind,tools) VALUES(?,?,?) ON CONFLICT(skill_name,kind) DO UPDATE SET tools=excluded.tools",
                 [.text(skill), .text(kind.rawValue), .text(clean.joined(separator: ","))])
    }

    // MARK: Aprovacoes explicitas (candidatos fora do catalogo e projetos): nada disso e escaneado sem estar aqui
    func approveRoot(path: String, kind: String, tool: String? = nil) throws {
        precondition(kind == "candidate" || kind == "project", "kind invalido")
        try exec("INSERT INTO approved_root(path,kind,tool,added_at) VALUES(?,?,?,?) ON CONFLICT(path) DO UPDATE SET kind=excluded.kind, tool=excluded.tool",
                 [.text(path), .text(kind), tool.map { .text($0) } ?? .null, .text(isoStamp())])
    }

    func revokeRoot(path: String) throws { try exec("DELETE FROM approved_root WHERE path=?", [.text(path)]) }

    /// Aprovacoes que ainda PASSAM no portao unico AGORA (`canonicalApprovedRoot`): um link reapontado depois da aprovacao para o HOME ou
    /// para o deposito deixa de ser lido. E o que o scan e as acoes usam; `approvedRoots()` mostra o que esta gravado (para revogar).
    func usableApprovedRoots(lock: LockFile = .standard(), home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> StandardRoots.Approved {
        var a = StandardRoots.Approved()
        for r in try query("SELECT path, kind, tool FROM approved_root ORDER BY path") {
            guard let p = r["path"]?.string, let k = r["kind"]?.string, let ok = Self.canonicalApprovedRoot(kind: k, path: p, lock: lock, home: home) else { continue }
            if k == "project" { a.projects.append(ok) } else { a.candidates.append((r["tool"]?.string ?? URL(fileURLWithPath: ok).deletingLastPathComponent().lastPathComponent, ok)) }
        }
        return a
    }

    func approvedRoots() throws -> StandardRoots.Approved {
        var a = StandardRoots.Approved()
        for r in try query("SELECT path, kind, tool FROM approved_root ORDER BY path") {
            guard let p = r["path"]?.string, let k = r["kind"]?.string else { continue }
            if k == "project" { a.projects.append(p) } else { a.candidates.append((r["tool"]?.string ?? URL(fileURLWithPath: p).deletingLastPathComponent().lastPathComponent, p)) }
        }
        return a
    }

    /// Baseline do guard `shrunk`: o `lock_count` aceito; sem ele, cai na contagem da evidencia (lock vazio nao passa por "primeiro uso").
    func lastKnownLockCount() throws -> Int? {
        if let s = try setting("lock_count"), let n = Int(s) { return n }
        let n = Int(try query("SELECT COUNT(*) AS n FROM lock_evidence WHERE in_lock=1").first?["n"]?.int ?? 0)
        return n > 0 ? n : nil
    }

    func skillCount() throws -> Int { Int(try query("SELECT COUNT(*) AS n FROM skill").first?["n"]?.int ?? 0) }

    /// Exposicoes de skills RESTRITAS em ferramentas fora da lista permitida (instalacao indevida; candidata a remocao de link).
    /// Exposicoes (por CAMINHO, inclui projetos) fora da regra "so estas ferramentas". A UI usa `CatalogItem.misplacedTools`
    /// (por ITEM, e ignora a ferramenta que DESLIGA a skill na config); o teste `exposuresKeepScopeModeAndFlagIncompatibleTools`
    /// prende as duas a concordarem sobre quem esta fora. Esta ignora config: e o que o disco expoe.
    func incompatibleExposures() throws -> [Row] {
        try query("""
            SELECT e.* FROM exposure e JOIN skill_compat c ON c.skill_name = e.target_dir AND c.kind = e.kind
            WHERE e.tool <> 'agents'  -- 'agents' = deposito canonico (armazenamento), nao e um harness
              AND instr(',' || c.tools || ',', ',' || (CASE WHEN instr(e.tool, ':') > 0 THEN substr(e.tool, 1, instr(e.tool, ':') - 1) ELSE e.tool END) || ',') = 0  -- '<tool>:system' conta como '<tool>'
            ORDER BY e.target_dir, e.tool
            """)
    }

    /// Exposicoes de uma skill (por nome da pasta local OU do conteudo, ex.: alias `codex/bar -> agents/foo`) filtradas por escopo.
    func exposures(of skill: String, scope: String? = nil) throws -> [Row] {
        guard let scope else {
            return try query("SELECT * FROM exposure WHERE skill_dir=? OR target_dir=? ORDER BY scope, tool, path", [.text(skill), .text(skill)])
        }
        return try query("SELECT * FROM exposure WHERE (skill_dir=? OR target_dir=?) AND scope=? ORDER BY tool, path", [.text(skill), .text(skill), .text(scope)])
    }

    // MARK: Historico duravel de recuperacao (o log ciclico NAO serve para isso: e podado)
    func recordRecovery(kind: String, skill: String, source: String? = nil, dest: String? = nil, evidence: String? = nil,
                        backup: String? = nil, before: String? = nil, after: String? = nil, result: String, error: String? = nil, batch: String? = nil) throws {
        func v(_ s: String?) -> Value { s.map { .text($0) } ?? .null }
        try exec("""
            INSERT INTO recovery_history(ts,kind,skill,source_path,dest_path,evidence,backup,before_state,after_state,result,error,batch)
            VALUES(?,?,?,?,?,?,?,?,?,?,?,?)
            """, [.text(isoStamp()), .text(kind), .text(skill), v(source), v(dest), v(evidence), v(backup), v(before), v(after), .text(result), v(error), v(batch)])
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
