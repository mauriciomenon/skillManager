import Foundation

/// Paleta como dados (hex). A UI converte para Color; assim temas novos = uma linha aqui.
public struct Palette: Sendable, Identifiable {
    public var id: String { name }
    public let name: String
    public let dark: Bool
    public let bg, panel, fg, muted, accent, ok, warn, bad: UInt32

    public static let all: [Palette] = [
        Palette(name: "GitHub Light", dark: false, bg: 0xFFFFFF, panel: 0xF6F8FA, fg: 0x1F2328, muted: 0x656D76, accent: 0x0969DA, ok: 0x1A7F37, warn: 0x9A6700, bad: 0xCF222E),
        Palette(name: "GitHub Dark", dark: true, bg: 0x0D1117, panel: 0x161B22, fg: 0xE6EDF3, muted: 0x8B949E, accent: 0x2F81F7, ok: 0x3FB950, warn: 0xD29922, bad: 0xF85149),
        Palette(name: "Paper", dark: false, bg: 0xF5F0E6, panel: 0xEAE4D6, fg: 0x2B2B2B, muted: 0x7A7466, accent: 0x8B4513, ok: 0x4F7A28, warn: 0xB8860B, bad: 0xA33A2B),
        Palette(name: "Gruvbox Dark", dark: true, bg: 0x282828, panel: 0x3C3836, fg: 0xEBDBB2, muted: 0xA89984, accent: 0xFABD2F, ok: 0xB8BB26, warn: 0xFE8019, bad: 0xFB4934),
        Palette(name: "Solarized Dark", dark: true, bg: 0x002B36, panel: 0x073642, fg: 0x93A1A1, muted: 0x657B83, accent: 0x268BD2, ok: 0x859900, warn: 0xB58900, bad: 0xDC322F),
        Palette(name: "Solarized Light", dark: false, bg: 0xFDF6E3, panel: 0xEEE8D5, fg: 0x586E75, muted: 0x93A1A1, accent: 0x268BD2, ok: 0x859900, warn: 0xB58900, bad: 0xDC322F),
        Palette(name: "Dracula", dark: true, bg: 0x282A36, panel: 0x343746, fg: 0xF8F8F2, muted: 0x6272A4, accent: 0xBD93F9, ok: 0x50FA7B, warn: 0xF1FA8C, bad: 0xFF5555),
        Palette(name: "Tokyo Night", dark: true, bg: 0x1A1B26, panel: 0x24283B, fg: 0xC0CAF5, muted: 0x565F89, accent: 0x7AA2F7, ok: 0x9ECE6A, warn: 0xE0AF68, bad: 0xF7768E),
        Palette(name: "Mint", dark: false, bg: 0xF3FBF7, panel: 0xE0F3EA, fg: 0x1E3A2F, muted: 0x5E7F70, accent: 0x2BB583, ok: 0x2BB583, warn: 0xC99A2E, bad: 0xD1495B),
        Palette(name: "Everforest", dark: true, bg: 0x2D353B, panel: 0x343F44, fg: 0xD3C6AA, muted: 0x859289, accent: 0xA7C080, ok: 0xA7C080, warn: 0xDBBC7F, bad: 0xE67E80),
        Palette(name: "Adwaita", dark: false, bg: 0xFAFAFA, panel: 0xEBEBEB, fg: 0x2E3436, muted: 0x77767B, accent: 0x3584E4, ok: 0x26A269, warn: 0xE5A50A, bad: 0xC01C28),
    ]

    public static func named(_ n: String) -> Palette { all.first { $0.name == n } ?? all[0] }
}
