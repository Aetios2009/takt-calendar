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

// MARK: - Root Settings View (`680 × 520 pt`, Notion Calendar 2-Column Layout)

/// Monochrome 2-column Settings view (`680 × 520 pt`) with a `176 pt` sidebar rail
/// and borderless detail pane for General, Appearance, Accounts, Shortcuts, and Diagnostics.
public struct TaktSettingsView: View {
    @Bindable private var state: CalendarAppState
    private weak var actionDelegate: (any CalendarUIActionDelegate)?
    private let launchAtLoginService: any LaunchAtLoginServicing
    private let authState: WelcomeAuthState
    private let oauthClientSourceLabel: String?
    private let onSelectBYOOAuthFile: (() -> Void)?
    private let onResetBYOClient: (() -> Void)?
    private let onCancelGoogleSignIn: (() -> Void)?
    private let isEmbeddedModal: Bool
    private let onDismiss: (() -> Void)?
    @State private var hostingWindowRef = SettingsHostingWindowRef()

    public init(
        state: CalendarAppState,
        actionDelegate: (any CalendarUIActionDelegate)? = nil,
        launchAtLoginService: (any LaunchAtLoginServicing)? = nil,
        authState: WelcomeAuthState = .idle,
        oauthClientSourceLabel: String? = nil,
        onSelectBYOOAuthFile: (() -> Void)? = nil,
        onResetBYOClient: (() -> Void)? = nil,
        onCancelGoogleSignIn: (() -> Void)? = nil,
        isEmbeddedModal: Bool = false,
        onDismiss: (() -> Void)? = nil
    ) {
        self.state = state
        self.actionDelegate = actionDelegate
        self.launchAtLoginService = launchAtLoginService ?? SystemLaunchAtLoginService()
        self.authState = authState
        self.oauthClientSourceLabel = oauthClientSourceLabel
        self.onSelectBYOOAuthFile = onSelectBYOOAuthFile
        self.onResetBYOClient = onResetBYOClient
        self.onCancelGoogleSignIn = onCancelGoogleSignIn
        self.isEmbeddedModal = isEmbeddedModal
        self.onDismiss = onDismiss
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss

    private var theme: TaktTheme {
        state.resolvedTheme
    }

    public var body: some View {
        let currentTheme = theme
        HStack(spacing: 0) {
            settingsSidebar(theme: currentTheme)

            Rectangle()
                .fill(currentTheme.borderSubtle.color.opacity(0.65))
                .frame(width: 1)

            settingsDetailPane(theme: currentTheme)
        }
        .frame(width: 760, height: 540)
        .background(currentTheme.bgCanvas.color)
        .background {
            if !isEmbeddedModal {
                SettingsWindowAppearanceConfigurator(theme: currentTheme, windowRef: hostingWindowRef)
            }
        }
        .taktTheme(currentTheme)
        .preferredColorScheme(currentTheme.colorScheme)
        .accessibilityIdentifier(TaktAccessibilityID.Settings.root)
    }

    // MARK: - Left Sidebar Rail (`176 pt`)

    private func settingsSidebar(theme currentTheme: TaktTheme) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("SETTINGS")
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.75)
                .foregroundStyle(currentTheme.textMuted.color)
                .padding(.horizontal, 10)
                .padding(.bottom, 8)

            ForEach(SettingsTab.allCases) { tab in
                SettingsSidebarRow(
                    tab: tab,
                    isSelected: state.activeSettingsTab == tab,
                    theme: currentTheme,
                    accessibilityID: accessibilityID(for: tab)
                ) {
                    state.activeSettingsTab = tab
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.top, 18)
        .padding(.bottom, 14)
        .frame(width: 176)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(currentTheme.bgSidebar.color)
    }

    // MARK: - Right Detail Pane

    private func settingsDetailPane(theme currentTheme: TaktTheme) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(state.activeSettingsTab.displayName)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(currentTheme.textPrimary.color)

                Spacer()

                SettingsCloseButton(theme: currentTheme, action: closeSettings)
            }
            .padding(.horizontal, 24)
            .frame(height: 50)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(currentTheme.borderSubtle.color.opacity(0.55))
                    .frame(height: 1)
            }

            Group {
                switch state.activeSettingsTab {
                case .general:
                    GeneralSettingsTab(
                        state: state,
                        actionDelegate: actionDelegate,
                        launchAtLoginService: launchAtLoginService
                    )
                case .appearance:
                    AppearanceSettingsTab(
                        state: state,
                        actionDelegate: actionDelegate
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
                case .diagnostics:
                    DiagnosticsSettingsTab(
                        actionDelegate: actionDelegate
                    )
                }
            }
            .id(state.activeSettingsTab)
            .transition(.opacity)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .animation(
            MotionSpec.animation(MotionSpec.tabCrossfade, reduceMotion: reduceMotion),
            value: state.activeSettingsTab
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(currentTheme.bgCanvas.color)
    }

    private func accessibilityID(for tab: SettingsTab) -> String {
        switch tab {
        case .general: return TaktAccessibilityID.Settings.tabGeneral
        case .appearance: return "settings.tab.appearance"
        case .accounts: return TaktAccessibilityID.Settings.tabAccounts
        case .shortcuts: return TaktAccessibilityID.Settings.tabShortcuts
        case .diagnostics: return "settings.tab.diagnostics"
        }
    }

    private func closeSettings() {
        if let onDismiss {
            onDismiss()
        } else if isEmbeddedModal {
            state.isSettingsModalVisible = false
        } else if let window = hostingWindowRef.window {
            window.close()
        } else {
            dismiss()
        }
    }
}

