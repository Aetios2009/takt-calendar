# Data Model & Local Storage (SQLite + GRDB)

All calendar data is persisted locally in a single SQLite database managed by **`GRDB.swift`** in **WAL (Write-Ahead Logging)** mode. This guarantees instant offline startup and non-blocking UI reads while background sync actors write updates.

---

## 1. Core Tables

### `accounts`
- `id` (`TEXT PRIMARY KEY`) — Stable UUID
- `provider` (`TEXT NOT NULL`) — `eventkit` | `google` | `caldav` | `notion` | `local`
- `display_name` (`TEXT NOT NULL`)
- `email_or_handle` (`TEXT`)
- `avatar_url` (`TEXT`)
- `oauth_client_id` (`TEXT`) — Optional per-account BYO OAuth Client ID reference
- `is_enabled` (`INTEGER NOT NULL DEFAULT 1`)
- `created_at` (`REAL NOT NULL`)

### `calendars`
- `id` (`TEXT PRIMARY KEY`)
- `account_id` (`TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE`)
- `remote_id` (`TEXT NOT NULL`)
- `title` (`TEXT NOT NULL`)
- `color_id` (`TEXT`) — Provider palette ID (e.g., Google calendar `1`–`24`)
- `color_hex` (`TEXT NOT NULL`)
- `access_role` (`TEXT NOT NULL DEFAULT 'owner'`) — `owner` | `writer` | `reader` | `freeBusyReader`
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
- `recurrence_id` (`REAL`) — Original occurrence UTC epoch on exception instances
- `status` (`TEXT NOT NULL DEFAULT 'confirmed'`) — `confirmed` | `tentative` | `cancelled`
- `event_type` (`TEXT NOT NULL DEFAULT 'default'`) — `default` | `focusTime` | `workingLocation` | `outOfOffice`
- `organizer_email` (`TEXT`)
- `organizer_name` (`TEXT`)
- `is_organizer` (`INTEGER NOT NULL DEFAULT 1`)
- `guests_can_modify` (`INTEGER NOT NULL DEFAULT 0`)
- `guests_can_invite_others` (`INTEGER NOT NULL DEFAULT 1`)
- `guests_can_see_other_guests` (`INTEGER NOT NULL DEFAULT 1`)
- `transparency` (`TEXT NOT NULL DEFAULT 'opaque'`) — `opaque` (Busy) | `transparent` (Free)
- `visibility` (`TEXT NOT NULL DEFAULT 'default'`) — `default` | `public` | `private`
- `color_id` (`TEXT`) — Provider event palette ID (e.g., Google event `1`–`11`)
- `conference_json` (`TEXT`) — Raw provider conferencing payload (`conferenceData` / entry points)
- `reminders_json` (`TEXT`) — JSON array of `{method, minutes}` overrides
- `etag` (`TEXT`)
- `updated_at` (`REAL NOT NULL`)
- `is_dirty` (`INTEGER NOT NULL DEFAULT 0`) — Pending local edit for offline sync

### `event_attendees`
- `event_id` (`TEXT NOT NULL REFERENCES events(id) ON DELETE CASCADE`)
- `email` (`TEXT NOT NULL`)
- `display_name` (`TEXT`)
- `response_status` (`TEXT NOT NULL DEFAULT 'needsAction'`) — `needsAction` | `accepted` | `declined` | `tentative`
- `is_optional` (`INTEGER NOT NULL DEFAULT 0`)
- `is_organizer` (`INTEGER NOT NULL DEFAULT 0`)
- `is_self` (`INTEGER NOT NULL DEFAULT 0`)
- `comment` (`TEXT`)
- `PRIMARY KEY (event_id, email)`

### `recent_attendees`
- `email` (`TEXT PRIMARY KEY`) — Passively cached from synced events (no Contacts/People scope)
- `display_name` (`TEXT`)
- `last_seen_at` (`REAL NOT NULL`)
- `use_count` (`INTEGER NOT NULL DEFAULT 1`)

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
- `idx_events_master` on `events(calendar_id, recurring_master_id) WHERE recurring_master_id IS NOT NULL` — Fast lookup/reconciliation of `RECURRENCE-ID` and cancelled exceptions.
- Optional **FTS5 virtual table** (`events_fts`) on `(title, location, notes)` to power Post-MVP (Milestone 2) `Cmd+F` and `/` search across years of history.

---

## 3. Migrations & Portability

- Managed via `GRDB.DatabaseMigrator` with forward-only, deterministic numbered migrations (`v1_initial`, `v2_fts`, etc.).
- Because $0 distribution avoids CloudKit, user preferences and calendar sets are stored cleanly in `UserDefaults` / JSON and can be exported/imported as a single `.json` backup.
