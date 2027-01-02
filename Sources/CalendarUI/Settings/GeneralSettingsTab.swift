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
    @State private var loginStatus: LaunchAtLoginStatus = .notRegistered
    @State private var isShowingResetCacheConfirmation = false

    private let themeColumns = Array(
        repeating: GridItem(.fixed(TaktMetrics.themeCardWidth), spacing: TaktMetrics.themeCardSpacing),
        count: 4
    )

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 16) {
                appearanceSection
                calendarPreferencesSection
                menuBarAndSystemSection
                diagnosticsSection
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
        .scrollContentBackground(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(theme.bgCanvas.color)
        .onAppear(perform: refreshLoginStatus)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshLoginStatus()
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

    // MARK: - Menu Bar & System

    private var menuBarAndSystemSection: some View {
        SettingsSectionCard(title: "Menu Bar & System") {
            labeledPicker("Menu bar title") {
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
                .frame(width: 170)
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

    // MARK: - Diagnostics

    private var diagnosticsSection: some View {
        SettingsSectionCard(title: "Diagnostics") {
            HStack(spacing: 10) {
                Button("Export Redacted Debug Logs…") {
                    actionDelegate?.exportRedactedDebugLogs()
                }
                .font(.system(size: 12, weight: .medium))

                Spacer()

                Button("Reset Local Cloud Cache", role: .destructive) {
                    isShowingResetCacheConfirmation = true
                }
                .font(.system(size: 12, weight: .medium))
            }

            Text("Zero telemetry. Exported logs omit OAuth tokens, event titles, notes, and email addresses.")
                .font(.system(size: 11))
                .foregroundStyle(theme.textMuted.color)
        }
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
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(
                                isSelected ? activeTheme.accentPrimary.color.opacity(0.32) : Color.clear,
                                lineWidth: 2
                            )
                            .padding(-2)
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
