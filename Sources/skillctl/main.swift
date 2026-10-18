import Foundation
import SkillCore

/// CLI somente leitura: verifica o estado real da maquina com o mesmo codigo do app. NAO escreve em nada e NAO abre o banco do app.
///   skillctl doctor [--baseline N]   (N = contagem de entradas do lock considerada normal; ativa o guard "shrunk")
/// Codigo de saida: 0 = tudo ok; 1 = lock fora de .ok, roots ilegiveis ou drift nao verificavel; 2 = uso.
var args = Array(CommandLine.arguments.dropFirst())
// ESCREVEM no banco/pasta do app (por isso sao comandos a parte; `doctor` e `plan` continuam somente leitura):
//   skillctl state-backup            grava o JSON das decisoes do usuario e um snapshot datado
//   skillctl state-restore [arquivo] reimporta (so o que falta; nunca sobrescreve) -- padrao: snapshot mais recente
if args.first == "state-backup" || args.first == "state-restore" {
    do {
        let db = try Database(path: StateBackup.databaseURL.path)
        if args.first == "state-backup" {
            let snap = try await db.backupState(to: Backup(root: StateBackup.backupRoot, keep: 30), file: StateBackup.stateFile)
            print("estado salvo em \(snap.path)")
        } else {
            let file = args.count > 1 ? URL(fileURLWithPath: args[1]) : StateBackup.latestSnapshotFile()
            guard let file else { print("nenhum snapshot de estado encontrado em \(StateBackup.backupRoot.path)"); exit(1) }
            let added = try await db.importState(try Data(contentsOf: file))
            print("\(added) linhas restauradas de \(file.path) (o que ja existia foi mantido)")
        }
        exit(0)
    } catch { print("erro: \(error)"); exit(1) }
}
// Somente leitura, mas usa a REDE (GitHub, sem login: gasta cota de 60/h): por isso so roda quando pedido.
//   skillctl outdated               quais skills do lock tem versao mais nova no GitHub (mesmo criterio do `skills update`)
if args.first == "outdated" {
    let lock = LockFile.standard()
    guard case .ok = lock.integrity() else { print("lock fora de .ok (\(lock.integrity())): nada consultado"); exit(1) }
    do {
        let (check, skipped) = Outdated.entries(try lock.entries())
        print("verificando \(check.count) skill(s) em \(Set(check.map(\.repo)).count) repositorio(s); \(skipped.count) fora da verificacao")
        let s = await Outdated.check(check)
        var count: [String: Int] = [:]
        for (name, st) in s.sorted(by: { $0.key < $1.key }) {
            switch st {
            case .current: count["em dia", default: 0] += 1
            case .outdated(let remote): count["desatualizada", default: 0] += 1; print("  NOVA VERSAO \(name) (GitHub \(remote.prefix(10)))")
            case .unknown(let why): count["sem resposta", default: 0] += 1; print("  ? \(name): \(why)")
            }
        }
        print("resumo: \(count.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))")
        // 0 = tudo respondido; 3 = ha desatualizadas; 4 = alguma sem resposta (rede/limite): script nao confunde "nao sei" com "em dia"
        exit(count["sem resposta", default: 0] > 0 ? 4 : count["desatualizada", default: 0] > 0 ? 3 : 0)
    } catch { print("lock ilegivel: \(error)"); exit(1) }
}
guard args.first == "doctor" || args.first == "plan" || args.isEmpty else { print("uso: skillctl doctor|plan [--baseline N] | outdated | state-backup | state-restore [arquivo]"); exit(2) }
let planOnly = args.first == "plan"
var baseline: Int?
if let i = args.firstIndex(of: "--baseline") {
    // valor ausente/invalido DESLIGAVA o guard "shrunk" em silencio (caca de 15/10): erro de uso
    guard i + 1 < args.count, let n = Int(args[i + 1]), n >= 0 else { print("--baseline precisa de um numero >= 0"); exit(2) }
    baseline = n
}

var failed = false
let lock = LockFile.standard()

if planOnly {
    // SIMULACAO: mostra o que o app faria para consertar links, sem aplicar nada (o app so aplica apos confirmacao do usuario).
    let r = SkillScanner.inspect(StandardRoots.all())
    let allowed = StandardRoots.all()
    let plan = LinkOps.planRepairBroken(r.exposures, depot: lock.skillsDir, allowed: allowed)
    var why: [String: Int] = [:]
    for x in plan.refused { why[x.why.rawValue, default: 0] += 1 }
    print("plano de reparo de links quebrados (simulacao): \(plan.steps.count) a reapontar para o deposito, \(plan.refused.count) recusados \(why)")
    for s in plan.steps.prefix(5) { print("  \(s.kind.rawValue) \(s.path) -> \(s.target ?? "-")  (era \(s.expectedOld ?? "-"))") }
    // Quem esta quebrado e por que: agrupado por NOME de skill (a decisao do usuario e por skill: restaurar ou remover os links).
    var names: [String: Int] = [:]
    for x in plan.refused where x.why == .targetMissing { names[URL(fileURLWithPath: x.path).lastPathComponent, default: 0] += 1 }
    if !names.isEmpty { print("  skills sem destino no deposito (restaurar de copia verificada OU remover os links): \(names.sorted { $0.value > $1.value }.map { "\($0.key)×\($0.value)" })") }
    exit(0)
}

// Lancadores do CLI `skills` (local/brew/bun/pnpm/npm + runners). O app delega a eles e valida antes de cada execucao.
// NAO passa o diretorio atual como projeto: rodar o doctor dentro de um repo desconhecido nao pode considerar (muito menos executar)
// o node_modules dele. Projeto so por --project explicito, e mesmo assim so e listado, nunca executado.
var projectArg: URL?
if let i = args.firstIndex(of: "--project"), i + 1 < args.count { projectArg = URL(fileURLWithPath: args[i + 1]) }
let launchers = SkillsCLI.discover(projectDir: projectArg)
print("lancadores do `skills` encontrados:")
for l in launchers { print("  [\(l.kind.rawValue)] \(l.origin) \(l.version.map { "v\($0)" } ?? "(sem versao validada)") \(l.argv.joined(separator: " "))\(l.note.map { "  — \($0)" } ?? "")") }
let skew = SkillsCLI.versionSkew(launchers)
if !skew.isEmpty { print("  ATENCAO versoes diferentes entre instalacoes: \(skew) — quem escreve o lock importa") }
print("  escolhido: \(SkillsCLI.choose(launchers).map { "\($0.origin) \($0.version ?? "?")" } ?? "NENHUM binario instalado validado (runner exige confirmacao)")")
let insp = lock.inspect(previousCount: baseline)
print("lock: \(lock.url.path)")
print("  integridade: \(insp.integrity)\(baseline == nil ? "  (sem --baseline: 'shrunk' nao e checado)" : "")")
if case .ok = insp.integrity {} else { failed = true }
do {
    let d = try lock.drift(toolRoots: Harnesses.roots().map(\.url))
    print("  entradas sem pasta (orfas): \(d.orphanEntries.count) \(d.orphanEntries.prefix(8))")
    print("  instaladas fora do deposito (pasta real numa ferramenta, destino unico do `skills`): \(d.elsewhere.count) \(d.elsewhere.prefix(8))")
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
