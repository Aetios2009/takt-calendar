# Testing & Quality Strategy

Because calendar bugs (off-by-one DST shifts, broken `RRULE` recurrences, dropped sync edits) destroy user trust, core logic is heavily unit-tested in pure Swift (`swift test`) without needing UI automation for every change.

---

## 1. Unit Tests (`CalendarCoreTests`)

- **Recurrence (`RRULE`) Matrix:**
  - `FREQ=DAILY/WEEKLY/MONTHLY/YEARLY`, `INTERVAL`, `BYDAY` (including `2MO`, `-1FR`), `COUNT`, `UNTIL`.
  - `EXDATE` exclusions and `RECURRENCE-ID` single-instance overrides.
  - Leap years (Feb 29), month-end clamping (Jan 31 → Feb 28/29).
- **Timezone & DST Edge Cases:**
  - Spring-forward (23-hour day) and fall-back (25-hour day) transitions.
  - Events crossing midnight and multi-day spans across timezones.
- **Natural-Language Parser *(Milestone 2)* & Link Extractor:**
  - Relative dates (`"tomorrow"`, `"next thu"`, `"in 2h"`), duration parsing, Zoom/Meet/Teams URL extraction.
- **Overlap Layout Algorithm:**
  - Deterministic column assignment for 2, 5, 20+ concurrent events.

---

## 2. Storage & Sync Tests (`CalendarStorageTests` & `CalendarSyncTests`)

- **SQLite / GRDB:**
  - In-memory & temporary WAL database tests for every `DatabaseMigrator` step.
  - Range-query accuracy for multi-day events starting before and ending after the queried window.
  - FTS5 search ranking and special-character escaping.
- **Mock Provider Sync:**
  - Protocol-mocked `URLSession` / `CalendarProvider` tests for Google `syncToken` pagination, 410 Gone full-resync fallback, Notion 3 req/s rate-limit throttling, and offline `pending_mutations` retry/conflict handling.

---

## 3. Performance & Memory Regression Gates

- **Benchmark Target:** Automated test inserting **5,000 events** (including 200 concurrent/overlapping events in one week) and asserting:
  - Date-range query completes in **< 2 ms**.
  - Overlap layout pass completes in **< 5 ms**.
- **Manual Profiling Checkpoints (Instruments):**
  - Run Time Profiler & Allocations before each milestone release to verify idle RAM stays within **30–80 MB** and scrolling maintains smooth **60 fps**.
