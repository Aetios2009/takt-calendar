import AppKit
import CalendarCore
import Foundation

/// Actions emitted when the user selects an item from an Event Card right-click context menu.
@MainActor
public struct TaktEventContextMenuHandlers {
    public var onJoinMeeting: ((URL) -> Void)?
    public var onCopyLink: ((URL) -> Void)?
    public var onUpdateRSVP: ((TaktGridEventItem, AttendeeResponseStatus) -> Void)?
    public var onDuplicate: ((TaktGridEventItem) -> Void)?
    public var onMoveToCalendar: ((TaktGridEventItem, UUID) -> Void)?
    public var onSetColor: ((TaktGridEventItem, String?) -> Void)?
    public var onExportICS: ((TaktGridEventItem) -> Void)?
    public var onDelete: ((TaktGridEventItem) -> Void)?

    public init(
        onJoinMeeting: ((URL) -> Void)? = nil,
        onCopyLink: ((URL) -> Void)? = nil,
        onUpdateRSVP: ((TaktGridEventItem, AttendeeResponseStatus) -> Void)? = nil,
        onDuplicate: ((TaktGridEventItem) -> Void)? = nil,
        onMoveToCalendar: ((TaktGridEventItem, UUID) -> Void)? = nil,
        onSetColor: ((TaktGridEventItem, String?) -> Void)? = nil,
        onExportICS: ((TaktGridEventItem) -> Void)? = nil,
        onDelete: ((TaktGridEventItem) -> Void)? = nil
    ) {
        self.onJoinMeeting = onJoinMeeting
        self.onCopyLink = onCopyLink
        self.onUpdateRSVP = onUpdateRSVP
        self.onDuplicate = onDuplicate
        self.onMoveToCalendar = onMoveToCalendar
        self.onSetColor = onSetColor
        self.onExportICS = onExportICS
        self.onDelete = onDelete
    }

    /// Creates handlers wired straight to a `CalendarUIActionDelegate`.
    public static func delegating(
        to delegate: (any CalendarUIActionDelegate)?
    ) -> TaktEventContextMenuHandlers {
        TaktEventContextMenuHandlers(
            onJoinMeeting: { url in
                delegate?.openMeetingURL(url)
            },
            onCopyLink: { url in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.absoluteString, forType: .string)
            },
            onUpdateRSVP: { item, status in
                delegate?.updateEventRSVP(eventID: item.masterEventID, status: status)
            },
            onDuplicate: { item in
                delegate?.duplicateEvent(eventID: item.masterEventID, startDate: nil, endDate: nil)
            },
            onMoveToCalendar: { item, targetCalendarID in
                delegate?.moveEventToCalendar(eventID: item.masterEventID, targetCalendarID: targetCalendarID)
            },
            onSetColor: { item, colorID in
                delegate?.setEventColor(eventID: item.masterEventID, colorID: colorID)
            },
            onExportICS: { item in
                delegate?.exportEventICS(eventID: item.masterEventID)
            },
            onDelete: { item in
                delegate?.deleteEvent(
                    eventID: item.masterEventID,
                    recurrenceScope: .this,
                    sendUpdates: .none
                )
            }
        )
    }
}