@MainActor
private final class SettingsHostingWindowRef {
    weak var window: NSWindow?
}

private struct SettingsSidebarRow: View {
    let tab: SettingsTab
    let isSelected: Bool
    let theme: TaktTheme
    let accessibilityID: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .frame(width: 16, alignment: .center)
                    .foregroundStyle(
                        isSelected
                            ? theme.textPrimary.color
                            : (isHovered ? theme.textPrimary.color : theme.textSecondary.color)
                    )

                Text(tab.displayName)
                    .font(.system(size: 12.5, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(
                        isSelected
                            ? theme.textPrimary.color
                            : (isHovered ? theme.textPrimary.color : theme.textSecondary.color)
                    )
                    .lineLimit(1)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        isSelected
                            ? theme.bgSegmentActive.color
                            : (isHovered ? theme.bgHover.color : Color.clear)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityIdentifier(accessibilityID)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

private struct SettingsCloseButton: View {
    let theme: TaktTheme
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(isHovered ? theme.textPrimary.color : theme.textMuted.color)
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isHovered ? theme.bgHover.color : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.cancelAction)
        .onHover { isHovered = $0 }
        .help("Close Settings (Esc)")
        .accessibilityLabel("Close Settings")
    }
}

private struct SettingsWindowAppearanceConfigurator: NSViewRepresentable {
    let theme: TaktTheme
    let windowRef: SettingsHostingWindowRef

    func makeNSView(context: Context) -> WindowObserverView {
        let view = WindowObserverView()
        view.theme = theme
        view.windowRef = windowRef
        return view
    }

    func updateNSView(_ nsView: WindowObserverView, context: Context) {
        nsView.theme = theme
        nsView.windowRef = windowRef
        nsView.applyAppearance()
    }

    final class WindowObserverView: NSView {
        var theme: TaktTheme = .taktDark
        var windowRef: SettingsHostingWindowRef?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            applyAppearance()
        }

        func applyAppearance() {
            guard let window else { return }
            windowRef?.window = window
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

// MARK: - Shared Borderless Settings Primitives

struct SettingsSectionGroup<Content: View>: View {
    @Environment(\.taktTheme) private var theme
    let title: String?
    @ViewBuilder let content: Content

    init(title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                Text(title.uppercased())
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.7)
                    .foregroundStyle(theme.textMuted.color)
                    .padding(.bottom, 6)
            }

            VStack(alignment: .leading, spacing: 0) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct SettingsRowDivider: View {
    @Environment(\.taktTheme) private var theme

    var body: some View {
        Rectangle()
            .fill(theme.borderSubtle.color.opacity(0.55))
            .frame(height: 1)
    }
}

struct NotionSelectMenu<Value: Hashable>: View {
    @Environment(\.taktTheme) private var theme
    let selection: Binding<Value>
    let options: [(value: Value, label: String)]
    var width: CGFloat? = nil
    var disabled: Bool = false
    @State private var isHovered = false

    private var selectedLabel: String {
        options.first(where: { $0.value == selection.wrappedValue })?.label ?? ""
    }

    var body: some View {
        Menu {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                Button {
                    selection.wrappedValue = option.value
                } label: {
                    HStack {
                        Text(option.label)
                        if option.value == selection.wrappedValue {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(selectedLabel)
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(disabled ? theme.textMuted.color : theme.textPrimary.color)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9.5, weight: .regular))
                    .foregroundStyle(theme.textMuted.color)
            }
            .padding(.horizontal, 10)
            .frame(width: width, height: 28)
            .background(
                isHovered && !disabled
                    ? theme.bgHover.color
                    : (theme.isDark ? theme.bgElevated.color : theme.bgCanvas.color)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        theme.borderStrong.color.opacity(theme.isDark ? 0.65 : 0.90),
                        lineWidth: 0.75
                    )
            )
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .disabled(disabled)
        .onHover { isHovered = $0 }
    }
}

struct NotionSegmentedControl<Value: Hashable>: View {
    @Environment(\.taktTheme) private var theme
    let selection: Binding<Value>
    let options: [(value: Value, label: String)]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                let isSelected = option.value == selection.wrappedValue
                Button {
                    selection.wrappedValue = option.value
                } label: {
                    Text(option.label)
                        .font(.system(size: 11.5, weight: isSelected ? .medium : .regular))
                        .foregroundStyle(isSelected ? theme.textPrimary.color : theme.textSecondary.color)
                        .padding(.horizontal, 10)
                        .frame(height: 22)
                        .background(
                            RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                .fill(
                                    isSelected
                                        ? (theme.isDark ? theme.bgSegmentActive.color : theme.bgCanvas.color)
                                        : Color.clear
                                )
                                .shadow(
                                    color: isSelected && !theme.isDark ? Color.black.opacity(0.06) : .clear,
                                    radius: 1.5,
                                    y: 1
                                )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                .strokeBorder(
                                    isSelected ? theme.borderSubtle.color.opacity(theme.isDark ? 0.4 : 0.8) : .clear,
                                    lineWidth: 0.5
                                )
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(theme.bgElevated.color)
        )
    }
}

struct SettingsToastPill: View {
    let message: String
    @Environment(\.taktTheme) private var theme

    var body: some View {
        HStack(spacing: 4) {
            Image(taktSymbol: .checkCircle)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(theme.accentPrimary.color)
            Text(message)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(theme.textPrimary.color)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(theme.bgElevated.color)
                .shadow(color: Color.black.opacity(theme.isDark ? 0.3 : 0.1), radius: 5, y: 2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(theme.borderSubtle.color, lineWidth: 1)
        )
        .allowsHitTesting(false)
    }
}
