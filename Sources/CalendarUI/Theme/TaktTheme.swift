import AppKit
import Foundation
import SwiftUI

/// Per-theme 6-color calendar/event palette (`VISUAL_SPEC.md` §14.3).
public struct TaktEventPalette: Sendable, Hashable {
    public let blue: TaktColor
    public let purple: TaktColor
    public let green: TaktColor
    public let amber: TaktColor
    public let red: TaktColor
    public let teal: TaktColor

    public init(
        blue: TaktColor,
        purple: TaktColor,
        green: TaktColor,
        amber: TaktColor,
        red: TaktColor,
        teal: TaktColor
    ) {
        self.blue = blue
        self.purple = purple
        self.green = green
        self.amber = amber
        self.red = red
        self.teal = teal
    }

    public func color(for slot: TaktColorSlot) -> TaktColor {
        switch slot {
        case .blue: return blue
        case .purple: return purple
        case .green: return green
        case .amber: return amber
        case .red: return red
        case .teal: return teal
        }
    }

    public var allSlots: [(slot: TaktColorSlot, color: TaktColor)] {
        [
            (.blue, blue),
            (.purple, purple),
            (.green, green),
            (.amber, amber),
            (.red, red),
            (.teal, teal)
        ]
    }

    /// Finds the nearest slot in this theme palette using sRGB distance.
    public func nearestSlot(to target: TaktColor) -> TaktColorSlot {
        allSlots.min(by: { $0.color.rgbDistanceSquared(to: target) < $1.color.rgbDistanceSquared(to: target) })?.slot ?? .blue
    }
}

/// Deterministic event card token family derived from a `baseAccent` over `bgCanvas` (`VISUAL_SPEC.md` §8.2).
public struct TaktEventCardTokens: Sendable, Hashable {
    public let baseAccent: TaktColor
    public let bar: TaktColor
    public let fillDefault: TaktColor
    public let fillHover: TaktColor
    public let fillSelected: TaktColor
    public let borderDefault: TaktColor
    public let borderHover: TaktColor
    public let borderSelected: TaktColor
    public let textTitle: TaktColor
    public let textMeta: TaktColor
    public let tentativeStripe: TaktColor
    public let focusFill: TaktColor
    public let outOfOfficeFill: TaktColor
    public let outOfOfficeHatch: TaktColor
    public let outOfOfficeBar: TaktColor

    public init(baseAccent: TaktColor, theme: TaktTheme) {
        let canvas = theme.bgCanvas
        self.baseAccent = baseAccent
        self.bar = baseAccent

        if theme.isDark {
            self.fillDefault = baseAccent.withOpacity(0.24).composited(over: canvas)
            self.fillHover = baseAccent.withOpacity(0.30).composited(over: canvas)
            self.fillSelected = baseAccent.withOpacity(0.36).composited(over: canvas)
            self.borderDefault = baseAccent.withOpacity(0.06)
            self.borderHover = baseAccent.withOpacity(0.28)
            self.textTitle = baseAccent.mixed(with: .white, amount: 0.82)
        } else {
            // Luminous pastel card fills + hue-matched titles matching Notion Calendar light aesthetic.
            self.fillDefault = baseAccent.withOpacity(0.14).composited(over: canvas)
            self.fillHover = baseAccent.withOpacity(0.20).composited(over: canvas)
            self.fillSelected = baseAccent.withOpacity(0.26).composited(over: canvas)
            self.borderDefault = baseAccent.withOpacity(0.10)
            self.borderHover = baseAccent.withOpacity(0.38)
            self.textTitle = baseAccent.mixed(with: TaktColor(hex: "#262523", fallback: .black), amount: 0.34)
        }

        self.borderSelected = baseAccent
        self.textMeta = textTitle.withOpacity(theme.isDark ? 0.76 : 0.68)
        self.tentativeStripe = baseAccent.withOpacity(0.08)
        self.focusFill = baseAccent.withOpacity(0.10).composited(over: canvas)
        self.outOfOfficeFill = theme.bgElevated.withOpacity(0.65).composited(over: canvas)
        self.outOfOfficeHatch = theme.textMuted.withOpacity(0.08)
        self.outOfOfficeBar = theme.textMuted.withOpacity(0.50)
    }
}

/// Complete semantic theme token set shared by SwiftUI views and AppKit `TimeGridView`.
public struct TaktTheme: Sendable, Hashable, Identifiable {
    public var id: ThemePreset { preset }

    public let preset: ThemePreset
    public let isDark: Bool