/// Builds the native `NSMenu` for Event Cards (`VISUAL_SPEC.md` §8.4).
@MainActor
public enum TaktEventContextMenuBuilder {
    public static func buildMenu(
        for event: TaktGridEventItem,
        availableCalendars: [CalendarSource],
        theme: TaktTheme,
        handlers: TaktEventContextMenuHandlers
    ) -> NSMenu {
        let menu = NSMenu(title: event.title)
        var addedLinkSection = false

        // 1. Join Meeting (omitted for cancelled events)
        if let meetingURL = event.meetingURL {
            if event.status != .cancelled {
                let joinItem = makeActionItem(title: "Join Meeting", systemImage: "video.fill") {
                    handlers.onJoinMeeting?(meetingURL)
                }
                menu.addItem(joinItem)
            }

            // 2a. Copy Meeting Link
            let copyMeetingItem = makeActionItem(title: "Copy Meeting Link", systemImage: "doc.on.doc") {
                handlers.onCopyLink?(meetingURL)
            }
            menu.addItem(copyMeetingItem)
            addedLinkSection = true
        } else if let htmlLink = event.htmlLink {
            // 2b. Copy Event Link
            let copyEventItem = makeActionItem(title: "Copy Event Link", systemImage: "link") {
                handlers.onCopyLink?(htmlLink)
            }
            menu.addItem(copyEventItem)
            addedLinkSection = true
        }

        // 3. Separator
        if addedLinkSection {
            menu.addItem(.separator())
        }

        // 4. RSVP (only when `is_self` is an attendee on a writable, non-cancelled event)
        if event.isSelfAttendee && !event.isReadOnly && event.status != .cancelled {
            let rsvpItem = NSMenuItem(title: "RSVP", action: nil, keyEquivalent: "")
            let submenu = NSMenu(title: "RSVP")
            let options: [(String, AttendeeResponseStatus)] = [
                ("Yes", .accepted),
                ("Maybe", .tentative),
                ("No", .declined)
            ]
            for (label, status) in options {
                let item = makeActionItem(title: label) {
                    handlers.onUpdateRSVP?(event, status)
                }
                item.state = event.responseStatus == status ? .on : .off
                submenu.addItem(item)
            }
            rsvpItem.submenu = submenu
            menu.addItem(rsvpItem)
        }

        // 5. Duplicate
        let duplicateItem = makeActionItem(title: "Duplicate", systemImage: "plus.square.on.square") {
            handlers.onDuplicate?(event)
        }
        menu.addItem(duplicateItem)

        // 6. Move to Calendar (or Copy to Calendar for read-only events)
        let targetCalendars = availableCalendars.filter {
            !$0.isReadOnly && !$0.accessRole.isReadOnly && $0.id != event.calendarID
        }
        if !targetCalendars.isEmpty {
            let moveTitle = event.isReadOnly ? "Copy to Calendar" : "Move to Calendar"
            let moveItem = NSMenuItem(title: moveTitle, action: nil, keyEquivalent: "")
            let submenu = NSMenu(title: moveTitle)
            for cal in targetCalendars {
                let item = makeActionItem(title: cal.title) {
                    handlers.onMoveToCalendar?(event, cal.id)
                }
                let swatchColor = theme.resolveColor(googleColorID: cal.colorID, isEvent: false, originalHex: cal.colorHex)
                item.image = makeColorSwatchImage(color: swatchColor.nsColor)
                submenu.addItem(item)
            }
            moveItem.submenu = submenu
            menu.addItem(moveItem)
        }

        // 7. Color (inline default + Google event colors 1–11 — writable, non-cancelled Google events)
        if event.isWritableGoogleEvent && !event.isReadOnly && event.status != .cancelled {
            let colorItem = makeInlineColorSwatchItem(
                for: event,
                availableCalendars: availableCalendars,
                theme: theme,
                menu: menu,
                onSelect: { colorID in
                    handlers.onSetColor?(event, colorID)
                }
            )
            menu.addItem(colorItem)
        }

        // 8. Export .ics…
        let exportItem = makeActionItem(title: "Export .ics…", systemImage: "square.and.arrow.up") {
            handlers.onExportICS?(event)
        }
        menu.addItem(exportItem)

        // 9–10. Delete / Decline & Remove (omitted on read-only calendars)
        if !event.isReadOnly {
            menu.addItem(.separator())
            let isAttendeeOnly = event.isSelfAttendee && !event.isOrganizer
            let deleteTitle = isAttendeeOnly ? "Decline & Remove" : "Delete"
            let deleteItem = makeActionItem(title: deleteTitle, systemImage: "trash") {
                handlers.onDelete?(event)
            }
            menu.addItem(deleteItem)
        }

        return menu
    }

    private static func makeActionItem(
        title: String,
        systemImage: String? = nil,
        handler: @escaping @MainActor () -> Void
    ) -> NSMenuItem {
        let closureTarget = MenuActionTarget(handler: handler)
        let item = NSMenuItem(title: title, action: #selector(MenuActionTarget.invoke), keyEquivalent: "")
        item.target = closureTarget
        item.representedObject = closureTarget
        if let systemImage, let img = NSImage(systemSymbolName: systemImage, accessibilityDescription: title) {
            img.isTemplate = true
            item.image = img
        }
        return item
    }

    private static let googleEventColorOptions: [(id: String, name: String)] = [
        ("1", "Lavender"),
        ("2", "Sage"),
        ("3", "Grape"),
        ("4", "Flamingo"),
        ("5", "Banana"),
        ("6", "Tangerine"),
        ("7", "Peacock"),
        ("8", "Graphite"),
        ("9", "Blueberry"),
        ("10", "Basil"),
        ("11", "Tomato")
    ]

    private static func makeInlineColorSwatchItem(
        for event: TaktGridEventItem,
        availableCalendars: [CalendarSource],
        theme: TaktTheme,
        menu: NSMenu,
        onSelect: @escaping @MainActor (String?) -> Void
    ) -> NSMenuItem {
        let selectedID = event.colorID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let defaultColor: NSColor
        if let cal = availableCalendars.first(where: { $0.id == event.calendarID }) {
            defaultColor = theme.resolveColor(
                googleColorID: cal.colorID,
                isEvent: false,
                originalHex: cal.colorHex
            ).nsColor
        } else {
            defaultColor = theme.eventPalette.blue.nsColor
        }

        var swatches: [EventColorSwatchRowView.Swatch] = [
            .init(
                colorID: nil,
                name: "Calendar default",
                color: defaultColor,
                isSelected: selectedID == nil || selectedID?.isEmpty == true,
                isDefault: true
            )
        ]

        for option in googleEventColorOptions {
            let color = theme.resolveColor(
                googleColorID: option.id,
                isEvent: true,
                originalHex: TaktColorSlot.googleEventHex(for: option.id)
            ).nsColor
            swatches.append(
                .init(
                    colorID: option.id,
                    name: option.name,
                    color: color,
                    isSelected: selectedID == option.id,
                    isDefault: false
                )
            )
        }

        let item = NSMenuItem(title: "Color", action: nil, keyEquivalent: "")
        item.view = EventColorSwatchRowView(
            swatches: swatches,
            ringColor: NSColor.labelColor.withAlphaComponent(0.85),
            menu: menu,
            onSelect: onSelect
        )
        return item
    }

    private static func makeColorSwatchImage(color: NSColor) -> NSImage {
        let size = NSSize(width: 10, height: 10)
        let image = NSImage(size: size, flipped: false) { rect in
            color.setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 2.5, yRadius: 2.5).fill()
            return true
        }
        image.isTemplate = false
        return image
    }
}

