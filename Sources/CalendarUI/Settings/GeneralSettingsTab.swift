import AppKit
import SwiftUI

/// `Settings → General` tab (`VISUAL_SPEC.md` §11.1).
/// Includes the 4×2 curated Theme Picker, calendar defaults, menu bar & Dock policy,
/// `SMAppService` Launch at Login, and zero-telemetry diagnostics.
struct GeneralSettingsTab: View {
    @Bindable var state: CalendarAppState
    weak var actionDelegate: (any CalendarUIActionDelegate)?
    let launchAtLoginService: any LaunchAtLoginServicing

    @Environment(\.taktTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var loginStatus: LaunchAtLoginStatus = .notRegistered
    @State private var isShowingResetCacheConfirmation = false
    @State private var savedToastMessage: String?
    @State private var savedToastTask: Task<Void, Never>?

    private let themeColumns = Array(
        repeating: GridItem(.fixed(TaktMetrics.themeCardWidth), spacing: TaktMetrics.themeCardSpacing),
        count: 4
    )

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 18) {
                appearanceSection
                calendarPreferencesSection
                displayAndGridSection
                menuBarAndSystemSection
                diagnosticsSection
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 18)
        }
        .scrollContentBackground(.hidden)
        .tint(theme.accentPrimary.color)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(theme.bgCanvas.color)
        .onAppear(perform: refreshLoginStatus)
        .onDisappear {
            savedToastTask?.cancel()
            savedToastTask = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshLoginStatus()
        }
        .overlay(alignment: .topTrailing) {
            if let savedToastMessage {
                savedToastPill(savedToastMessage)
                    .padding(.top, 12)
                    .padding(.trailing, 20)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    .accessibilityIdentifier(TaktAccessibilityID.Settings.savedToast)
            }
        }
        .alert("Reset Local Cloud Cache?", isPresented: $isShowingResetCacheConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Reset Cache", role: .destructive) {
                actionDelegate?.resetLocalCache()
            }
        } message: {
            Text(
                "Removes cached remote Google events and sync cursors, then resyncs using your saved sign-in. "
                    + "Local and imported .ics calendars, preferences, and tokens are preserved."
            )
        }
    }

    // MARK: - Appearance & 4×2 Theme Picker

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("APPEARANCE")
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.7)
                .foregroundStyle(theme.textMuted.color)
                .padding(.horizontal, 2)

            LazyVGrid(columns: themeColumns, alignment: .center, spacing: TaktMetrics.themeCardSpacing) {
                ForEach(ThemePreset.allCases) { preset in
                    ThemeSwatchCard(
                        preset: preset,
                        isSelected: isPresetSelected(preset),
                        onSelect: { selectPreset(preset) }
                    )
                }
            }
            .frame(maxWidth: .infinity)

            SettingsSectionCard {
                Toggle(isOn: binding(
                    get: { state.preferences.matchSystemAppearance },
                    set: { newValue in
                        state.preferences.matchSystemAppearance = newValue
                        notifyPreferencesChanged()
                    }
                )) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Match macOS Light/Dark")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(theme.textPrimary.color)
                        Text("Switches between Takt Light and your last dark preset.")
                            .font(.system(size: 11))
                            .foregroundStyle(theme.textMuted.color)
                    }
                }
                .toggleStyle(.switch)
                .controlSize(.small)

                SettingsRowDivider()

                Toggle(isOn: binding(
                    get: { state.preferences.useOriginalGoogleColors },
                    set: { newValue in
                        state.preferences.useOriginalGoogleColors = newValue
                        notifyPreferencesChanged()
                    }
                )) {
                    Text("Use original Google colors")
                        .font(.system(size: 12.5, weight: .regular))
                        .foregroundStyle(theme.textPrimary.color)
                }
                .toggleStyle(.checkbox)
                .controlSize(.small)
            }
        }
    }

    // MARK: - Calendar Preferences

    private var calendarPreferencesSection: some View {
        SettingsSectionCard(title: "Calendar") {
            labeledPicker("Start week on") {
                Picker("Start week on", selection: binding(
                    get: { state.preferences.weekStartsOn },
                    set: { newValue in
                        state.preferences.weekStartsOn = newValue
                        state.recomputeVisibleDateRange()
                        notifyPreferencesChanged()
                    }
                )) {
                    ForEach(WeekdayStart.allCases) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 170)
            }

            SettingsRowDivider()

            labeledPicker("Default view") {
                Picker("Default view", selection: binding(
                    get: { state.preferences.defaultViewMode },
                    set: { newValue in
                        state.preferences.defaultViewMode = newValue
                        notifyPreferencesChanged()
                    }
                )) {
                    ForEach(CalendarViewMode.menuCases, id: \.self) { mode in
                        Text(mode.dropdownTitle).tag(mode)
                    }
                }
                .labelsHidden()
                .frame(width: 140)
            }

            SettingsRowDivider()

            labeledPicker("Default event duration") {
                Picker("Default event duration", selection: binding(
                    get: { state.preferences.defaultEventDurationMinutes },
                    set: { newValue in
                        state.preferences.defaultEventDurationMinutes = newValue
                        notifyPreferencesChanged()
                    }
                )) {
                    Text("30 min").tag(30)
                    Text("45 min").tag(45)
                    Text("60 min").tag(60)
                }
                .labelsHidden()
                .frame(width: 140)
            }

            SettingsRowDivider()

            labeledPicker("Default reminder") {
                Picker("Default reminder", selection: binding(
                    get: { state.preferences.defaultReminderMinutes },
                    set: { newValue in
                        state.preferences.defaultReminderMinutes = newValue
                        notifyPreferencesChanged()
                    }
                )) {
                    Text("None").tag(0)
                    Text("5 min").tag(5)
                    Text("10 min").tag(10)
                    Text("15 min").tag(15)
                    Text("30 min").tag(30)
                }
                .labelsHidden()
                .frame(width: 140)
            }

            SettingsRowDivider()

            HStack(spacing: 10) {
                Text("Working hours")
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(theme.textPrimary.color)
                Spacer()
                Picker("Start hour", selection: binding(
                    get: { state.preferences.workingHoursStart },
                    set: { newStart in
                        let clampedStart = min(max(newStart, 0), 22)
                        state.preferences.workingHoursStart = clampedStart
                        if state.preferences.workingHoursEnd <= clampedStart {
                            state.preferences.workingHoursEnd = min(clampedStart + 1, 23)
                        }
                        notifyPreferencesChanged()
                    }
                )) {
                    ForEach(0..<23, id: \.self) { hour in
                        Text(formatHour(hour)).tag(hour)
                    }
                }
                .labelsHidden()
                .frame(width: 88)

                Text("–")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(theme.textMuted.color)

                Picker("End hour", selection: binding(
                    get: { state.preferences.workingHoursEnd },
                    set: { newEnd in
                        let clampedEnd = min(max(newEnd, 1), 23)
                        state.preferences.workingHoursEnd = clampedEnd
                        if state.preferences.workingHoursStart >= clampedEnd {
                            state.preferences.workingHoursStart = max(clampedEnd - 1, 0)
                        }
                        notifyPreferencesChanged()
                    }
                )) {
                    ForEach(1..<24, id: \.self) { hour in
                        Text(formatHour(hour)).tag(hour)
                    }
                }
                .labelsHidden()
                .frame(width: 88)
            }

            SettingsRowDivider()

            labeledPicker("Time format") {
                Picker("Time format", selection: binding(
                    get: { state.preferences.timeFormat },
                    set: { newValue in
                        state.preferences.timeFormat = newValue
                        notifyPreferencesChanged()
                    }
                )) {
                    ForEach(TimeFormatPreference.allCases) { format in
                        Text(format.displayName).tag(format)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 210)
            }
        }
    }

    // MARK: - Display & Grid

    private var displayAndGridSection: some View {
        SettingsSectionCard(title: "Display & Grid") {
            labeledPicker("Grid density") {
                Picker("Grid density", selection: binding(
                    get: { state.preferences.gridDensity },
                    set: { newValue in
                        state.preferences.gridDensity = newValue
                        notifyPreferencesChanged()
                    }
                )) {
                    ForEach(GridDensity.allCases) { density in
                        Text("\(density.displayName) (\(density.subtitle))").tag(density)
                    }
                }
                .labelsHidden()
                .frame(width: 170)
            }

            SettingsRowDivider()

            labeledPicker("Grid line contrast") {
                Picker("Grid line contrast", selection: binding(
                    get: { state.preferences.gridLineContrast },
                    set: { newValue in
                        state.preferences.gridLineContrast = newValue
                        notifyPreferencesChanged()
                    }
                )) {
                    ForEach(GridLineContrast.allCases) { contrast in
                        Text(contrast.displayName).tag(contrast)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 220)
            }

            SettingsRowDivider()

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Text("Event right-edge creation gap")
                        .font(.system(size: 12.5, weight: .regular))
                        .foregroundStyle(theme.textPrimary.color)
                    Spacer()
                    Text("\(Int((state.preferences.eventRightGutterFraction * 100).rounded()))%")
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(theme.textSecondary.color)
                        .frame(width: 34, alignment: .trailing)
                }

                Slider(
                    value: binding(
                        get: { Double(state.preferences.eventRightGutterFraction) },
                        set: { newValue in
                            state.preferences.eventRightGutterFraction = TaktPreferences.clampedRightGutterFraction(CGFloat(newValue))
                            notifyPreferencesChanged()
                        }
                    ),
                    in: 0.0...0.18,
                    step: 0.01
                )
                .controlSize(.small)

                Text("Keeps a clickable strip on the right side of each day column to quickly create events.")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.textMuted.color)
            }

            SettingsRowDivider()

            Toggle(isOn: binding(
                get: { state.preferences.showWeekNumbers },
                set: { newValue in
                    state.preferences.showWeekNumbers = newValue
                    notifyPreferencesChanged()
                }
            )) {
                Text("Show ISO week numbers")
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(theme.textPrimary.color)
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            SettingsRowDivider()

            Toggle(isOn: binding(
                get: { state.preferences.showWeekendShading },
                set: { newValue in
                    state.preferences.showWeekendShading = newValue
                    notifyPreferencesChanged()
                }
            )) {
                Text("Show weekend shading")
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(theme.textPrimary.color)
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            SettingsRowDivider()

            Toggle(isOn: binding(
                get: { state.preferences.showDeclinedEvents },
                set: { newValue in
                    state.preferences.showDeclinedEvents = newValue
                    notifyPreferencesChanged()
                }
            )) {
                Text("Show declined events")
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(theme.textPrimary.color)
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            SettingsRowDivider()

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Panel widths")
                        .font(.system(size: 12.5, weight: .regular))
                        .foregroundStyle(theme.textPrimary.color)
                    Text("Sidebar \(Int(state.preferences.sidebarWidth.rounded())) pt · Inspector \(Int(state.preferences.inspectorWidth.rounded())) pt")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(theme.textMuted.color)
                }
                Spacer()
                Button("Reset Panel Widths") {
                    state.preferences.sidebarWidth = 220
                    state.preferences.inspectorWidth = 280
                    notifyPreferencesChanged()
                }
                .font(.system(size: 11.5, weight: .medium))
                .controlSize(.small)
                .disabled(
                    Int(state.preferences.sidebarWidth.rounded()) == 220
                        && Int(state.preferences.inspectorWidth.rounded()) == 280
                )
            }
        }
    }

    // MARK: - Menu Bar & System

    private var menuBarAndSystemSection: some View {
        SettingsSectionCard(title: "Menu Bar & System") {
            HStack(spacing: 10) {
                Text("Menu bar title")
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(theme.textPrimary.color)
                Spacer()
                menuBarPreviewPill
                Picker("Menu bar title", selection: binding(
                    get: { state.preferences.menuBarTitleMode.isCountdownEnabled },
                    set: { useCountdown in
                        if useCountdown {
                            let existing = state.preferences.menuBarTitleMode.lookaheadMinutes
                                ?? MenuBarTitleMode.defaultLookaheadMinutes
                            state.preferences.menuBarTitleMode = .countdown(lookaheadMinutes: existing)
                        } else {
                            state.preferences.menuBarTitleMode = .iconOnly
                        }
                        notifyPreferencesChanged()
                    }
                )) {
                    Text("Icon + Countdown").tag(true)
                    Text("Icon only").tag(false)
                }
                .labelsHidden()
                .frame(width: 156)
            }

            if state.preferences.menuBarTitleMode.isCountdownEnabled {
                SettingsRowDivider()

                labeledPicker("Lookahead window") {
                    Picker("Lookahead window", selection: binding(
                        get: {
                            state.preferences.menuBarTitleMode.lookaheadMinutes
                                ?? MenuBarTitleMode.defaultLookaheadMinutes
                        },
                        set: { minutes in
                            state.preferences.menuBarTitleMode = .countdown(lookaheadMinutes: minutes)
                            notifyPreferencesChanged()
                        }
                    )) {
                        Text("30 min").tag(30)
                        Text("1 hour").tag(60)
                        Text("2 hours").tag(120)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 210)
                }
            }

            SettingsRowDivider()

            Toggle(isOn: binding(
                get: { state.preferences.showMenuBarIcon },
                set: { show in
                    state.preferences.showMenuBarIcon = show
                    // Zombie-state guard: never hide both Dock and Menu Bar when windows close.
                    if !show {
                        state.preferences.dockMenuBarMode = .dockAndMenuBar
                    }
                    notifyPreferencesChanged()
                }
            )) {
                Text("Show menu bar icon")
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(theme.textPrimary.color)
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            SettingsRowDivider()

            VStack(alignment: .leading, spacing: 4) {
                labeledPicker("Dock & Menu Bar") {
                    Picker("Dock & Menu Bar", selection: binding(
                        get: { state.preferences.dockMenuBarMode },
                        set: { newValue in
                            state.preferences.dockMenuBarMode = newValue
                            notifyPreferencesChanged()
                        }
                    )) {
                        ForEach(DockMenuBarMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 240)
                    .disabled(!state.preferences.showMenuBarIcon)
                }

                if !state.preferences.showMenuBarIcon {
                    Text("Dock icon stays visible while the menu bar icon is turned off.")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.textMuted.color)
                }
            }

            SettingsRowDivider()

            launchAtLoginRow
        }
    }

    private var launchAtLoginRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: binding(
                get: { loginStatus.isEnabled },
                set: { toggleLaunchAtLogin($0) }
            )) {
                Text("Launch at login")
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(theme.textPrimary.color)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .disabled(isLaunchAtLoginUnavailable)

            switch loginStatus {
            case .requiresApproval:
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.rsvpTentative.color)
                    Text("Requires approval in System Settings (common for ad-hoc signed builds).")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.textSecondary.color)
                    Spacer(minLength: 4)
                    Button("Open Login Items…") {
                        launchAtLoginService.openSystemSettingsLoginItems()
                    }
                    .font(.system(size: 11, weight: .medium))
                    .controlSize(.small)
                }
            case let .unavailableBundle(message):
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(theme.textMuted.color)
            case let .error(message):
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(theme.rsvpDeclined.color)
            case .enabled, .notRegistered:
                EmptyView()
            }
        }
    }

    private var isLaunchAtLoginUnavailable: Bool {
        if case .unavailableBundle = loginStatus { return true }
        return false
    }

    private var menuBarPreviewPill: some View {
        HStack(spacing: 4) {
            Image(taktSymbol: .calendar)
                .font(.system(size: 10, weight: .medium))
            if state.preferences.menuBarTitleMode.isCountdownEnabled {
                Text("12m")
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
            }
        }
        .foregroundStyle(theme.textPrimary.color)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(
            Capsule(style: .continuous)
                .fill(theme.bgCanvas.color)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(theme.borderStrong.color, lineWidth: 1)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            state.preferences.menuBarTitleMode.isCountdownEnabled
                ? "Menu bar preview: calendar icon and 12 minute countdown"
                : "Menu bar preview: calendar icon only"
        )
        .accessibilityIdentifier(TaktAccessibilityID.Settings.menuBarPreview)
        .animation(MotionSpec.animation(MotionSpec.hoverFade, reduceMotion: reduceMotion), value: state.preferences.menuBarTitleMode.isCountdownEnabled)
    }

    // MARK: - Diagnostics

    private var diagnosticsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsSectionCard(title: "Diagnostics") {
                HStack(spacing: 10) {
                    Button("Export Redacted Debug Logs…") {
                        actionDelegate?.exportRedactedDebugLogs()
                        showSavedToast("Logs ready")
                    }
                    .font(.system(size: 12, weight: .medium))
                    .accessibilityIdentifier(TaktAccessibilityID.Settings.exportLogsButton)

                    Spacer()
                }

                Text("Zero telemetry. Exported logs omit OAuth tokens, event titles, notes, and email addresses.")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.textMuted.color)
            }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Reset Local Cloud Cache")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.textSecondary.color)
                    Text("Clears cached Google events and resyncs. Local calendars stay untouched.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.textMuted.color)
                }

                Spacer(minLength: 8)

                Button("Reset Cache", role: .destructive) {
                    isShowingResetCacheConfirmation = true
                }
                .font(.system(size: 11.5, weight: .medium))
                .controlSize(.small)
                .accessibilityIdentifier(TaktAccessibilityID.Settings.resetCacheButton)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(theme.rsvpDeclined.withOpacity(theme.isDark ? 0.08 : 0.06).color)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(theme.rsvpDeclined.withOpacity(0.24).color, lineWidth: 1)
            )
        }
    }

    private func savedToastPill(_ message: String) -> some View {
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
            Capsule(style: .continuous)
                .fill(theme.bgElevated.color)
                .shadow(color: Color.black.opacity(theme.isDark ? 0.35 : 0.12), radius: 6, y: 2)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(theme.borderStrong.color, lineWidth: 1)
        )
        .allowsHitTesting(false)
    }

    // MARK: - Helpers

    private func labeledPicker<Control: View>(
        _ label: String,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 12.5, weight: .regular))
                .foregroundStyle(theme.textPrimary.color)
            Spacer()
            control()
        }
    }

    private func formatHour(_ hour: Int) -> String {
        if state.preferences.timeFormat.uses24HourTime() {
            return String(format: "%02d:00", hour)
        }
        let period = hour < 12 ? "AM" : "PM"
        let displayHour = hour % 12 == 0 ? 12 : hour % 12
        return "\(displayHour) \(period)"
    }

    private func isPresetSelected(_ preset: ThemePreset) -> Bool {
        state.preferences.themePreset == preset
    }

    private func selectPreset(_ preset: ThemePreset) {
        state.preferences.themePreset = preset
        if preset.isDark {
            state.preferences.lastDarkThemePreset = preset
        }
        notifyPreferencesChanged()
    }

    private func notifyPreferencesChanged() {
        actionDelegate?.updatePreferences(state.preferences)
        showSavedToast("Saved")
    }

    private func showSavedToast(_ message: String) {
        savedToastTask?.cancel()
        MotionSpec.withMotion(MotionSpec.hoverFade, reduceMotion: reduceMotion) {
            savedToastMessage = message
        }
        savedToastTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled else { return }
            MotionSpec.withMotion(MotionSpec.hoverFade, reduceMotion: reduceMotion) {
                savedToastMessage = nil
            }
        }
    }

    private func refreshLoginStatus() {
        loginStatus = launchAtLoginService.currentStatus()
        state.preferences.launchAtLogin = loginStatus.isEnabled
    }

    private func toggleLaunchAtLogin(_ enabled: Bool) {
        do {
            loginStatus = try launchAtLoginService.setEnabled(enabled)
            state.preferences.launchAtLogin = loginStatus.isEnabled
            notifyPreferencesChanged()
        } catch {
            loginStatus = .error("Could not update Login Items: \(error.localizedDescription)")
        }
    }

    private func binding<Value>(
        get: @escaping @Sendable @MainActor () -> Value,
        set: @escaping @Sendable @MainActor (Value) -> Void
    ) -> Binding<Value> {
        Binding(get: get, set: set)
    }
}

