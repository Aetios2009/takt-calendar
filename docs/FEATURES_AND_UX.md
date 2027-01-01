# Features & User Experience Specification

This document defines the user-facing features and interaction flows for the macOS Calendar app, organized from core daily workflows to power-user integrations.

---

## 1. Calendar Views & Time Grid

- **Day & Multi-Day Views (`1`–`9` days):** Configurable column count (e.g., `D` for 1-day, `W` for 7-day or 5-day workweek, `3` for 3-day).
- **Month View (`M`):** Clean full-month grid with compact event pills, overflow indicators (`+3 more`), and keyboard navigation.
- **Agenda / List View (`A`):** Chronological upcoming schedule grouped by day with meeting join buttons.
- **All-Day & Multi-Day Header:** Collapsible top strip above the hourly grid for all-day events and multi-day spans, keeping the time grid uncluttered.
- **Current-Time Indicator:** Crisp horizontal hairline + time badge across today's column, updating every minute.
- **Past-Time Dimming:** Subtle opacity reduction on past events/hours so the eye immediately lands on what is next.

---

## 2. Direct Manipulation on the Grid

- **Click & Drag to Create:** Drag vertically across any 15-minute (or 5-minute with `Option`) snap interval to create an event with live time-range preview.
- **Drag to Move & Resize:** Drag event blocks across days/hours or drag top/bottom edges to resize; hold `Option` while dragging an existing event to duplicate, or hold `Option` during drag/resize for 5-minute fine snapping.
- **Overlapping Event Layout:** Deterministic column-packing algorithm so concurrent events divide column width cleanly with readable titles and zero overlap clipping.
- **Drag-to-Copy Availability:** Hold `Shift+Option` (or toggle Availability Mode) and drag across open slots to copy formatted free times to the clipboard (e.g., `"Thu, Jan 2: 2:00 PM – 4:00 PM EST"`), replacing hosted booking links with a zero-server workflow.

---

## 3. Secondary Timezone Rail & Multi-Timezone Ergonomics

- **Dual Timezone Gutter:** Primary local timezone on the left gutter + optional secondary timezone rail alongside it (e.g., `PST` + `UTC` or `EST`) for remote teams.
- **Quick Timezone Switch / Preview:** Search and pin temporary travel or teammate timezones via the `+` button in the Primary Time Gutter (`+ PST`) or `View → Timezones` without changing macOS system timezone.

---

## 4. Event Creation, Natural Language & Inspector

- **Natural-Language Quick Add:** Parse inputs like `"Coffee with Alex tomorrow 3pm-4pm @ Blue Bottle"` into title, date, start/end time, and location locally without cloud AI calls.
- **Right-Side Inspector Panel:** Clean, collapsible inspector for editing:
  - Title, date/time, timezone override, all-day toggle
  - Recurrence rules (`Daily`, `Weekly`, `Monthly`, `Custom RRULE`)
  - Calendar / account selector
  - Location & auto-detected video call link
  - Attendees & RSVP status (Accept / Maybe / Decline)
  - Notes & attached links (including Notion pages)
  - Custom reminder offsets (e.g., 10m, 5m, at time of event)
- **Recurring Event Edits:** Prompt clearly for *This event only*, *This and following events*, or *All events*.

---

## 5. Meeting Links & One-Click Join

- **Automatic Link Extraction:** Detect Zoom, Google Meet, Microsoft Teams, Webex, FaceTime, and custom URLs from `location`, `description`, and Google `conferenceData`.
- **One-Click Join:** Join button directly on hovered/selected events, in the menu bar popover, in local notifications, and via global shortcut (`Cmd+Shift+J` or similar).

---

## 6. Calendar Accounts, Calendars & Visibility

- **Left Sidebar (Collapsible):**
  - Mini-month navigator with event dots
  - Account & calendar tree with color toggles
  - Quick calendar set presets (e.g., *Work*, *Personal*, *Focus*) switchable via the sidebar preset switcher, `View → Calendar Sets`, or `Ctrl+1`–`Ctrl+9` shortcuts
- **Unified Multi-Provider View:** Mix Apple `EventKit` calendars, direct Google Calendar accounts, and CalDAV accounts seamlessly in one grid.

---

## 7. Notion & Task Integration (Modular)

- **Notion Page / Database Linking:** Attach a Notion page URL to an event or pull dated items from a configured Notion database as read-only or two-way blocks, cached locally in SQLite to respect Notion's 3 req/s rate limit.
- **macOS Reminders (`EventKit`):** Optional toggle to display due Reminders in the all-day strip or time-block them onto the grid without the clutter of Apple Calendar's default banners.
