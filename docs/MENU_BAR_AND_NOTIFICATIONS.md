# Menu Bar Companion & Notifications

Unlike menu-bar-only utilities (Itsycal, Dato, MeetingBar) or heavy full-window Electron apps (Notion Calendar), this app provides **both surfaces in one lightweight binary**—and can stay running in the menu bar at ~15–35 MB RAM even when the main window is closed.

---

## 1. Menu Bar Item (`NSStatusItem`)

- **Live Countdown Title (Configurable):**
  - Shows next upcoming event title (truncated cleanly) + `.monospacedDigit()` countdown (e.g., `Standup in 12m` or `Design Review • 4m left`).
  - Optional icon-only mode when no meeting is within the configured lookahead window (e.g., next 2 hours).
  - Updates on a low-power 15–30 second timer (or 1-second only during the final 60 seconds) to avoid waking the CPU unnecessarily.

---

## 2. Menu Bar Popover

Clicking the menu bar item opens an instant `NSPanel` / SwiftUI popover:
- **MVP (Read-Only Upcoming List — per [APP_STRUCTURE.md](./APP_STRUCTURE.md) & [VISUAL_SPEC.md](./VISUAL_SPEC.md)):**
  - Relative-time header (e.g., `Ending in 1 day 5 h 4 min` or `Starting in 12 min`).
  - Upcoming events grouped by day (`Today`, `Tomorrow`, `Sat Jan 2, 2027`) with colored vertical calendar bars, `.monospacedDigit()` start time, and title.
  - Footer actions: `Open Takt` (`Cmd+O`), `Settings…` (`Cmd+,`), `Quit Takt Completely` (`Cmd+Q`).
- **Post-MVP Enhancements *(Milestone 2 — [FUTURE_FEATURES.md](./FUTURE_FEATURES.md))*:**
  - **Next-Up Hero Card Join Button:** One-click **Join Meeting** button for detected Zoom/Meet/Teams/FaceTime links.
  - **Quick Add Input:** Single-line natural-language event creation right from the menu bar.
  - **Global Hotkey:** Configurable shortcut (e.g., `Ctrl+Opt+C`) to toggle the popover from anywhere.

---

## 3. Local Notifications (`UNUserNotificationCenter`)

Because $0 ad-hoc distribution does not use remote APNs, all alerts are scheduled locally from the SQLite cache:
- **Actionable Notification Categories:**
  - **Join Meeting:** Opens the detected video conference URL directly.
  - **Snooze (5m / 10m):** Reschedules a one-off local notification.
  - **Open in Calendar:** Focuses the main window on that event.
- **Smart Deduplication:** If an event is modified or deleted during background sync, pending `UNNotificationRequest` identifiers (`eventID + triggerOffset`) are automatically updated or removed.
- **Respects macOS Focus / Do Not Disturb:** Uses standard `UNNotificationInterruptionLevel.timeSensitive` only when the user opts in for imminent meeting alerts.