    // Surfaces
    public let bgCanvas: TaktColor
    public let bgSidebar: TaktColor
    public let bgElevated: TaktColor
    public let bgSegmentActive: TaktColor
    public let bgHover: TaktColor
    public let bgOffHours: TaktColor

    // Borders & hairlines
    public let borderSubtle: TaktColor
    public let borderStrong: TaktColor
    public let borderGridHour: TaktColor
    public let borderGridHalfHour: TaktColor
    public let borderGridVertical: TaktColor

    // Text hierarchy
    public let textPrimary: TaktColor
    public let textSecondary: TaktColor
    public let textMeta: TaktColor

    // Accents
    public let accent: TaktColor
    public let todayPill: TaktColor
    public let todayText: TaktColor
    public let nowLine: TaktColor

    // 6-color event/calendar palette
    public let eventPalette: TaktEventPalette

    /// Tinted selection background for list/grid rows and active controls.
    public var bgSelection: TaktColor {
        accent.withOpacity(isDark ? 0.22 : 0.14)
    }

    /// Spec-named alias for `textMeta` (`text.muted` in `VISUAL_SPEC.md`).
    public var textMuted: TaktColor { textMeta }

    /// Spec-named alias for `accent` (`accent.primary` in `VISUAL_SPEC.md`).
    public var accentPrimary: TaktColor { accent }

    /// Status dot colors for attendee RSVP indicators (`VISUAL_SPEC.md` §9.2).
    public var rsvpAccepted: TaktColor { TaktColor(hex: "#34C759", fallback: eventPalette.green) }
    public var rsvpTentative: TaktColor { TaktColor(hex: "#FF9F0A", fallback: eventPalette.amber) }
    public var rsvpDeclined: TaktColor { TaktColor(hex: "#FF453A", fallback: eventPalette.red) }

    /// Matching `NSAppearance` for AppKit surfaces.
    public var nsAppearance: NSAppearance? {
        NSAppearance(named: isDark ? .darkAqua : .aqua)
    }

    /// Matching SwiftUI `ColorScheme`.
    public var colorScheme: ColorScheme {
        isDark ? .dark : .light
    }

    // MARK: - Event Color Resolution

    /// Returns the curated `TaktColor` for a palette slot.
    public func paletteColor(for slot: TaktColorSlot) -> TaktColor {
        eventPalette.color(for: slot)
    }

    /// Resolves a Google Calendar `colorId` (event `1`–`11` or calendar `1`–`24`) to a `TaktColor`.
    /// When `useOriginalGoogleColors` is `true` and `originalHex` is valid, returns the raw hex color.
    public func resolveColor(
        googleColorID: String?,
        isEvent: Bool,
        originalHex: String? = nil,
        useOriginalGoogleColors: Bool = false
    ) -> TaktColor {
        if useOriginalGoogleColors, let originalHex, let parsed = TaktColor(hex: originalHex) {
            return parsed
        }
        let slot = TaktColorSlot.fromGoogleColorID(
            googleColorID,
            isEvent: isEvent,
            fallbackHex: originalHex,
            palette: eventPalette
        )
        return eventPalette.color(for: slot)
    }

    /// Returns derived card colors for a base accent color.
    public func eventCardTokens(forBaseColor baseColor: TaktColor) -> TaktEventCardTokens {
        TaktEventCardTokens(baseAccent: baseColor, theme: self)
    }

    /// Returns derived card colors for a curated palette slot.
    public func eventCardTokens(for slot: TaktColorSlot) -> TaktEventCardTokens {
        TaktEventCardTokens(baseAccent: eventPalette.color(for: slot), theme: self)
    }

    /// Returns derived card colors for a Google `colorId` and/or hex fallback.
    public func eventCardTokens(
        googleColorID: String?,
        isEvent: Bool = true,
        originalHex: String? = nil,
        useOriginalGoogleColors: Bool = false
    ) -> TaktEventCardTokens {
        let base = resolveColor(
            googleColorID: googleColorID,
            isEvent: isEvent,
            originalHex: originalHex,
            useOriginalGoogleColors: useOriginalGoogleColors
        )
        return TaktEventCardTokens(baseAccent: base, theme: self)
    }

    // MARK: - Preset Lookup

    public static func forPreset(_ preset: ThemePreset) -> TaktTheme {
        preset.theme
    }

