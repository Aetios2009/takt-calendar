import AppKit
import Foundation
import SwiftUI

/// Platform-bridged sRGB color token shared by SwiftUI chrome and AppKit `TimeGridView`.
public struct TaktColor: Sendable, Hashable, Codable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = min(max(red, 0.0), 1.0)
        self.green = min(max(green, 0.0), 1.0)
        self.blue = min(max(blue, 0.0), 1.0)
        self.alpha = min(max(alpha, 0.0), 1.0)
    }

    /// Parses `#RGB`, `#RRGGBB`, or `#RRGGBBAA` hex strings in sRGB space.
    public init?(hex: String) {
        let cleaned = hex
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        guard let value = UInt64(cleaned, radix: 16) else {
            return nil
        }

        switch cleaned.count {
        case 3:
            let r = Double((value >> 8) & 0xF) / 15.0
            let g = Double((value >> 4) & 0xF) / 15.0
            let b = Double(value & 0xF) / 15.0
            self.init(red: r, green: g, blue: b, alpha: 1.0)
        case 6:
            let r = Double((value >> 16) & 0xFF) / 255.0
            let g = Double((value >> 8) & 0xFF) / 255.0
            let b = Double(value & 0xFF) / 255.0
            self.init(red: r, green: g, blue: b, alpha: 1.0)
        case 8:
            let r = Double((value >> 24) & 0xFF) / 255.0
            let g = Double((value >> 16) & 0xFF) / 255.0
            let b = Double((value >> 8) & 0xFF) / 255.0
            let a = Double(value & 0xFF) / 255.0
            self.init(red: r, green: g, blue: b, alpha: a)
        default:
            return nil
        }
    }

    /// Parses a hex string, returning `fallback` when malformed.
    public init(hex: String, fallback: TaktColor) {
        self = TaktColor(hex: hex) ?? fallback
    }

    /// Uppercase `#RRGGBB` string when opaque, or `#RRGGBBAA` when translucent.
    public var hexString: String {
        let r = Int((red * 255.0).rounded())
        let g = Int((green * 255.0).rounded())
        let b = Int((blue * 255.0).rounded())
        let a = Int((alpha * 255.0).rounded())
        if a == 255 {
            return String(format: "#%02X%02X%02X", r, g, b)
        }
        return String(format: "#%02X%02X%02X%02X", r, g, b, a)
    }

    /// SwiftUI `Color` representation in sRGB color space.
    public var color: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }

    /// AppKit `NSColor` representation in sRGB color space.
    public var nsColor: NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    /// CoreGraphics `CGColor` representation in sRGB color space.
    public var cgColor: CGColor {
        CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    /// Returns a copy with `alpha` replaced by the given opacity (`0...1`).
    public func withOpacity(_ opacity: Double) -> TaktColor {
        TaktColor(red: red, green: green, blue: blue, alpha: opacity)
    }

    /// Linearly mixes this color toward `other` by `amount` (`0...1`, where `1` is pure `other`).
    public func mixed(with other: TaktColor, amount: Double) -> TaktColor {
        let t = min(max(amount, 0.0), 1.0)
        return TaktColor(
            red: red + (other.red - red) * t,
            green: green + (other.green - green) * t,
            blue: blue + (other.blue - blue) * t,
            alpha: alpha + (other.alpha - alpha) * t
        )
    }

    /// Alpha-composites this color on top of an opaque background color.
    public func composited(over background: TaktColor) -> TaktColor {
        let a = alpha
        return TaktColor(
            red: red * a + background.red * (1.0 - a),
            green: green * a + background.green * (1.0 - a),
            blue: blue * a + background.blue * (1.0 - a),
            alpha: 1.0
        )
    }

    /// WCAG 2.1 relative luminance (`0.0` black to `1.0` white).
    public var relativeLuminance: Double {
        func linearize(_ channel: Double) -> Double {
            if channel <= 0.03928 {
                return channel / 12.92
            }
            return pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(red) + 0.7152 * linearize(green) + 0.0722 * linearize(blue)
    }

    /// WCAG 2.1 contrast ratio against `other` (`1.0` to `21.0`).
    /// Translucent foreground colors are composited over `other` before measuring.
    public func contrastRatio(with other: TaktColor) -> Double {
        let fg = alpha < 1.0 ? composited(over: other) : self
        let l1 = max(fg.relativeLuminance, other.relativeLuminance)
        let l2 = min(fg.relativeLuminance, other.relativeLuminance)
        return (l1 + 0.05) / (l2 + 0.05)
    }

    /// Euclidean distance in sRGB space (used for deterministic fallback color slot matching).
    func rgbDistanceSquared(to other: TaktColor) -> Double {
        let dr = red - other.red
        let dg = green - other.green
        let db = blue - other.blue
        return dr * dr + dg * dg + db * db
    }

    public static let white = TaktColor(red: 1.0, green: 1.0, blue: 1.0)
    public static let black = TaktColor(red: 0.0, green: 0.0, blue: 0.0)
    public static let clear = TaktColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.0)
}

