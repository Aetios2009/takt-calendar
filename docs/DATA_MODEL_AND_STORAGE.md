# Data Model & Local Storage (SQLite + GRDB)

All calendar data is persisted locally in a single SQLite database managed by **`GRDB.swift`** in **WAL (Write-Ahead Logging)** mode. This guarantees instant offline startup and non-blocking UI reads while background sync actors write updates.

---

## 1. Core Tables

### `accounts`
- `id` (`TEXT PRIMARY KEY`) — Stable UUID
- `provider` (`TEXT NOT NULL`) — `eventkit` | `google` | `caldav` | `notion` | `local`
- `display_name` (`TEXT NOT NULL`)
- `email_or_handle` (`TEXT`)
- `is_enabled` (`INTEGER NOT NULL DEFAULT 1`)
- `created_at` (`REAL NOT NULL`)

### `calendars`
- `id` (`TEXT PRIMARY KEY`)
- `account_id` (`TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE`)
- `remote_id` (`TEXT NOT NULL`)
- `title` (`TEXT NOT NULL`)
- `color_hex` (`TEXT NOT NULL`)
- `is_visible` (`INTEGER NOT NULL DEFAULT 1`)
- `is_read_only` (`INTEGER NOT NULL DEFAULT 0`)
- `is_primary` (`INTEGER NOT NULL DEFAULT 0`)
- `sync_token` (`TEXT`) — Provider incremental sync cursor / `ctag`

### `events`
- `id` (`TEXT PRIMARY KEY`)
- `calendar_id` (`TEXT NOT NULL REFERENCES calendars(id) ON DELETE CASCADE`)
- `remote_id` (`TEXT`)
- `ical_uid` (`TEXT`)
- `title` (`TEXT NOT NULL`)
- `notes` (`TEXT`)
- `location` (`TEXT`)
- `meeting_url` (`TEXT`) — Extracted video call link
- `start_timestamp` (`REAL NOT NULL`) — UTC Unix epoch seconds
- `end_timestamp` (`REAL NOT NULL`) — UTC Unix epoch seconds
- `timezone_id` (`TEXT NOT NULL`)
- `is_all_day` (`INTEGER NOT NULL DEFAULT 0`)
- `rrule` (`TEXT`) — RFC 5545 recurrence rule (NULL for single events)
- `recurrence_end_timestamp` (`REAL`) — Precomputed bound for fast range filtering
- `exdates_json` (`TEXT`) — JSON array of excluded UTC timestamps
- `recurring_master_id` (`TEXT`) — Set on `RECURRENCE-ID` exception instances
- `status` (`TEXT NOT NULL DEFAULT 'confirmed'`) — `confirmed` | `tentative` | `cancelled`
- `event_type` (`TEXT NOT NULL DEFAULT 'default'`) — `default` | `focusTime` | `workingLocation` | `outOfOffice`
- `etag` (`TEXT`)
- `updated_at` (`REAL NOT NULL`)
- `is_dirty` (`INTEGER NOT NULL DEFAULT 0`) — Pending local edit for offline sync

### `notion_links`
- `event_id` (`TEXT NOT NULL REFERENCES events(id) ON DELETE CASCADE`)
- `notion_page_id` (`TEXT NOT NULL`)
- `notion_url` (`TEXT NOT NULL`)
- `page_title` (`TEXT`)
- `cached_at` (`REAL NOT NULL`)

### `pending_mutations`
- `id` (`INTEGER PRIMARY KEY AUTOINCREMENT`)
- `account_id` (`TEXT NOT NULL`)
- `entity_type` (`TEXT NOT NULL`) — `event`
- `entity_id` (`TEXT NOT NULL`)
- `operation` (`TEXT NOT NULL`) — `create` | `update` | `delete`
- `payload_json` (`TEXT NOT NULL`)
- `retry_count` (`INTEGER NOT NULL DEFAULT 0`)
- `created_at` (`REAL NOT NULL`)

---

## 2. Indexing Strategy

- `idx_events_range` on `events(calendar_id, start_timestamp, end_timestamp)` — Powers microsecond viewport queries for single events.
- `idx_events_recurring` on `events(calendar_id, rrule, recurrence_end_timestamp) WHERE rrule IS NOT NULL` — Fetches only active recurring masters that could intersect the visible window.
- `idx_events_remote` on `events(calendar_id, remote_id)` — Fast lookup during incremental provider sync.
- Optional **FTS5 virtual table** (`events_fts`) on `(title, location, notes)` for instant `Cmd+K` and `/` search across years of history.

---

## 3. Migrations & Portability

- Managed via `GRDB.DatabaseMigrator` with forward-only, deterministic numbered migrations (`v1_initial`, `v2_fts`, etc.).
- Because $0 distribution avoids CloudKit, user preferences and calendar sets are stored cleanly in `UserDefaults` / JSON and can be exported/imported as a single `.json` backup.