    public static func resolved(
        selected: ThemePreset,
        matchSystemAppearance: Bool,
        systemIsDark: Bool,
        preferredDarkPreset: ThemePreset = .taktDark
    ) -> TaktTheme {
        ThemePreset.resolve(
            selected: selected,
            matchSystemAppearance: matchSystemAppearance,
            systemIsDark: systemIsDark,
            preferredDarkPreset: preferredDarkPreset
        ).theme
    }

    public static let allThemes: [TaktTheme] = ThemePreset.allCases.map(\.theme)

    // MARK: - Exact 8 Curated Presets (`VISUAL_SPEC.md` §14.2 & §14.3)

    public static let taktDark = TaktTheme(
        preset: .taktDark,
        isDark: true,
        bgCanvas: TaktColor(hex: "#161616", fallback: .black),
        bgSidebar: TaktColor(hex: "#111111", fallback: .black),
        bgElevated: TaktColor(hex: "#202020", fallback: .black),
        bgSegmentActive: TaktColor(hex: "#2C2C2E", fallback: .black),
        bgHover: TaktColor(hex: "#FFFFFF0D", fallback: .clear),
        bgOffHours: TaktColor(hex: "#00000024", fallback: .clear),
        borderSubtle: TaktColor(hex: "#FFFFFF12", fallback: .clear),
        borderStrong: TaktColor(hex: "#FFFFFF1F", fallback: .clear),
        borderGridHour: TaktColor(hex: "#FFFFFF0C", fallback: .clear),
        borderGridHalfHour: TaktColor(hex: "#FFFFFF06", fallback: .clear),
        borderGridVertical: TaktColor(hex: "#FFFFFF0D", fallback: .clear),
        textPrimary: TaktColor(hex: "#ECECEC", fallback: .white),
        textSecondary: TaktColor(hex: "#A1A1A6", fallback: .white),
        textMeta: TaktColor(hex: "#7C7C82", fallback: .white),
        accent: TaktColor(hex: "#2483E2", fallback: .white),
        todayPill: TaktColor(hex: "#8FA89B", fallback: .white),
        todayText: TaktColor(hex: "#111111", fallback: .black),
        nowLine: TaktColor(hex: "#EB5757", fallback: .white),
        eventPalette: TaktEventPalette(
            blue: TaktColor(hex: "#5B82C4", fallback: .white),
            purple: TaktColor(hex: "#8970B8", fallback: .white),
            green: TaktColor(hex: "#56996A", fallback: .white),
            amber: TaktColor(hex: "#B87D4B", fallback: .white),
            red: TaktColor(hex: "#C25D5D", fallback: .white),
            teal: TaktColor(hex: "#569B99", fallback: .white)
        )
    )

    public static let taktLight = TaktTheme(
        preset: .taktLight,
        isDark: false,
        bgCanvas: TaktColor(hex: "#FFFFFF", fallback: .white),
        bgSidebar: TaktColor(hex: "#F7F7F5", fallback: .white),
        bgElevated: TaktColor(hex: "#F1F1EF", fallback: .white),
        bgSegmentActive: TaktColor(hex: "#FFFFFF", fallback: .white),
        bgHover: TaktColor(hex: "#0000000A", fallback: .clear),
        bgOffHours: TaktColor(hex: "#00000000", fallback: .clear),
        borderSubtle: TaktColor(hex: "#EBEBEB", fallback: .clear),
        borderStrong: TaktColor(hex: "#DFDFDD", fallback: .clear),
        borderGridHour: TaktColor(hex: "#EDEDEB", fallback: .clear),
        borderGridHalfHour: TaktColor(hex: "#F3F3F1", fallback: .clear),
        borderGridVertical: TaktColor(hex: "#EDEDEB", fallback: .clear),
        textPrimary: TaktColor(hex: "#32302D", fallback: .black),
        textSecondary: TaktColor(hex: "#61605E", fallback: .black),
        textMeta: TaktColor(hex: "#7D7C7A", fallback: .black),
        accent: TaktColor(hex: "#2383E2", fallback: .black),
        todayPill: TaktColor(hex: "#32302D", fallback: .black),
        todayText: TaktColor(hex: "#FFFFFF", fallback: .white),
        nowLine: TaktColor(hex: "#E5484D", fallback: .black),
        eventPalette: TaktEventPalette(
            blue: TaktColor(hex: "#5A92D6", fallback: .black),
            purple: TaktColor(hex: "#9B7BD8", fallback: .black),
            green: TaktColor(hex: "#45B562", fallback: .black),
            amber: TaktColor(hex: "#DF8549", fallback: .black),
            red: TaktColor(hex: "#D46A7E", fallback: .black),
            teal: TaktColor(hex: "#4FA19E", fallback: .black)
        )
    )

