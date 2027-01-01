# App Structure & Minimal Surfaces (MVP)

This document locks down the exact window, panel, and navigation architecture for the macOS Calendar MVP. It strips away Notion Calendar's web/workspace bloat (proprietary login, AI prompts, scheduling portals, Notion database panels) while preserving its visual craft and core ergonomics.

---

## 1. Design Philosophy: Surfaces, Not Pages

The app has **no web-style routes** and **no proprietary account wall**. Everything lives in **4 native macOS surfaces** plus the standard macOS top menu bar:

1. **Welcome Screen** (First-launch only, compact modal/window)
2. **Main Window** (3-pane Notion Calendar–style workspace)
3. **Menu Bar Popover** (Lightweight upcoming-events dropdown)
4. **Settings Window** (Compact 3-tab `Cmd+,` preferences)

---

## 2. Standard macOS Menu Bar

Native macOS top menu bar (`Takt | File | Edit | View | Window | Help`) handles standard desktop actions cleanly without cluttering the window chrome:
- **App Menu:** About, Settings… (`Cmd+,`), Quit
- **File:** New Event (`Cmd+N`), Import `.ics` Calendar File…, Export `.ics`…
- **Edit:** Undo, Redo, Cut, Copy, Paste, Delete Event
- **View:** Today (`T` or menu), Day / Week / 9-Day (`1`–`9` Days) / Month / Agenda, Toggle Left Sidebar, Toggle Right Inspector
- **Window / Help:** Standard macOS window management

---

## 3. Surface 1: Welcome Screen (First Launch Only)

A clean, minimal first-run screen (shown only when no calendar accounts or local calendars are configured yet):
- **Zero proprietary sign-in:** No app account, no email/password wall, no telemetry.
- **Primary Action — Connect Google Calendar:** OAuth sign-in requesting **only minimal scopes** (`calendar.events`, `calendar.calendarlist.readonly`, `openid`, `userinfo.email`, `userinfo.profile`) for two-way sync. Supports connecting multiple Google accounts and optional BYO Google Cloud OAuth credentials.
- **Secondary Action — Import `.ics` / Start Local:** Allows importing a `.ics` calendar file or starting immediately without a cloud account.
- Once connected or skipped, the Welcome Screen closes and future launches open straight into the Main Window.

---

## 4. Surface 2: Main Window (3-Pane Shell)

Mirrors Notion Calendar's clean dark-first layout, minus the bloat:

### Top Window Bar
- **Left:** Sidebar toggle icon (`[`), New Event (`+`) icon, Month + Year + subtle Week pill (`December 2026  W53`).
- **Right:** Compact View selector dropdown (`Week ▾` → `Day`, `Week`, `9 Days`, `Month`, `Agenda`; dynamically displays `N Days` when `2`–`8` is active), `Today` button, `<` `>` navigation arrows, Right Inspector toggle icon (`]`).
- *Note:* Connected account identity lives in the Left Sidebar (`GOOGLE`, `LOCAL`) and `Settings → Accounts` to keep the Top Bar minimal.
- *Excluded from MVP:* `Cmd+K` command palette, `Cmd+F` search bar, `Cmd+G` date jump, AI prompts, natural-language parser bar (see [FUTURE_FEATURES.md](./FUTURE_FEATURES.md)).

### Left Sidebar (Collapsible)
- **Mini-Month Navigator:** Compact month grid with highlighted today pill and selected-date ring.
- **Accounts & Calendars Tree:** Grouped by connected Google account (`GOOGLE`) plus local/imported `.ics` calendars (`LOCAL`), with color checkboxes and `+ Add calendar account`.
- *Excluded from MVP:* Bottom World Clock, Calendar Set presets, `Scheduling`, `Meet with...`, `Add Notion database`, `Notion` section (see [FUTURE_FEATURES.md](./FUTURE_FEATURES.md)).

### Center Canvas
- **Day & Multi-Day Grid (`Day`, `Week`, `2–9 Days`):**
  - Left primary timezone gutter (`PST`; secondary timezone columns deferred to Post-MVP), pinned during horizontal panning.
  - Day column headers (`Mon 28` … `Sun 3`, today badge highlighted): single-click selects date, double-click drills into Day view (`D`).
  - Collapsible All-Day / Multi-Day event strip at top.
  - 60Hz AppKit `TimeGridView` (`1`–`9` columns via `D`, `W`, or `1`–`9`) with continuous 1:1 two-finger horizontal trackpad panning (with vertical scroll axis-lock and snap-to-day deceleration), hourly hairlines, event blocks, and live red current-time line + badge.
