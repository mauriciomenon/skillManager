import AppKit
import SwiftUI
import SkillCore

/// Editor NOVO do SKILL.md (aba de teste; a folha antiga SkillDocSheet continua igual) (desenho aprovado): arquivo inteiro editavel a esquerda; a direita, as correcoes rapidas (descricao, nome =
/// pasta), que MUDAM O TEXTO do editor (nada e gravado ate "Salvar"), e a validacao ao vivo (o que o leitor estrito do `skills`
/// rejeitaria). Salvar grava em todas as copias identicas com backup antes (`SkillDoc.saveWhole`), so com cabecalho valido.
struct SkillEditorSheet: View {
    let model: Model
    let item: CatalogItem
    @Environment(\.skin) private var skin
    @State private var text = ""
    @State private var original = ""
    @State private var readError: String?
    @State private var message: (text: String, ok: Bool)?
    @State private var saving = false
    @State private var descDraft = ""
    @State private var loading = false

    private var folder: String { URL(fileURLWithPath: item.key).lastPathComponent }
    private var parsed: (fields: [String: String], body: String, problems: [String]) { Frontmatter.parse(text) }
    /// O que impede salvar (vazio = pode salvar).
    private var blockers: [String] {
        let p = parsed
        var out = p.problems.map { "Cabeçalho: \($0)" }
        if (p.fields["name"] ?? "").isEmpty { out.append("Falta name: no cabeçalho") }
        if (p.fields["description"] ?? "").isEmpty { out.append("Falta description: no cabeçalho") }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Editor — SKILL.md de “\(item.name)”").font(.title3.weight(.semibold))
                Text(URL(fileURLWithPath: item.key).appendingPathComponent("SKILL.md").path)
                    .font(.caption.monospaced()).foregroundStyle(skin.muted).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
            }
            if let w = overwriteWarning { Label(w, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(skin.warn) }
            if model.openDoc?.items.first?.key == item.key {
                Label("A folha SKILL.md desta skill está aberta na outra janela. Se ela salvar antes, este Salvar será recusado (o arquivo mudou) e será preciso recarregar.", systemImage: "rectangle.on.rectangle")
                    .font(.callout).foregroundStyle(skin.warn)
            }
            if let readError { Label("Não foi possível ler o arquivo: \(readError)", systemImage: "xmark.octagon").foregroundStyle(skin.bad) }

            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Arquivo (editável)").font(.headline)
                    TextEditor(text: $text).font(.system(.callout, design: .monospaced)).scrollContentBackground(.hidden)
                        .disabled(loading)   // digitar antes de a leitura chegar perdia o texto quando ela chegava (revisao 11)
                        .padding(6).background(skin.panel, in: RoundedRectangle(cornerRadius: 8))
                }
                ScrollView { quickFixes.frame(maxWidth: .infinity, alignment: .leading) }.frame(width: 300)
            }

            if let m = message { Text(m.text).font(.callout).foregroundStyle(m.ok ? skin.ok : skin.bad).textSelection(.enabled) }
            HStack {
                Button("Abrir no editor padrão") { SafeOpen.skillMarkdown(URL(fileURLWithPath: item.key).appendingPathComponent("SKILL.md")) }
                Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.key).appendingPathComponent("SKILL.md")]) }
                Spacer()
                Button("Desfazer alterações") { text = original; descDraft = Frontmatter.parse(original).fields["description"] ?? "" }.disabled(text == original)
                Button(saving ? "Salvando…" : "Salvar (\(item.realCopies) cópia\(item.realCopies > 1 ? "s" : ""))") { save() }
                    .keyboardShortcut(.defaultAction).disabled(text == original || !blockers.isEmpty || saving || readError != nil)
            }.controlSize(.regular)
        }
        .padding(20)
        .frame(minWidth: 960, idealWidth: 1060, minHeight: 620, idealHeight: 720)
        // carrega UMA vez por skill: voltar para a aba nao recarrega por cima do rascunho (antes o onAppear apagava a edicao)
        .task(id: item.id) {
            guard original.isEmpty && text.isEmpty else { return }
            if let d = model.editorDrafts[item.key] {   // rascunho guardado: volta como estava (o Salvar ainda confere o disco)
                text = d.text; original = d.original; descDraft = Frontmatter.parse(d.text).fields["description"] ?? ""
                message = ("Rascunho não salvo restaurado.", true)
            } else { await reload() }
        }
        .onChange(of: text) { _, t in model.editorDrafts[item.key] = t == original ? nil : Model.EditorDraft(text: t, original: original) }
        .onChange(of: original) { _, o in if text == o { model.editorDrafts[item.key] = nil } }   // salvou ou recarregou
    }

    // MARK: correcoes rapidas (mudam o texto do editor; gravar e so no Salvar)
    private var quickFixes: some View {
        let lint = model.lint
        let n = SkillDoc.normalized(descDraft).count
        let color = n == 0 || n > lint.maxDescription ? skin.bad : n > lint.heavyDescription ? skin.warn : skin.ok
        let name = parsed.fields["name"] ?? ""
        return VStack(alignment: .leading, spacing: 14) {
            Text("Correções rápidas").font(.headline)
            Text("Mudam o texto ao lado. Nada é gravado até “Salvar”.").font(.caption).foregroundStyle(skin.muted)

            VStack(alignment: .leading, spacing: 6) {
                Text("Descrição").font(.callout.weight(.semibold))
                Text("Lida em TODA sessão para decidir quando usar a skill: diga só QUANDO usá-la.").font(.caption).foregroundStyle(skin.muted).fixedSize(horizontal: false, vertical: true)
                TextEditor(text: $descDraft).font(.callout).frame(height: 120).scrollContentBackground(.hidden)
                    .padding(4).background(skin.panel, in: RoundedRectangle(cornerRadius: 6))
                Text("\(n) caracteres · ideal até \(lint.heavyDescription), máximo \(lint.maxDescription)").font(.caption.monospacedDigit()).foregroundStyle(color)
                Button("Pôr esta descrição no texto") { apply("description", descDraft) }
                    .disabled(n == 0 || SkillDoc.normalized(descDraft) == SkillDoc.normalized(parsed.fields["description"] ?? ""))
            }

            if name != folder {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Nome diferente da pasta").font(.callout.weight(.semibold))
                    Text("No arquivo: “\(name)”. Pasta: “\(folder)”. O skills e algumas ferramentas procuram pela pasta.").font(.caption).foregroundStyle(skin.muted).fixedSize(horizontal: false, vertical: true)
                    Button("Usar o nome da pasta no texto") { apply("name", folder) }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Validação").font(.callout.weight(.semibold))
                if blockers.isEmpty { Label("Cabeçalho válido para o skills", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(skin.ok) }
                ForEach(blockers, id: \.self) { b in Label(b, systemImage: "xmark.octagon.fill").font(.caption).foregroundStyle(skin.bad).fixedSize(horizontal: false, vertical: true) }
                if item.realCopies > 1 { Label("\(item.realCopies) cópias idênticas: todas recebem a mesma versão.", systemImage: "doc.on.doc").font(.caption).foregroundStyle(skin.muted) }
            }
        }
    }

    /// Quem pode sobrescrever a edicao: dizer ANTES de editar.
    private var overwriteWarning: String? {
        switch item.provenance {
        case .npx(let o) where !item.originInherited: "Instalada pelo npx skills (\(o)): um “Atualizar” baixa o original de novo e desfaz esta edição."
        case .plugin(let p): "Skill do plugin “\(p)”: a próxima atualização do plugin desfaz esta edição."
        case .bundled(let t): "Embutida em \(t): a ferramenta pode recriá-la e desfazer esta edição."
        default: nil
        }
    }

    private func apply(_ key: String, _ value: String) {
        do { text = try SkillDoc.setField(text, key: key, value: value); message = nil }
        catch { message = ("Não deu para mudar \(key) no texto: \(error)", false) }
    }

    /// Le FORA da main thread (volume lento ou arquivo grande congelava a janela: revisao 10, Codex 14). Tarefa cancelada (trocou de
    /// skill) nao escreve por cima.
    private func reload() async {
        let dir = item.key
        loading = true
        defer { loading = false }
        let r = await Task.detached { Result { try SkillDoc.read(dir: dir) } }.value
        guard !Task.isCancelled, dir == item.key else { return }
        switch r {
        case .success(let t):
            text = t; original = t; readError = nil
            descDraft = Frontmatter.parse(t).fields["description"] ?? ""
        case .failure(let e): readError = "\(e)"; text = ""; original = ""
        }
    }

    private func save() {
        saving = true
        let t = text, base = original
        Task {
            let err = await model.saveDocWhole(item, text: t, original: base)   // recusa se o arquivo mudou desde que abriu
            saving = false
            if let err { message = (err, false) }
            else { message = ("Salvo em \(item.realCopies) cópia\(item.realCopies > 1 ? "s" : ""). Backup feito antes; a lista já foi reescaneada.", true); original = t }
        }
    }
}
