import AppKit
import SwiftUI
import SkillCore

/// Folha do SKILL.md: mostra o arquivo e corrige no app os avisos que dependem dele (descricao longa/ausente, nome diferente da pasta).
/// Grava em todas as copias identicas via `Model.saveDocField` (backup antes de cada arquivo).
struct SkillDocSheet: View {
    let model: Model
    let item: CatalogItem
    @Environment(\.skin) private var skin
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @State private var text = ""
    @State private var readError: String?
    @State private var message: (text: String, ok: Bool)?
    @State private var saving = false
    @State private var savedName: String?
    @State private var baseline = ""   // descricao gravada (o `item` e um retrato de antes de salvar)

    private var folder: String { URL(fileURLWithPath: item.key).lastPathComponent }
    private var currentName: String { savedName ?? item.name }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("SKILL.md — \(currentName)").font(.title3.weight(.semibold))
                Text(URL(fileURLWithPath: item.key).appendingPathComponent("SKILL.md").path)
                    .font(.caption.monospaced()).foregroundStyle(skin.muted).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
            }
            if let w = overwriteWarning { Label(w, systemImage: "arrow.uturn.backward.circle").font(.caption).foregroundStyle(skin.warn) }
            if model.editorDrafts[item.key] != nil {
                Label("Esta skill tem edição NÃO salva no Editor da interface nova. Salvar aqui faz o Editor recusar o salvamento dele (o arquivo mudou).", systemImage: "rectangle.on.rectangle")
                    .font(.caption).foregroundStyle(skin.warn)
            }
            if item.realCopies > 1 { Label("Há \(item.realCopies) cópias idênticas desta skill: as \(item.realCopies) serão alteradas juntas.", systemImage: "doc.on.doc").font(.caption).foregroundStyle(skin.muted) }

            descriptionEditor
            if currentName != folder { nameFix }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Arquivo").font(.headline)
                    Spacer()
                    Button("Abrir no editor padrão") { SafeOpen.skillMarkdown(URL(fileURLWithPath: item.key).appendingPathComponent("SKILL.md")) }
                    Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.key).appendingPathComponent("SKILL.md")]) }
                }.controlSize(.small)
                if let readError { Text("Não foi possível ler: \(readError)").font(.caption).foregroundStyle(skin.bad) }
                ScrollView {
                    Text(text).font(.caption.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(8)
                }
                .frame(minHeight: 180, maxHeight: 320)
                .background(skin.panel, in: RoundedRectangle(cornerRadius: 8))
            }

            if let m = message { Text(m.text).font(.callout).foregroundStyle(m.ok ? skin.ok : skin.bad).textSelection(.enabled) }
            HStack { Spacer(); Button("Fechar") { dismiss() }.keyboardShortcut(.cancelAction) }
        }
        .padding(20)
        .frame(width: 640)
        .onAppear { draft = item.description; baseline = item.description; Task { await reload() } }
    }

    // MARK: descricao
    private var descriptionEditor: some View {
        let n = SkillDoc.normalized(draft).count
        let lint = model.lint
        let color = n == 0 || n > lint.maxDescription ? skin.bad : n > lint.heavyDescription ? skin.warn : skin.ok
        let changed = SkillDoc.normalized(draft) != SkillDoc.normalized(baseline)
        return VStack(alignment: .leading, spacing: 6) {
            Text("Descrição").font(.headline)
            Text("É o que a ferramenta lê em toda sessão para decidir quando usar a skill. Diga só QUANDO usá-la.").font(.caption).foregroundStyle(skin.muted)
            TextEditor(text: $draft).font(.callout).frame(height: 110).scrollContentBackground(.hidden)
                .padding(6).background(skin.panel, in: RoundedRectangle(cornerRadius: 8))
            HStack {
                Text("\(n) caracteres · ~\(Budget.tokens(name: currentName, description: SkillDoc.normalized(draft))) tokens por sessão · ideal até \(lint.heavyDescription), máximo \(lint.maxDescription)")
                    .font(.caption.monospacedDigit()).foregroundStyle(color)
                Spacer()
                Button("Desfazer") { draft = baseline }.disabled(!changed)
                Button("Salvar descrição") { save(key: "description", value: draft) }
                    .keyboardShortcut(.defaultAction).disabled(!changed || n == 0 || saving)
            }.controlSize(.small)
        }
    }

    // MARK: nome
    private var nameFix: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Nome").font(.headline)
            Text("O nome no arquivo (\(currentName)) é diferente do nome da pasta (\(folder)). O npx skills e algumas ferramentas procuram pela pasta.")
                .font(.caption).foregroundStyle(skin.muted).fixedSize(horizontal: false, vertical: true)
            Button("Usar o nome da pasta: \(folder)") { save(key: "name", value: folder, newName: folder) }.controlSize(.small).disabled(saving)
        }
    }

    /// Quem pode sobrescrever a edicao: dizer antes de gravar, nao depois.
    private var overwriteWarning: String? {
        switch item.provenance {
        case .npx(let o) where !item.originInherited: "Instalada pelo npx skills (\(o)): um “Atualizar” baixa o original de novo e desfaz esta edição."
        case .plugin(let p): "Skill do plugin “\(p)”: a próxima atualização do plugin desfaz esta edição."
        case .bundled(let t): "Embutida em \(t): a ferramenta pode recriá-la e desfazer esta edição."
        default: nil
        }
    }

    /// Le fora da main thread (revisao 10, Codex 14), como o editor.
    private func reload() async {
        let dir = item.key
        let r = await Task.detached { Result { try SkillDoc.read(dir: dir) } }.value
        switch r {
        case .success(let t): text = t; readError = nil
        case .failure(let e): readError = "\(e)"; text = ""
        }
    }

    private func save(key: String, value: String, newName: String? = nil) {
        saving = true
        Task {
            let err = await model.saveDocField(item, key: key, value: value)
            saving = false
            if let err { message = (err, false) }
            else { message = ("Salvo (\(item.realCopies) cópia\(item.realCopies > 1 ? "s" : "")). Backup feito antes; a lista já foi reescaneada.", true); if let newName { savedName = newName } else { baseline = value } }
            await reload()
        }
    }
}
