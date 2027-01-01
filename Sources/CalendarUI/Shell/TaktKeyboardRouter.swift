import AppKit
import Foundation
import SwiftUI

/// Platform-agnostic keyboard input snapshot for deterministic shortcut routing and unit tests.
public struct TaktKeyEvent: Hashable, Sendable {
    public let key: String
    public let keyCode: UInt16
    public let command: Bool
    public let option: Bool
    public let shift: Bool
    public let control: Bool

    public init(
        key: String,
        keyCode: UInt16 = 0,
        command: Bool = false,
        option: Bool = false,
        shift: Bool = false,
        control: Bool = false
    ) {
        self.key = key
        self.keyCode = keyCode
        self.command = command
        self.option = option
        self.shift = shift
        self.control = control
    }

    public init(nsEvent: NSEvent) {
        let flags = nsEvent.modifierFlags.intersection(.deviceIndependentFlagsMask)
        self.init(
            key: nsEvent.charactersIgnoringModifiers ?? "",
            keyCode: nsEvent.keyCode,
            command: flags.contains(.command),
            option: flags.contains(.option),
            shift: flags.contains(.shift),
            control: flags.contains(.control)
        )
    }

    public var hasNoModifiersExceptShift: Bool {
        !command && !option && !control
    }
}

/// High-level semantic actions dispatched by `TaktKeyboardRouter` (`KEYBOARD_AND_COMMANDS.md` §1 & §4).
public enum TaktKeyAction: Equatable, Sendable {
    case selectView(CalendarViewMode)
    case jumpToToday
    case stepPeriod(Int)
    case slideDays(Int)
    case createEvent
    case editSelectedEvent
    case toggleQuickLook
    case deleteSelectedEvent
    case toggleSidebar
    case toggleInspector
    case syncNow
    case openSettings
    case escape
}

/// Strict `Esc` focus stack resolution (`KEYBOARD_AND_COMMANDS.md` §4).
public enum TaktEscapeOutcome: Equatable, Sendable {
    case cancelDragOrInlineEdit
    case dismissEditorOrDraft
    case deselectEvent
    case focusGrid
}

/// Pure, testable keyboard shortcut router implementing all MVP shortcuts.
public enum TaktKeyboardRouter {
    // macOS virtual key codes
    public static let keyCodeReturn: UInt16 = 36
    public static let keyCodeEnter: UInt16 = 76
    public static let keyCodeSpace: UInt16 = 49
    public static let keyCodeDelete: UInt16 = 51
    public static let keyCodeForwardDelete: UInt16 = 117
    public static let keyCodeEscape: UInt16 = 53
    public static let keyCodeLeftArrow: UInt16 = 123
    public static let keyCodeRightArrow: UInt16 = 124

