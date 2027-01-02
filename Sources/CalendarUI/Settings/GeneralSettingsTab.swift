import AppKit
import SwiftUI

// MARK: - General Settings Tab

/// `Settings → General`: calendar defaults, menu bar & Dock behavior, and Launch at Login.
struct GeneralSettingsTab: View {
    @Bindable var state: CalendarAppState
    weak var actionDelegate: (any CalendarUIActionDelegate)?
    let launchAtLoginService: any LaunchAtLoginServicing

    @Environment(\.taktTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var loginStatus: LaunchAtLoginStatus = .notRegistered
    @State private var savedToastMessage: String?
    @State private var savedToastTask: Task<Void, Never>?

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 24) {
                calendarSection
                menuBarAndSystemSection
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
        }
        .scrollContentBackground(.hidden)
        .tint(theme.accentPrimary.color)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
                SettingsToastPill(message: savedToastMessage)
                    .padding(.top, 12)
                    .padding(.trailing, 24)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    .accessibilityIdentifier(TaktAccessibilityID.Settings.savedToast)
            }
        }
    }

    // MARK: - Calendar Defaults

    private var calendarSection: some View {
        SettingsSectionGroup(title: "Calendar") {
            labeledRow("Start week on") {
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

            labeledRow("Default view") {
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

            labeledRow("Default event duration") {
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

            labeledRow("Time format") {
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

            SettingsRowDivider()

            HStack(spacing: 8) {
                Text("Working hours")
                    .font(.system(size: 12.5))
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
                .frame(width: 84)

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
                .frame(width: 84)
            }
            .padding(.vertical, 9)

            SettingsRowDivider()

            labeledRow("Default reminder") {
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
        }
    }

    // MARK: - Menu Bar & System

    private var menuBarAndSystemSection: some View {
        SettingsSectionGroup(title: "Menu Bar & System") {
            HStack(spacing: 10) {
                Text("Menu bar title")
                    .font(.system(size: 12.5))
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
                .frame(width: 148)
            }
            .padding(.vertical, 9)

            if state.preferences.menuBarTitleMode.isCountdownEnabled {
                SettingsRowDivider()

                labeledRow("Lookahead window") {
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
                    if !show {
                        state.preferences.dockMenuBarMode = .dockAndMenuBar
                    }
                    notifyPreferencesChanged()
                }
            )) {
                Text("Show menu bar icon")
                    .font(.system(size: 12.5))
                    .foregroundStyle(theme.textPrimary.color)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .padding(.vertical, 10)

            SettingsRowDivider()

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Text("Dock & Menu Bar")
                        .font(.system(size: 12.5))
                        .foregroundStyle(theme.textPrimary.color)
                    Spacer()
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
                    .frame(width: 224)
                    .disabled(!state.preferences.showMenuBarIcon)
                }

                if !state.preferences.showMenuBarIcon {
                    Text("Dock icon stays visible while the menu bar icon is turned off.")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.textMuted.color)
                }
            }
            .padding(.vertical, 9)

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
                    .font(.system(size: 12.5))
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
        .padding(.vertical, 10)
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
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(theme.bgElevated.color)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(theme.borderSubtle.color, lineWidth: 1)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            state.preferences.menuBarTitleMode.isCountdownEnabled
                ? "Menu bar preview: calendar icon and 12 minute countdown"
                : "Menu bar preview: calendar icon only"
        )
        .accessibilityIdentifier(TaktAccessibilityID.Settings.menuBarPreview)
        .animation(
            MotionSpec.animation(MotionSpec.hoverFade, reduceMotion: reduceMotion),
            value: state.preferences.menuBarTitleMode.isCountdownEnabled
        )
    }

    private func labeledRow<Control: View>(
        _ label: String,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 12.5))
                .foregroundStyle(theme.textPrimary.color)
            Spacer()
            control()
        }
        .padding(.vertical, 9)
    }

    private func formatHour(_ hour: Int) -> String {
        if state.preferences.timeFormat.uses24HourTime() {
            return String(format: "%02d:00", hour)
        }
        let period = hour < 12 ? "AM" : "PM"
        let displayHour = hour % 12 == 0 ? 12 : hour % 12
        return "\(displayHour) \(period)"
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

// MARK: - Appearance Settings Tab

/// `Settings → Appearance`: 4×2 theme picker, grid display controls, panel reset, and day-header weather.
struct AppearanceSettingsTab: View {
    @Bindable var state: CalendarAppState
    weak var actionDelegate: (any CalendarUIActionDelegate)?

    @Environment(\.taktTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var savedToastMessage: String?
    @State private var savedToastTask: Task<Void, Never>?

    @State private var cityQuery = ""
    @State private var cityResults: [WeatherCityResult] = []
    @State private var isSearchingCities = false
    @State private var hasCompletedCitySearch = false
    @State private var citySearchTask: Task<Void, Never>?

    private let themeColumns = Array(
        repeating: GridItem(.flexible(minimum: 84), spacing: 10),
        count: 4
    )

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 24) {
                themeSection
                displayAndGridSection
                weatherSection
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
        }
        .scrollContentBackground(.hidden)
        .tint(theme.accentPrimary.color)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.bgCanvas.color)
        .onDisappear {
            savedToastTask?.cancel()
            savedToastTask = nil
            citySearchTask?.cancel()
            citySearchTask = nil
        }
        .overlay(alignment: .topTrailing) {
            if let savedToastMessage {
                SettingsToastPill(message: savedToastMessage)
                    .padding(.top, 12)
                    .padding(.trailing, 24)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                    .accessibilityIdentifier(TaktAccessibilityID.Settings.savedToast)
            }
        }
    }

    // MARK: - Theme Picker

    private var themeSection: some View {
        SettingsSectionGroup(title: "Theme") {
            LazyVGrid(columns: themeColumns, alignment: .leading, spacing: 10) {
                ForEach(ThemePreset.allCases) { preset in
                    ThemeSwatchCard(
                        preset: preset,
                        isSelected: state.preferences.themePreset == preset,
                        onSelect: { selectPreset(preset) }
                    )
                }
            }
            .padding(.top, 2)
            .padding(.bottom, 12)

            SettingsRowDivider()

            Toggle(isOn: binding(
                get: { state.preferences.matchSystemAppearance },
                set: { newValue in
                    state.preferences.matchSystemAppearance = newValue
                    notifyPreferencesChanged()
                }
            )) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Match macOS Light/Dark")
                        .font(.system(size: 12.5))
                        .foregroundStyle(theme.textPrimary.color)
                    Text("Switches between Takt Light and your last dark preset.")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.textMuted.color)
                }
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .padding(.vertical, 10)

            SettingsRowDivider()

            Toggle(isOn: binding(
                get: { state.preferences.useOriginalGoogleColors },
                set: { newValue in
                    state.preferences.useOriginalGoogleColors = newValue
                    notifyPreferencesChanged()
                }
            )) {
                Text("Use original Google colors")
                    .font(.system(size: 12.5))
                    .foregroundStyle(theme.textPrimary.color)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .padding(.vertical, 10)
        }
    }

    // MARK: - Display & Grid

    private var displayAndGridSection: some View {
        SettingsSectionGroup(title: "Display & Grid") {
            HStack(spacing: 10) {
                Text("Grid density")
                    .font(.system(size: 12.5))
                    .foregroundStyle(theme.textPrimary.color)
                Spacer()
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
            .padding(.vertical, 9)

            SettingsRowDivider()

            HStack(spacing: 10) {
                Text("Grid line contrast")
                    .font(.system(size: 12.5))
                    .foregroundStyle(theme.textPrimary.color)
                Spacer()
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
            .padding(.vertical, 9)

            SettingsRowDivider()

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 10) {
                    Text("Event right-edge creation gap")
                        .font(.system(size: 12.5))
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
                            let clamped = TaktPreferences.clampedRightGutterFraction(CGFloat(newValue))
                            state.preferences.eventRightGutterFraction = clamped
                            notifyPreferencesChanged()
                        }
                    ),
                    in: 0.0...0.18,
                    step: 0.01
                )
                .controlSize(.small)

                Text("Keeps a clickable strip on the right side of each day column to create events.")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.textMuted.color)
            }
            .padding(.vertical, 9)

            SettingsRowDivider()

            Toggle(isOn: binding(
                get: { state.preferences.showWeekNumbers },
                set: { newValue in
                    state.preferences.showWeekNumbers = newValue
                    notifyPreferencesChanged()
                }
            )) {
                Text("Show ISO week numbers")
                    .font(.system(size: 12.5))
                    .foregroundStyle(theme.textPrimary.color)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .padding(.vertical, 10)

            SettingsRowDivider()

            Toggle(isOn: binding(
                get: { state.preferences.showWeekendShading },
                set: { newValue in
                    state.preferences.showWeekendShading = newValue
                    notifyPreferencesChanged()
                }
            )) {
                Text("Show weekend shading")
                    .font(.system(size: 12.5))
                    .foregroundStyle(theme.textPrimary.color)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .padding(.vertical, 10)

            SettingsRowDivider()

            Toggle(isOn: binding(
                get: { state.preferences.showDeclinedEvents },
                set: { newValue in
                    state.preferences.showDeclinedEvents = newValue
                    notifyPreferencesChanged()
                }
            )) {
                Text("Show declined events")
                    .font(.system(size: 12.5))
                    .foregroundStyle(theme.textPrimary.color)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .padding(.vertical, 10)

            SettingsRowDivider()

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Panel widths")
                        .font(.system(size: 12.5))
                        .foregroundStyle(theme.textPrimary.color)
                    Text(
                        "Sidebar \(Int(state.preferences.sidebarWidth.rounded())) pt · "
                            + "Inspector \(Int(state.preferences.inspectorWidth.rounded())) pt"
                    )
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
            .padding(.vertical, 9)
        }
    }

    // MARK: - Weather

    private var weatherSection: some View {
        SettingsSectionGroup(title: "Weather") {
            Toggle(isOn: binding(
                get: { state.preferences.showWeatherInHeaders },
                set: { newValue in
                    state.preferences.showWeatherInHeaders = newValue
                    notifyPreferencesChanged()
                }
            )) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Show weather in day headers")
                        .font(.system(size: 12.5))
                        .foregroundStyle(theme.textPrimary.color)
                    Text("Powered by Open-Meteo. Disabled by default with no API key required.")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.textMuted.color)
                }
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .padding(.vertical, 10)

            if state.preferences.showWeatherInHeaders {
                SettingsRowDivider()

                HStack(spacing: 10) {
                    Text("Temperature unit")
                        .font(.system(size: 12.5))
                        .foregroundStyle(theme.textPrimary.color)
                    Spacer()
                    Picker("Temperature unit", selection: binding(
                        get: { state.preferences.weatherUseCelsius },
                        set: { newValue in
                            state.preferences.weatherUseCelsius = newValue
                            notifyPreferencesChanged()
                        }
                    )) {
                        Text("°F").tag(false)
                        Text("°C").tag(true)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 96)
                }
                .padding(.vertical, 9)

                SettingsRowDivider()

                weatherCitySearchRow
            }
        }
    }

    private var weatherCitySearchRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Location")
                        .font(.system(size: 12.5))
                        .foregroundStyle(theme.textPrimary.color)
                    Text(state.preferences.weatherCityName)
                        .font(.system(size: 11))
                        .foregroundStyle(theme.textMuted.color)
                        .lineLimit(1)
                }

                Spacer(minLength: 12)

                HStack(spacing: 6) {
                    Image(taktSymbol: .search)
                        .font(.system(size: 11))
                        .foregroundStyle(theme.textMuted.color)

                    TextField("Search city…", text: $cityQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(theme.textPrimary.color)
                        .onChange(of: cityQuery) { _, newValue in
                            scheduleCitySearch(for: newValue)
                        }

                    if isSearchingCities {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.6)
                            .frame(width: 12, height: 12)
                    } else if !cityQuery.isEmpty {
                        Button {
                            clearCitySearch()
                        } label: {
                            Image(taktSymbol: .clearCircle)
                                .font(.system(size: 11))
                                .foregroundStyle(theme.textMuted.color)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear city search")
                    }
                }
                .padding(.horizontal, 8)
                .frame(width: 210, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(theme.bgElevated.color)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(theme.borderSubtle.color, lineWidth: 1)
                )
            }

            if !cityResults.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(cityResults.enumerated()), id: \.element.id) { index, city in
                        if index > 0 {
                            SettingsRowDivider()
                        }
                        WeatherCityResultRow(city: city) {
                            selectCity(city)
                        }
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(theme.bgElevated.color)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(theme.borderSubtle.color, lineWidth: 1)
                )
            } else if hasCompletedCitySearch && !isSearchingCities
                && cityQuery.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 {
                Text("No matching cities found.")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.textMuted.color)
            }
        }
        .padding(.vertical, 9)
    }

    private func scheduleCitySearch(for query: String) {
        citySearchTask?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else {
            cityResults = []
            isSearchingCities = false
            hasCompletedCitySearch = false
            return
        }
        isSearchingCities = true
        hasCompletedCitySearch = false
        citySearchTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled else { return }
            let results = await TaktWeatherService.shared.searchCities(query: trimmed)
            guard !Task.isCancelled else { return }
            cityResults = results
            isSearchingCities = false
            hasCompletedCitySearch = true
        }
    }

    private func selectCity(_ city: WeatherCityResult) {
        state.preferences.weatherCityName = city.displayName
        state.preferences.weatherLatitude = city.latitude
        state.preferences.weatherLongitude = city.longitude
        clearCitySearch()
        notifyPreferencesChanged()
    }

    private func clearCitySearch() {
        citySearchTask?.cancel()
        citySearchTask = nil
        cityQuery = ""
        cityResults = []
        isSearchingCities = false
        hasCompletedCitySearch = false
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

    private func binding<Value>(
        get: @escaping @Sendable @MainActor () -> Value,
        set: @escaping @Sendable @MainActor (Value) -> Void
    ) -> Binding<Value> {
        Binding(get: get, set: set)
    }
}

