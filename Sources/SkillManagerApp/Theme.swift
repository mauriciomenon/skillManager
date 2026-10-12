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

private struct SkinKey: EnvironmentKey { static let defaultValue = Skin(palette: nil) }
extension EnvironmentValues { var skin: Skin { get { self[SkinKey.self] } set { self[SkinKey.self] = newValue } } }

/// Aplica a paleta uma vez na raiz: fundo, texto, destaque e esquema claro/escuro; filhos leem `@Environment(\.skin)`.
struct Themed: ViewModifier {
    let skin: Skin
    func body(content: Content) -> some View {
        content
            .environment(\.skin, skin)
            .tint(skin.accent)
            .foregroundStyle(skin.fg)
            .background(skin.bg)
            .preferredColorScheme(skin.scheme)
    }
}
