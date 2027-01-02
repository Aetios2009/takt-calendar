import AppKit
import CalendarCore
import SwiftUI

/// Native `NSVisualEffectView(.popover)` backdrop for macOS popover surfaces.
struct TaktPopoverVisualEffectBackground: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    init(
        material: NSVisualEffectView.Material = .popover,
        blendingMode: NSVisualEffectView.BlendingMode = .withinWindow
    ) {
        self.material = material
        self.blendingMode = blendingMode
    }

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = .active
    }
}

/// Strictly read-only Milestone 1 Menu Bar Popover (`VISUAL_SPEC.md` §10).
///
/// Layout (`320 pt` wide × max `440 pt` tall):
/// - `38 pt` relative-time header (`Starting in 12 min`, `Design Review · 4m left`, or `No upcoming events`).
/// - Grouped upcoming list (`Today`, `Tomorrow`, `Sat Jan 2, 2027`) with colored bar, time / `All-day`, title.
/// - `36 pt` footer: `Open Takt`, `Settings…`, `Quit Takt Completely`.
public struct TaktMenuBarPopoverView: View {
    @Bindable private var state: CalendarAppState
    @Environment(\.taktTheme) private var envTheme
    private let overrideTheme: TaktTheme?
    private let now: Date
    private let horizonDays: Int
    private let onOpenMainWindow: () -> Void
    private let onOpenSettings: () -> Void
    private let onQuit: () -> Void
    private let onSelectEvent: ((EventOccurrence) -> Void)?
    private let onOpenMeetingURL: ((URL) -> Void)?

    @State private var hoveredOccurrenceID: String?
    @State private var copiedOccurrenceID: String?

    public init(
        state: CalendarAppState,
        theme: TaktTheme? = nil,
        now: Date = Date(),
        horizonDays: Int = 7,
        onOpenMainWindow: @escaping () -> Void = {},
        onOpenSettings: @escaping () -> Void = {},
        onQuit: @escaping () -> Void = {},
        onSelectEvent: ((EventOccurrence) -> Void)? = nil,
        onOpenMeetingURL: ((URL) -> Void)? = nil
    ) {
        self.state = state
        self.overrideTheme = theme
        self.now = now
        self.horizonDays = horizonDays
        self.onOpenMainWindow = onOpenMainWindow
        self.onOpenSettings = onOpenSettings
        self.onQuit = onQuit
        self.onSelectEvent = onSelectEvent
        self.onOpenMeetingURL = onOpenMeetingURL
    }

    private var theme: TaktTheme {
        overrideTheme ?? state.resolvedTheme
    }

    private var header: MenuBarPopoverHeader {
        TaktMenuBarFormatter.popoverHeader(
            occurrences: state.occurrences,
            now: now,
            visibleCalendarIDs: state.visibleCalendarIDs
        )
    }

    private var daySections: [MenuBarDaySection] {
        TaktMenuBarFormatter.upcomingDaySections(
            occurrences: state.occurrences,
            now: now,
            visibleCalendarIDs: state.visibleCalendarIDs,
            horizonDays: horizonDays
        )
    }

    private var heroOccurrence: (occurrence: EventOccurrence, isLive: Bool)? {
        let eligible = state.occurrences.filter { occ in
            let event = occ.masterEvent
            guard event.status != .cancelled, !event.isAllDay, event.eventType != .workingLocation else {
                return false
            }
            guard state.visibleCalendarIDs.contains(event.calendarID) else { return false }
            return occ.occurrenceEnd > now
        }
        if let live = eligible
            .filter({ $0.occurrenceStart <= now })
            .sorted(by: { $0.occurrenceEnd < $1.occurrenceEnd })
            .first {
            return (live, true)
        }
        if let soon = eligible
            .filter({ $0.occurrenceStart > now && $0.occurrenceStart.timeIntervalSince(now) <= 300 })
            .sorted(by: { $0.occurrenceStart < $1.occurrenceStart })
            .first {
            return (soon, false)
        }
        return nil
    }

