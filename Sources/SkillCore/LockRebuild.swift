import Foundation

/// Ciclo E: RECONSTRUCAO APROVADA do lock a partir da evidencia (`lock_evidence`, a entrada completa de cada skill que o lock ja teve).
/// So ACRESCENTA entradas que faltam (nunca altera nem apaga uma existente), so de skills cuja pasta existe no deposito, e so as que o
/// usuario aprovou no diff. Lock invalido/ilegivel/de outra versao NAO e reconstruido: o caminho e restaurar um backup verificado.
public struct LockRebuildPlan: Sendable, Equatable {
    public enum HashStatus: String, Sendable { case matches, differs, unknown }
    public struct Item: Sendable, Equatable {
        public let name: String
        public let entryJSON: String
        public let source: String?
        public let hash: HashStatus      // tree SHA local x skillFolderHash da evidencia: `differs` = a pasta mudou desde que foi instalada
    }
    public enum Base: Sendable, Equatable { case merge, create }
    public var base: Base
    public var existing: Int
    public var add: [Item]
    public var skipped: [String: String]     // nome -> motivo (nao entra no lock)
    public var isEmpty: Bool { add.isEmpty }
}

public enum LockRebuildError: Error, Equatable { case changedSincePlan, invalidResult, nothingApproved }

public extension Database {
    /// Plano (somente leitura). nil = o lock esta num estado que exige restaurar backup, nao reconstruir.
    func lockRebuildPlan(lock: LockFile = .standard()) throws -> LockRebuildPlan? {
        let insp = lock.inspect()
        let base: LockRebuildPlan.Base, present: Set<String>
        switch insp.integrity {
        case .ok: base = .merge; present = Set(insp.snapshot?.entries.keys.map { $0 } ?? [])
        case .missing: base = .create; present = []
        default: return nil
        }
        var add: [LockRebuildPlan.Item] = [], skipped: [String: String] = [:]
        let equivalents = try lockHashEquivalents()
        for r in try query("SELECT name, entry_json FROM lock_evidence ORDER BY name") {
            guard let name = r["name"]?.string, let json = r["entry_json"]?.string, !present.contains(name) else { continue }
            let folder = lock.skillsDir.appendingPathComponent(name)
            guard LinkOps.isDirectory(folder), (try? FileManager.default.destinationOfSymbolicLink(atPath: folder.path)) == nil else {
                skipped[name] = "a pasta não existe no depósito (restaure a skill primeiro)"; continue
            }
            guard let d = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any], (try? LockFile.validate([name: d])) != nil else {
                skipped[name] = "entrada da evidência inválida"; continue
            }
            let want = (d["skillFolderHash"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let local = (try? GitTree.sha(of: folder)) ?? nil
            let status: LockRebuildPlan.HashStatus = want == nil || local == nil ? .unknown
                : (contentMatches(local: local, lock: want, equivalents: equivalents) ? .matches : .differs)
            add.append(.init(name: name, entryJSON: json, source: d["source"] as? String, hash: status))
        }
        return LockRebuildPlan(base: base, existing: present.count, add: add, skipped: skipped)
    }

    /// Aplica SO o que o usuario aprovou e que continua valido agora. merge = `Backup.safeEdit` (backup antes, recusa se o arquivo mudou
    /// no meio); create = arquivo novo sem sobrescrever. O resultado e validado como lock `.ok` antes de valer. Registra no diario.
    @discardableResult
    func applyLockRebuild(_ approved: LockRebuildPlan, lock: LockFile = .standard(), backup: Backup) throws -> [String] {
        guard !approved.add.isEmpty else { throw LockRebuildError.nothingApproved }
        guard let fresh = try lockRebuildPlan(lock: lock), fresh.base == approved.base else { throw LockRebuildError.changedSincePlan }
        // O que se grava e EXATAMENTE o que o usuario viu: cada item aprovado tem de ser IDENTICO ao item de agora (origem, JSON, status
        // do hash). Evidencia alterada ou hash que passou de `matches` para `differs` depois da confirmacao => reabrir o diff.
        let freshByName = Dictionary(fresh.add.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        guard Set(approved.add.map(\.name)).count == approved.add.count,
              approved.add.allSatisfy({ freshByName[$0.name] == $0 }) else { throw LockRebuildError.changedSincePlan }
        let items = approved.add
        let pairs: [(String, String)] = items.map { ($0.name, $0.entryJSON) }     // so Strings cruzam o closure (Sendable); o JSON e lido la dentro
        func build(_ base: [String: Any]) throws -> Data {
            var root = base
            root["version"] = 3
            var skills = root["skills"] as? [String: Any] ?? [:]
            for (n, j) in pairs where skills[n] == nil {                          // nunca sobrescreve uma entrada existente
                guard let d = try JSONSerialization.jsonObject(with: Data(j.utf8)) as? [String: Any] else { throw LockRebuildError.invalidResult }
                skills[n] = d
            }
            root["skills"] = skills
            let out = try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys, .prettyPrinted])
            guard LockFile.isValidLock(out) else { throw LockRebuildError.invalidResult }
            return out
        }
        switch approved.base {
        case .merge:
            try backup.safeEdit(lock.url, reason: "lock-rebuild", validate: LockFile.isValidLock) { old in
                guard let root = try JSONSerialization.jsonObject(with: old) as? [String: Any] else { throw LockRebuildError.invalidResult }
                return try build(root)
            }
        case .create:
            try FileManager.default.createDirectory(at: lock.url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Backup.publishNew(try build([:]), at: lock.url)     // atomico e sem sobrescrever: lock que apareceu no meio faz FALHAR
        }
        let names = pairs.map(\.0).sorted()
        try recordRecovery(kind: "lock-rebuild", skill: names.joined(separator: ","), dest: lock.url.path, before: "\(approved.existing)",
                           after: "\(approved.existing + names.count)", result: "ok")
        return names
    }
}
