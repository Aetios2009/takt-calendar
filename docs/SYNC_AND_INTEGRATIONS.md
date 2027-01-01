# Sync & External Integrations

The `CalendarSync` module uses a **hybrid provider architecture**: it supports Apple's `EventKit` for zero-setup local calendars while also offering direct REST/CalDAV sync so users are never bottlenecked by `calaccessd` sync lag or missing provider features.

---

## 1. Provider Strategy

| Provider | Transport | Why We Support It |
| :--- | :--- | :--- |
| **Apple `EventKit`** | `EKEventStore` | Instant access to any calendar/reminder already configured in macOS System Settings (iCloud, Exchange, local) with zero extra login. |
| **Google Calendar** | Direct REST API v3 (`URLSession`) | Instant incremental `syncToken` updates, native Google Meet creation/links, Focus Time, Working Locations, and exact Google event colors—bypassing Apple `calaccessd` delays. |
| **CalDAV** *(Phase 4)* | RFC 4791 / 5545 over `URLSession` | Direct sync with Fastmail, Nextcloud, Radicale, and self-hosted calendars without requiring Apple Calendar as an intermediary. |
| **Notion** *(Phase 4)* | Notion REST API (`URLSession`) | Link Notion docs to events and optionally pull dated Notion database items into the grid, backed by SQLite caching and a strict 3 req/s token-bucket rate limiter. |

---

## 2. OAuth2 PKCE (Google & Notion)

- Uses **OAuth 2.0 with PKCE** (`ASWebAuthenticationSession` or loopback `http://127.0.0.1:<ephemeral_port>`).
- No client secret is embedded in the open-source binary.
- Tokens (access + refresh) are stored in the **macOS Keychain** (`kSecClassGenericPassword`) and refreshed transparently before expiry.
- **Note on Google OAuth Verification ($0):** During early open-source releases, users can either authorize an unverified test/public client (with Google's standard consent warning) or paste their own free Google Cloud OAuth Client ID in Settings.

---

## 3. Incremental Sync & Offline Queue

1. **Pull:**
   - `EventKit`: Observes `EKEventStoreChanged` notifications and performs windowed fetches.
   - Google / CalDAV: Stores `syncToken` / `ctag` per calendar; fetches only deltas and applies them in a single SQLite transaction.
2. **Push (Optimistic Local Writes):**
   - Creating, moving, or editing an event writes immediately to SQLite (`is_dirty = 1`) and enqueues a row in `pending_mutations`—so the UI responds in <16 ms even on an airplane.
   - A background sync actor drains `pending_mutations` with exponential backoff on network recovery.
3. **Conflict Resolution:**
   - Compares `etag` / `updated_at` on push; if the server has a newer version, applies server-wins by default for remote metadata while surfacing a non-intrusive toast if a local edit was superseded.