private struct WeatherCityResultRow: View {
    let city: WeatherCityResult
    let onSelect: () -> Void

    @Environment(\.taktTheme) private var theme
    @State private var isHovered = false

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 8) {
                Image(systemName: "mappin.and.ellipse")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.textMuted.color)
                Text(city.displayName)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.textPrimary.color)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(isHovered ? theme.bgHover.color : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Diagnostics Settings Tab

/// `Settings → Diagnostics`: redacted debug logs, local cloud cache reset, and privacy notice.
struct DiagnosticsSettingsTab: View {
    weak var actionDelegate: (any CalendarUIActionDelegate)?

    @Environment(\.taktTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShowingResetCacheConfirmation = false
    @State private var savedToastMessage: String?
    @State private var savedToastTask: Task<Void, Never>?

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 24) {
                SettingsSectionGroup(title: "Troubleshooting") {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Export Redacted Debug Logs")
                                .font(.system(size: 12.5))
                                .foregroundStyle(theme.textPrimary.color)
                            Text("Saves sanitized sync and runtime logs for troubleshooting.")
                                .font(.system(size: 11))
                                .foregroundStyle(theme.textMuted.color)
                        }

                        Spacer(minLength: 8)

                        Button("Export Logs…") {
                            actionDelegate?.exportRedactedDebugLogs()
                            showSavedToast("Logs ready")
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .controlSize(.small)
                        .accessibilityIdentifier(TaktAccessibilityID.Settings.exportLogsButton)
                    }
                    .padding(.vertical, 10)

                    SettingsRowDivider()

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Reset Local Cloud Cache")
                                .font(.system(size: 12.5))
                                .foregroundStyle(theme.textPrimary.color)
                            Text("Clears cached Google events and resyncs. Local calendars stay untouched.")
                                .font(.system(size: 11))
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
                    .padding(.vertical, 10)
                }

                SettingsSectionGroup(title: "Privacy") {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "lock.shield")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(theme.textSecondary.color)
                            .padding(.top, 1)

                        VStack(alignment: .leading, spacing: 3) {
                            Text("Zero telemetry")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(theme.textPrimary.color)
                            Text(
                                "Takt collects no analytics or usage tracking. Exported debug logs "
                                    + "automatically omit OAuth tokens, event titles, notes, and email addresses."
                            )
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.textSecondary.color)
                            .fixedSize(horizontal: false, vertical: true)
                        }

                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(theme.bgElevated.color)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(theme.borderSubtle.color.opacity(0.65), lineWidth: 1)
                    )
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
        }
        .scrollContentBackground(.hidden)
        .tint(theme.accentPrimary.color)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.bgCanvas.color)
        .onDisappear {
            savedToastTask?.cancel()
            savedToastTask = nil
        }
        .overlay(alignment: .topTrailing) {
            if let savedToastMessage {
                SettingsToastPill(message: savedToastMessage)
                    .padding(.top, 12)
                    .padding(.trailing, 24)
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
}

// MARK: - 4×2 Theme Swatch Card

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
                    .frame(maxWidth: .infinity)
                    .frame(height: 60)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(
                                isSelected
                                    ? activeTheme.accentPrimary.color
                                    : (isHovered ? activeTheme.borderStrong.color : activeTheme.borderSubtle.color),
                                lineWidth: isSelected ? 1.5 : 1
                            )
                            .animation(
                                MotionSpec.animation(MotionSpec.hoverFade, reduceMotion: reduceMotion),
                                value: isHovered
                            )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                isSelected ? activeTheme.accentPrimary.color.opacity(0.32) : Color.clear,
                                lineWidth: 2
                            )
                            .scaleEffect(isSelected ? 1.0 : 0.94)
                            .opacity(isSelected ? 1.0 : 0.0)
                            .padding(-2)
                            .animation(
                                MotionSpec.animation(MotionSpec.selectionSpring, reduceMotion: reduceMotion),
                                value: isSelected
                            )
                    )

                Text(preset.displayName)
                    .font(.system(size: 11.5, weight: isSelected ? .medium : .regular))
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
            .frame(width: 24)
            .frame(maxHeight: .infinity)
            .background(previewTheme.bgSidebar.color)

            Rectangle()
                .fill(previewTheme.borderSubtle.color)
                .frame(width: 1)

            ZStack(alignment: .topLeading) {
                previewTheme.bgCanvas.color

                VStack(spacing: 12) {
                    Rectangle().fill(previewTheme.borderGridHour.color).frame(height: 0.75)
                    Rectangle().fill(previewTheme.borderGridHour.color).frame(height: 0.75)
                    Rectangle().fill(previewTheme.borderGridHour.color).frame(height: 0.75)
                }
                .padding(.top, 14)

                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(previewTheme.eventPalette.blue.color.opacity(previewTheme.isDark ? 0.34 : 0.22))
                    .overlay(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 1, style: .continuous)
                            .fill(previewTheme.eventPalette.blue.color)
                            .frame(width: 2)
                    }
                    .frame(width: 32, height: 15)
                    .offset(x: 6, y: 12)

                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(previewTheme.eventPalette.green.color.opacity(previewTheme.isDark ? 0.34 : 0.22))
                    .overlay(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 1, style: .continuous)
                            .fill(previewTheme.eventPalette.green.color)
                            .frame(width: 2)
                    }
                    .frame(width: 28, height: 18)
                    .offset(x: 42, y: 26)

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