- **Month (`M`) & Agenda (`A`) Views:** Swap cleanly inside the same Center Canvas, keeping the Left Sidebar and Right Inspector intact. See [VISUAL_SPEC.md](./VISUAL_SPEC.md) for full Month, 2–9 Day, and Agenda geometry.

### Event Editing: Hybrid Right-Hand Inspector + Floating Popover
Matches Notion Calendar's exact dual behavior:
- **When Right Inspector is OPEN:** Clicking or creating an event selects and edits it directly in the docked `280 pt` Right Inspector panel.
- **When Right Inspector is CLOSED:** Clicking, creating, or pressing `Space` (Quick-Look toggle) on a selected event opens a **`300 pt` floating Popover** anchored to the event block, with a **Dock to Right Panel** button (`rectangle.righthalf.inset.filled`) in its top-right corner to pop it into the Right Inspector (`Return` enters/focuses the title for editing in whichever panel is active).
- **Fields included (in exact vertical order):**
  1. Event Title *(clean text input—no "Press 'space' for AI", auto-focused on create)*
  2. Date & Time block (`Start/End` time combobox + duration pill, `Date`, `All-day` toggle, `Time zone`, `Repeat`)
  3. Conferencing / Video link (auto-detected `Join Meeting` + copy button, or `Add Google Meet` / video link)
  4. Location
  5. Participants & RSVP (`Yes | No | Maybe`)
  6. Links / Attachments
  7. Description / Notes
  8. Metadata Footer *(visible in Docked Inspector, or behind `"More options"` in Floating Popover)*: `Busy / Free`, `Visibility`, `Reminders`

---

## 5. Surface 3: Menu Bar Popover (`NSStatusItem`)

Always-available lightweight utility (runs even when the Main Window is closed):
- **Menu Bar Title:** `14 × 14 pt` template glyph + live `.monospacedDigit()` next timed event countdown by default (`Standup in 12m`, `Design Review · 4m left`) within a **`1 hour`** lookahead threshold (configurable `30m` / `1h` / `2h` or `Icon only` in `Settings → General`). **All-Day events stay inside the popover only** and never occupy the top macOS menu bar title.
- **Popover Content (Read-Only Upcoming List):**
  - Relative-time header when an active or upcoming timed event exists (e.g., `Starting in 12 min`, `Design Review · 4m left`, or `Ending in 1 day 5 h 4 min`); minimal `No upcoming events` header when none.
  - Upcoming events grouped by day (`Today`, `Tomorrow`, `Sat Jan 2, 2027`, etc.) with colored vertical calendar bars, start time, and title (`No upcoming events` empty state when the upcoming horizon is empty).
  - Bottom actions: `Open Takt` (`⌘O`), `Settings…` (`⌘,`), `Quit Takt Completely` (`⌘Q`).
- **Local Reminders (MVP):** Basic local `UNUserNotificationCenter` notification banners (`10 min before` / custom offset from the Event Inspector's `Reminders` field) when Takt is running, using subtle macOS default sound (`UNNotificationSound.default`) and strictly respecting macOS Focus / Do Not Disturb (`active` interruption level).
- *Excluded from MVP (Milestone 2):* Quick-add input, inline join buttons, actionable notification categories (**Join Meeting**, **Snooze**), opt-in `timeSensitive` alerts, and global hotkeys (see [FUTURE_FEATURES.md](./FUTURE_FEATURES.md)).

---

## 6. Surface 4: Settings Window (`Cmd+,`)

Compact, native macOS `Settings` window (`540 × 440 pt`) with **3 focused tabs**:
1. **General:** 4×2 curated Theme Picker (`Takt Dark`, `Takt Light`, `Catppuccin`, `Gruvbox`, `Nord`, `Rosé Pine`, `Solarized`, `Tokyo Night`) + `Match macOS Light/Dark` toggle, start of week, default view, default event duration, grid density (*Compact / Default / Comfortable*), Dock & Menu Bar visibility + menu bar countdown (`Icon + Countdown` / `Icon only` & `30m` / `1h` / `2h` lookahead), launch at login, diagnostics (`Export Redacted Debug Logs…` / `Reset Local Cache`).
2. **Accounts:** Connect/disconnect **multiple Google accounts** (two-way sync), import/export `.ics` calendar files & manage local calendars, sync status, and collapsed `Advanced` disclosure for custom Google OAuth Client ID (`client_secret_*.json`).
3. **Shortcuts (Minimal MVP):** Read-only 2-column keycap reference of MVP-active shortcuts (full custom hotkey editor, `Cmd+F`/`Cmd+G`, and global hotkeys deferred to [FUTURE_FEATURES.md](./FUTURE_FEATURES.md)).
