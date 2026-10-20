import Foundation
import SQLite3

/// Scan valido mas que NAO foi aplicado por seguranca; a UI oferece "aceitar" (so `.shrink`) com confirmacao.
public enum ScanRefused: Error, Equatable, Sendable {
    case empty                          // nunca aceitavel: deposito vazio/ausente
    case shrink(from: Int, to: Int)     // queda >50% do inventario; aceitavel com `allowShrink: true`
}

/// Unica fonte de verdade do app. Um actor = uma conexao serializada, fora da main thread.
/// Sem caches paralelos: a UI le daqui (paginado) e o SQLite cuida do buffer (WAL + page cache).
public actor Database {
    public enum DBError: Error { case open(String), sql(String) }
    public enum Value: Sendable, Equatable { case int(Int64), text(String), null }
    public typealias Row = [String: Value]

    // nonisolated(unsafe): so o actor usa a conexao; o deinit (unico acesso externo) roda sem concorrencia.
    nonisolated(unsafe) private var db: OpaquePointer?
    /// Numera as leituras do catalogo na ordem em que o actor as executa (`stampedCatalog`).
    var catalogSeq = 0
    /// Raizes permitidas calculadas UMA vez durante um laco sincrono por item (`suggestions`, `bulkPlan`); nil fora dele.
    var allowedRootsMemo: [Root]?

    /// `path == ":memory:"` para testes.
    public init(path: String) throws {
        if path != ":memory:" {
            try FileManager.default.createDirectory(
                at: URL(fileURLWithPath: path).deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        guard sqlite3_open(path, &db) == SQLITE_OK else { throw DBError.open(String(cString: sqlite3_errmsg(db))) }
        try Self.run(db, "PRAGMA journal_mode=WAL; PRAGMA foreign_keys=ON; PRAGMA synchronous=NORMAL; PRAGMA busy_timeout=5000;")
        try Self.migrate(db)
    }

    deinit { sqlite3_close_v2(db) }

    // MARK: API

    public func exec(_ sql: String, _ args: [Value] = []) throws {
        _ = try query(sql, args)
    }

    @discardableResult
    public func query(_ sql: String, _ args: [Value] = []) throws -> [Row] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw DBError.sql(msg) }
        defer { sqlite3_finalize(stmt) }
        for (i, a) in args.enumerated() {
            let n = Int32(i + 1)
            switch a {
            case .int(let v): sqlite3_bind_int64(stmt, n, v)
            // Comprimento EXPLICITO: com -1 o SQLite pararia no primeiro NUL ("a\0x" viraria "a" e colidiria com outra chave).
            case .text(let v): sqlite3_bind_text(stmt, n, v, Int32(v.utf8.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            case .null: sqlite3_bind_null(stmt, n)
            }
        }
        var rows: [Row] = []
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW:
                var r: Row = [:]
                for c in 0..<sqlite3_column_count(stmt) {
                    let name = String(cString: sqlite3_column_name(stmt, c))
                    switch sqlite3_column_type(stmt, c) {
                    case SQLITE_INTEGER: r[name] = .int(sqlite3_column_int64(stmt, c))
                    case SQLITE_NULL: r[name] = .null
                    default:
                        let n = Int(sqlite3_column_bytes(stmt, c))
                        r[name] = .text(sqlite3_column_text(stmt, c).map { String(decoding: UnsafeBufferPointer(start: $0, count: n), as: UTF8.self) } ?? "")
                    }
                }
                rows.append(r)
            case SQLITE_DONE: return rows
            default: throw DBError.sql(msg)
            }
        }
    }

    /// Transacao: tudo ou nada (usado em scans e reconciliacoes).
    public func transaction<T>(_ body: () throws -> T) throws -> T {
        try Self.run(db, "BEGIN IMMEDIATE")
        do { let v = try body(); try Self.run(db, "COMMIT"); return v }
        catch {
            do { try Self.run(db, "ROLLBACK") }
            catch let rb { throw DBError.sql("\(error); rollback falhou: \(rb)") }
            throw error
        }
    }

    // MARK: Internals

    private var msg: String { String(cString: sqlite3_errmsg(db)) }

    private static func run(_ db: OpaquePointer?, _ sql: String) throws {
        var err: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(db, sql, nil, nil, &err) == SQLITE_OK else {
            let m = err.map { String(cString: $0) } ?? "sqlite error"
            sqlite3_free(err)
            throw DBError.sql(m)
        }
    }

    /// Migracoes por `user_version`. Para evoluir o schema: acrescente ao fim, nunca edite as antigas.
    private static let migrations: [String] = [
        """
        CREATE TABLE skill (
          id INTEGER PRIMARY KEY,
          name TEXT NOT NULL,
          path TEXT NOT NULL UNIQUE,         -- caminho como visto (pode ser symlink)
          real_path TEXT,                    -- destino resolvido; NULL = symlink quebrado
          tool TEXT NOT NULL,                -- claude, codex, agents(canonico), ...
          origin TEXT,                       -- owner/repo do lock; NULL = local/sem origem
          kind TEXT NOT NULL DEFAULT 'pure', -- pure | plugin
          theme TEXT,                        -- tag/tema livre
          description TEXT NOT NULL DEFAULT '',
          desc_chars INTEGER NOT NULL DEFAULT 0,
          body_chars INTEGER NOT NULL DEFAULT 0,
          folder_hash TEXT,
          health TEXT NOT NULL DEFAULT 'ok', -- ok | warn | bad
          scanned_at TEXT NOT NULL
        );
        CREATE INDEX skill_name ON skill(name);
        CREATE INDEX skill_origin ON skill(origin);
        CREATE TABLE issue (
          skill_id INTEGER NOT NULL REFERENCES skill(id) ON DELETE CASCADE,
          code TEXT NOT NULL,                -- BROKEN_LINK, BAD_NAME, NAME_MISMATCH, LONG_DESC, LOCK_ORPHAN...
          severity TEXT NOT NULL,            -- warn | bad
          detail TEXT NOT NULL DEFAULT ''
        );
        CREATE INDEX issue_skill ON issue(skill_id);
        CREATE TABLE setting (key TEXT PRIMARY KEY, value TEXT NOT NULL);
        CREATE TABLE backup (
          id INTEGER PRIMARY KEY, created_at TEXT NOT NULL, path TEXT NOT NULL, reason TEXT NOT NULL, bytes INTEGER NOT NULL
        );
        CREATE TABLE log (id INTEGER PRIMARY KEY, ts TEXT NOT NULL, level TEXT NOT NULL, msg TEXT NOT NULL);
        CREATE TABLE stat_snapshot (  -- uma linha por scan: alimenta os graficos de evolucao
          ts TEXT NOT NULL, total INTEGER NOT NULL, broken INTEGER NOT NULL, bad INTEGER NOT NULL, ctx_tokens INTEGER NOT NULL
        );
        """,
        // v2 (ciclo A): evidencia do lock e historico de recuperacao. NUNCA apagar linhas daqui: sao o dado de recuperacao.
        """
        CREATE TABLE lock_evidence (
          name TEXT PRIMARY KEY,               -- chave da entrada no lock
          entry_json TEXT NOT NULL,            -- entrada COMPLETA (ref, pluginName e campos desconhecidos inclusos)
          lock_version INTEGER NOT NULL,
          first_seen TEXT NOT NULL,
          last_seen TEXT NOT NULL,             -- ultima leitura com lock integro que continha a entrada
          in_lock INTEGER NOT NULL DEFAULT 1   -- 0 = sumiu do lock depois (evidencia mantida)
        );
        CREATE TABLE recovery_history (
          id INTEGER PRIMARY KEY, ts TEXT NOT NULL, kind TEXT NOT NULL,   -- restore | link-repair | lock-repair | lock-rebuild
          skill TEXT NOT NULL, source_path TEXT, dest_path TEXT, evidence TEXT, backup TEXT,
          before_state TEXT, after_state TEXT, result TEXT NOT NULL, error TEXT
        );
        """,
        // v3 (ciclo B): exposure = UMA linha por caminho onde uma skill aparece (conteudo x harness x escopo).
        """
        CREATE TABLE exposure (
          path TEXT PRIMARY KEY,                 -- caminho como visto (link ou pasta)
          skill_dir TEXT NOT NULL,               -- nome da pasta da skill (identidade estavel)
          tool TEXT NOT NULL,                    -- harness (claude, codex, ...)
          scope TEXT NOT NULL DEFAULT 'global',  -- global | project
          project_root TEXT,                     -- so para scope=project
          mode TEXT NOT NULL,                    -- symlink | real  (copia identica = detectada por hash num ciclo futuro)
          real_path TEXT,                        -- NULL = symlink quebrado
          content_hash TEXT                      -- hash local do conteudo (preenchido quando houver deteccao de copia identica)
        );
        CREATE INDEX exposure_skill ON exposure(skill_dir);
        -- Politica do usuario: skill que so funciona em algumas ferramentas (ex.: .clawness = so claude). Ausente = todas.
        -- Chaveada pelo NOME DA PASTA (skill_dir), nao pelo name do frontmatter.
        CREATE TABLE skill_compat (skill_name TEXT PRIMARY KEY, tools TEXT NOT NULL); -- csv: "claude,codex"
        -- Tema por pasta, FORA do DELETE do re-scan: sobrevive a scan vazio, troca de root vencedor e reinstalacao.
        CREATE TABLE skill_theme (dir_name TEXT PRIMARY KEY, theme TEXT NOT NULL);
        """,
        // v4: verificacao local x lock, origem herdada, rastro temporal das exposicoes, tema por (pasta, tipo).
        """
        ALTER TABLE skill ADD COLUMN local_hash TEXT;                               -- tree SHA do Git da pasta real (GitTree)
        ALTER TABLE skill ADD COLUMN origin_inherited INTEGER NOT NULL DEFAULT 0;   -- 1 = origem veio do nome da pasta, nao do deposito canonico
        ALTER TABLE skill ADD COLUMN verified INTEGER NOT NULL DEFAULT 0;           -- 1 = local_hash == skillFolderHash do lock
        ALTER TABLE exposure ADD COLUMN scanned_at TEXT;
        CREATE TABLE skill_theme_v4 (dir_name TEXT NOT NULL, kind TEXT NOT NULL, theme TEXT NOT NULL, PRIMARY KEY (dir_name, kind));
        INSERT INTO skill_theme_v4 SELECT dir_name, 'pure', theme FROM skill_theme;
        DROP TABLE skill_theme;
        ALTER TABLE skill_theme_v4 RENAME TO skill_theme;
        """,
        // v5 (ciclo B): `exposure` e DERIVADA (reconstruida a cada scan), entao recriar e seguro. Chave (path, tool): varias
        // ferramentas leem o mesmo diretorio e CADA relacao ferramenta x caminho precisa existir (e o que torna visivel uma skill
        // "so Claude" lida por 23 ferramentas universais). `target_dir` = nome da pasta do CONTEUDO (alias com nome local diferente).
        """
        DROP TABLE exposure;
        CREATE TABLE exposure (
          path TEXT NOT NULL, skill_dir TEXT NOT NULL, target_dir TEXT NOT NULL, tool TEXT NOT NULL,
          scope TEXT NOT NULL DEFAULT 'global', project_root TEXT, kind TEXT NOT NULL DEFAULT 'pure',
          mode TEXT NOT NULL, real_path TEXT, content_hash TEXT, scanned_at TEXT,
          PRIMARY KEY (path, tool)
        );
        CREATE INDEX exposure_skill ON exposure(skill_dir);
        CREATE INDEX exposure_target ON exposure(target_dir);
        CREATE TABLE skill_compat_v5 (skill_name TEXT NOT NULL, kind TEXT NOT NULL DEFAULT 'pure', tools TEXT NOT NULL, PRIMARY KEY (skill_name, kind));
        INSERT INTO skill_compat_v5 SELECT skill_name, 'pure', tools FROM skill_compat;
        DROP TABLE skill_compat;
        ALTER TABLE skill_compat_v5 RENAME TO skill_compat;
        -- Aprovacoes EXPLICITAS do usuario: candidatos fora do catalogo e projetos. Nada disso e escaneado sem estar aqui.
        CREATE TABLE approved_root (path TEXT PRIMARY KEY, kind TEXT NOT NULL, tool TEXT, added_at TEXT NOT NULL);
        """,
        // v6: `batch` agrupa os passos de UMA aplicacao de links (o desfazer desfaz a leva, nao "o que caiu no mesmo segundo").
        """
        ALTER TABLE recovery_history ADD COLUMN batch TEXT;
        """,
        // v7: favoritas do usuario, por (pasta, tipo) como tema e restricao. Decisao do usuario: entra no backup do estado.
        """
        CREATE TABLE skill_favorite (dir_name TEXT NOT NULL, kind TEXT NOT NULL, added_at TEXT NOT NULL, PRIMARY KEY (dir_name, kind));
        """,
        // v8: onde o usuario TIROU a skill. O `skills update` reinstala em todas as ferramentas detectadas (add -g -y sem -a, visto no
        // fonte do CLI): sem esta memoria, tirar de uma ferramenta nao durava. Decisao do usuario: entra no backup do estado.
        """
        CREATE TABLE tool_exclusion (dir_name TEXT NOT NULL, kind TEXT NOT NULL, tool TEXT NOT NULL, added_at TEXT NOT NULL, PRIMARY KEY (dir_name, kind, tool));
        """,
        // v9: skills PROTEGIDAS (por nome de pasta): nenhuma acao as tira de ferramenta nem desinstala. Lista inicial do plano do usuario.
        """
        CREATE TABLE skill_protected (dir_name TEXT PRIMARY KEY, added_at TEXT NOT NULL);
        INSERT INTO skill_protected(dir_name, added_at) VALUES ('superpowers','seed'),('ponytail','seed'),('surgical-patch','seed'),('i-have-adhd','seed'),('coderabbit-review','seed'),('systematic-debugging','seed'),('external-model-audit-coordinator','seed');
        """,
        // v10: hash do lock -> arvore que a copia LOCAL deve ter (LockHashProof). O lock guarda SHA de commit (skill na raiz do
        // repo) ou a arvore com arquivos que o CLI nao copia (metadata.json). Enderecamento por conteudo: nunca expira. local_tree
        // NULL = nao da para provar (motivo em note), e nao se consulta de novo. Cache recalculavel: fora do backup do estado.
        """
        CREATE TABLE lock_hash_proof (lock_hash TEXT PRIMARY KEY, local_tree TEXT, note TEXT, checked_at TEXT NOT NULL);
        """,
        """
        CREATE TABLE exposure_gone (dir_name TEXT NOT NULL, kind TEXT NOT NULL, tool TEXT NOT NULL, path TEXT NOT NULL, gone_at TEXT NOT NULL,
                                    PRIMARY KEY (dir_name, kind, tool));
        """,
        // v12: atalho com nome diferente da pasta que aponta (alias): o Recolocar precisa saber o destino. '' = linha antiga (nome = destino)
        """
        ALTER TABLE exposure_gone ADD COLUMN target_dir TEXT NOT NULL DEFAULT '';
        """,
        // (approved_root.kind: 'candidate' | 'project'. Nunca termine uma migracao com comentario `--`: o runner concatena
        // `; PRAGMA user_version=N; COMMIT;` na mesma linha e o comentario engoliria o COMMIT.)
    ]

    private static func migrate(_ db: OpaquePointer?) throws {
        var stmt: OpaquePointer?
        sqlite3_prepare_v2(db, "PRAGMA user_version", -1, &stmt, nil)
        sqlite3_step(stmt)
        let current = Int(sqlite3_column_int(stmt, 0))
        sqlite3_finalize(stmt)
        // Banco criado por uma versao MAIS NOVA do app: rodar zero migracoes em silencio corromperia dados. Recusar.
        guard current <= migrations.count else { throw DBError.sql("banco na versao \(current), este app conhece ate \(migrations.count): atualize o app") }
        for (i, sql) in migrations.enumerated() where i >= current {
            do { try run(db, "BEGIN; \(sql); PRAGMA user_version=\(i + 1); COMMIT;") }
            catch { try? run(db, "ROLLBACK"); throw error } // migracao pela metade nunca fica aberta; o erro original e o que sobe
        }
    }
}

public extension Database.Value {
    var string: String? { if case .text(let s) = self { s } else { nil } }
    var int: Int64? { if case .int(let i) = self { i } else { nil } }
}
