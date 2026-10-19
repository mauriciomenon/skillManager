import SwiftUI
import AppKit
import UniformTypeIdentifiers
import SkillCore

/// Inventario pelo menu Skills: exportar a LISTA INTEIRA (todas as skills x todas as ferramentas) e exportar/importar as DECISOES
/// do usuario (restricoes, temas, favoritas, protegidas, aprovacoes, exclusoes) para levar a outra maquina. O conteudo das skills
/// nao vai junto: ele vive no upstream (lock) e na pasta global (principio "delegar, nao possuir").
extension Model {
    func exportFullList(_ format: GridExport.Format) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "skills-inventario.\(format.rawValue)"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let snapshot = items, cols = tools
        // montar (700 skills x 80 ferramentas) e gravar fora da main: a janela nao congela (revisao 11, P-17)
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try GridExport.render(snapshot.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }, tools: cols, as: format)
                        .write(to: url, options: .atomic)
                }.value
                note("inventário exportado: \(snapshot.count) skills × \(cols.count) ferramentas em \(url.lastPathComponent)")
            } catch { note("exportação falhou: \(error.localizedDescription)") }
        }
    }

    func exportDecisions() {
        guard let db else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "skillmanager-decisoes.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                let data = try await db.exportState()
                try await Task.detached(priority: .userInitiated) { try data.write(to: url, options: .atomic) }.value
                note("decisões exportadas em \(url.lastPathComponent) (restrições, temas, favoritas, protegidas, aprovações)")
            } catch { note("exportação das decisões falhou: \(error)") }
        }
    }

    /// Importa so o que FALTA (nunca sobrescreve o que ja existe aqui); arquivo invalido e recusado inteiro.
    func importDecisions() {
        guard let db else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                let data = try await Task.detached(priority: .userInitiated) { try Data(contentsOf: url) }.value   // disco fora da main
                let added = try await db.importState(data)   // valida tudo antes (versao, tabelas, colunas)
                note("\(added) decisão(ões) importada(s) de \(url.lastPathComponent) (o que já existia aqui ficou como estava)")
                await logSafely("info", "decisões importadas: \(added) de \(url.path)")
                await rescan()
            } catch { note("importação recusada (nada mudou): \(error)") }
        }
    }
}
