import AppKit
import CalendarCore
import CalendarStorage
import CalendarSync
import CalendarUI
import SwiftUI

@MainActor
final class TaktAppDelegate: NSObject, NSApplicationDelegate {
    weak var controller: TaktAppController?
    private var windowKeyObserver: (any NSObjectProtocol)?
    private var windowCloseObserver: (any NSObjectProtocol)?
    private var windowVisibilityTask: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller?.start()

        removeWindowObservers()

        windowKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.controller?.handleWindowVisibilityChanged(hasVisibleWindows: true)
            }
        }

        windowCloseObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.windowVisibilityTask?.cancel()
                self.windowVisibilityTask = Task { @MainActor [weak self] in
                    guard let self else { return }
                    // Defer briefly until AppKit updates `isVisible`.
                    try? await Task.sleep(for: .milliseconds(50))
                    guard !Task.isCancelled, let app = NSApp else { return }
                    let hasMain = app.windows.contains { win in
                        win.isVisible && win.canBecomeMain && win.title == "Takt"
                    }
                    self.controller?.handleWindowVisibilityChanged(hasVisibleWindows: hasMain)
                }
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        guard let controller else { return false }
        return !controller.state.preferences.showMenuBarIcon
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            controller?.openMainWindow()
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        windowVisibilityTask?.cancel()
        windowVisibilityTask = nil
        removeWindowObservers()
        controller?.stop()
    }

    private func removeWindowObservers() {
        if let windowKeyObserver {
            NotificationCenter.default.removeObserver(windowKeyObserver)
            self.windowKeyObserver = nil
        }
        if let windowCloseObserver {
            NotificationCenter.default.removeObserver(windowCloseObserver)
            self.windowCloseObserver = nil
        }
    }
}

@main
struct TaktApp: App {
    @NSApplicationDelegateAdaptor(TaktAppDelegate.self) private var appDelegate
    @State private var controller = TaktAppController()

    init() {
        // Ensure unbundled `swift run TaktApp` launches behave as a regular foreground macOS app.
        if !Bundle.main.bundleURL.pathExtension.lowercased().elementsEqual("app") {
            NSApplication.shared.setActivationPolicy(.regular)
            NSApplication.shared.activate(ignoringOtherApps: true)
        }
    }

    var body: some Scene {
        Window("Takt", id: "main") {
            TaktPrimaryRootView(controller: controller)
                .onAppear {
                    appDelegate.controller = controller
                    controller.start()
                }
        }
        .defaultSize(width: 1180, height: 760)
        .windowStyle(.hiddenTitleBar)
        .commands {
            TaktCommands(controller: controller)
        }

        #if DEBUG
        Window("Takt 0.5 — Ugly MVP Diagnostics", id: "ugly-mvp") {
            UglyMVPView()
                .frame(minWidth: 960, minHeight: 640)
        }
        .defaultSize(width: 1100, height: 720)
        #endif

        Settings {
            TaktSettingsView(
                state: controller.state,
                actionDelegate: controller,
                authState: controller.welcomeAuthState,
                oauthClientSourceLabel: controller.oauthClientSourceLabel,
                onSelectBYOOAuthFile: {
                    controller.selectBYOOAuthFileWithPanel()
                },
                onResetBYOClient: {
                    controller.clearBYOClientConfig()
                },
                onCancelGoogleSignIn: {
                    controller.cancelGoogleSignIn()
                }
            )
        }
        .windowResizability(.contentSize)
    }
}

private struct TaktPrimaryRootView: View {
    @Bindable var controller: TaktAppController
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    private var state: CalendarAppState { controller.state }
    private var theme: TaktTheme { state.resolvedTheme }

