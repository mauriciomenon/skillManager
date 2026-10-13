import Foundation
import Testing
@testable import SkillCore

/// Um backup recente que nao prova estar completo (sem manifesto) NAO adia o proximo: o app refaz um verificavel na hora.
@Test func dailyBackupIsRedoneWhenTheLatestOneCannotProveItIsComplete() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent("sm-due-\(UUID().uuidString)"); try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }
    let lockURL = dir.appendingPathComponent("lock.json")
    try Data(#"{"version":3,"skills":{"a":{"source":"o/a"}}}"#.utf8).write(to: lockURL)
    let backup = Backup(root: dir.appendingPathComponent("bk"))
    let legacy = dir.appendingPathComponent("bk/\(isoStamp(Date().addingTimeInterval(-120)))_old-aaaaaa/_outside")      // 2 min atras, sem manifesto
    try fm.createDirectory(at: legacy, withIntermediateDirectories: true)
    try Data("x".utf8).write(to: legacy.appendingPathComponent("0-lock.json"))
    let first = try backup.dailyIfDue([lockURL], validate: LockFile.isValidLock)
    #expect(first != nil && backup.verify(first!).isOK)
    #expect(try backup.dailyIfDue([lockURL], validate: LockFile.isValidLock) == nil)       // agora o ultimo prova estar completo: respeita o prazo
}

/// Ciclo C: backup que PROVA que esta completo. Faltando, alterado ou sobrando = nao confiavel e nunca usado para restaurar.
@Test func snapshotsCarryAManifestAndVerificationCatchesIncompleteOrTamperedBackups() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent("sm-man-\(UUID().uuidString)"); try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }
    let lockURL = dir.appendingPathComponent("lock.json")
    let good = Data(#"{"version":3,"skills":{"a":{"source":"o/a"},"b":{"source":"o/b"}}}"#.utf8)
    try good.write(to: lockURL)
    let backup = Backup(root: dir.appendingPathComponent("bk"))
    let snap = try backup.snapshot([lockURL], reason: "t", validate: LockFile.isValidLock)

    var v = backup.verify(snap)
    #expect(v.isOK && v.files == 1 && v.summary.hasPrefix("verificado"))
    #expect(try backup.latestVerified()?.lastPathComponent == snap.lastPathComponent)

    // ensaio isolado: confere o manifesto numa copia e valida o lock; o snapshot real nao muda
    let r = backup.rehearse(snap, fileNamed: "lock.json", validate: LockFile.isValidLock)
    #expect(r.verification.isOK, "\(r.verification)")
    #expect(r.restorable)
    #expect(backup.verify(snap).isOK)

    // arquivo alterado depois de gravado (corrupcao silenciosa): acusado, e a restauracao RECUSA
    let inSnap = try #require(try fm.subpathsOfDirectory(atPath: snap.path).first { $0.hasSuffix("lock.json") })
    let target = snap.appendingPathComponent(inSnap)
    try Data(#"{"version":3,"skills":{}}"#.utf8).write(to: target)                 // ainda um lock "valido", mas diferente do que foi salvo
    v = backup.verify(snap)
    #expect(!v.isOK && v.changed == [inSnap] && v.summary.hasPrefix("INCOMPLETO"))
    #expect(try backup.latestVerified() == nil)
    let lock = LockFile(url: lockURL, skillsDir: dir.appendingPathComponent("skills"))
    #expect(throws: Backup.BackupError.self) { try lock.restore(from: snap, backup: backup) }
    #expect(try Data(contentsOf: lockURL) == good)                                  // o lock real ficou como estava

    // faltando e sobrando
    try fm.removeItem(at: target)
    try Data("lixo".utf8).write(to: snap.appendingPathComponent("extra.txt"))
    v = backup.verify(snap)
    #expect(v.missing == [inSnap] && v.extra == ["extra.txt"])

    // backup antigo (sem manifesto) nao e "verificado", mas nao e bloqueado se o conteudo for um lock valido
    let old = dir.appendingPathComponent("bk/2026-01-01T00-00-00Z_old-aaaaaa/x"); try fm.createDirectory(at: old, withIntermediateDirectories: true)
    try good.write(to: old.appendingPathComponent("lock.json"))
    let o = backup.verify(old.deletingLastPathComponent())
    #expect(!o.hasManifest && !o.isOK && o.summary.hasPrefix("sem manifesto"))
    // sem manifesto NAO restaura sozinho (apagar o manifesto e trocar o arquivo nao pode passar); so com confirmacao explicita
    #expect(throws: Backup.BackupError.self) { try lock.restore(from: old.deletingLastPathComponent(), backup: backup) }
    try lock.restore(from: old.deletingLastPathComponent(), backup: backup, allowUnverified: true)
}

/// Revisao externa: manifesto ILEGIVEL nao e "backup antigo"; symlink no snapshot nao e arquivo do backup; criar lock nao sobrescreve.
@Test func corruptManifestAndSymlinkedSnapshotsAreRefusedAndNewFilesNeverOverwrite() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent("sm-man2-\(UUID().uuidString)"); try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }
    let lockURL = dir.appendingPathComponent("lock.json")
    let good = Data(#"{"version":3,"skills":{"a":{"source":"o/a"}}}"#.utf8)
    try good.write(to: lockURL)
    let backup = Backup(root: dir.appendingPathComponent("bk"))
    let lock = LockFile(url: lockURL, skillsDir: dir.appendingPathComponent("skills"))

    // manifesto truncado: suspeito, recusa MESMO com allowUnverified
    let snap = try backup.snapshot([lockURL], reason: "t", validate: LockFile.isValidLock)
    try Data("{trunc".utf8).write(to: snap.appendingPathComponent(Backup.manifestName))
    let v = backup.verify(snap)
    #expect(v.manifestCorrupt && !v.isOK && v.summary.hasPrefix("MANIFESTO ILEG"))
    #expect(throws: Backup.BackupError.self) { try lock.restore(from: snap, backup: backup, allowUnverified: true) }

    // symlink dentro do snapshot (apontando para fora): nao e arquivo do backup
    let sym = dir.appendingPathComponent("bk/2026-02-02T00-00-00Z_sym-bbbbbb"); try fm.createDirectory(at: sym, withIntermediateDirectories: true)
    try fm.createSymbolicLink(at: sym.appendingPathComponent("lock.json"), withDestinationURL: lockURL)
    #expect(throws: Backup.BackupError.self) { try lock.restore(from: sym, backup: backup, allowUnverified: true) }

    // publishNew: cria sem sobrescrever e sem deixar temporario
    let fresh = dir.appendingPathComponent("novo.json")
    try Backup.publishNew(good, at: fresh)
    #expect(try Data(contentsOf: fresh) == good)
    #expect(throws: Backup.BackupError.self) { try Backup.publishNew(Data("outro".utf8), at: fresh) }
    #expect(try Data(contentsOf: fresh) == good)
    #expect(try fm.contentsOfDirectory(atPath: dir.path).filter { $0.hasPrefix(".sm-new-") }.isEmpty)
}
