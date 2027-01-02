import AppKit
import Foundation
import ServiceManagement
import SwiftUI

// MARK: - Launch at Login Service (`SMAppService.mainApp`)

/// Live status of `SMAppService.mainApp` (`LIFECYCLE_AND_OPERATIONS.md` §2).
public enum LaunchAtLoginStatus: Equatable, Sendable {
    case enabled
    case notRegistered
    case requiresApproval
    case unavailableBundle(String)
    case error(String)

    public var isEnabled: Bool {
        self == .enabled
    }
}

@MainActor
public protocol LaunchAtLoginServicing: AnyObject {
    func currentStatus() -> LaunchAtLoginStatus
    func setEnabled(_ enabled: Bool) throws -> LaunchAtLoginStatus
    func openSystemSettingsLoginItems()
}

/// Production `SMAppService.mainApp` wrapper with `$0` ad-hoc build and unbundled CLI guards.
@MainActor
public final class SystemLaunchAtLoginService: LaunchAtLoginServicing {
    public init() {}

    public func currentStatus() -> LaunchAtLoginStatus {
        if let warning = bundleLocationIssue(bundleURL: Bundle.main.bundleURL) {
            return .unavailableBundle(warning)
        }
        return mapStatus(SMAppService.mainApp.status)
    }

    public func setEnabled(_ enabled: Bool) throws -> LaunchAtLoginStatus {
        if let warning = bundleLocationIssue(bundleURL: Bundle.main.bundleURL) {
            return .unavailableBundle(warning)
        }
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
        return mapStatus(SMAppService.mainApp.status)
    }

    public func openSystemSettingsLoginItems() {
        SMAppService.openSystemSettingsLoginItems()
    }

    private func mapStatus(_ status: SMAppService.Status) -> LaunchAtLoginStatus {
        switch status {
        case .enabled:
            return .enabled
        case .notRegistered:
            return .notRegistered
        case .requiresApproval:
            return .requiresApproval
        case .notFound:
            return .unavailableBundle("Move Takt.app to /Applications to enable Launch at Login.")
        @unknown default:
            return .notRegistered
        }
    }

    /// Checks whether the running bundle is in a safe location for `SMAppService.mainApp`.
    public static func bundleLocationWarning(for bundleURL: URL) -> String? {
        guard bundleURL.pathExtension.lowercased() == "app" else {
            return "Launch at Login requires running the bundled Takt.app from /Applications."
        }
        let path = bundleURL.standardizedFileURL.path
        if path.hasPrefix("/Volumes/") {
            return "Move Takt.app out of the disk image into /Applications for reliable Launch at Login."
        }
        let downloadsPath = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path
        if let downloadsPath, path.hasPrefix(downloadsPath) {
            return "Move Takt.app from Downloads to /Applications for reliable Launch at Login."
        }
        return nil
    }

    private func bundleLocationIssue(bundleURL: URL) -> String? {
        Self.bundleLocationWarning(for: bundleURL)
    }
}

// MARK: - Root Settings View (`540 × 440 pt`, 3 Tabs)

/// Compact native macOS Settings view (`VISUAL_SPEC.md` §11) with 3 focused tabs:
/// `General` (incl. 4×2 Theme Picker), `Accounts`, and read-only `Shortcuts`.
public struct TaktSettingsView: View {
    @Bindable private var state: CalendarAppState
    private weak var actionDelegate: (any CalendarUIActionDelegate)?
    private let launchAtLoginService: any LaunchAtLoginServicing
    private let authState: WelcomeAuthState
    private let oauthClientSourceLabel: String?
    private let onSelectBYOOAuthFile: (() -> Void)?
    private let onResetBYOClient: (() -> Void)?
    private let onCancelGoogleSignIn: (() -> Void)?

