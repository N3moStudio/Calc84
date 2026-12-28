import Foundation

/// Interface style and Home Screen artwork deliberately have separate storage.
public enum Calc84Theme: String, CaseIterable, Identifiable, Sendable {
    case system, light, dark
    public static let defaultStyle = Calc84Theme.dark
    public static let mediaControlSurfaceOpacity = 0.88

    // Read old names without writing to preferences or showing retired choices.
    public static let retiredStyles = Dictionary(uniqueKeysWithValues: [
        "glacier", "afterhours", "porcelain", "ion", "ember", "bloom", "blueprint",
        "sand", "alpine", "petal", "abyss", "titanium"
    ].map { ($0, defaultStyle) })

    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }
    public var detail: String {
        switch self {
        case .system: "Follow device appearance"
        case .light: "Always use light mode"
        case .dark: "Always use dark mode"
        }
    }
    public var cornerRadius: Double { 20 }
    public var colorMode: String { rawValue }
    public func isDark(systemDark: Bool) -> Bool {
        self == .dark || (self == .system && systemDark)
    }
    public init(storedValue: String?) { self = storedValue.flatMap(Self.resolve) ?? Self.defaultStyle }
    /// Returns nil only for names this version has never known.
    public static func resolve(_ raw: String) -> Self? { Self(rawValue: raw) ?? retiredStyles[raw] }

    public enum Ink: CaseIterable { case accent, onAccent, secondary, canvas, surface, text, muted, controlTrack }

    /// All modes share the same two grayscale palettes. Callers resolve the
    /// device appearance with isDark(systemDark:) before requesting a color.
    public func hex(_ ink: Ink, dark: Bool) -> Int {
        switch ink {
        case .accent, .text: dark ? 0xFFFFFF : 0x000000
        case .onAccent: dark ? 0x000000 : 0xFFFFFF
        case .secondary: dark ? 0xD8D8D8 : 0x383838
        case .canvas: dark ? 0x000000 : 0xF2F2F2
        case .surface: dark ? 0x232323 : 0xFFFFFF
        case .muted: dark ? 0xBDBDBD : 0x5A5A5A
        // The native white thumb must remain visible against its active track.
        case .controlTrack: dark ? 0x888888 : 0x222222
        }
    }
}

public enum ThemeSurface: String, Codable, CaseIterable, Sendable {
    case theme, solid, glass
    public var title: String { switch self { case .theme: "Theme default"; case .solid: "Solid (no glass)"; case .glass: "Liquid Glass" } }
    public var usesGlass: Bool { self == .glass }
}
public enum CompactTypography {
    public static func category(_ index: Int, accessibility: Bool) -> Int {
        accessibility ? index : max(0, index - 1)
    }
}

extension Calc84Theme: Codable {
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let value = Self.resolve(raw) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown theme"))
        }
        self = value
    }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer(); try container.encode(rawValue)
    }
}