@MainActor
private final class MenuActionTarget: NSObject {
    private let handler: @MainActor () -> Void

    init(handler: @escaping @MainActor () -> Void) {
        self.handler = handler
        super.init()
    }

    @objc func invoke() {
        handler()
    }
}

@MainActor
private final class EventColorSwatchRowView: NSView {
    struct Swatch {
        let colorID: String?
        let name: String
        let color: NSColor
        let isSelected: Bool
        let isDefault: Bool
    }

    private static let horizontalInset: CGFloat = 14
    private static let buttonSize: CGFloat = 16
    private static let spacing: CGFloat = 2
    private static let rowHeight: CGFloat = 28

    private let swatches: [Swatch]
    private weak var hostMenu: NSMenu?
    private let onSelect: @MainActor (String?) -> Void

    init(
        swatches: [Swatch],
        ringColor: NSColor,
        menu: NSMenu,
        onSelect: @escaping @MainActor (String?) -> Void
    ) {
        self.swatches = swatches
        self.hostMenu = menu
        self.onSelect = onSelect

        let count = CGFloat(swatches.count)
        let contentWidth = count * Self.buttonSize + max(0, count - 1) * Self.spacing
        let totalWidth = Self.horizontalInset * 2 + contentWidth
        super.init(frame: NSRect(x: 0, y: 0, width: totalWidth, height: Self.rowHeight))

        let y = (Self.rowHeight - Self.buttonSize) * 0.5
        for (index, swatch) in swatches.enumerated() {
            let x = Self.horizontalInset + CGFloat(index) * (Self.buttonSize + Self.spacing)
            let button = ColorSwatchDotButton(
                frame: NSRect(x: x, y: y, width: Self.buttonSize, height: Self.buttonSize),
                swatchColor: swatch.color,
                ringColor: ringColor,
                isSelected: swatch.isSelected,
                isDefault: swatch.isDefault
            )
            button.tag = index
            button.target = self
            button.action = #selector(handleSwatchClick(_:))
            button.toolTip = swatch.name
            button.setAccessibilityLabel(swatch.name)
            addSubview(button)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    @objc private func handleSwatchClick(_ sender: NSButton) {
        let index = sender.tag
        guard swatches.indices.contains(index) else { return }
        onSelect(swatches[index].colorID)
        hostMenu?.cancelTracking()
    }
}

@MainActor
private final class ColorSwatchDotButton: NSButton {
    private let swatchColor: NSColor
    private let ringColor: NSColor
    private let isSelected: Bool
    private let isDefault: Bool
    private var isHovered = false
    private var trackingArea: NSTrackingArea?

    init(
        frame: NSRect,
        swatchColor: NSColor,
        ringColor: NSColor,
        isSelected: Bool,
        isDefault: Bool
    ) {
        self.swatchColor = swatchColor
        self.ringColor = ringColor
        self.isSelected = isSelected
        self.isDefault = isDefault
        super.init(frame: frame)
        isBordered = false
        title = ""
        bezelStyle = .shadowlessSquare
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let center = NSPoint(x: bounds.midX, y: bounds.midY)
        let dotDiameter: CGFloat = isHovered ? 11.5 : 10.5
        let dotRect = NSRect(
            x: center.x - dotDiameter * 0.5,
            y: center.y - dotDiameter * 0.5,
            width: dotDiameter,
            height: dotDiameter
        )

        if isSelected {
            let ringRect = dotRect.insetBy(dx: -2.0, dy: -2.0)
            let ringPath = NSBezierPath(ovalIn: ringRect)
            ringPath.lineWidth = 1.25
            ringColor.setStroke()
            ringPath.stroke()
        } else if isDefault {
            let outlinePath = NSBezierPath(ovalIn: dotRect.insetBy(dx: -0.75, dy: -0.75))
            outlinePath.lineWidth = 0.75
            NSColor.labelColor.withAlphaComponent(0.3).setStroke()
            outlinePath.stroke()
        }

        swatchColor.setFill()
        NSBezierPath(ovalIn: dotRect).fill()
    }
}