    /// Resolves a key event to a `TaktKeyAction`, or `nil` if unhandled.
    /// When `isTextInputFocused` is `true`, single-key shortcuts are suppressed while `Esc`
    /// and global `Cmd` shortcuts remain active.
    public static func resolve(
        event: TaktKeyEvent,
        isTextInputFocused: Bool = false,
        isInspectorVisible: Bool = false,
        hasSelectedEvent: Bool = false
    ) -> TaktKeyAction? {
        let lower = event.key.lowercased()

        // Escape is always handled regardless of text focus.
        if event.keyCode == keyCodeEscape || event.key == "\u{1B}" {
            return .escape
        }

        // Command shortcuts
        if event.command && !event.control {
            if !event.option && !event.shift {
                switch lower {
                case "n": return .createEvent
                case "\\": return .toggleSidebar
                case "r": return .syncNow
                case ",": return .openSettings
                default: break
                }
            } else if event.option && !event.shift {
                switch lower {
                case "s": return .toggleSidebar
                case "i": return .toggleInspector
                default: break
                }
            }
            return nil
        }

        // Suppress single-key shortcuts while typing inside a text field/editor.
        guard !isTextInputFocused else { return nil }
        guard event.hasNoModifiersExceptShift else { return nil }

        // Arrow navigation
        if event.keyCode == keyCodeLeftArrow {
            return event.shift ? .slideDays(-1) : .stepPeriod(-1)
        }
        if event.keyCode == keyCodeRightArrow {
            return event.shift ? .slideDays(1) : .stepPeriod(1)
        }

        // Non-character action keys
        if !event.shift {
            if event.keyCode == keyCodeReturn || event.keyCode == keyCodeEnter {
                return hasSelectedEvent ? .editSelectedEvent : nil
            }
            if event.keyCode == keyCodeSpace || event.key == " " {
                return (!isInspectorVisible && hasSelectedEvent) ? .toggleQuickLook : nil
            }
            if event.keyCode == keyCodeDelete || event.keyCode == keyCodeForwardDelete {
                return hasSelectedEvent ? .deleteSelectedEvent : nil
            }
        }

        // Character shortcuts (single-key navigation, views, pane toggles)
        if !event.shift || lower == "[" || lower == "]" {
            switch lower {
            case "t": return .jumpToToday
            case "d", "1": return .selectView(.day)
            case "w": return .selectView(.week)
            case "2", "3", "4", "5", "6", "7", "8", "9":
                if let count = Int(lower) {
                    return .selectView(.customDays(count))
                }
            case "m": return .selectView(.month)
            case "a": return .selectView(.agenda)
            case "c": return .createEvent
            case "[": return .toggleSidebar
            case "]": return .toggleInspector
            default: break
            }
        }

        return nil
    }

    /// Evaluates the strict 4-step `Esc` focus stack:
    /// 1. Cancel active drag/resize or inline edit
    /// 2. Dismiss floating Event Popover / active draft
    /// 3. Deselect currently selected event
    /// 4. Return focus to the main time grid
    public static func resolveEscape(
        hasActiveDragOrInlineEdit: Bool,
        hasFloatingEditorOrDraft: Bool,
        hasSelectedEvent: Bool
    ) -> TaktEscapeOutcome {
        if hasActiveDragOrInlineEdit {
            return .cancelDragOrInlineEdit
        }
        if hasFloatingEditorOrDraft {
            return .dismissEditorOrDraft
        }
        if hasSelectedEvent {
            return .deselectEvent
        }
        return .focusGrid
    }
}

/// Lightweight AppKit local key-event monitor bridging hardware shortcuts into SwiftUI.
struct TaktKeyboardMonitorView: NSViewRepresentable {
    let isTextInputFocused: () -> Bool
    let handleEvent: (TaktKeyEvent) -> Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(isTextInputFocused: isTextInputFocused, handleEvent: handleEvent)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.startMonitoring()
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.isTextInputFocused = isTextInputFocused
        context.coordinator.handleEvent = handleEvent
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.stopMonitoring()
    }

    @MainActor
    final class Coordinator {
        var isTextInputFocused: () -> Bool
        var handleEvent: (TaktKeyEvent) -> Bool
        private var monitor: Any?

        init(
            isTextInputFocused: @escaping () -> Bool,
            handleEvent: @escaping (TaktKeyEvent) -> Bool
        ) {
            self.isTextInputFocused = isTextInputFocused
            self.handleEvent = handleEvent
        }

        func startMonitoring() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self else { return event }
                let textFocused = self.isTextInputFocused() || Self.isFirstResponderTextInput(in: event.window)
                let keyEvent = TaktKeyEvent(nsEvent: event)
                // Only route if text isn't focused, or if it's Esc / Command shortcut.
                if textFocused && keyEvent.keyCode != TaktKeyboardRouter.keyCodeEscape && !keyEvent.command {
                    return event
                }
                return self.handleEvent(keyEvent) ? nil : event
            }
        }

        func stopMonitoring() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        private static func isFirstResponderTextInput(in window: NSWindow?) -> Bool {
            guard let responder = window?.firstResponder else { return false }
            return responder is NSText || responder is NSTextView || responder is NSTextField
        }
    }
}
