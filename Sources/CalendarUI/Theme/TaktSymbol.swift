import SwiftUI

/// Centralized, type-safe SF Symbol catalog for Takt.
public enum TaktSymbol: String, CaseIterable, Sendable {
    // Navigation & Chrome
    case sidebarLeft = "sidebar.left"
    case sidebarRight = "sidebar.right"
    case chevronLeft = "chevron.left"
    case chevronRight = "chevron.right"
    case chevronDown = "chevron.down"
    case search = "magnifyingglass"
    case clearCircle = "xmark.circle.fill"
    case close = "xmark"

    // Actions
    case plus = "plus"
    case copy = "doc.on.doc"
    case check = "checkmark"
    case checkCircle = "checkmark.circle.fill"
    case refresh = "arrow.clockwise"
    case trash = "trash"
    case externalLink = "arrow.up.right.square"
    case importDoc = "square.and.arrow.down"
    case exportDoc = "square.and.arrow.up"

    // Appearance & Themes
    case sun = "sun.max"
    case moon = "moon"
    case systemAppearance = "circle.lefthalf.filled"

    // Calendar & Status
    case calendar = "calendar"
    case clock = "clock"
    case offline = "wifi.slash"
    case warning = "exclamationmark.triangle.fill"
    case lock = "lock.shield"

    // Settings Tabs
    case settingsGeneral = "gearshape"
    case settingsAccounts = "person.crop.circle"
    case settingsShortcuts = "keyboard"

    public var systemName: String { rawValue }
}

public extension Image {
    init(taktSymbol: TaktSymbol) {
        self.init(systemName: taktSymbol.rawValue)
    }
}