    public init(
        state: CalendarAppState,
        actionDelegate: (any CalendarUIActionDelegate)? = nil,
        launchAtLoginService: (any LaunchAtLoginServicing)? = nil,
        authState: WelcomeAuthState = .idle,
        oauthClientSourceLabel: String? = nil,
        onSelectBYOOAuthFile: (() -> Void)? = nil,
        onResetBYOClient: (() -> Void)? = nil,
        onCancelGoogleSignIn: (() -> Void)? = nil
    ) {
        self.state = state
        self.actionDelegate = actionDelegate
        self.launchAtLoginService = launchAtLoginService ?? SystemLaunchAtLoginService()
        self.authState = authState
        self.oauthClientSourceLabel = oauthClientSourceLabel
        self.onSelectBYOOAuthFile = onSelectBYOOAuthFile
        self.onResetBYOClient = onResetBYOClient
        self.onCancelGoogleSignIn = onCancelGoogleSignIn
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var theme: TaktTheme {
        state.resolvedTheme
    }

    public var body: some View {
        let currentTheme = theme
        VStack(spacing: 0) {
            settingsTabBar(theme: currentTheme)

            Group {
                switch state.activeSettingsTab {
                case .general:
                    GeneralSettingsTab(
                        state: state,
                        actionDelegate: actionDelegate,
                        launchAtLoginService: launchAtLoginService
                    )
                case .accounts:
                    AccountsSettingsTab(
                        state: state,
                        actionDelegate: actionDelegate,
                        authState: authState,
                        oauthClientSourceLabel: oauthClientSourceLabel,
                        onSelectBYOOAuthFile: onSelectBYOOAuthFile,
                        onResetBYOClient: onResetBYOClient,
                        onCancelGoogleSignIn: onCancelGoogleSignIn
                    )
                case .shortcuts:
                    ShortcutsSettingsTab()
                }
            }
            .id(state.activeSettingsTab)
            .transition(.opacity)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .animation(MotionSpec.animation(MotionSpec.tabCrossfade, reduceMotion: reduceMotion), value: state.activeSettingsTab)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .frame(width: TaktMetrics.settingsWidth, height: max(TaktMetrics.settingsHeight, 490))
        .background(currentTheme.bgCanvas.color)
        .background(SettingsWindowAppearanceConfigurator(theme: currentTheme))
        .taktTheme(currentTheme)
        .preferredColorScheme(currentTheme.colorScheme)
        .accessibilityIdentifier(TaktAccessibilityID.Settings.root)
    }

    private func settingsTabBar(theme currentTheme: TaktTheme) -> some View {
        HStack(spacing: 4) {
            settingsTabButton(.general, id: TaktAccessibilityID.Settings.tabGeneral, theme: currentTheme)
            settingsTabButton(.accounts, id: TaktAccessibilityID.Settings.tabAccounts, theme: currentTheme)
            settingsTabButton(.shortcuts, id: TaktAccessibilityID.Settings.tabShortcuts, theme: currentTheme)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .center)
        .background(currentTheme.bgSidebar.color)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(currentTheme.borderSubtle.color)
                .frame(height: 1)
        }
    }

    private func settingsTabButton(_ tab: SettingsTab, id: String, theme currentTheme: TaktTheme) -> some View {
        SettingsTabButton(
            tab: tab,
            isSelected: state.activeSettingsTab == tab,
            theme: currentTheme,
            accessibilityID: id
        ) {
            state.activeSettingsTab = tab
        }
    }
}

private struct SettingsTabButton: View {
    let tab: SettingsTab
    let isSelected: Bool
    let theme: TaktTheme
    let accessibilityID: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                Text(tab.displayName)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
            }
            .foregroundStyle(isSelected ? theme.textPrimary.color : (isHovered ? theme.textPrimary.color : theme.textSecondary.color))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? theme.bgElevated.color : (isHovered ? theme.bgHover.color : Color.clear))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(isSelected ? theme.borderSubtle.color : Color.clear, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityIdentifier(accessibilityID)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

private struct SettingsWindowAppearanceConfigurator: NSViewRepresentable {
    let theme: TaktTheme

    func makeNSView(context: Context) -> WindowObserverView {
        let view = WindowObserverView()
        view.theme = theme
        return view
    }

    func updateNSView(_ nsView: WindowObserverView, context: Context) {
        nsView.theme = theme
        nsView.applyAppearance()
    }

    final class WindowObserverView: NSView {
        var theme: TaktTheme = .taktDark

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            applyAppearance()
        }

        func applyAppearance() {
            guard let window else { return }
            let targetAppearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
            if window.appearance != targetAppearance {
                window.appearance = targetAppearance
            }
            let targetColor = theme.bgCanvas.nsColor
            if window.backgroundColor != targetColor {
                window.backgroundColor = targetColor
            }
        }
    }
}

// MARK: - Shared Settings Surface Helpers

struct SettingsSectionCard<Content: View>: View {
    @Environment(\.taktTheme) private var theme
    let title: String?
    @ViewBuilder let content: Content

    init(title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title.uppercased())
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.7)
                    .foregroundStyle(theme.textMuted.color)
                    .padding(.horizontal, 2)
            }

            VStack(alignment: .leading, spacing: 10) {
                content
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(theme.bgElevated.color)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(theme.borderSubtle.color, lineWidth: 1)
            )
        }
    }
}

struct SettingsRowDivider: View {
    @Environment(\.taktTheme) private var theme

    var body: some View {
        Rectangle()
            .fill(theme.borderSubtle.color)
            .frame(height: 1)
    }
}