    public static let catppuccin = TaktTheme(
        preset: .catppuccin,
        isDark: true,
        bgCanvas: TaktColor(hex: "#1E1E2E", fallback: .black),
        bgSidebar: TaktColor(hex: "#181825", fallback: .black),
        bgElevated: TaktColor(hex: "#313244", fallback: .black),
        bgSegmentActive: TaktColor(hex: "#45475A", fallback: .black),
        bgHover: TaktColor(hex: "#CDD6F40F", fallback: .clear),
        bgOffHours: TaktColor(hex: "#11111B33", fallback: .clear),
        borderSubtle: TaktColor(hex: "#CDD6F414", fallback: .clear),
        borderStrong: TaktColor(hex: "#CDD6F424", fallback: .clear),
        borderGridHour: TaktColor(hex: "#CDD6F412", fallback: .clear),
        borderGridHalfHour: TaktColor(hex: "#CDD6F408", fallback: .clear),
        borderGridVertical: TaktColor(hex: "#CDD6F40F", fallback: .clear),
        textPrimary: TaktColor(hex: "#CDD6F4", fallback: .white),
        textSecondary: TaktColor(hex: "#BAC2DE", fallback: .white),
        textMeta: TaktColor(hex: "#8388A0", fallback: .white),
        accent: TaktColor(hex: "#89B4FA", fallback: .white),
        todayPill: TaktColor(hex: "#CBA6F7", fallback: .white),
        todayText: TaktColor(hex: "#11111B", fallback: .black),
        nowLine: TaktColor(hex: "#F38BA8", fallback: .white),
        eventPalette: TaktEventPalette(
            blue: TaktColor(hex: "#89B4FA", fallback: .white),
            purple: TaktColor(hex: "#CBA6F7", fallback: .white),
            green: TaktColor(hex: "#A6E3A1", fallback: .white),
            amber: TaktColor(hex: "#FAB387", fallback: .white),
            red: TaktColor(hex: "#F38BA8", fallback: .white),
            teal: TaktColor(hex: "#94E2D5", fallback: .white)
        )
    )

    public static let gruvbox = TaktTheme(
        preset: .gruvbox,
        isDark: true,
        bgCanvas: TaktColor(hex: "#1D2021", fallback: .black),
        bgSidebar: TaktColor(hex: "#18191A", fallback: .black),
        bgElevated: TaktColor(hex: "#282828", fallback: .black),
        bgSegmentActive: TaktColor(hex: "#3C3836", fallback: .black),
        bgHover: TaktColor(hex: "#EBDBB20F", fallback: .clear),
        bgOffHours: TaktColor(hex: "#00000024", fallback: .clear),
        borderSubtle: TaktColor(hex: "#EBDBB214", fallback: .clear),
        borderStrong: TaktColor(hex: "#EBDBB224", fallback: .clear),
        borderGridHour: TaktColor(hex: "#EBDBB212", fallback: .clear),
        borderGridHalfHour: TaktColor(hex: "#EBDBB208", fallback: .clear),
        borderGridVertical: TaktColor(hex: "#EBDBB20F", fallback: .clear),
        textPrimary: TaktColor(hex: "#EBDBB2", fallback: .white),
        textSecondary: TaktColor(hex: "#BDAE93", fallback: .white),
        textMeta: TaktColor(hex: "#928374", fallback: .white),
        accent: TaktColor(hex: "#83A598", fallback: .white),
        todayPill: TaktColor(hex: "#8EC07C", fallback: .white),
        todayText: TaktColor(hex: "#1D2021", fallback: .black),
        nowLine: TaktColor(hex: "#FB4934", fallback: .white),
        eventPalette: TaktEventPalette(
            blue: TaktColor(hex: "#83A598", fallback: .white),
            purple: TaktColor(hex: "#D3869B", fallback: .white),
            green: TaktColor(hex: "#B8BB26", fallback: .white),
            amber: TaktColor(hex: "#FE8019", fallback: .white),
            red: TaktColor(hex: "#FB4934", fallback: .white),
            teal: TaktColor(hex: "#8EC07C", fallback: .white)
        )
    )

