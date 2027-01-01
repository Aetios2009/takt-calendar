# Event Lifecycle, Recurrence UI, Invites & `.ics` Workflows

> **Status:** Finalized Design Specification (Pre-Implementation)
> **Design Target:** Notion Calendar (Cron) 1:1 visual craft & keyboard speed, implemented natively in Swift 6 (`SwiftUI` + selective `AppKit`) with zero web/workspace bloat.
> **Note on Phasing:** All core state machines (`DraftEvent`, `RecurrenceScope`, `PendingMutation` with `sendUpdates`, RFC 5545 `.ics` parser/exporter) live in `CalendarCore`, `CalendarStorage`, and `CalendarSync`. The **Ugly MVP (Milestone 0.5)** drives these exact workflows with plain SwiftUI controls; **Milestone 1+** layers the Notion-style AppKit/SwiftUI UI documented here.

---

## 1. Design Principles for Event Workflows

1. **Notion-Exact Look, Native Apple Feel:** Visual geometry, spacing, typography, and color derivation match [VISUAL_SPEC.md](./VISUAL_SPEC.md). Where pure SwiftUI hits friction (60Hz grid drags, combobox time entry, tokenized guest chips, popovers), we use lightweight `AppKit` bridges (`NSViewRepresentable`, `NSPopover`, `NSTokenField` / custom `NSTextField`, `NSSavePanel` / `NSOpenPanel`).
2. **Draft-First, Zero Phantom Events:** Starting to create an event never pollutes SQLite or triggers Google Calendar API calls until the user commits.
3. **Never Corrupt Recurring Series or Guest Inboxes:** Every destructive or multi-instance action uses explicit, unambiguous prompts (*This / Following / All*, *Send / Don't send emails*) before enqueueing mutations.
4. **Offline-First & Undoable:** Committed edits write immediately to SQLite (`is_dirty = 1`) and `pending_mutations`, so the UI responds in `< 16 ms` even offline.

---

## 2. Event Creation & Editing Lifecycle

### 2.1 Creation Entry Points

| Trigger | Initial Range | Behavior |
| :--- | :--- | :--- |
| **Click & drag on Time Grid** | Dragged start → dragged end (snapped to `15 min`, or `5 min` while holding `Option`, minimum `15 min`) | Renders live draft card with `.monospacedDigit()` time badge; opens Inspector (if open) or Floating Popover (if closed) on mouse-up with Title auto-focused. |
| **Double-click on Time Grid** | Clicked `15 min` slot → `+ defaultDuration` (default `30 min` in Settings) | Same draft + Inspector/Popover flow. |
| **Double-click in All-Day Strip** | `is_all_day = 1` on clicked day (`00:00` local → next day `00:00`) | Opens draft All-Day pill + Inspector/Popover. |
| **`C` or `Cmd+N` or Top Bar `+`** | Next `15 min` boundary on focused day (or Today if outside view) → `+ defaultDuration` | Opens draft block + auto-focuses Title. |
| **`Option + Drag` existing event** | Dropped slot, preserving original event duration | Creates a **Duplicate** draft on drop (see §2.4). |

### 2.2 Hybrid Inspector vs. Floating Popover Routing
Matches [APP_STRUCTURE.md](./APP_STRUCTURE.md):
- **Right Inspector Open:** Selecting or creating an event populates the docked `280 pt` Right Inspector immediately without opening a floating window.
- **Right Inspector Closed:** Selecting or creating an event anchors a `300 pt` `NSPopover` (matching Notion Calendar's floating card styling, `cornerRadius: 10 pt`, `bg.sidebar`, `1 px` `border.strong`) to the event block, with a **Dock to Right Panel** icon button (`rectangle.righthalf.inset.filled`) in its top-right corner.

### 2.3 Draft State Machine (`Draft` → `Commit` vs. `Discard`)

```text
  [Grid Drag / Double-Click / C / Cmd+N]
                   │
                   ▼
           ( Uncommitted Draft ) ──[Esc or Click-away with empty title & no edits]──▶ [Discarded silently]
                   │
         [Return / Cmd+Return / Blur with non-empty title or edited fields]
                   │
                   ▼
       { Has schedule/guest edits & non-self attendees? }
          ├── No  ──▶ Commit to SQLite + pending_mutations + UndoManager
          └── Yes ──▶ "Send invitation/update emails?" (Send / Don't send / Cancel)
                         ├── Send / Don't send ──▶ Commit with send_updates
                         └── Cancel ──▶ Return to Draft / Revert
```

- **Empty Title Rule:**
  - **New draft:** Leaving title blank and pressing `Esc` or clicking away discards the draft cleanly unless the user added guests, location, notes, or recurrence—in which case committing saves as `(No title)` (or prompts if only accidental click).
  - **Existing event:** Clearing the title on an existing event never deletes it; blurring with an empty string reverts to the previous title.
- **Undo / Redo (`Cmd+Z` / `Cmd+Shift+Z`):**
  - Single-event local moves, resizes, calendar switches, title/notes edits, and non-shared deletes register with `UndoManager` so an accidental drag reverts with one keystroke.

### 2.4 Duplicating Events (`Option + Drag`)
- Holding `Option` at drag-start on an existing event lifts a **clone** (cursor shows `+` copy badge; original event stays anchored).
- Copies: `title`, `duration`, `location`, `notes`, `is_all_day`, `transparency`, `visibility`, `reminders_json`.
- Resets/strips: generates new `id` and `ical_uid`, clears `remote_id`, `etag`, `rrule`, `recurring_master_id`, `conference_data`, and **strips attendees by default** so duplicating a team meeting doesn't silently re-invite everyone.
- **Read-only source event:** `Option + Drag` is still allowed on read-only calendars! On drop, it targets the user's **primary writable calendar** instead of the read-only source.

---

## 3. Notion-Style Date, Time & Duration Picker UX

Standard macOS stepper `NSDatePicker` controls feel slow. Our Inspector/Popover uses Notion Calendar's **smart combobox + quick chips** pattern:

### 3.1 Smart Time Field (`TimeCombobox`)
- **Appearance:** Compact `12.5 pt` `.monospacedDigit()` borderless field inside a `bg.elevated` rounded pill (`cornerRadius: 5 pt`, `1 px` `border.subtle` on hover/focus).
- **Forgiving Keyboard Parser (Deterministic, Zero Cloud AI):**
  - `230p`, `2:30pm`, `2.30p` → `2:30 PM`
  - `1430`, `14:30` → `2:30 PM`
  - `9`, `9a` → `9:00 AM`
  - `noon` → `12:00 PM`, `midnight` → `12:00 AM`
  - `+30m`, `+1h`, `+90` *(when editing End Time)* → `startTime + delta`
- **AM/PM Disambiguation:**
  - **Start Time:** Bare digits `1`–`6` bias toward PM if the event is being typed during/around work hours or if current start is PM; `7`–`11` bias AM (user can always append `a` or `p`).
  - **End Time:** Always resolves to the earliest matching time **strictly after Start Time** (e.g., Start `11:00 AM` + End `1` → `1:00 PM`).
- **15-Minute Slot Dropdown:**
  - Focusing Start or End opens a scrollable popover list of `15 min` increments (`00:00` … `23:45`).
  - The **End Time dropdown** appends the resulting duration inline in muted text: `14:30  30m`, `15:00  1h`, `15:30  1h 30m`.
- **Linked Start Shift & Duration Pills:**
  - Changing Start Time shifts End Time automatically to preserve the existing duration, unless the user has explicitly edited End Time in the current session.
  - While the time editor is active, compact quick-duration chips (`15m` | `30m` | `1h` | `2h`) appear directly below the time row for single-click adjustment.

### 3.2 Date Picker & Timezone Override
- **Date Field:** Shows `Thu, Dec 31` (`12.5 pt` `.monospacedDigit()`). Clicking opens a compact native mini-month popover; typing `"jan 15"` or `"next fri"` is supported optionally via lightweight date-string parsing.
- **Timezone Pill (`PST`):** Clicking opens a searchable IANA timezone popover (world-clock & pinned timezones first, then full `TimeZone.knownTimeZoneIdentifiers`).
  - **Rule:** Switching timezone keeps the **wall-clock time** (`14:00 PST` → `14:00 EST`) and recomputes UTC `start_timestamp` / `end_timestamp`.

### 3.3 Native Google Meet & Video Link Detection
- When creating/editing an event on a **Google calendar**, provide a compact **`Add Google Meet`** button if no video link exists yet (sets Google `conferenceData.createRequest` on push and displays the resulting Meet URL once synced).
- Automatically extract Zoom, Google Meet, Microsoft Teams, Webex, FaceTime, and custom URLs from `conferenceData`, `location`, and `notes` for one-click **Join Meeting** (`Cmd+Shift+J`).

---

## 4. Read-Only, Holiday & Shared Calendars

When `calendar.is_read_only == 1` (e.g., Holidays, subscribed `.ics` feeds, read-only shared Google calendars):
- **Grid Interaction:**
  - No top/bottom resize handles on hover; cursor remains standard `arrow`.
  - Dragging or pressing `Backspace` / `Delete` is blocked cleanly (optional subtle status message: `"This calendar is read-only"`).
  - `Option + Drag` **is permitted** to clone the event onto a writable calendar (see §2.4).
- **Inspector / Popover:**
  - Opens in **Read-Only Mode**: lock icon + `"Read-only"` pill next to the calendar name.
  - Title, time, location, attendees, and notes remain **selectable/copyable**, and **Join Meeting** stays active.
  - Action menu offers `Duplicate to My Calendar…` and `Export .ics…`.

---

## 5. Recurring Event Editing & Custom `RRULE` Builder

### 5.1 Repeat Preset Menu & Custom `RRULE` Popover
Inspector Repeat selector options:
1. `Does not repeat`
2. `Daily`
3. `Weekly on <Weekday>`
4. `Monthly on day <D>` (or `Monthly on the <Nth Weekday>`)
5. `Every weekday (Mon–Fri)`
6. `Annually on <Month D>`
7. `Custom…`

Selecting `Custom…` opens a compact `260 pt` popover:
- **Interval & Frequency:** `Every [ 1 ] [ day(s) | week(s) | month(s) | year(s) ]` (`INTERVAL >= 1`).
- **Weekly (`FREQ=WEEKLY`):** 7 toggle chips `M T W T F S S` (`BYDAY`). Seeded with the event's start weekday; prevents deselecting the last active chip.
- **Monthly (`FREQ=MONTHLY`):** Two radio options computed dynamically from the event's date:
  - `On day <D>` (`BYMONTHDAY=D`; handles 31st cleanly).
  - `On the <Nth> <Weekday>` (`BYDAY=nWW` or `-1WW` when on the last occurrence of the weekday in the month).
- **End Condition:**
  - `Never`
  - `On date` → date picker (`UNTIL`)
  - `After [ N ] occurrences` → integer stepper (`COUNT`)
- **Live Summary Footer:** Human-readable preview (e.g., *"Every 2 weeks on Mon, Wed until Jun 30, 2027"*).

### 5.2 Scope Confirmation Modal (*This / Following / All*)
Triggered **only at commit time** (Save edit, drop after drag/resize, or Delete) when modifying a recurring event. Never triggered for no-op clicks or private local UI state.

| Action / Context | Offered Choices |
| :--- | :--- |
| **Edit / Move / Resize non-first occurrence** (time, title, location, notes, guests) | `This event` · `This and following events` · `All events` · `Cancel` |
| **Edit `RRULE` itself** on a non-first occurrence | `This and following events` · `All events` · `Cancel` |
| **Edit / Move / Resize the first occurrence** | `This event` · `All events` · `Cancel` |
| **Delete occurrence** | `Delete this event` · `Delete this and following` · `Delete all events` · `Cancel` |

**Drag/Resize Cancel Behavior:** On mouse-up of a recurring drag/resize, keep the card visually previewed at the target slot while the modal is open; if the user clicks `Cancel`, animate smoothly back to its original position.

### 5.3 Engine Semantics (SQLite + Google Calendar API)

1. **`This event`:**
   - Creates/updates an exception row in `events` with `recurring_master_id = master.id` and `recurrence_id = originalOccurrenceStartTimestamp`.
   - Adds `originalOccurrenceStartTimestamp` to the master's `exdates_json` so local `RRULE` expansion skips the base slot cleanly without duplicate rendering.
   - **Delete (`This event`):** Adds `originalOccurrenceStartTimestamp` to `exdates_json` (and deletes any matching exception row); pushes Google instance `status = "cancelled"` (`PATCH` or `DELETE` on instance ID).
2. **`This and following events`:**
   - Truncates the original master's `rrule` with `UNTIL = originalOccurrenceStart - 1 second` (formatted as UTC `YYYYMMDDTHHMMSSZ` for timed events, or previous `YYYYMMDD` `DATE` for all-day events). If the original master used `COUNT`, converts it to `UNTIL` (or exact remaining count before split) so boundary dates never duplicate or drop.
   - Inserts a **new master event** starting at the edited occurrence with a fresh `id` and `ical_uid`.
   - Any existing `RECURRENCE-ID` exceptions on or after the split timestamp are migrated to the new master (or pruned if the new series changes `RRULE` cadence).
3. **`All events` (Future Exception Policy):**
   - If the series already has future modified `RECURRENCE-ID` exceptions, the confirmation modal displays a subtle warning: *"This will reset N modified future occurrences."*
   - Updates the master `events` row directly and clears/reconciles superseded exceptions so local SQLite stays 1:1 with Google Calendar API's master `PATCH` behavior.

---

## 6. Attendees, Invites, Email Prompts & Permissions

### 6.1 Data Model Extensions Required (`DATA_MODEL_AND_STORAGE.md`)
To support full invites, reminders, visibility, and permissions cleanly, `events` and companion tables include:
- **`events` additions:**
  - `organizer_email` (`TEXT`)
  - `organizer_name` (`TEXT`)
  - `is_organizer` (`INTEGER NOT NULL DEFAULT 1`)
  - `guests_can_modify` (`INTEGER NOT NULL DEFAULT 0`)
  - `guests_can_invite_others` (`INTEGER NOT NULL DEFAULT 1`)
  - `guests_can_see_other_guests` (`INTEGER NOT NULL DEFAULT 1`)
  - `transparency` (`TEXT NOT NULL DEFAULT 'opaque'`) — `opaque` (Busy) | `transparent` (Free)
  - `visibility` (`TEXT NOT NULL DEFAULT 'default'`) — `default` | `public` | `private`
  - `reminders_json` (`TEXT`) — JSON array of `{method: "popup"|"email", minutes: Int}`
  - `recurrence_id` (`REAL`) — Original occurrence UTC epoch on exception instances
- **`event_attendees` table:**
  - `(event_id TEXT NOT NULL REFERENCES events(id) ON DELETE CASCADE, email TEXT NOT NULL, display_name TEXT, response_status TEXT NOT NULL DEFAULT 'needsAction', is_optional INTEGER NOT NULL DEFAULT 0, is_organizer INTEGER NOT NULL DEFAULT 0, is_self INTEGER NOT NULL DEFAULT 0, comment TEXT, PRIMARY KEY (event_id, email))`
- **`recent_attendees` cache table:**
  - `(email TEXT PRIMARY KEY, display_name TEXT, last_seen_at REAL NOT NULL, use_count INTEGER NOT NULL DEFAULT 1)`
- **`pending_mutations` payload:**
  - Stores `send_updates` (`"all"` | `"none"`) and `recurrence_scope` (`"this"` | `"following"` | `"all"`) so offline actions replay with the user's exact choice.

### 6.2 Zero-Scope Guest Autocomplete & Chip Input
- **No Contacts Scope:** We do **not** request Google `people.readonly` or macOS Contacts access.
- Instead, every sync pass upserts seen attendees into `recent_attendees`.
- Typing in `"Add guests"` shows a compact dropdown matching `recent_attendees` + connected account emails (ranked by frequency & recency).
- Pressing `Return`, `,`, `;`, or blurring converts valid RFC 5322 emails into removable guest chips showing:
  - `20 × 20 pt` initial avatar + name/email
  - `8 pt` RSVP status dot (Green `accepted`, Red `declined`, Amber `tentative`, Gray `needsAction`)
  - Context menu on chip: `Mark as Optional` / `Copy Email` / `Remove Guest`.

### 6.3 `"Send invitation / update emails?"` Prompt
- **When Prompted:** Only when the user has modify permission AND **>= 1 non-self guest** exists AND a **schedule-affecting field** changed:
  - Title, Start/End time, All-day, Timezone, `RRULE`, Location, Video Link, Guests added/removed, or Event Deletion/Cancellation.
- **When NOT Prompted:** Personal Reminders, Busy/Free (`transparency`), Visibility (`private`), or RSVP response changes (Google automatically notifies the organizer on RSVP if desired, or updates attendee status cleanly without triggering organizer-style update blasts).
- **Modal Actions:** `Send` (`sendUpdates=all`) · `Don't send` (`sendUpdates=none`) · `Cancel`.

### 6.4 Organizer vs. Attendee Permissions

| Capability | Organizer (`is_organizer == 1`) or `guests_can_modify == 1` | Attendee (`is_organizer == 0 && guests_can_modify == 0`) |
| :--- | :--- | :--- |
| **Edit Title, Time, Recurrence, Location, Notes** | Allowed (drag/resize/edit enabled) | **Locked** (grid drag/resize disabled; Inspector shows `"Only the organizer can change event details"`) |
| **Add / Remove Guests** | Allowed (`guests_can_invite_others` respected) | **Locked** (unless `guests_can_invite_others == 1`) |
| **RSVP (`Yes` / `No` / `Maybe`) + Comment** | Allowed | **Allowed** (updates `self` attendee `responseStatus`) |
| **Personal Reminders / Busy-Free / Visibility** | Allowed | **Allowed** |
| **Delete (`Backspace` / Trash)** | Cancels/deletes event (prompts email if guests exist) | Prompts **"Decline and remove from my calendar?"** (`Decline & Remove` / `Cancel`) |

---

## 7. `.ics` Import & Export (RFC 5545 MVP)

### 7.1 Import (`File → Import .ics…`, Drag-and-Drop, or Finder/Mail Open)
1. **Background Parse (`CalendarCore`):**
   - Unfold RFC 5545 lines (`CRLF` + whitespace) and unescape text (`\,`, `\;`, `\n`, `\N`).
   - Extract `METHOD` (`PUBLISH`, `REQUEST`, `CANCEL`), `X-WR-CALNAME`, and all `VEVENT` / `VTIMEZONE` blocks.
   - **Timezone Resolution Order:**
     1. Exact IANA match (`TimeZone(identifier:)`)
     2. Built-in Windows-to-IANA lookup table (e.g., `"Pacific Standard Time"` → `"America/Los_Angeles"`, `"Eastern Standard Time"` → `"America/New_York"`)
     3. Parse `VTIMEZONE` `STANDARD`/`DAYLIGHT` UTC offset fallback
     4. Local system timezone fallback (surfaced in import summary warning).
   - **All-Day & Triggers:** Handle RFC 5545 exclusive `DTEND` on `VALUE=DATE` (and repair malformed `DTSTART == DTEND` to 1 day). Convert `VALARM` triggers (e.g., `TRIGGER:-PT15M`) into `reminders_json`.
2. **Import Confirmation Sheet:**
   - Displays summary: `"N events (M recurring) · Date span · Source filename"` + badge if `METHOD:REQUEST` invite.
   - **Target Calendar Picker:**
     - Existing **Local** calendars
     - **`+ New Local Calendar`** (pre-filled with `X-WR-CALNAME` or filename—default for multi-event `PUBLISH` files)
     - Existing **Google** calendars (with subtle note: *"Importing into a Google calendar will sync these events to Google"* — convenient default choice for single-event `METHOD:REQUEST` invites).
   - **Duplicate `UID` Conflict Policy:**
     - `Update existing (match UID + RECURRENCE-ID)` *(Default — prefers higher `SEQUENCE` / newer `LAST-MODIFIED`)*
     - `Skip duplicates`
     - `Import as copies (assign new UIDs)`
   - **`METHOD:CANCEL` Handling:** If the file is a cancellation matching an existing event by `UID`, prompts to cancel/remove that event rather than inserting a stale block.

### 7.2 Export (`File → Export .ics…` & Context Menus)
- **Single Event Export:** Right-click event or Inspector `•••` menu → `Export .ics…` → `NSSavePanel` (`<sanitized-title>.ics`). Exports the `VCALENDAR` containing `VTIMEZONE`, the `VEVENT` (and if recurring, the master + all its `RECURRENCE-ID` exceptions).
- **Calendar Export:** Sidebar calendar right-click → `Export .ics…` or `File → Export .ics…` → select one or more calendars + `All events` or `Custom date range`. Writes RFC 5545 `VCALENDAR` (`VERSION:2.0`, `PRODID:-//Calendar//macOS//EN`, `CALSCALE:GREGORIAN`) with proper 75-octet line folding.

---

## 8. Grid Drag, Resize & Edge-Case Matrix

### 8.1 Conflict-Free Modifier Matrix
Resolves the modifier overlap across creation, resizing, duplication, and availability copying:

| Gesture / Modifier | Action |
| :--- | :--- |
| **Drag event body** | Move event (`15 min` snap) |
| **Drag top/bottom edge (`6 pt` hit zone)** | Resize event (`15 min` snap, min `15 min`) |
| **Hold `Option` *during* drag / create / resize** | **5-minute fine snap** (min `5 min`) |
| **`Option + Drag` starting on an existing event** | **Duplicate event** (`+` cursor badge) |
| **`Shift + Option + Drag` on empty grid** *(Post-MVP — Milestone 2)* | **Copy Free Availability** to clipboard (e.g., `"Thu, Dec 31: 2:00 PM – 4:00 PM PST"`) |

### 8.2 Midnight Crossing & Multi-Day Promotion
- **Timed Events `< 24h` crossing midnight:** Render as two linked visual segments across Day N (`start → 24:00`) and Day N+1 (`00:00 → end`). Top corners round on Day N; bottom corners round on Day N+1. Dragging either segment moves the entire event; resizing Day N's bottom edge past `24:00` seamlessly extends onto Day N+1.
- **Timed Events `>= 24h`:** Automatically render in the collapsible **All-Day / Multi-Day Strip** at the top of the grid so the hourly canvas never fills with solid day-long blocks.

### 8.3 DST Transitions (Spring Forward & Fall Back)
- **Canonical Storage:** `start_timestamp` and `end_timestamp` are always UTC epoch seconds (`REAL`).
- **Spring Forward (23-hour day):** The skipped hour (e.g., `02:00–03:00`) is omitted from the day's time labels/rows; dragging a 1-hour event from `01:00–02:00` down 1 visual hour lands on `03:00–04:00`, preserving `3600s` duration.
- **Fall Back (25-hour day):** The repeated local hour renders cleanly without collapsing duration; dragging across the boundary preserves exact UTC elapsed duration (`end - start`).
- **Recurring Series Across DST:** Local `RRULE` expansion evaluates in the event's `timezone_id` via `Foundation.Calendar` wall-clock components (`DateComponents`), so *"9:00 AM Standup"* stays `9:00 AM` local time across DST boundaries.

### 8.4 Timed Grid ↔ All-Day Strip Dragging
- **Timed → All-Day Strip:** Dropping a timed event onto the All-Day strip converts `is_all_day = 1` (setting `start_timestamp` to local `00:00` of that day and `end_timestamp` to local `00:00` next day, exclusive).
- **All-Day → Timed Grid:** Dropping an All-Day pill onto the hourly grid converts `is_all_day = 0` at the dropped `15 min` slot using `defaultDuration` (or restores its pre-conversion duration if dragged back during the same undo/edit session).
