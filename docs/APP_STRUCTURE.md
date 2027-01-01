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

Native macOS top menu bar (`App Name | File | Edit | View | Window | Help`) handles standard desktop actions cleanly without cluttering the window chrome:
- **App Menu:** About, Settings… (`Cmd+,`), Quit
- **File:** New Event (`Cmd+N`), Import `.ics` Calendar File…, Export `.ics`…
- **Edit:** Undo, Redo, Cut, Copy, Paste, Delete Event
- **View:** Today (`T` or menu), Day / Week / 9-Day / Month / Agenda, Toggle Left Sidebar, Toggle Right Inspector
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
- **Left:** Sidebar toggle icon, New Event (`+` / compose) icon.
- **Right:** Connected account avatar(s), View selector dropdown (`Day`, `Week`, `9 days`, `Month`, `Agenda`), `Today` button, `<` `>` navigation arrows, Right Inspector toggle icon.
- *Excluded from MVP:* `Cmd+K` command palette, AI prompts, natural-language parser bar.

### Left Sidebar (Collapsible)
- **Mini-Month Navigator:** Compact month grid with week numbers and highlighted today pill.
- **Accounts & Calendars Tree:** Grouped by connected Google account (plus local/imported `.ics` calendars), with color checkboxes and `+ Add calendar account`.
- *Excluded from MVP:* `Scheduling`, `Meet with...`, `Add Notion database`, `Notion` section.

### Center Canvas
- **Header:** Current Month + Year + Week number (e.g., `December 2026 Week 53`).
- **Day & Multi-Day Grid (Default):**
  - Left timezone gutter (`PST`, optional secondary timezone rail).
  - Day column headers (`Mon 28` … `Tue 5`, today badge highlighted).
  - Collapsible All-Day / Multi-Day event strip at top.
  - 120Hz AppKit `TimeGridView` with hourly hairlines, event blocks, and live red current-time line + badge.
- **Month (`M`) & Agenda (`A`) Views:** Swap cleanly inside the same Center Canvas, keeping the Left Sidebar and Right Inspector intact.

### Event Editing: Hybrid Right-Hand Inspector + Floating Popover
Matches Notion Calendar's exact dual behavior:
- **When Right Inspector is OPEN:** Clicking or creating an event selects and edits it directly in the Right-Hand Inspector panel.
- **When Right Inspector is CLOSED:** Clicking or creating an event opens a **floating Popover** anchored to the event block, with a dock button in its top-right corner to pop it into the Right-Hand Inspector.
- **Fields included:**
  - Event Title *(clean text input—no "Press 'space' for AI")*
  - Start/End time & duration, Date, `All-day | Time zone | Repeat`
  - Participants & RSVP
  - Conferencing / Video link (auto-detected)
  - Location
  - Links / Attachments
  - Description / Notes
  - Calendar / Account selector, Busy/Free, Visibility, Reminders

---

## 5. Surface 3: Menu Bar Popover (`NSStatusItem`)

Always-available lightweight utility (runs even when the Main Window is closed):
- **Menu Bar Title:** Next/current event pill (e.g., `| Holiday Break · All-day` or countdown).
- **Popover Content (Read-Only Upcoming List):**
  - Relative time header (e.g., `Ending in 1 day 5 h 4 min` or `Starting in 15 min`).
  - Upcoming events grouped by day (`Tomorrow`, `Sat Jan 2, 2027`, etc.) with colored vertical calendar bars, start time, and title.
  - Bottom actions: `Open [App Name]`, `Settings...`, `Quit [App Name] Completely`.
- *Excluded from MVP:* Quick-add input, inline join buttons, or separate Today's Agenda tabs.

---

## 6. Surface 4: Settings Window (`Cmd+,`)

Compact, native macOS `Settings` window with **3 focused tabs**:
1. **General:** Start of week, default view/column count, default event duration, grid density (*Compact / Default / Comfortable*), launch at login.
2. **Accounts:** Connect/disconnect **multiple Google accounts** (two-way sync), import/manage `.ics` calendar files, sync status.
3. **Shortcuts (Minimal MVP):** Basic read-only reference of built-in macOS menu shortcuts (full custom hotkey editor deferred to [FUTURE_FEATURES.md](./FUTURE_FEATURES.md)).
