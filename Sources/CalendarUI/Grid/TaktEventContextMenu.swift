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

        // 7. Color (6 theme color slots — writable, non-cancelled Google events)
        if event.isWritableGoogleEvent && !event.isReadOnly && event.status != .cancelled {
            let colorItem = NSMenuItem(title: "Color", action: nil, keyEquivalent: "")
            let submenu = NSMenu(title: "Color")
            for (slot, color) in theme.eventPalette.allSlots {
                let item = makeActionItem(title: slot.displayName) {
                    handlers.onSetColor?(event, slot.googleEventColorID)
                }
                item.image = makeColorSwatchImage(color: color.nsColor)
                if event.colorID == slot.googleEventColorID {
                    item.state = .on
                }
                submenu.addItem(item)
            }
            colorItem.submenu = submenu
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
