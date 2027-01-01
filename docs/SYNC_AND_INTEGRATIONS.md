# Sync & External Integrations

For the MVP, `CalendarSync` focuses on **direct Google Calendar REST API v3** (multi-account two-way sync) paired with **local / `.ics` calendar import & export**—giving users instant `syncToken` updates, native Google Meet links, Focus Time, Working Locations, and exact Google event colors without `calaccessd` lag or proprietary middleware.

Additional providers (**Apple `EventKit`**, **CalDAV**, and **Notion**) are intentionally deferred to post-MVP milestones (see [FUTURE_FEATURES.md](./FUTURE_FEATURES.md)).

---

## 1. Provider Strategy

| Provider | Transport | Phase | Why We Support It |
| :--- | :--- | :--- | :--- |
| **Google Calendar** | Direct REST API v3 (`URLSession`) | **MVP** | Instant incremental `syncToken` updates, multi-account two-way sync, native Google Meet creation/links, Focus Time, Working Locations, and exact Google event colors—bypassing Apple `calaccessd` delays. |
| **Local / `.ics`** | RFC 5545 file import/export | **MVP** | Zero-account local calendars and `.ics` file import/export for offline or non-Google workflows. |
| **Apple `EventKit`** | `EKEventStore` | **Post-MVP** | Instant access to any calendar/reminder configured in macOS System Settings (iCloud, Exchange, local) with zero extra login. |
| **CalDAV** | RFC 4791 / 5545 over `URLSession` | **Post-MVP** | Direct sync with Fastmail, Nextcloud, Radicale, and self-hosted calendars without requiring Apple Calendar as an intermediary. |
| **Notion** | Notion REST API (`URLSession`) | **Post-MVP** | Link Notion docs to events and optionally pull dated Notion database items into the grid, backed by SQLite caching and a strict 3 req/s token-bucket rate limiter. |

---

## 2. OAuth2 PKCE (Google MVP & Future Notion)

See [GOOGLE_OAUTH_AND_API_SPEC.md](./GOOGLE_OAUTH_AND_API_SPEC.md) for the complete OAuth 2.0 and REST API v3 specification.

- Uses **OAuth 2.0 with PKCE (`S256`)** via a **Desktop app** client, a temporary `NWListener` loopback HTTP listener (`http://127.0.0.1:<ephemeral_port>/callback`), and the user's default system browser (`NSWorkspace.shared.open`).
- Requests only the minimal scopes needed: `calendar.events`, `calendar.calendarlist.readonly`, `openid`, `userinfo.email`, and `userinfo.profile`.
- **Google `client_secret` & `$0` Verification Reality:** Google requires Desktop app clients to send their non-confidential `client_secret` on `/token` even when PKCE is enabled. Users can either authorize the app's Desktop client (free Sensitive-scope Google verification targeted for Milestone 4) or import their own Google Cloud `client_secret_*.json` (BYO Client ID) in `Settings → Accounts`.
- Tokens (access + refresh) and optional BYO client credentials are stored in the **macOS Keychain** (`kSecClassGenericPassword`) and refreshed via single-flight coalescing before expiry.

---

## 3. Incremental Sync & Offline Queue

1. **Pull:**
   - **Google (MVP):** Stores `sync_token` per calendar; fetches only deltas and applies them in a single SQLite transaction (falling back to a full windowed sync on HTTP `410 Gone`).
   - **Post-MVP (`EventKit` / `CalDAV`):** `EventKit` observes `EKEventStoreChanged` notifications for windowed fetches; `CalDAV` stores `ctag` / `sync-token` per calendar.
2. **Push (Optimistic Local Writes):**
   - Creating, moving, or editing an event writes immediately to SQLite (`is_dirty = 1`) and enqueues a row in `pending_mutations`—so the UI responds in <16 ms even on an airplane.
   - A background sync actor drains `pending_mutations` with exponential backoff on network recovery.
3. **Conflict Resolution:**
   - Compares `etag` / `updated_at` on push; if the server has a newer version, applies server-wins by default for remote metadata while surfacing a non-intrusive toast if a local edit was superseded.
