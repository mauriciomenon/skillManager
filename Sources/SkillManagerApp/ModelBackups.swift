import SwiftUI
import AppKit
import SkillCore

/// Model: backups verificaveis, pastas aprovadas e politica de backup.
extension Model {
    // MARK: Backups, pastas aprovadas e politica (movido de Model.swift; propriedades guardadas ficaram la)
    // MARK: Backups verificaveis (ciclo C): verificar, ensaiar a restauracao, restaurar o lock de um snapshot que PROVA estar completo
    func refreshBackups() async {
        let (rows, failed) = await Task.detached(priority: .utility) { () -> ([BackupRow], [String]) in
            let lockB = Backup(root: StateBackup.appSupport.appendingPathComponent("backups"))
            let stateB = Backup(root: StateBackup.backupRoot)
            var failed: [String] = []
            // pasta de backups ilegivel NAO vira "nenhum backup": diz qual falhou
            func rows(_ b: Backup, _ kind: String) -> [BackupRow] {
                do { return try b.list().map { BackupRow(url: $0.url, date: $0.date, kind: kind, verification: b.verify($0.url), rehearsal: nil) } }
                catch { failed.append("\(kind): \(error.localizedDescription)"); return [] }
            }
            let cfgB = Backup(root: StateBackup.appSupport.appendingPathComponent("tool-configs"))
            return ((rows(lockB, "lock") + rows(stateB, "estado") + rows(cfgB, "configs")).sorted { $0.date > $1.date }, failed)
        }.value
        if !failed.isEmpty { note("backups ilegíveis (lista incompleta): " + failed.joined(separator: "; ")) }
        backupRows = rows
    }

    /// Backup verificavel agora: lock (so se o guard o considera `.ok`: nunca guarda um lock suspeito como "bom") e estado do app.
    func backupNow() {
        guard let db else { return }
        Task {
            do {
                let lock = LockFile.standard()
                guard case .ok = lock.inspect().integrity else { status = "lock fora de .ok: backup do lock não feito (não guardo lock suspeito)"; return }
                let lockB = backupAt(StateBackup.appSupport.appendingPathComponent("backups"))
                try await Task.detached { _ = try lockB.snapshot([lock.url], reason: "manual", validate: LockFile.isValidLock) }.value
                try await db.backupState(to: backupAt(StateBackup.backupRoot), file: StateBackup.stateFile)
                status = "backup feito (lock e estado)"
                await refreshBackups()
            } catch { status = "backup falhou: \(error)" }
        }
    }

    func rehearse(_ row: BackupRow) {
        Task {
            let ok = await Task.detached(priority: .utility) { () -> Bool in
                let b = Backup(root: row.kind == "lock" ? StateBackup.appSupport.appendingPathComponent("backups") : StateBackup.backupRoot)
                return b.rehearse(row.url, fileNamed: row.kind == "lock" ? LockFile.standard().url.lastPathComponent : "state.json",
                                  validate: row.kind == "lock" ? LockFile.isValidLock : StateBackup.isValid).restorable
            }.value
            if let i = backupRows.firstIndex(where: { $0.id == row.id }) { backupRows[i].rehearsal = ok }
            status = ok ? "ensaio ok: dá para restaurar deste backup" : "ensaio FALHOU: este backup não restaura"
        }
    }

    /// Restaura o lock de um snapshot (so `lock`): valida manifesto e bytes, guarda o estado atual antes (tambem reversivel).
    func restoreLock(from row: BackupRow) {
        confirmingLockRestore = nil
        // o CLI escreve o lock: restaurar junto perderia o que ele acabou de gravar
        guard !running else { status = "o `skills` está rodando e escreve o lock: restaure depois que ele terminar"; return }
        Task {
            do {
                let backup = backupAt(StateBackup.appSupport.appendingPathComponent("backups"))
                // Backup antigo SEM manifesto so restaura porque o usuario confirmou o aviso do dialogo; manifesto que nao confere nunca.
                let legacy = !row.verification.hasManifest && !row.verification.manifestCorrupt
                try await Task.detached { try LockFile.standard().restore(from: row.url, backup: backup, allowUnverified: legacy) }.value
                status = "lock restaurado de \(row.url.lastPathComponent)"
                do { try await db?.recordRecovery(kind: "lock-restore", skill: "(lock)", source: row.url.path, result: "ok") }
                catch { status += " — histórico não gravado: \(error)" }
                await rescan(); await refreshActions(); await refreshBackups()
            } catch {
                status = "restauração do lock recusada: \(error)"
                do { try await db?.recordRecovery(kind: "lock-restore", skill: "(lock)", source: row.url.path, result: "refused", error: "\(error)") }
                catch let e { status += " — histórico não gravado: \(e)" }
            }
        }
    }

    // MARK: Pastas aprovadas pelo usuario (candidatas fora do catalogo e projetos). O app nunca varre o HOME.
    func approveFolders(_ paths: [String]) {
        guard let db, !paths.isEmpty else { return }
        Task {
            do {
                try await db.approveCandidates(paths)
                status = "\(paths.count) pasta(s) aprovada(s) — reescaneando"
                await rescan(); await refreshActions()
            } catch { status = "aprovação recusada: \(error)" }
        }
    }

