# Menu Bar Companion & Notifications

Unlike menu-bar-only utilities (Itsycal, Dato, MeetingBar) or heavy full-window Electron apps (Notion Calendar), this app provides **both surfaces in one lightweight binary**—and can stay running in the menu bar at ~15–35 MB RAM even when the main window is closed.

---

## 1. Menu Bar Item (`NSStatusItem`)

- **Icon + Countdown Default (Configurable):**
  - Shows the `14 × 14 pt` template glyph + next upcoming or active timed event title (truncated cleanly) + `.monospacedDigit()` countdown (e.g., `Standup in 12m` or `Design Review · 4m left`).
  - **Lookahead Threshold:** Defaults to **`1 hour`** (configurable in `Settings → General`: `30 min`, `1 hour`, `2 hours`, or **Icon-only**). Outside the lookahead window, the item collapses cleanly to **icon-only**.
  - **All-Day Events Excluded from Menu Bar Title:** All-Day events (e.g., holidays, out-of-office banners) stay **inside the popover only** so they never occupy the top macOS menu bar all day.
  - Updates on a low-power 30-second timer (or 1-second only during the final 60 seconds, staying at 30 seconds in Low Power Mode) to avoid waking the CPU unnecessarily.

---

## 2. Menu Bar Popover

Clicking the menu bar item opens an instant `NSPanel` / SwiftUI popover:
- **MVP (Read-Only Upcoming List — per [APP_STRUCTURE.md](./APP_STRUCTURE.md) & [VISUAL_SPEC.md](./VISUAL_SPEC.md)):**
  - **Relative-Time Header:** Shows the active or next timed event countdown (e.g., `Starting in 12 min`, `Design Review · 4m left`, or `Ending in 1 day 5 h 4 min`), or `No upcoming events` when no active/upcoming timed event exists.
  - **Grouped Upcoming List:** Upcoming events (including All-Day events) grouped by day (`Today`, `Tomorrow`, `Sat Jan 2, 2027`) with colored vertical calendar bars, `.monospacedDigit()` start time, and title—or a clean `No upcoming events` empty state when nothing is scheduled.
  - **Footer Actions:** `Open Takt` (`Cmd+O`), `Settings…` (`Cmd+,`), `Quit Takt Completely` (`Cmd+Q`).
- **Post-MVP Enhancements *(Milestone 2 — [FUTURE_FEATURES.md](./FUTURE_FEATURES.md))*:**
  - **Next-Up Hero Card Join Button:** One-click **Join Meeting** button for detected Zoom/Meet/Teams/FaceTime links.
  - **Quick Add Input:** Single-line natural-language event creation right from the menu bar.
  - **Global Hotkey:** Configurable shortcut (e.g., `Ctrl+Opt+C`) to toggle the popover from anywhere.

---

## 3. Local Notifications (`UNUserNotificationCenter`)

Because $0 ad-hoc distribution does not use remote APNs, all alerts are scheduled locally from the SQLite cache while Takt is running:

### 3.1 Milestone 1 (MVP) — Standard Local Reminder Banners
- **Event Reminders:** Schedules standard macOS notification banners (`UNUserNotificationCenter`) for upcoming event `Reminders` (e.g., `10 min before` default or user-configured offset in the Event Inspector).
- **Sound & Focus / Do Not Disturb:** Uses the subtle macOS default notification sound (`UNNotificationSound.default`, controlled by macOS System Settings) and standard `.active` interruption level so macOS **Focus / Do Not Disturb** is strictly respected.
- **Smart Deduplication:** Pending `UNNotificationRequest` identifiers (`eventID + triggerOffset`) are automatically updated or removed whenever events are edited, deleted, or disconnected during background sync.
- **Click Action:** Clicking a reminder banner opens/focuses Takt on that event.

### 3.2 Milestone 2 (Post-MVP) — Actionable Meeting Alerts
- **Actionable Notification Categories:**
  - **Join Meeting:** Opens the detected video conference URL directly.
  - **Snooze (5m / 10m):** Reschedules a one-off local notification.
  - **Open in Takt:** Focuses the main window on that event.
- **Opt-In Time-Sensitive Alerts:** Optional user setting to use `UNNotificationInterruptionLevel.timeSensitive` for imminent meeting alerts.
