import Foundation
import SkillCore

/// CLI somente leitura: verifica o estado real da maquina com o mesmo codigo do app. NAO escreve em nada e NAO abre o banco do app.
///   skillctl doctor [--baseline N]   (N = contagem de entradas do lock considerada normal; ativa o guard "shrunk")
/// Codigo de saida: 0 = tudo ok; 1 = lock fora de .ok, roots ilegiveis ou drift nao verificavel; 2 = uso.
var args = Array(CommandLine.arguments.dropFirst())
guard args.first == "doctor" || args.isEmpty else { print("uso: skillctl doctor [--baseline N]"); exit(2) }
var baseline: Int?
if let i = args.firstIndex(of: "--baseline"), i + 1 < args.count { baseline = Int(args[i + 1]) }

var failed = false
let lock = LockFile.standard()
let insp = lock.inspect(previousCount: baseline)
print("lock: \(lock.url.path)")
print("  integridade: \(insp.integrity)\(baseline == nil ? "  (sem --baseline: 'shrunk' nao e checado)" : "")")
if case .ok = insp.integrity {} else { failed = true }
do {
    let d = try lock.drift()
    print("  entradas sem pasta (orfas): \(d.orphanEntries.count) \(d.orphanEntries.prefix(8))")
    print("  pastas sem entrada no lock: \(d.unmanaged.count)")
} catch { print("  drift NAO verificavel (deposito ou lock ilegivel): \(error)"); failed = true }

let roots = StandardRoots.all()
let r = SkillScanner.inspect(roots)
if !r.unreadable.isEmpty { print("roots ILEGIVEIS (o app abortaria o scan): \(r.unreadable.map(\.url.path))"); exit(1) }

// Catalogo: quantas ferramentas tem diretorio de skills aqui, e candidatos fora do catalogo (so propostos).
let catalog = Harnesses.roots()
print("catalogo (\(HarnessCatalogData.source.suffix(40))): \(Harnesses.all.count) ferramentas conhecidas, \(catalog.count) com diretorio global presente")
let cands = Harnesses.candidates(known: roots)
print("  candidatos fora do catalogo (NAO escaneados sem aprovacao): \(cands.count) \(cands.prefix(6).map(\.path))")

print("inventario: \(r.infos.count) skills, \(r.exposures.count) exposicoes")
var modes: [String: Int] = [:], broken: [String: Int] = [:], perTool: [String: Int] = [:]
for e in r.exposures { modes[e.mode, default: 0] += 1; perTool[e.tool, default: 0] += 1; if e.realPath == nil { broken[e.tool, default: 0] += 1 } }
print("  modos: \(modes.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))")
print("  exposicoes por ferramenta (top 8): \(perTool.sorted { $0.value > $1.value }.prefix(8).map { "\($0.key)=\($0.value)" }.joined(separator: " "))")
print("  links quebrados: \(broken.isEmpty ? "nenhum" : broken.sorted { $0.value > $1.value }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))")

// Verificacao local x lock: so faz sentido com lock integro (senao os hashes estao vazios e o relatorio mentiria).
if case .ok = insp.integrity {
    var match = 0, differ: [String] = [], noHash = 0
    for s in r.infos where s.tool == "agents" {
        guard let want = insp.hashes[s.dirName] else { continue }
        guard let have = s.localHash else { noHash += 1; continue }
        if have == want { match += 1 } else { differ.append(s.dirName) }
    }
    print("verificacao local x lock: \(match) conferem, \(differ.count) divergem, \(noHash) sem hash local (grande/ilegivel/vazia)")
    if !differ.isEmpty { print("  divergentes (esperado se o instalador exclui arquivos): \(differ.sorted().prefix(12))") }
} else {
    print("verificacao local x lock: INDISPONIVEL (lock fora de .ok)")
}

let bad = r.infos.filter { $0.issues.contains { $0.severity == .bad } }
let badPure = bad.filter { $0.kind == .pure }
print("saude: \(bad.count) com problema grave (\(badPure.count) puras, \(bad.count - badPure.count) de plugin); puras: \(badPure.prefix(8).map(\.dirName))")
exit(failed ? 1 : 0)