    public static let nord = TaktTheme(
        preset: .nord,
        isDark: true,
        bgCanvas: TaktColor(hex: "#2E3440", fallback: .black),
        bgSidebar: TaktColor(hex: "#272C36", fallback: .black),
        bgElevated: TaktColor(hex: "#3B4252", fallback: .black),
        bgSegmentActive: TaktColor(hex: "#434C5E", fallback: .black),
        bgHover: TaktColor(hex: "#ECEFF40F", fallback: .clear),
        bgOffHours: TaktColor(hex: "#24293333", fallback: .clear),
        borderSubtle: TaktColor(hex: "#ECEFF414", fallback: .clear),
        borderStrong: TaktColor(hex: "#ECEFF424", fallback: .clear),
        borderGridHour: TaktColor(hex: "#ECEFF412", fallback: .clear),
        borderGridHalfHour: TaktColor(hex: "#ECEFF408", fallback: .clear),
        borderGridVertical: TaktColor(hex: "#ECEFF40F", fallback: .clear),
        textPrimary: TaktColor(hex: "#ECEFF4", fallback: .white),
        textSecondary: TaktColor(hex: "#D8DEE9", fallback: .white),
        textMeta: TaktColor(hex: "#7B88A1", fallback: .white),
        accent: TaktColor(hex: "#88C0D0", fallback: .white),
        todayPill: TaktColor(hex: "#88C0D0", fallback: .white),
        todayText: TaktColor(hex: "#2E3440", fallback: .black),
        nowLine: TaktColor(hex: "#BF616A", fallback: .white),
        eventPalette: TaktEventPalette(
            blue: TaktColor(hex: "#81A1C1", fallback: .white),
            purple: TaktColor(hex: "#B48EAD", fallback: .white),
            green: TaktColor(hex: "#A3BE8C", fallback: .white),
            amber: TaktColor(hex: "#D08770", fallback: .white),
            red: TaktColor(hex: "#BF616A", fallback: .white),
            teal: TaktColor(hex: "#88C0D0", fallback: .white)
        )
    )

    public static let rosePine = TaktTheme(
        preset: .rosePine,
        isDark: true,
        bgCanvas: TaktColor(hex: "#191724", fallback: .black),
        bgSidebar: TaktColor(hex: "#1F1D2E", fallback: .black),
        bgElevated: TaktColor(hex: "#26233A", fallback: .black),
        bgSegmentActive: TaktColor(hex: "#403D52", fallback: .black),
        bgHover: TaktColor(hex: "#E0DEF40F", fallback: .clear),
        bgOffHours: TaktColor(hex: "#110F1A2E", fallback: .clear),
        borderSubtle: TaktColor(hex: "#E0DEF414", fallback: .clear),
        borderStrong: TaktColor(hex: "#E0DEF424", fallback: .clear),
        borderGridHour: TaktColor(hex: "#E0DEF412", fallback: .clear),
        borderGridHalfHour: TaktColor(hex: "#E0DEF408", fallback: .clear),
        borderGridVertical: TaktColor(hex: "#E0DEF40F", fallback: .clear),
        textPrimary: TaktColor(hex: "#E0DEF4", fallback: .white),
        textSecondary: TaktColor(hex: "#908CAA", fallback: .white),
        textMeta: TaktColor(hex: "#6E6A86", fallback: .white),
        accent: TaktColor(hex: "#31748F", fallback: .white),
        todayPill: TaktColor(hex: "#EBBCBA", fallback: .white),
        todayText: TaktColor(hex: "#191724", fallback: .black),
        nowLine: TaktColor(hex: "#EB6F92", fallback: .white),
        eventPalette: TaktEventPalette(
            blue: TaktColor(hex: "#31748F", fallback: .white),
            purple: TaktColor(hex: "#C4A7E7", fallback: .white),
            green: TaktColor(hex: "#9CCFD8", fallback: .white),
            amber: TaktColor(hex: "#F6C177", fallback: .white),
            red: TaktColor(hex: "#EB6F92", fallback: .white),
            teal: TaktColor(hex: "#EBBCBA", fallback: .white)
        )
    )