    func revokeFolder(_ path: String) {
        guard let db else { return }
        Task {
            do { try await db.revokeRoot(path: path); status = "pasta revogada"; await rescan(); await refreshActions() }
            catch { status = "erro ao revogar: \(error)" }
        }
    }

    /// Escolher um projeto no seletor do macOS (so o que o usuario aponta entra).
    func addProject() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = false
        p.prompt = "Aprovar projeto"; p.message = "Escolha a pasta do projeto. Só .claude/skills, .agents/skills etc. dentro dela serão lidas."
        guard p.runModal() == .OK, let url = p.url, let db else { return }
        Task {
            do { try await db.approveProject(url.path); status = "projeto aprovado — reescaneando"; await rescan(); await refreshActions() }
            catch { status = "projeto recusado: \(error)" }
        }
    }

    // MARK: Politica de backup (pedido: no minimo diario; intervalo e quantidade configuraveis). Guardada no banco.
    func loadStats() async {
        guard let db else { return }
        do { stats = try await db.statSeries() } catch { status = "gráficos indisponíveis: \(error)" }
    }
    /// Menu "Ver log": barra lateral em Historico, aba Log.
    func showLog() { sidebar = .history; historyTab = 1 }
    func backupAt(_ root: URL) -> Backup { Backup(root: root, keep: backupKeep, interval: TimeInterval(backupIntervalHours) * 3600) }
    func setBackupPolicy(hours: Int, keep: Int) {
        backupIntervalHours = min(24, max(1, hours)); backupKeep = min(365, max(1, keep))
        guard let db else { return }
        let (h, k) = (backupIntervalHours, backupKeep)
        Task {
            do { try await db.set("backup_interval_hours", "\(h)"); try await db.set("backup_keep", "\(k)") }
            catch { status = "política de backup não salva: \(error)" }
        }
    }

    func setPalette(_ name: String?) {
        paletteName = name
        guard let db else { return }
        Task { do { try await db.set("palette", name ?? "") } catch { status = "tema nao salvo: \(error)" } }
    }

    /// Grava `key` no SKILL.md de TODAS as copias identicas do item (backup antes de cada uma), registra no log e reescaneia.
    /// Devolve o erro em texto (nil = ok) para a folha mostrar sem fechar.
    func saveDocField(_ item: CatalogItem, key: String, value: String) async -> String? {
        let dirs = item.keys
        let backup = backupAt(StateBackup.appSupport.appendingPathComponent("backups"))
        let result: String?
        do {
            let n = try await Task.detached { try SkillDoc.save(dirs: dirs, key: key, value: value, backup: backup) }.value
            result = nil
            do { try await db?.log("info", "SKILL.md de \(item.name): \(key) alterado em \(n) cópia(s)") } catch { status = "log falhou: \(error)" }
        } catch {
            result = "\(error)"
            do { try await db?.log("error", "SKILL.md de \(item.name): \(error)") } catch { status = "log falhou: \(error)" }
        }
        await rescan()   // mesmo em falha parcial: o que foi gravado tem de aparecer
        return result
    }

    /// Editor novo: grava o SKILL.md INTEIRO em todas as copias identicas (backup antes; cabecalho invalido e recusado antes).
    func saveDocWhole(_ item: CatalogItem, text: String, original: String? = nil) async -> String? {
        let dirs = item.keys
        let backup = backupAt(StateBackup.appSupport.appendingPathComponent("backups"))
        var result: String?
        do {
            let n = try await Task.detached { try SkillDoc.saveWhole(dirs: dirs, text: text, original: original, backup: backup) }.value
            await logSafely("info", "SKILL.md de \(item.name): arquivo inteiro salvo em \(n) cópia(s)")
        } catch {
            result = "\(error)"
            await logSafely("error", "SKILL.md de \(item.name): \(error)")
        }
        await rescan()
        return result
    }

    func loadDetail() async {
        guard let db, let item = selected else { detail = nil; return }
        let id = item.id
        // detalhe de OUTRA skill nao fica na tela enquanto este carrega (avisos/"Tirar so de X" da anterior sob o nome da nova)
        if detailID != id { detail = nil }   // mesma skill (rescan): mantem, sem piscar
        detailID = id
        do {
            let d = try await db.detail(of: item)
            if selected?.id == id { detail = d }
        } catch { if selected?.id == id { detail = nil; status = "detalhes de “\(item.name)” ilegíveis: \(error)" } }
    }

    /// Log que nunca some em silencio: se o banco recusar, vai para o log do sistema e para a barra de estado.
    func logSafely(_ level: String, _ msg: String) async {
        do { try await db?.log(level, msg) }
        catch { NSLog("SkillManager: log falhou (%@): %@", "\(error)", msg); status += " — log falhou: \(error)" }
    }


}
