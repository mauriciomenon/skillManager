import Foundation
import SkillCore

/// CLI somente leitura: verifica o estado real da maquina com o mesmo codigo do app. Nao escreve em nada.
///   skillctl doctor   -> lock, drift, inventario, links quebrados por harness, verificacao local x lock
let args = CommandLine.arguments.dropFirst()
guard args.first == "doctor" || args.isEmpty else {
    print("uso: skillctl doctor"); exit(2)
}

let lock = LockFile.standard()
let insp = lock.inspect()
print("lock: \(lock.url.path)")
print("  integridade: \(insp.integrity)")
if let d = try? lock.drift() {
    print("  entradas sem pasta (orfas): \(d.orphanEntries.count) \(d.orphanEntries.prefix(8))")
    print("  pastas sem entrada no lock: \(d.unmanaged.count)")
}

let roots = StandardRoots.all()
let r = SkillScanner.inspect(roots)
if !r.unreadable.isEmpty { print("roots ILEGIVEIS (scan abortaria): \(r.unreadable.map(\.url.path))"); exit(1) }
print("inventario: \(r.infos.count) skills, \(r.exposures.count) exposicoes")

var broken: [String: Int] = [:], modes: [String: Int] = [:]
for e in r.exposures { modes[e.mode, default: 0] += 1; if e.realPath == nil { broken[e.tool, default: 0] += 1 } }
print("  modos: \(modes.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))")
print("  links quebrados por ferramenta: \(broken.isEmpty ? "nenhum" : broken.sorted { $0.value > $1.value }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))")

// Verificacao: o tree SHA local de cada skill do deposito reproduz o skillFolderHash do lock?
let depot = r.infos.filter { $0.tool == "agents" }
var match = 0, differ: [String] = [], noHash = 0
for s in depot {
    guard let want = insp.hashes[s.dirName] else { continue }
    guard let have = s.localHash else { noHash += 1; continue }
    if have == want { match += 1 } else { differ.append(s.dirName) }
}
print("verificacao local x lock (so skills com hash no lock): \(match) conferem, \(differ.count) divergem, \(noHash) sem hash local")
if !differ.isEmpty { print("  divergentes (esperado: o instalador exclui arquivos): \(differ.sorted().prefix(12))") }
let bad = r.infos.filter { $0.issues.contains { $0.severity == .bad } }
print("saude: \(bad.count) skills com problema grave \(bad.prefix(6).map(\.dirName))")
