import AppKit
import CalendarCore
import SwiftUI

/// AppKit `NSStatusItem` + `NSPopover` controller for Takt's lightweight Menu Bar companion.
///
/// Design rules (`MENU_BAR_AND_NOTIFICATIONS.md` §1, `LIFECYCLE_AND_OPERATIONS.md` §1.2):
/// - Uses a `14 × 14 pt` template glyph (`MenuBarIcon` image asset if present, SF Symbol `calendar` fallback).
/// - Refreshes on a low-power 30-second minute-boundary timer (plus immediately on system wake).
/// - Enforces the zombie-state guard so Dock icon and Menu Bar icon cannot both be hidden.
@MainActor
public final class TaktMenuBarController: NSObject {
    public let state: CalendarAppState
    public weak var actionDelegate: (any CalendarUIActionDelegate)?

    private let onOpenMainWindow: (() -> Void)?
    private let onOpenSettings: (() -> Void)?
    private let onQuit: (() -> Void)?
    private let onPopoverDidOpen: (() -> Void)?
    private let onSelectEvent: ((EventOccurrence) -> Void)?

    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var hostingController: NSHostingController<TaktMenuBarPopoverView>?
    private var refreshTimer: Timer?
    private var observerTokens: [ObserverToken] = []
    private var isClosingPopover = false

    public private(set) var isRunning = false

    private final class ObserverToken: @unchecked Sendable {
        private let center: NotificationCenter
        private let token: any NSObjectProtocol

        init(center: NotificationCenter, token: any NSObjectProtocol) {
            self.center = center
            self.token = token
        }

        deinit {
            center.removeObserver(token)
        }
    }

    public init(
        state: CalendarAppState,
        actionDelegate: (any CalendarUIActionDelegate)? = nil,
        onOpenMainWindow: (() -> Void)? = nil,
        onOpenSettings: (() -> Void)? = nil,
        onQuit: (() -> Void)? = nil,
        onPopoverDidOpen: (() -> Void)? = nil,
        onSelectEvent: ((EventOccurrence) -> Void)? = nil
    ) {
        self.state = state
        self.actionDelegate = actionDelegate
        self.onOpenMainWindow = onOpenMainWindow
        self.onOpenSettings = onOpenSettings
        self.onQuit = onQuit
        self.onPopoverDidOpen = onPopoverDidOpen
        self.onSelectEvent = onSelectEvent
        super.init()
    }

    // MARK: - Lifecycle

    public func start() {
        guard !isRunning else {
            refresh()
            return
        }
        isRunning = true
        syncStatusItemVisibility()
        refresh()
        scheduleNextTick()
        installWakeObserver()
    }

    public func stop() {
        isRunning = false
        refreshTimer?.invalidate()
        refreshTimer = nil
        observerTokens.removeAll()
        closePopover()
        popover?.contentViewController = nil
        popover = nil
        hostingController = nil
        removeStatusItem()
    }

    /// Refreshes the status item visibility, template icon, countdown title, and open popover content.
    public func refresh(now: Date = Date()) {
        guard isRunning else { return }
        let safeNow = now.timeIntervalSinceReferenceDate.isFinite ? now : Date()
        syncStatusItemVisibility()
        guard let button = statusItem?.button else { return }

        let content = TaktMenuBarFormatter.statusItemContent(
            occurrences: state.occurrences,
            now: safeNow,
            mode: state.preferences.menuBarTitleMode,
            visibleCalendarIDs: state.visibleCalendarIDs
        )

        button.image = Self.makeTemplateIcon()
        button.imagePosition = content.title == nil ? .imageOnly : .imageLeading
        button.toolTip = content.accessibilityLabel
        button.setAccessibilityLabel(content.accessibilityLabel)

        if let title = content.title {
            let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular)
            button.attributedTitle = NSAttributedString(
                string: " \(title)",
                attributes: [
                    .font: font,
                    .foregroundColor: NSColor.labelColor
                ]
            )
        } else {
            button.title = ""
            button.attributedTitle = NSAttributedString(string: "")
        }