    public var body: some View {
        let currentTheme = theme
        VStack(spacing: 0) {
            headerBar(theme: currentTheme)
            if let hero = heroOccurrence {
                activeMeetingHeroCard(occurrence: hero.occurrence, isLive: hero.isLive, theme: currentTheme)
            }
            hairlineDivider(theme: currentTheme)
            upcomingList(theme: currentTheme)
            hairlineDivider(theme: currentTheme)
            footerBar(theme: currentTheme)
        }
        .frame(width: TaktMetrics.menuBarPopoverWidth)
        .frame(maxHeight: TaktMetrics.menuBarPopoverMaxHeight)
        .background {
            ZStack {
                TaktPopoverVisualEffectBackground()
                currentTheme.bgSidebar.color.opacity(0.92)
            }
        }
        .taktTheme(currentTheme)
        .preferredColorScheme(currentTheme.colorScheme)
    }

    private func headerBar(theme: TaktTheme) -> some View {
        let summary = header
        return HStack(spacing: 8) {
            if !summary.isEmpty {
                Circle()
                    .fill(summary.isOngoing ? theme.nowLine.color : theme.textMuted.color)
                    .frame(width: 6, height: 6)
            }
            Text(summary.title)
                .font(.system(size: 12.5, weight: summary.isEmpty ? .medium : .semibold).monospacedDigit())
                .foregroundStyle(summary.isEmpty ? theme.textMuted.color : theme.textPrimary.color)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .frame(height: 38)
    }

    private func activeMeetingHeroCard(
        occurrence: EventOccurrence,
        isLive: Bool,
        theme: TaktTheme
    ) -> some View {
        let event = occurrence.masterEvent
        let meetingURL = event.meetingURL
            ?? MeetingLinkExtractor.extractURL(location: event.location, notes: event.notes)
        let total = max(1, occurrence.occurrenceEnd.timeIntervalSince(occurrence.occurrenceStart))
        let elapsed = max(0, min(total, now.timeIntervalSince(occurrence.occurrenceStart)))
        let progress = elapsed / total
        let remainingText = TaktMenuBarFormatter.compactDuration(
            seconds: max(1, occurrence.occurrenceEnd.timeIntervalSince(now))
        )
        let untilStartText = TaktMenuBarFormatter.compactDuration(
            seconds: max(1, occurrence.occurrenceStart.timeIntervalSince(now))
        )
        let ctaForeground: Color = theme.accent.contrastRatio(with: .white) >= 3.2
            ? TaktColor.white.color
            : theme.todayText.color

        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(isLive ? "In progress" : "Starting soon")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(isLive ? theme.nowLine.color : theme.textSecondary.color)
                        Text("·")
                            .font(.system(size: 11))
                            .foregroundStyle(theme.textMuted.color)
                        Text(isLive ? "\(remainingText) left" : "in \(untilStartText)")
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(theme.textMuted.color)
                    }
                    Text(TaktMenuBarFormatter.sanitizedTitle(event.title))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(theme.textPrimary.color)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer(minLength: 4)

                if let url = meetingURL {
                    Button {
                        if let onOpenMeetingURL {
                            onOpenMeetingURL(url)
                        } else {
                            NSWorkspace.shared.open(url)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "video.fill")
                                .font(.system(size: 9.5))
                            Text("Join")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(ctaForeground)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background(theme.accent.color)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help(EventEditorLogic.meetingJoinLabel(for: url))
                }
            }

            if isLive {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule(style: .continuous)
                            .fill(theme.borderSubtle.color.opacity(0.55))
                        Capsule(style: .continuous)
                            .fill(theme.nowLine.color)
                            .frame(width: max(4, proxy.size.width * progress))
                    }
                }
                .frame(height: 3)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(theme.bgElevated.color.opacity(0.75))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(theme.borderSubtle.color.opacity(0.55), lineWidth: TaktMetrics.hairlineWidth())
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private func upcomingList(theme: TaktTheme) -> some View {
        let sections = daySections
        if sections.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "calendar.badge.checkmark")
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(theme.textMuted.color.opacity(0.85))
                Text("All clear")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(theme.textPrimary.color)
                Text("No upcoming events for the next \(horizonDays) days.")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.textMuted.color)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity)
            .frame(height: 118)
        } else {
            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(sections) { section in
                        daySectionView(section, theme: theme)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
            }
            .frame(maxHeight: TaktMetrics.menuBarPopoverMaxHeight - 38 - 36 - 2)
        }
    }

    private func daySectionView(_ section: MenuBarDaySection, theme: TaktTheme) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(section.title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(theme.textMuted.color)
                .padding(.horizontal, 6)
                .padding(.top, 8)
                .padding(.bottom, 3)

            ForEach(section.occurrences) { occurrence in
                eventRow(occurrence, theme: theme)
            }
        }
    }

    private func eventRow(_ occurrence: EventOccurrence, theme: TaktTheme) -> some View {
        let event = occurrence.masterEvent
        let accentColor = state.color(for: event).color
        let timeText = TaktMenuBarFormatter.formatRowTime(
            occurrence: occurrence,
            uses24HourTime: state.effectiveUses24HourTime
        )
        let isHovered = hoveredOccurrenceID == occurrence.id
        let isPast = occurrence.occurrenceEnd <= now
        let meetingURL = event.meetingURL
            ?? MeetingLinkExtractor.extractURL(location: event.location, notes: event.notes)
        let isCopied = copiedOccurrenceID == occurrence.id

        return HStack(spacing: 4) {
            Button {
                onSelectEvent?(occurrence)
            } label: {
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(accentColor)
                        .frame(width: 3, height: 18)

                    Text(timeText)
                        .font(.system(size: 11, weight: .regular).monospacedDigit())
                        .foregroundStyle(theme.textSecondary.color)
                        .frame(width: 58, alignment: .leading)
                        .lineLimit(1)

                    Text(TaktMenuBarFormatter.sanitizedTitle(event.title))
                        .font(.system(size: 12.5, weight: .regular))
                        .foregroundStyle(theme.textPrimary.color)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isHovered, let url = meetingURL {
                Button {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(url.absoluteString, forType: .string)
                    copiedOccurrenceID = occurrence.id
                    let occID = occurrence.id
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        guard !Task.isCancelled else { return }
                        if copiedOccurrenceID == occID {
                            copiedOccurrenceID = nil
                        }
                    }
                } label: {
                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(isCopied ? theme.rsvpAccepted.color : theme.textSecondary.color)
                        .frame(width: 22, height: 22)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(theme.bgElevated.color.opacity(0.9))
                        )
                }
                .buttonStyle(.plain)
                .help("Copy meeting link")
            }
        }
        .padding(.horizontal, 6)
        .frame(minHeight: 32)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isHovered ? theme.bgHover.color : Color.clear)
        )
        .opacity(isPast ? 0.45 : 1.0)
        .onHover { hovering in
            if hovering {
                hoveredOccurrenceID = occurrence.id
            } else if hoveredOccurrenceID == occurrence.id {
                hoveredOccurrenceID = nil
            }
        }
    }

    private func footerBar(theme: TaktTheme) -> some View {
        HStack(spacing: 4) {
            footerButton("Open Takt", theme: theme, action: onOpenMainWindow)
            footerButton("Settings…", theme: theme, action: onOpenSettings)
            Spacer(minLength: 2)
            footerButton("Quit Takt Completely", theme: theme, action: onQuit)
        }
        .padding(.horizontal, 8)
        .frame(height: 36)
    }

    private func footerButton(
        _ title: String,
        theme: TaktTheme,
        action: @escaping () -> Void
    ) -> some View {
        FooterActionButton(title: title, theme: theme, action: action)
    }

    private func hairlineDivider(theme: TaktTheme) -> some View {
        Rectangle()
            .fill(theme.borderSubtle.color.opacity(0.55))
            .frame(height: TaktMetrics.hairlineWidth())
    }
}

private struct FooterActionButton: View {
    let title: String
    let theme: TaktTheme
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(isHovered ? theme.textPrimary.color : theme.textMuted.color)
                .lineLimit(1)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isHovered ? theme.bgHover.color : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