    var body: some View {
        Group {
            if state.shouldShowWelcome {
                ZStack {
                    theme.bgCanvas.color.ignoresSafeArea()
                    TaktWelcomeView(
                        state: state,
                        actionDelegate: controller,
                        authState: controller.welcomeAuthState,
                        onImportBYOClientJSON: { url in
                            controller.importBYOClientJSON(from: url)
                        },
                        onSaveBYOClientCredentials: { id, secret in
                            controller.saveBYOClientCredentials(clientID: id, clientSecret: secret)
                        }
                    )
                }
                .frame(minWidth: TaktMetrics.mainMinWidth, minHeight: TaktMetrics.mainMinHeight)
                .ignoresSafeArea(.container, edges: .top)
                .background(TaktWindowChromeConfigurator(theme: theme))
                .taktTheme(theme)
                .preferredColorScheme(theme.colorScheme)
            } else {
                TaktMainShellView(
                    state: state,
                    actionDelegate: controller,
                    settingsModalContent: {
                        AnyView(
                            TaktSettingsView(
                                state: state,
                                actionDelegate: controller,
                                authState: controller.welcomeAuthState,
                                oauthClientSourceLabel: controller.oauthClientSourceLabel,
                                onSelectBYOOAuthFile: {
                                    controller.selectBYOOAuthFileWithPanel()
                                },
                                onResetBYOClient: {
                                    controller.clearBYOClientConfig()
                                },
                                onCancelGoogleSignIn: {
                                    controller.cancelGoogleSignIn()
                                },
                                isEmbeddedModal: true,
                                onDismiss: {
                                    state.isSettingsModalVisible = false
                                }
                            )
                        )
                    }
                ) {
                    activeCalendarCanvas
                }
            }
        }
        .onAppear {
            controller.openMainWindowHandler = {
                openWindow(id: "main")
            }
            controller.openSettingsHandler = {
                openWindow(id: "main")
                state.isSettingsModalVisible = true
            }
        }
        .onChange(of: state.visibleDateRange) { _, _ in
            controller.syncOccurrenceWindowIfNeeded()
        }
        .onChange(of: state.visibleCalendarIDs) { _, _ in
            controller.syncOccurrenceWindowIfNeeded()
        }
    }

    @ViewBuilder
    private var activeCalendarCanvas: some View {
        switch state.viewMode {
        case .day, .week, .customDays:
            TaktTimeGridView(
                state: state,
                actionDelegate: controller,
                attendeesByEventID: controller.attendeesByEventID
            )
        case .month:
            TaktMonthView(
                state: state,
                actionDelegate: controller,
                attendeesByEventID: controller.attendeesByEventID
            )
        case .agenda:
            TaktAgendaView(
                state: state,
                actionDelegate: controller,
                attendeesByEventID: controller.attendeesByEventID
            )
        }
    }
}

private struct TaktCommands: Commands {
    let controller: TaktAppController
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") {
                controller.openSettings(tab: controller.state.activeSettingsTab)
            }
            .keyboardShortcut(",", modifiers: .command)
        }

        CommandGroup(after: .newItem) {
            Button("New Event") {
                guard let draft = EventEditorLogic.makeNewDraft(
                    selectedDate: controller.state.selectedDate,
                    calendars: controller.state.calendars,
                    accounts: controller.state.accounts,
                    visibleCalendarIDs: controller.state.visibleCalendarIDs,
                    defaultDurationMinutes: controller.state.preferences.defaultEventDurationMinutes,
                    defaultReminderMinutes: controller.state.preferences.defaultReminderMinutes
                ) else { return }
                controller.state.activeDraft = draft
                controller.state.presentEvent(id: nil)
            }
            .keyboardShortcut("n", modifiers: .command)

            Button("New Local Calendar") {
                controller.createLocalCalendar(title: "Personal")
            }

            Divider()

            Button("Import .ics File…") {
                controller.importICS()
            }
            .keyboardShortcut("i", modifiers: [.command, .shift])

            Button("Sync Now") {
                controller.syncAllNow()
            }
            .keyboardShortcut("r", modifiers: .command)
        }

        CommandMenu("View") {
            Button("Day") {
                controller.state.selectViewMode(.day)
            }
            .keyboardShortcut("1", modifiers: .command)

            Button("Week") {
                controller.state.selectViewMode(.week)
            }
            .keyboardShortcut("2", modifiers: .command)

            Button("9 Days") {
                controller.state.selectViewMode(.customDays(9))
            }
            .keyboardShortcut("3", modifiers: .command)

            Button("Month") {
                controller.state.selectViewMode(.month)
            }
            .keyboardShortcut("4", modifiers: .command)

            Button("Agenda") {
                controller.state.selectViewMode(.agenda)
            }
            .keyboardShortcut("5", modifiers: .command)

            Divider()

            Button("Go to Today") {
                controller.state.jumpToToday()
            }
            .keyboardShortcut("t", modifiers: .command)

            Divider()

            Button(controller.state.isSidebarVisible ? "Hide Sidebar" : "Show Sidebar") {
                controller.state.toggleSidebar()
            }
            .keyboardShortcut("s", modifiers: [.command, .option])

            Button(controller.state.isInspectorVisible ? "Hide Inspector" : "Show Inspector") {
                controller.state.toggleInspector()
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
        }

        #if DEBUG
        CommandMenu("Debug") {
            Button("Open Ugly MVP Diagnostics Window") {
                openWindow(id: "ugly-mvp")
            }
            Button("Export Redacted Debug Logs…") {
                controller.exportRedactedDebugLogs()
            }
        }
        #endif
    }
}
