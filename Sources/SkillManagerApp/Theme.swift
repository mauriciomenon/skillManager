import SwiftUI
import SkillCore

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// Cores semanticas da tela. Com `palette == nil` usa as cores NATIVAS do macOS (segue claro/escuro do sistema); com uma paleta,
/// TODAS as superficies, textos e estados saem dela (antes o app trocava so o botao e nada mais mudava).
struct Skin {
    var palette: Palette?
    var bg: Color { palette.map { Color(hex: $0.bg) } ?? Color(nsColor: .windowBackgroundColor) }
    var panel: Color { palette.map { Color(hex: $0.panel) } ?? Color(nsColor: .controlBackgroundColor) }
    var fg: Color { palette.map { Color(hex: $0.fg) } ?? .primary }
    var muted: Color { palette.map { Color(hex: $0.muted) } ?? .secondary }
    var accent: Color { palette.map { Color(hex: $0.accent) } ?? .accentColor }
    var ok: Color { palette.map { Color(hex: $0.ok) } ?? .green }
    var warn: Color { palette.map { Color(hex: $0.warn) } ?? .orange }
    var bad: Color { palette.map { Color(hex: $0.bad) } ?? .red }
    var scheme: ColorScheme? { palette.map { $0.dark ? .dark : .light } }

    func color(_ h: CatalogItem.Health) -> Color { switch h { case .ok: ok; case .warn: warn; case .bad: bad } }
}

/// Texto que SE ADAPTA ao realce da selecao: numa linha selecionada (`backgroundProminence == .increased`) o fundo e o azul de destaque, e
/// cinza/verde/laranja fixos ficavam ilegiveis ("fundo da mesma cor do texto"). Selecionado = branco; senao a cor do papel.
struct Tinted: ViewModifier {
    enum Role { case fg, muted, ok, warn, bad, accent }
    let role: Role
    @Environment(\.skin) private var skin
    @Environment(\.backgroundProminence) private var prominence

    private var normal: Color {
        switch role { case .fg: skin.fg; case .muted: skin.muted; case .ok: skin.ok; case .warn: skin.warn; case .bad: skin.bad; case .accent: skin.accent }
    }
    func body(content: Content) -> some View {
        content.foregroundStyle(prominence == .increased ? (role == .muted ? Color.white.opacity(0.82) : Color.white) : normal)
    }
}
extension View {
    func tinted(_ r: Tinted.Role) -> some View { modifier(Tinted(role: r)) }
    func tinted(health h: CatalogItem.Health) -> some View { tinted(h == .ok ? .muted : h == .warn ? .warn : .bad) }
}

private struct SkinKey: EnvironmentKey { static let defaultValue = Skin(palette: nil) }
extension EnvironmentValues { var skin: Skin { get { self[SkinKey.self] } set { self[SkinKey.self] = newValue } } }

private struct BaseTextColor: ViewModifier {
    let skin: Skin
    @ViewBuilder func body(content: Content) -> some View {
        if skin.palette == nil { content } else { content.foregroundStyle(skin.fg) }
    }
}

/// Aplica a paleta uma vez na raiz: fundo, texto, destaque e esquema claro/escuro; filhos leem `@Environment(\.skin)`.
struct Themed: ViewModifier {
    let skin: Skin
    func body(content: Content) -> some View {
        // Visual nativo (sem paleta): NAO forca a cor do texto -- o sistema ja inverte o texto sobre a linha selecionada. So uma paleta
        // propria precisa de cor de texto explicita.
        content
            .environment(\.skin, skin)
            .tint(skin.accent)
            .modifier(BaseTextColor(skin: skin))
            .background(skin.bg)
            .preferredColorScheme(skin.scheme)
    }
}
