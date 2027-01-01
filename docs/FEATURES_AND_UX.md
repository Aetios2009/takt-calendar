# Features & User Experience Specification

This document defines the user-facing features and interaction flows for the macOS Calendar app, organized from core daily workflows to power-user integrations.

---

## 1. Calendar Views & Time Grid (MVP)

- **Day, Week & 9-Day Views (`D`, `W`, `9`):** Shared AppKit `TimeGridView` (`1`, `7`, or `9` columns; 9-Day defaults to `Today − 1` through `Today + 7`).
- **Month View (`M`):** Full-month grid with multi-day spanning bars, compact timed rows, dynamic `+N more` day popover, and keyboard navigation.
- **Agenda / List View (`A`):** Chronological upcoming schedule grouped by day with sticky headers and `Day N of M` multi-day badges.
- **All-Day & Multi-Day Header:** Collapsible top strip above the hourly grid for all-day events and multi-day spans, keeping the time grid uncluttered.
- **Current-Time Indicator:** Crisp horizontal hairline + time badge across today's column, updating every minute.
- **Past-Time Dimming:** Subtle opacity reduction on past events/hours so the eye immediately lands on what is next.

---

## 2. Direct Manipulation on the Grid

- **Click & Drag to Create (MVP):** Drag vertically across any 15-minute (or 5-minute with `Option`) snap interval to create an event with live time-range preview.
- **Drag to Move & Resize (MVP):** Drag event blocks across days/hours or drag top/bottom edges to resize; hold `Option` at drag-start on an existing event to duplicate, or hold `Option` during drag/resize for 5-minute fine snapping.
- **Overlapping Event Layout (MVP):** Deterministic column-packing algorithm so concurrent events divide column width cleanly with readable titles and zero overlap clipping.
- **Drag-to-Copy Availability *(Post-MVP — Milestone 2)*:** Hold `Shift+Option` (or toggle Availability Mode) and drag across open slots to copy formatted free times to the clipboard (e.g., `"Thu, Jan 2: 2:00 PM – 4:00 PM EST"`), replacing hosted booking links with a zero-server workflow.

---

## 3. Secondary Timezone Rail & Multi-Timezone Ergonomics *(Post-MVP — Milestone 2)*

- **Primary Gutter (MVP):** Left local timezone gutter (`PST`).
- **Dual Timezone Gutter *(Post-MVP)*:** Optional secondary timezone rail alongside the primary gutter (e.g., `PST` + `UTC` or `EST`) for remote teams.
- **Quick Timezone Switch / Preview *(Post-MVP)*:** Search and pin temporary travel or teammate timezones via the `+` button in the Primary Time Gutter (`+ PST`) or `View → Timezones` without changing macOS system timezone.

---

## 4. Event Creation, Inspector & Natural Language

- **Hybrid Floating Popover + Docked Right Inspector (MVP):** Clean dual-mode editor for:
  - Title, date/time (`TimeCombobox`), timezone override, all-day toggle
  - Recurrence rules (`Daily`, `Weekly`, `Monthly`, `Custom RRULE`)
  - Conferencing / auto-detected video call link (+ `Add Google Meet`)
  - Location
  - Attendees & RSVP status (Accept / Maybe / Decline)
  - Links / attachments & Description / Notes
  - Calendar / account selector, Busy/Free, Visibility, and custom reminder offsets (e.g., 10m, 5m)
- **Recurring Event Edits (MVP):** Prompt clearly for *This event only*, *This and following events*, or *All events*.
- **Natural-Language Quick Add *(Post-MVP — Milestone 2)*:** Parse inputs like `"Coffee with Alex tomorrow 3pm-4pm @ Blue Bottle"` into title, date, start/end time, and location locally without cloud AI calls.

---

## 5. Meeting Links & One-Click Join

- **Automatic Link Extraction (MVP):** Detect Zoom, Google Meet, Microsoft Teams, Webex, FaceTime, and custom URLs from `location`, `description`, and Google `conferenceData`, surfacing a `Join Meeting` button in the Event Popover / Inspector.
- **Menu Bar, Notifications & Global Join *(Post-MVP — Milestone 2)*:** One-click `Join` button in the menu bar popover, actionable local notifications, and global shortcut (`Cmd+Shift+J`).

---

## 6. Calendar Accounts, Calendars & Visibility

- **Left Sidebar (MVP, Collapsible):**
  - Mini-month navigator
  - Account & calendar tree (`GOOGLE` + `LOCAL` / `.ics`) with color visibility toggles
- **Calendar Set Presets *(Post-MVP — Milestone 2)*:** Quick calendar set presets (e.g., *Work*, *Personal*, *Focus*) switchable via the sidebar preset switcher, `View → Calendar Sets`, or `Ctrl+1`–`Ctrl+9` shortcuts.
- **Unified Multi-Provider View *(Post-MVP — Milestone 3)*:** Mix Apple `EventKit` calendars, direct Google Calendar accounts, and CalDAV accounts seamlessly in one grid.

---

## 7. Notion & Task Integration *(Post-MVP — Milestone 3)*

- **Notion Page / Database Linking:** Attach a Notion page URL to an event or pull dated items from a configured Notion database as read-only or two-way blocks, cached locally in SQLite to respect Notion's 3 req/s rate limit.
- **macOS Reminders (`EventKit`):** Optional toggle to display due Reminders in the all-day strip or time-block them onto the grid without the clutter of Apple Calendar's default banners.