/// The 6 curated calendar/event color slots defined for every Takt theme (`VISUAL_SPEC.md` §14.3).
public enum TaktColorSlot: String, CaseIterable, Codable, Sendable, Identifiable {
    case blue
    case purple
    case green
    case amber
    case red
    case teal

    public var id: String { rawValue }

    public var displayName: String {
        rawValue.capitalized
    }

    /// Canonical Google Calendar **event** hex color for `colorId` `"1"`–`"11"`.
    public static func googleEventHex(for colorID: String?) -> String? {
        switch colorID?.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "1": return "#A4BDFC"
        case "2": return "#7AE7BF"
        case "3": return "#DBADFF"
        case "4": return "#FF887C"
        case "5": return "#FBD75B"
        case "6": return "#FFB878"
        case "7": return "#46D6DB"
        case "8": return "#E1E1E1"
        case "9": return "#5484ED"
        case "10": return "#51B749"
        case "11": return "#DC2127"
        default: return nil
        }
    }

    /// Maps a Google Calendar **event** `colorId` (`"1"`–`"11"`) to a curated Takt slot
    /// (`GOOGLE_OAUTH_AND_API_SPEC.md` §2.6).
    public static func fromGoogleEventColorID(_ colorID: String?) -> TaktColorSlot? {
        switch colorID?.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "7", "9":
            return .blue
        case "1", "3":
            return .purple
        case "2", "10":
            return .green
        case "5", "6":
            return .amber
        case "4", "11":
            return .red
        case "8":
            return .teal
        default:
            return nil
        }
    }

    /// Maps a Google Calendar **calendar** `colorId` (`"1"`–`"24"`) to a curated Takt slot
    /// (`GOOGLE_OAUTH_AND_API_SPEC.md` §2.6).
    public static func fromGoogleCalendarColorID(_ colorID: String?) -> TaktColorSlot? {
        switch colorID?.trimmingCharacters(in: .whitespacesAndNewlines) {
        // 15 Cobalt, 16 Blueberry
        case "15", "16":
            return .blue
        // 17 Lavender, 18 Wisteria, 23 Amethyst, 24 Grape
        case "17", "18", "23", "24":
            return .purple
        // 8 Basil, 9 Pistachio, 10 Avocado
        case "8", "9", "10":
            return .green
        // 1 Cocoa, 5 Pumpkin, 6 Mango, 11 Citron, 12 Banana
        case "1", "5", "6", "11", "12":
            return .amber
        // 2 Flamingo, 3 Tomato, 4 Tangerine, 21 Radicchio, 22 Cherry Blossom
        case "2", "3", "4", "21", "22":
            return .red
        // 7 Eucalyptus, 13 Sage, 14 Peacock, 19 Graphite, 20 Birch
        case "7", "13", "14", "19", "20":
            return .teal
        default:
            return nil
        }
    }

    /// Maps any Google `colorId` (calendar `1`–`24` or event `1`–`11`), falling back to nearest
    /// perceptual RGB match when a hex color is provided.
    public static func fromGoogleColorID(
        _ colorID: String?,
        isEvent: Bool,
        fallbackHex: String? = nil,
        palette: TaktEventPalette = ThemePreset.taktDark.theme.eventPalette
    ) -> TaktColorSlot {
        if isEvent, let mapped = fromGoogleEventColorID(colorID) {
            return mapped
        }
        if !isEvent, let mapped = fromGoogleCalendarColorID(colorID) {
            return mapped
        }
        if let hex = fallbackHex, let parsed = TaktColor(hex: hex) {
            return palette.nearestSlot(to: parsed)
        }
        return .blue
    }
}

/// The 8 locked curated theme presets (`VISUAL_SPEC.md` §14.2).
public enum ThemePreset: String, CaseIterable, Codable, Sendable, Identifiable {
    case taktDark = "takt_dark"
    case taktLight = "takt_light"
    case catppuccin = "catppuccin"
    case gruvbox = "gruvbox"
    case nord = "nord"
    case rosePine = "rose_pine"
    case solarized = "solarized"
    case tokyoNight = "tokyo_night"

    public var id: String { rawValue }

    /// Exact display name used in the 4×2 Settings Theme Picker.
    public var displayName: String {
        switch self {
        case .taktDark: return "Takt Dark"
        case .taktLight: return "Takt Light"
        case .catppuccin: return "Catppuccin"
        case .gruvbox: return "Gruvbox"
        case .nord: return "Nord"
        case .rosePine: return "Rosé Pine"
        case .solarized: return "Solarized"
        case .tokyoNight: return "Tokyo Night"
        }
    }

    public var isDark: Bool {
        self != .taktLight
    }

    /// Resolves the effective preset when `Match macOS Light/Dark` is enabled.
    public static func resolve(
        selected: ThemePreset,
        matchSystemAppearance: Bool,
        systemIsDark: Bool,
        preferredDarkPreset: ThemePreset = .taktDark
    ) -> ThemePreset {
        guard matchSystemAppearance else { return selected }
        if systemIsDark {
            if selected.isDark { return selected }
            return preferredDarkPreset.isDark ? preferredDarkPreset : .taktDark
        }
        return .taktLight
    }
}