    public static let solarized = TaktTheme(
        preset: .solarized,
        isDark: true,
        bgCanvas: TaktColor(hex: "#002B36", fallback: .black),
        bgSidebar: TaktColor(hex: "#073642", fallback: .black),
        bgElevated: TaktColor(hex: "#094352", fallback: .black),
        bgSegmentActive: TaktColor(hex: "#0D5263", fallback: .black),
        bgHover: TaktColor(hex: "#93A1A114", fallback: .clear),
        bgOffHours: TaktColor(hex: "#001E262E", fallback: .clear),
        borderSubtle: TaktColor(hex: "#93A1A11A", fallback: .clear),
        borderStrong: TaktColor(hex: "#93A1A129", fallback: .clear),
        borderGridHour: TaktColor(hex: "#93A1A114", fallback: .clear),
        borderGridHalfHour: TaktColor(hex: "#93A1A10A", fallback: .clear),
        borderGridVertical: TaktColor(hex: "#93A1A112", fallback: .clear),
        textPrimary: TaktColor(hex: "#EEE8D5", fallback: .white),
        textSecondary: TaktColor(hex: "#93A1A1", fallback: .white),
        textMeta: TaktColor(hex: "#788E94", fallback: .white),
        accent: TaktColor(hex: "#268BD2", fallback: .white),
        todayPill: TaktColor(hex: "#268BD2", fallback: .white),
        todayText: TaktColor(hex: "#FDF6E3", fallback: .white),
        nowLine: TaktColor(hex: "#DC322F", fallback: .white),
        eventPalette: TaktEventPalette(
            blue: TaktColor(hex: "#268BD2", fallback: .white),
            purple: TaktColor(hex: "#6C71C4", fallback: .white),
            green: TaktColor(hex: "#859900", fallback: .white),
            amber: TaktColor(hex: "#B58900", fallback: .white),
            red: TaktColor(hex: "#DC322F", fallback: .white),
            teal: TaktColor(hex: "#2AA198", fallback: .white)
        )
    )

    public static let tokyoNight = TaktTheme(
        preset: .tokyoNight,
        isDark: true,
        bgCanvas: TaktColor(hex: "#1A1B26", fallback: .black),
        bgSidebar: TaktColor(hex: "#16161E", fallback: .black),
        bgElevated: TaktColor(hex: "#24283B", fallback: .black),
        bgSegmentActive: TaktColor(hex: "#3B4261", fallback: .black),
        bgHover: TaktColor(hex: "#C0CAF50F", fallback: .clear),
        bgOffHours: TaktColor(hex: "#13141C33", fallback: .clear),
        borderSubtle: TaktColor(hex: "#C0CAF514", fallback: .clear),
        borderStrong: TaktColor(hex: "#C0CAF524", fallback: .clear),
        borderGridHour: TaktColor(hex: "#C0CAF512", fallback: .clear),
        borderGridHalfHour: TaktColor(hex: "#C0CAF508", fallback: .clear),
        borderGridVertical: TaktColor(hex: "#C0CAF50F", fallback: .clear),
        textPrimary: TaktColor(hex: "#C0CAF5", fallback: .white),
        textSecondary: TaktColor(hex: "#A9B1D6", fallback: .white),
        textMeta: TaktColor(hex: "#737DA6", fallback: .white),
        accent: TaktColor(hex: "#7AA2F7", fallback: .white),
        todayPill: TaktColor(hex: "#7AA2F7", fallback: .white),
        todayText: TaktColor(hex: "#1A1B26", fallback: .black),
        nowLine: TaktColor(hex: "#F7768E", fallback: .white),
        eventPalette: TaktEventPalette(
            blue: TaktColor(hex: "#7AA2F7", fallback: .white),
            purple: TaktColor(hex: "#BB9AF7", fallback: .white),
            green: TaktColor(hex: "#9ECE6A", fallback: .white),
            amber: TaktColor(hex: "#E0AF68", fallback: .white),
            red: TaktColor(hex: "#F7768E", fallback: .white),
            teal: TaktColor(hex: "#73DACA", fallback: .white)
        )
    )
}

public extension ThemePreset {
    var theme: TaktTheme {
        switch self {
        case .taktDark: return .taktDark
        case .taktLight: return .taktLight
        case .catppuccin: return .catppuccin
        case .gruvbox: return .gruvbox
        case .nord: return .nord
        case .rosePine: return .rosePine
        case .solarized: return .solarized
        case .tokyoNight: return .tokyoNight
        }
    }
}

// MARK: - SwiftUI Environment Key

private struct TaktThemeEnvironmentKey: EnvironmentKey {
    static let defaultValue: TaktTheme = .taktDark
}

public extension EnvironmentValues {
    var taktTheme: TaktTheme {
        get { self[TaktThemeEnvironmentKey.self] }
        set { self[TaktThemeEnvironmentKey.self] = newValue }
    }
}

public extension View {
    func taktTheme(_ theme: TaktTheme) -> some View {
        environment(\.taktTheme, theme)
    }
}
