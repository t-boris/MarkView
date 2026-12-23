import XCTest
@testable import MarkView

/// The appearances: id, mode, and the base colours of the native palettes or the old page (Classic).
struct ThemeWebLook { let id: String; let dark: Bool; let background: String; let panel: String; let text: String; let accent: String; let classic: Bool }

extension ThemeWebLook {
    static let shipped: [ThemeWebLook] = [
        ThemeWebLook(id: "classic-dark", dark: true, background: "#1e1e1e", panel: "#252526", text: "#d4d4d4", accent: "#569cd6", classic: true),
        ThemeWebLook(id: "classic-light", dark: false, background: "#ffffff", panel: "#f3f3f3", text: "#1e1e1e", accent: "#569cd6", classic: true),
        ThemeWebLook(id: "darcula", dark: true, background: "#2b2b2b", panel: "#323232", text: "#e0e0e0", accent: "#e6a15c", classic: false),
        ThemeWebLook(id: "midnight", dark: true, background: "#151c2b", panel: "#1d2738", text: "#e5ebf5", accent: "#79b8ff", classic: false),
        ThemeWebLook(id: "graphite", dark: true, background: "#202124", panel: "#2a2c30", text: "#e8eaed", accent: "#b39ddb", classic: false),
        ThemeWebLook(id: "tokyo-night", dark: true, background: "#1a1b26", panel: "#202233", text: "#d5daf0", accent: "#b49aff", classic: false),
        ThemeWebLook(id: "carbon-red", dark: true, background: "#171719", panel: "#212124", text: "#ede8e6", accent: "#ff6b81", classic: false),
        ThemeWebLook(id: "nord", dark: true, background: "#2e3440", panel: "#353c4a", text: "#e5e9f0", accent: "#88c0d0", classic: false),
        ThemeWebLook(id: "forest", dark: true, background: "#1e2a22", panel: "#26352b", text: "#ddd8c0", accent: "#a7c080", classic: false),
        ThemeWebLook(id: "paper", dark: false, background: "#fffcf5", panel: "#f2ede3", text: "#292724", accent: "#315e9b", classic: false),
        ThemeWebLook(id: "daylight", dark: false, background: "#f7f9fc", panel: "#e8edf4", text: "#1f2933", accent: "#0f766e", classic: false),
        ThemeWebLook(id: "the-great-wave", dark: true, background: "#2e3257", panel: "#29526e", text: "#f0f0ec", accent: "#dfc5a4", classic: false),
        ThemeWebLook(id: "modern-matcha-cafe", dark: false, background: "#fcfaf2", panel: "#edecd4", text: "#1c1c1c", accent: "#6b6e2a", classic: false),
        ThemeWebLook(id: "earthen-wall", dark: false, background: "#f2efe7", panel: "#ddd4c0", text: "#1c1c1c", accent: "#965042", classic: false),
        ThemeWebLook(id: "spring-dawn", dark: false, background: "#feeeed", panel: "#efcfe3", text: "#1c1c1c", accent: "#9c3d4f", classic: false),
        ThemeWebLook(id: "rainy-season", dark: true, background: "#1d262c", panel: "#26323a", text: "#dde1e4", accent: "#78c2c4", classic: false),
        ThemeWebLook(id: "maple-leaf-hunting", dark: true, background: "#261502", panel: "#351d03", text: "#f4e8d6", accent: "#f8b500", classic: false),
    ]

    static let user = [
        ThemeWebLook(id: "ocean", dark: true, background: "#0b1620", panel: "#101f2c", text: "#e6eef5", accent: "#4fc3f7", classic: false),
        ThemeWebLook(id: "sand", dark: false, background: "#fbf6ec", panel: "#f0e8d8", text: "#2b2a28", accent: "#9a4f1b", classic: false),
    ]
}