        if popover?.isShown == true {
            hostingController?.rootView = makePopoverView(now: safeNow)
        }
    }

    /// Applies `NSApplication.ActivationPolicy` per `DockMenuBarMode` while guarding against
    /// hiding both the Dock icon and Menu Bar icon when all windows are closed.
    public func applyDockPolicy(hasVisibleWindows: Bool) {
        guard let app = NSApp else { return }
        let desired = Self.resolvedActivationPolicy(
            dockMenuBarMode: state.preferences.dockMenuBarMode,
            showMenuBarIcon: state.preferences.showMenuBarIcon,
            hasVisibleWindows: hasVisibleWindows
        )
        if app.activationPolicy() != desired {
            app.setActivationPolicy(desired)
        }
    }

    public static func resolvedActivationPolicy(
        dockMenuBarMode: DockMenuBarMode,
        showMenuBarIcon: Bool,
        hasVisibleWindows: Bool
    ) -> NSApplication.ActivationPolicy {
        guard showMenuBarIcon else { return .regular }
        if dockMenuBarMode == .hideDockWhenWindowClosed && !hasVisibleWindows {
            return .accessory
        }
        return .regular
    }

    // MARK: - Popover Controls

    public func togglePopover() {
        guard isRunning else {
            closePopover()
            return
        }
        if popover?.isShown == true {
            closePopover()
        } else {
            openPopover()
        }
    }

    public func openPopover(now: Date = Date()) {
        guard isRunning,
              let button = statusItem?.button,
              button.window != nil else { return }
        let safeNow = now.timeIntervalSinceReferenceDate.isFinite ? now : Date()
        let popover = ensurePopover(now: safeNow)
        hostingController?.rootView = makePopoverView(now: safeNow)
        if popover.isShown {
            return
        }
        onPopoverDidOpen?()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    public func closePopover() {
        guard !isClosingPopover, let popover, popover.isShown else { return }
        isClosingPopover = true
        defer { isClosingPopover = false }
        popover.performClose(nil)
    }

    @objc private func handleStatusItemClick(_ sender: Any?) {
        if let event = NSApp?.currentEvent, event.type == .rightMouseUp {
            showQuickMenu()
            return
        }
        togglePopover()
    }

    private func showQuickMenu() {
        closePopover()
        let menu = NSMenu()
        menu.addItem(makeMenuItem(title: "Open Takt", action: #selector(handleQuickOpenMain)))
        menu.addItem(makeMenuItem(title: "New Event", action: #selector(handleQuickNewEvent)))
        menu.addItem(makeMenuItem(title: "Sync Now", action: #selector(handleQuickSyncNow)))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem(title: "Settings…", action: #selector(handleQuickOpenSettings)))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem(title: "Quit Takt", action: #selector(handleQuickQuit)))

        guard let statusItem, let button = statusItem.button else { return }
        statusItem.menu = menu
        button.performClick(nil)
        statusItem.menu = nil
    }

    private func makeMenuItem(title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func handleQuickOpenMain() {
        if let onOpenMainWindow {
            onOpenMainWindow()
        } else {
            actionDelegate?.openMainWindow()
        }
    }

    @objc private func handleQuickNewEvent() {
        if let draft = EventEditorLogic.makeNewDraft(
            selectedDate: state.selectedDate,
            calendars: state.calendars,
            accounts: state.accounts,
            visibleCalendarIDs: state.visibleCalendarIDs,
            defaultDurationMinutes: state.preferences.defaultEventDurationMinutes,
            defaultReminderMinutes: state.preferences.defaultReminderMinutes
        ) {
            state.activeDraft = draft
            state.presentEvent(id: nil)
        }
        handleQuickOpenMain()
    }

    @objc private func handleQuickSyncNow() {
        actionDelegate?.syncAllNow()
    }

    @objc private func handleQuickOpenSettings() {
        if let onOpenSettings {
            onOpenSettings()
        } else {
            actionDelegate?.openSettings(tab: .general)
        }
    }

    @objc private func handleQuickQuit() {
        if let onQuit {
            onQuit()
        } else {
            actionDelegate?.quitApp()
        }
    }

    // MARK: - Private Helpers

    private func syncStatusItemVisibility() {
        if isRunning && state.preferences.showMenuBarIcon {
            if statusItem == nil {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                item.button?.target = self
                item.button?.action = #selector(handleStatusItemClick(_:))
                item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
                item.button?.image = Self.makeTemplateIcon()
                statusItem = item
            }
        } else {
            closePopover()
            popover?.contentViewController = nil
            popover = nil
            hostingController = nil
            removeStatusItem()
        }
    }

    private func removeStatusItem() {
        if let statusItem {
            statusItem.button?.target = nil
            statusItem.button?.action = nil
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
    }

    private func ensurePopover(now: Date) -> NSPopover {
        if let popover { return popover }
        let host = NSHostingController(rootView: makePopoverView(now: now))
        host.sizingOptions = .preferredContentSize
        hostingController = host

        let newPopover = NSPopover()
        newPopover.behavior = .transient
        newPopover.animates = true
        newPopover.contentViewController = host
        popover = newPopover
        return newPopover
    }

    private func makePopoverView(now: Date) -> TaktMenuBarPopoverView {
        TaktMenuBarPopoverView(
            state: state,
            now: now,
            onOpenMainWindow: { [weak self] in
                self?.closePopover()
                if let onOpenMainWindow = self?.onOpenMainWindow {
                    onOpenMainWindow()
                } else {
                    self?.actionDelegate?.openMainWindow()
                }
            },
            onOpenSettings: { [weak self] in
                self?.closePopover()
                if let onOpenSettings = self?.onOpenSettings {
                    onOpenSettings()
                } else {
                    self?.actionDelegate?.openSettings(tab: .general)
                }
            },
            onQuit: { [weak self] in
                self?.closePopover()
                if let onQuit = self?.onQuit {
                    onQuit()
                } else {
                    self?.actionDelegate?.quitApp()
                }
            },
            onSelectEvent: { [weak self] occurrence in
                self?.closePopover()
                self?.onSelectEvent?(occurrence)
            },
            onOpenMeetingURL: { [weak self] url in
                self?.closePopover()
                if let delegate = self?.actionDelegate {
                    delegate.openMeetingURL(url)
                } else {
                    NSWorkspace.shared.open(url)
                }
            }
        )
    }

    private func scheduleNextTick() {
        refreshTimer?.invalidate()
        guard isRunning else { return }

        let delay = TaktMenuBarFormatter.nextTickDelay(now: Date())
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isRunning else { return }
                self.refresh(now: Date())
                self.scheduleNextTick()
            }
        }
        timer.tolerance = 2.0
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    private func installWakeObserver() {
        guard observerTokens.isEmpty else { return }
        let wakeToken = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isRunning else { return }
                self.refresh(now: Date())
                self.scheduleNextTick()
            }
        }
        var tokens: [ObserverToken] = [
            ObserverToken(center: NSWorkspace.shared.notificationCenter, token: wakeToken)
        ]
        let names: [Notification.Name] = [
            .NSSystemTimeZoneDidChange,
            .NSCalendarDayChanged
        ]
        for name in names {
            let token = NotificationCenter.default.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.isRunning else { return }
                    self.refresh(now: Date())
                    self.scheduleNextTick()
                }
            }
            tokens.append(ObserverToken(center: NotificationCenter.default, token: token))
        }
        observerTokens = tokens
    }

    /// Loads the `14 × 14 pt` template glyph from the Asset Catalog (`MenuBarIcon`), falling back to SF Symbol `calendar`.
    public static func makeTemplateIcon() -> NSImage? {
        let size = NSSize(width: TaktMetrics.menuBarGlyphSize, height: TaktMetrics.menuBarGlyphSize)
        if let named = NSImage(named: NSImage.Name("MenuBarIcon")) {
            named.size = size
            named.isTemplate = true
            return named
        }
        if let symbol = NSImage(systemSymbolName: "calendar", accessibilityDescription: "Takt") {
            let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
            let configured = symbol.withSymbolConfiguration(config) ?? symbol
            configured.isTemplate = true
            return configured
        }
        return nil
    }
}
