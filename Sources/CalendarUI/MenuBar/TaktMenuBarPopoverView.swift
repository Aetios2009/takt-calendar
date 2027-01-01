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

    @State private var hoveredOccurrenceID: String?

    public init(
        state: CalendarAppState,
        theme: TaktTheme? = nil,
        now: Date = Date(),
        horizonDays: Int = 7,
        onOpenMainWindow: @escaping () -> Void = {},
        onOpenSettings: @escaping () -> Void = {},
        onQuit: @escaping () -> Void = {},
        onSelectEvent: ((EventOccurrence) -> Void)? = nil
    ) {
        self.state = state
        self.overrideTheme = theme
        self.now = now
        self.horizonDays = horizonDays
        self.onOpenMainWindow = onOpenMainWindow
        self.onOpenSettings = onOpenSettings
        self.onQuit = onQuit
        self.onSelectEvent = onSelectEvent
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

    public var body: some View {
        let currentTheme = theme
        VStack(spacing: 0) {
            headerBar(theme: currentTheme)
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
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(currentTheme.borderStrong.color, lineWidth: 1)
        )
        .taktTheme(currentTheme)
        .preferredColorScheme(currentTheme.colorScheme)
    }

    private func headerBar(theme: TaktTheme) -> some View {
        let summary = header
        return HStack(spacing: 8) {
            if !summary.isEmpty {
                Circle()
                    .fill(summary.isOngoing ? theme.nowLine.color : theme.accentPrimary.color)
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

    @ViewBuilder
    private func upcomingList(theme: TaktTheme) -> some View {
        let sections = daySections
        if sections.isEmpty {
            VStack {
                Text(TaktMenuBarFormatter.emptyStateText)
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(theme.textMuted.color)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 88)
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
                .font(.system(size: 10.5, weight: .semibold))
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

        return Button {
            onSelectEvent?(occurrence)
        } label: {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(accentColor)
                    .frame(width: 3, height: 18)

                Text(timeText)
                    .font(.system(size: 11.5, weight: .regular).monospacedDigit())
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
            .padding(.horizontal, 6)
            .frame(minHeight: 32)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isHovered ? theme.bgHover.color : Color.clear)
            )
            .contentShape(Rectangle())
            .opacity(isPast ? 0.45 : 1.0)
        }
        .buttonStyle(.plain)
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
            .fill(theme.borderSubtle.color)
            .frame(height: 1)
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
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(isHovered ? theme.textPrimary.color : theme.textSecondary.color)
                .lineLimit(1)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isHovered ? theme.bgHover.color : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