// MARK: - 4×2 Theme Swatch Card (`112 × 62 pt`)

private struct ThemeSwatchCard: View {
    let preset: ThemePreset
    let isSelected: Bool
    let onSelect: () -> Void

    @Environment(\.taktTheme) private var activeTheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private var previewTheme: TaktTheme {
        preset.theme
    }

    var body: some View {
        Button(action: onSelect) {
            VStack(spacing: 5) {
                swatchPreview
                    .frame(width: TaktMetrics.themeCardWidth, height: TaktMetrics.themeCardHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                isSelected ? activeTheme.accentPrimary.color : (isHovered ? activeTheme.borderStrong.color : activeTheme.borderSubtle.color),
                                lineWidth: isSelected ? 1.5 : 1
                            )
                            .animation(MotionSpec.animation(MotionSpec.hoverFade, reduceMotion: reduceMotion), value: isHovered)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(
                                isSelected ? activeTheme.accentPrimary.color.opacity(0.35) : Color.clear,
                                lineWidth: 2
                            )
                            .scaleEffect(isSelected ? 1.0 : 0.94)
                            .opacity(isSelected ? 1.0 : 0.0)
                            .padding(-2)
                            .animation(MotionSpec.animation(MotionSpec.selectionSpring, reduceMotion: reduceMotion), value: isSelected)
                    )

                Text(preset.displayName)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? activeTheme.textPrimary.color : activeTheme.textSecondary.color)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel("\(preset.displayName) theme")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private var swatchPreview: some View {
        HStack(spacing: 0) {
            // Miniature `26 pt` sidebar strip
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 2.5) {
                    Circle().fill(previewTheme.textMuted.color.opacity(0.45)).frame(width: 3.5, height: 3.5)
                    Circle().fill(previewTheme.textMuted.color.opacity(0.45)).frame(width: 3.5, height: 3.5)
                    Circle().fill(previewTheme.textMuted.color.opacity(0.45)).frame(width: 3.5, height: 3.5)
                }

                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(previewTheme.todayPill.color)
                    .frame(width: 8, height: 6)

                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(previewTheme.textMuted.color.opacity(0.32))
                    .frame(width: 14, height: 3)

                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(previewTheme.textMuted.color.opacity(0.24))
                    .frame(width: 11, height: 3)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 6)
            .frame(width: 26)
            .frame(maxHeight: .infinity)
            .background(previewTheme.bgSidebar.color)

            Rectangle()
                .fill(previewTheme.borderSubtle.color)
                .frame(width: 1)

            // Miniature `86 pt` canvas with 2 event bars and hairline now-line
            ZStack(alignment: .topLeading) {
                previewTheme.bgCanvas.color

                VStack(spacing: 12) {
                    Rectangle().fill(previewTheme.borderGridHour.color).frame(height: 0.75)
                    Rectangle().fill(previewTheme.borderGridHour.color).frame(height: 0.75)
                    Rectangle().fill(previewTheme.borderGridHour.color).frame(height: 0.75)
                }
                .padding(.top, 14)

                // Event card 1
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(previewTheme.eventPalette.blue.color.opacity(previewTheme.isDark ? 0.34 : 0.22))
                    .overlay(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 1, style: .continuous)
                            .fill(previewTheme.eventPalette.blue.color)
                            .frame(width: 2)
                    }
                    .frame(width: 34, height: 15)
                    .offset(x: 7, y: 12)

                // Event card 2
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(previewTheme.eventPalette.green.color.opacity(previewTheme.isDark ? 0.34 : 0.22))
                    .overlay(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 1, style: .continuous)
                            .fill(previewTheme.eventPalette.green.color)
                            .frame(width: 2)
                    }
                    .frame(width: 30, height: 18)
                    .offset(x: 47, y: 26)

                // Hairline now-line
                HStack(spacing: 0) {
                    Circle()
                        .fill(previewTheme.nowLine.color)
                        .frame(width: 4, height: 4)
                    Rectangle()
                        .fill(previewTheme.nowLine.color)
                        .frame(height: 1)
                }
                .offset(x: 3, y: 31)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
