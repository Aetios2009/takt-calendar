import Foundation

/// Centralized, type-safe accessibility identifiers for UI testing and VoiceOver hooks.
public enum TaktAccessibilityID {
    public enum Welcome {
        public static let root = "welcome.root"
        public static let connectGoogleButton = "welcome.connectGoogle"
        public static let importICSButton = "welcome.importICS"
        public static let startLocallyButton = "welcome.startLocally"
        public static let themePeekPicker = "welcome.themePeek"
        public static let byoDisclosure = "welcome.byoDisclosure"
    }

    public enum Settings {
        public static let root = "settings.root"
        public static let tabGeneral = "settings.tab.general"
        public static let tabAccounts = "settings.tab.accounts"
        public static let tabShortcuts = "settings.tab.shortcuts"
        public static let savedToast = "settings.general.savedToast"
        public static let menuBarPreview = "settings.general.menuBarPreview"
        public static let exportLogsButton = "settings.general.exportLogs"
        public static let resetCacheButton = "settings.general.resetCache"
        public static let shortcutsSearch = "settings.shortcuts.search"
        public static let shortcutsCopyAll = "settings.shortcuts.copyAll"
    }

    public enum Shell {
        public static let mainWindow = "shell.mainWindow"
        public static let sidebarToggle = "shell.sidebarToggle"
        public static let inspectorToggle = "shell.inspectorToggle"
        public static let todayButton = "shell.todayButton"
        public static let syncButton = "shell.syncButton"
    }
}
