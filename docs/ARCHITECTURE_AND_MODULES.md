# Architecture & Module Boundaries

The codebase is structured as a modular **Swift Package Manager (SPM)** workspace paired with a thin macOS `.app` target, enforcing strict separation of concerns and Swift 6 concurrency safety.

---

## 1. Module Dependency Graph

```text
TaktApp (macOS .app target)
 ├── CalendarUI        (SwiftUI views + AppKit TimeGridView + MenuBar)
 │    ├── CalendarCore
 │    └── CalendarStorage
 └── CalendarSync      (Google REST & .ics MVP; EventKit, CalDAV, Notion Post-MVP)
      ├── CalendarCore
      └── CalendarStorage
```

- **`CalendarCore`** *(zero external dependencies)*: Pure Swift 6 domain models (`Event`, `Account`, `CalendarSource`, `EventAttendee`, `RecurrenceRule`), timezone/DST math, `RRULE` expansion engine, RFC 5545 `.ics` parser/exporter, and meeting-link extractor *(plus offline natural-language parser in Milestone 2)*.
- **`CalendarStorage`** *(depends on `CalendarCore`, `GRDB.swift`)*: SQLite database manager, schema migrations, WAL configuration, reactive observation (`ValueObservation`), and microsecond date-range queries.
- **`CalendarSync`** *(depends on `CalendarCore`, `CalendarStorage`)*: Provider-specific sync actors (`GoogleSyncActor` in MVP; `EventKitSyncActor`, `CalDAVSyncActor`, `NotionSyncActor` in Milestone 3), OAuth2 PKCE flow, Keychain token store, and offline mutation queue.
- **`CalendarUI`** *(depends on `CalendarCore`, `CalendarStorage`)*: View models (`@MainActor`), SwiftUI chrome (sidebar, inspector, settings, plus top bar search in Milestone 2), and AppKit `TimeGridView` / `NSStatusItem`.
- **`TaktApp`**: App lifecycle (`@main`), dependency wiring, `UNUserNotificationCenter` scheduler, and `Info.plist` / entitlements.

---

## 2. Concurrency Model (Swift 6 Strict Concurrency)

- **Main Thread (`@MainActor`):** Reserved strictly for UI state, `TimeGridView` layout/drawing, and user input. Zero network calls or synchronous disk writes on `@MainActor`.
- **Sync Actors:** Each sync provider runs inside its own Swift `actor`, serializing network pagination, rate-limiting (e.g., Notion's 3 req/s), and incremental `syncToken` updates.
- **Database Reads & Writes:** `GRDB` `DatabasePool` (SQLite WAL mode) allows concurrent reads from `@MainActor` / background threads while serializing writes cleanly on a dedicated writer queue.
- **Reactive UI Updates:** `CalendarUI` subscribes to `GRDB` `ValueObservation` for the currently visible date range; whenever `CalendarSync` commits a batch to SQLite, the grid updates automatically.

---

## 3. Recurrence (`RRULE`) & Timezone Engine

- **RFC 5545 Compliant:** Supports `FREQ` (`DAILY`, `WEEKLY`, `MONTHLY`, `YEARLY`), `INTERVAL`, `BYDAY` (including ordinals like `2MO`, `-1FR`), `BYMONTHDAY`, `BYMONTH`, `COUNT`, `UNTIL`, `EXDATE`, `RDATE`, and `RECURRENCE-ID` overrides.
- **On-Demand Expansion:** Recurring master events are stored once in SQLite and expanded into concrete occurrences only for the queried viewport window (e.g., visible week +/- 1 month), keeping storage tiny and queries fast.
- **DST-Safe Math:** Always uses `Calendar` + explicit `TimeZone` identifiers (`America/Los_Angeles`, etc.) rather than fixed `86400`-second offsets, ensuring 23-hour and 25-hour DST transition days render accurately.
