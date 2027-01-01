# Google OAuth 2.0 & Calendar REST API v3 Specification

> **Status:** Locked Design Specification (Pre-Implementation)
> **Applies To:** `CalendarSync` (`GoogleOAuthClient`, `GoogleSyncActor`, `KeychainStore`), `CalendarStorage`, and **Milestone 0.5 (Ugly Functional MVP)** through **Milestone 4**.
> **Design Rule (Low-Bloat + Notion Calendar Parity):** Match Notion Calendar's reliability and user-facing ergonomics for Google sign-in, recurring edits, Meet links, and guest updates—while preserving Takt's zero-server, minimal-scope, local-first architecture.

---

## 1. Google OAuth 2.0 PKCE & `$0` Open-Source Strategy

### 1.1 Client Type, Loopback Listener & Browser Flow
Takt uses a **Google "Desktop app" OAuth 2.0 client** paired with **PKCE (`S256`)**, a temporary **loopback HTTP listener (`127.0.0.1:0`)**, and the user's **default system browser** (`NSWorkspace.shared.open`).

- **Why `NWListener` on `127.0.0.1:0` instead of `ASWebAuthenticationSession`:**
  1. `ASWebAuthenticationSession` on macOS only intercepts custom URL schemes (requiring hardcoded `Info.plist` entries) or `https://` Universal Links (requiring Associated Domains and a paid `$99/yr` Apple Developer provisioning profile). It does **not** support `http://127.0.0.1:<port>` loopback redirects.
  2. Google's **Desktop app** client enables `http://127.0.0.1:<ephemeral_port>` automatically per RFC 8252 §7.3 with zero redirect-URI pre-registration—making both the built-in client and user-supplied **Bring Your Own (BYO) Client IDs** work seamlessly on `$0` ad-hoc signed builds.
  3. Opening the system browser (`NSWorkspace.shared.open`) lets users authorize with their existing Chrome/Safari/Arc/Firefox Google session without re-entering passwords or hardware 2FA inside an isolated webview.

### 1.2 The Google `client_secret` + PKCE Quirk
- Unlike standard RFC 7636 public clients, **Google's token endpoint (`https://oauth2.googleapis.com/token`) requires `client_secret` for "Desktop app" clients**, returning `400 invalid_request: client_secret is missing` if omitted—even when `code_verifier` is provided.
- Google explicitly classifies Desktop app `client_secret` values as **non-confidential** (safe to include in open-source native desktop clients alongside PKCE).
- **Security stance:** PKCE (`code_verifier` / `code_challenge_method=S256`) + cryptographic `state` remain mandatory on every authorization flow to prevent authorization-code interception on localhost. Users who prefer zero shared client credentials can supply their own Google Cloud `client_secret_*.json` (see §1.3).

### 1.3 Handling Google's Unverified App & 100-User Cap (`$0` Rollout Plan)
Google classifies Calendar API scopes as **Sensitive** (not Restricted), meaning **no paid CASA security audit (`$15k–$75k`) is required**—Google OAuth Verification is **`$0`**. However, unverified apps face strict limits:

| OAuth Publishing State | User Limit | Refresh Token Lifetime | UX Impact |
| :--- | :--- | :--- | :--- |
| **Testing (Unverified)** | 100 manually listed test emails | **Expires every 7 days** | Blocked (`403 access_blocked`) for non-testers; weekly re-login |
| **Production (Unverified)** | **100 lifetime user grants** | Persistent (until revoked) | Scary *"Google hasn't verified this app"* interstitial |
| **Production (Verified — Sensitive)** | Unlimited | Persistent | Clean standard Google consent screen (`$0` cost) |

**Two-Stage Rollout:**
1. **Milestones 0.5–3 (BYO Client ID First + Optional Built-In Client):**
   - `Settings → Accounts` supports **Bring Your Own Google Cloud OAuth Client** as a first-class flow: users can drop or import Google's downloaded `client_secret_*.json` (or paste `Client ID` + `Client Secret`), stored per-account in macOS Keychain.
   - Include a concise 5-minute setup guide in the repository README (`Enable Google Calendar API → OAuth Consent Screen → Create Desktop App Client → Download JSON`). Using a personal project in unverified Production avoids the 7-day token expiration and 100-user public cap completely.
   - Optionally ship a default Desktop Client ID in public builds for quick evaluation (with clear UI notice if unverified limits apply).
2. **Milestone 4 (Public Release Verification):**
   - Submit Takt's official Desktop Client ID for **free Google Sensitive-Scope OAuth Verification** using a GitHub Pages homepage, Privacy Policy URL, scope justification, and an unlisted YouTube demo video showing the full sign-in and sync flow.
   - Keep **BYO Client ID** permanently available in `Settings → Accounts` for privacy/power users.

### 1.4 Loopback OAuth Sequence & Security Guards
1. Generate 32-byte random `code_verifier` (base64url) → compute `code_challenge = base64url(SHA256(code_verifier))`, and 32-byte random `state`.
2. Start `NWListener` bound strictly to `127.0.0.1` on port `0`; read assigned ephemeral `port`.
3. Open `https://accounts.google.com/o/oauth2/v2/auth` with:
   - `client_id`, `redirect_uri=http://127.0.0.1:<port>/callback`, `response_type=code`
   - `scope` (space-delimited list from §1.5)
   - `code_challenge`, `code_challenge_method=S256`, `state`
   - `access_type=offline`, `prompt=consent select_account` *(guarantees `refresh_token` is issued even on multi-account re-link)*
4. Enforce a **180-second timeout** and a **Cancel Sign-In** button in the UI to tear down the listener cleanly.
5. On incoming HTTP `GET /callback`:
   - Validate `state` matches exactly; reject mismatches with `400`.
   - Handle `error=access_denied` gracefully (return clean HTML page, cancel flow without error alert).
   - Respond immediately with a minimal `200 OK` HTML confirmation (*"Signed in to Takt. You may close this tab."*), close the socket, and call `NSApp.activate(ignoringOtherApps: true)`.
6. Exchange `code` + `code_verifier` + `client_id` + `client_secret` + `redirect_uri` at `POST https://oauth2.googleapis.com/token`.
7. Fetch account identity from `GET https://openidconnect.googleapis.com/v1/userinfo` (`sub`, `email`, `name`, `picture`) and persist tokens in Keychain + account row in SQLite.

### 1.5 Exact OAuth Scopes (Minimal Least-Privilege Set)

| Scope | Sensitivity | Purpose |
| :--- | :--- | :--- |
| `https://www.googleapis.com/auth/calendar.events` | Sensitive | Two-way read/write on events, recurrences, attendees, and Meet links |
| `https://www.googleapis.com/auth/calendar.calendarlist.readonly` | Sensitive | Read `calendarList.list` metadata, colors, timezone, and `accessRole` (narrower than `calendar.readonly`) |
| `openid` | Non-sensitive | Standard OpenID Connect identity verification (`sub`) |
| `https://www.googleapis.com/auth/userinfo.email` | Non-sensitive | Display account email and match `is_self` / `is_organizer` attendees |
| `https://www.googleapis.com/auth/userinfo.profile` | Non-sensitive | Display account `display_name` and `avatar_url` in Left Sidebar & `Settings → Accounts` |

- **Explicitly Excluded Scopes:** No `contacts.readonly`, no `people.readonly`, no `gmail.*`, no `drive.*`, and no `calendar` (full calendar settings/ACL deletion scope).

### 1.6 Keychain Storage & Single-Flight Token Refresh
- **Keychain Item Schema (`Security.framework`):**
  - `kSecClass`: `kSecClassGenericPassword`
  - `kSecAttrService`: `"com.aetios2009.takt.oauth"`
  - `kSecAttrAccount`: `<account_uuid>`
  - `kSecValueData`: JSON blob containing `{ accessToken, refreshToken, expiresAt, scopes, clientId, clientSecret }` (only stored for BYO/custom credentials or resolved client config).
- **Single-Flight Refresh (`GoogleSyncActor`):**
  - Refresh proactively when `Date() >= expiresAt - 120s`, or reactively on `HTTP 401`.
  - Coalesce concurrent refresh requests per account via an in-flight `Task<OAuthTokens, Error>?` property inside `GoogleSyncActor` so simultaneous calendar requests never race and trigger token revocation.
  - Note: Google may rotate or omit `refresh_token` on refresh responses; **preserve the existing `refresh_token`** unless the response explicitly includes a new one.
- **Revocation / `invalid_grant`:**
  - If `/token` returns `400 invalid_grant`, stop polling for that account immediately, mark `needsReauth = true` in runtime state, and surface a non-intrusive **Reconnect** indicator in Sidebar / Settings / Menu Bar (without clearing local cached events until the user signs out).

---

## 2. Google Calendar REST API v3 Sync Engine

Base URL: `https://www.googleapis.com/calendar/v3`

### 2.1 Calendar List Sync (`users/me/calendarList`)
- Fetch `GET /users/me/calendarList?minAccessRole=freeBusyReader&showHidden=false` (paginate via `nextPageToken`).
- Map fields to `calendars`:
  - `remote_id`: `item.id`
  - `title`: `summaryOverride ?? summary`
  - `is_primary`: `item.primary ?? false`
  - `access_role`: `item.accessRole` (`"owner"` | `"writer"` | `"reader"` | `"freeBusyReader"`)
  - `is_read_only`: `1` when `accessRole` is `"reader"` or `"freeBusyReader"`, else `0`
  - `color_id`: `item.colorId` (`"1"`–`"24"`)
  - `color_hex`: `item.backgroundColor` (and/or mapped theme slot; see §2.6)
  - `is_visible`: On **first discovery** of a calendar, initialize from `item.selected ?? true`; thereafter preserve the user's local Takt sidebar toggle.
- If a calendar disappears from `calendarList.list` (unsubscribed/revoked on Google), delete its local `calendars` row in SQLite (cascading its events) after checking for dirty local mutations.

### 2.2 Initial Sync, `syncToken` Pagination & `410 Gone` Recovery

| Phase | Request Parameters | Critical Rules |
| :--- | :--- | :--- |
| **Initial Full Sync** (`sync_token == NULL`) | `GET /calendars/{calId}/events?singleEvents=false&showDeleted=false&maxResults=2500` | Pulls **full calendar history** so `RRULE` masters (and Milestone 2 FTS5 `Cmd+F` search) are 100% complete. Follow `nextPageToken` until exhausted; store `nextSyncToken` **only from the final page**. |
| **Incremental Sync** (`sync_token != NULL`) | `GET /calendars/{calId}/events?syncToken={token}&singleEvents=false&maxResults=2500` | **Never** pass `timeMin`, `timeMax`, `orderBy`, `q`, or `showDeleted=false` with `syncToken` (Google rejects them with `400`). Google automatically returns deleted items with `status: "cancelled"`. |
| **`HTTP 410 Gone`** | Automatic fallback to Initial Full Sync | Clear `sync_token = NULL`, delete non-dirty remote events for that calendar (`is_dirty = 0`), fetch all pages from scratch, and commit the new snapshot + `nextSyncToken` inside a **single GRDB write transaction**. |

- **Transaction Atomicity:** Do not persist an updated `sync_token` until **all pages** of that sync pass succeed and are written inside one SQLite transaction. If page 2 fails (offline/timeout), roll back so the next sync retries cleanly from the previous `sync_token`.

### 2.3 `singleEvents=false`, Recurring Masters, Exceptions & Cancelled Occurrences
Because Takt stores masters and expands `RRULE` on demand in `CalendarCore`:
1. **Recurring Master:** `recurrence` array present (`["RRULE:..."]`, optionally `EXDATE` / `RDATE` lines), `recurringEventId == nil`.
   - Extract `RRULE` into `events.rrule`; parse any inline `EXDATE`s into `exdates_json`; precompute `recurrence_end_timestamp` when `UNTIL` or `COUNT` bounds the series (`NULL` if infinite).
2. **Modified Exception (`RECURRENCE-ID`):** `recurringEventId != nil`, `status != "cancelled"`.
   - Store as a row in `events` with `recurring_master_id = localMasterId`, `recurrence_id = originalStartTimeEpoch`, `remote_id = item.id`.
   - Local `RRULE` expander suppresses the base master occurrence at `recurrence_id` whenever an exception row matches that timestamp.
3. **Deleted Single Occurrence (`status: "cancelled"` + `recurringEventId != nil`):**
   - Google does **not** add `EXDATE` to the master when a user deletes one occurrence on Google Calendar Web; it emits a cancelled exception item with `recurringEventId` and `originalStartTime`.
   - **Takt Storage Rule:** Keep/upsert this exception row in `events` with `status = 'cancelled'`, `recurring_master_id = localMasterId`, `recurrence_id = originalStartTimeEpoch`, and `remote_id = item.id` (preserving `remote_id` makes subsequent incremental syncs and potential un-cancellations idempotent). Local query/expansion skips base occurrences suppressed by any `cancelled` or modified exception row matching `recurrence_id`.
4. **Deleted Master or Single Event (`status: "cancelled"` + `recurringEventId == nil`):**
   - Delete the matching row from `events` (and any child rows with `recurring_master_id == deletedId`).
5. **All-Day vs. Timed Parsing:**
   - **All-Day (`start.date != nil`):** Parse `"YYYY-MM-DD"` as midnight (`00:00:00`) in the **local/display date** convention (`is_all_day = 1`); Google `end.date` is exclusive (matching RFC 5545).
   - **Timed (`start.dateTime != nil`):** Parse RFC 3339 timestamp to UTC Unix epoch; store `timezone_id` from `start.timeZone ?? calendar.timeZone ?? "UTC"`.

### 2.4 Recurring Event Edit Flows (App → Google)
Aligned with [EVENT_WORKFLOWS_AND_ICS.md](./EVENT_WORKFLOWS_AND_ICS.md) §5.3:

| User Choice | Google Calendar REST API Operations |
| :--- | :--- |
| **`This event` (Edit)** | Resolve the exception's Google `remote_id` (existing exception `remote_id`, or `GET /events/{masterId}/instances?originalStart=...`, or deterministic Google instance ID `{masterId}_{yyyyMMddTHHmmssZ}` / `{masterId}_{yyyyMMdd}`). `PATCH /events/{instanceId}` with edited fields. |
| **`This event` (Delete)** | `DELETE /events/{instanceId}` (or `PATCH` `status: "cancelled"` on `{instanceId}`). Locally marks/stores `cancelled` exception row at `recurrence_id`. |
| **`All events` (Edit / Delete)** | `PATCH` or `DELETE /events/{masterRemoteId}`. On `PATCH`, clear locally superseded exceptions to mirror Google's master update. |
| **`This and following events` (Edit)** | Multi-step ordered workflow:<br>1. Compute `UNTIL` immediately before `splitStart` (`splitStart - 1s` UTC `YYYYMMDDTHHMMSSZ` for timed; previous day `YYYYMMDD` for all-day). If the old master used `COUNT`, **convert `COUNT` to `UNTIL`** (matching Notion Calendar & Google Calendar Web).<br>2. `PATCH /events/{oldMasterId}` with truncated `recurrence`.<br>3. `POST /events` creating a **new master series** starting at the edited occurrence.<br>4. Re-parent or clean up any future exceptions (`recurrence_id >= splitStart`). |
| **`This and following events` (Delete)** | Steps 1–2 above (truncate old master's `UNTIL` before `splitStart`, or `DELETE` old master if `splitStart` is the first occurrence) + delete any future exception instances on Google (`recurrence_id >= splitStart`). |

- **Offline Ordering:** `pending_mutations` records a composite/chained payload (or ordered operations linked by local UUID) so offline `"This and following"` splits replay in strict `PATCH old → POST new` order when connectivity returns.

### 2.5 Attendees, `sendUpdates`, Google Meet & Event Types
- **`sendUpdates` Query Parameter (`POST` / `PATCH` / `DELETE`):**
  - **Milestone 0.5 (Ugly MVP):** Defaults to `sendUpdates=none` (with an explicit opt-in checkbox in the debug form) so test edits never accidentally email real contacts.
  - **Milestone 1+ (Notion Calendar Parity):**
    - Solo events (`0` non-self guests) or private-only edits (`reminders`, `transparency`, `visibility`): always `sendUpdates=none` (no prompt).
    - Schedule/guest edits with `>= 1` non-self guest and modify permission: prompt **`Send` (`sendUpdates=all`)** / **`Don't send` (`sendUpdates=none`)** / **`Cancel`**, persisted in the `pending_mutations` payload.
    - RSVP-only updates by an attendee (`is_self == 1`): `PATCH` the event's `attendees` entry with `sendUpdates=none` (Google handles organizer RSVP status propagation automatically).
- **Google Meet Links (`conferenceDataVersion=1`):**
  - Pass `?conferenceDataVersion=1` on `POST` / `PATCH` whenever creating, reading, or preserving Google Meet data.
  - Clicking **Add Google Meet** generates:
    ```json
    "conferenceData": {
      "createRequest": {
        "requestId": "<UUID>",
        "conferenceSolutionKey": { "type": "hangoutsMeet" }
      }
    }
    ```
  - Store the returned `conferenceData` JSON in `events.conference_json` and extract the primary video URI (`entryPoints.first(where: { $0.entryPointType == "video" })?.uri ?? hangoutLink`) into `events.meeting_url`.
- **Special Google `eventType` Values:**
  - Read `item.eventType` (`"default"` | `"focusTime"` | `"workingLocation"` | `"outOfOffice"`).
  - Preserve unknown sub-properties (`focusTimeProperties`, `workingLocationProperties`, `outOfOfficeProperties`) safely when syncing so Takt never strips metadata on unrelated edits.

### 2.6 Mapping Google `colorId` (1–11 Event, 1–24 Calendar) to Takt's 8 Curated Themes
Per [VISUAL_SPEC.md](./VISUAL_SPEC.md) §14.3, Takt ships **8 curated themes**, each with a **6-color calendar/event palette** (`Blue`, `Purple`, `Green`, `Amber`, `Red`, `Teal`).

- **Lossless Round-Trip Storage:**
  - Store Google's raw `colorId` in `calendars.color_id` (`"1"`–`"24"`) and `events.color_id` (`"1"`–`"11"`), plus Google's `backgroundColor` hex in `calendars.color_hex`.
  - When pushing edits back to Google, send `events.color_id` verbatim so Google Calendar Web colors stay intact.
- **Deterministic Mapping to Theme Slots:**
  - **Event `colorId` (`1`–`11`):**
    | Google `colorId` | Google Name | Takt Theme Slot |
    | :--- | :--- | :--- |
    | `7` *(Peacock)*, `9` *(Blueberry)* | Cyan / Indigo | **`Blue`** |
    | `1` *(Lavender)*, `3` *(Grape)* | Periwinkle / Violet | **`Purple`** |
    | `2` *(Sage)*, `10` *(Basil)* | Mint / Forest | **`Green`** |
    | `5` *(Banana)*, `6` *(Tangerine)* | Yellow / Orange | **`Amber`** |
    | `4` *(Flamingo)*, `11` *(Tomato)* | Coral / Crimson | **`Red`** |
    | `8` *(Graphite)* | Neutral Gray | **`Teal`** *(or muted neutral `text.secondary` accent)* |
  - **Calendar `colorId` (`1`–`24`):** Mapped via perceptual RGB/hue distance (or static 24-entry table) to the nearest of the 6 theme slots (`Blue`, `Purple`, `Green`, `Amber`, `Red`, `Teal`).
  - **Optional Low-Bloat Toggle:** `Settings → General` may include a single checkbox **`Use original Google colors`** (Default: `OFF`, using curated theme colors for visual harmony; when `ON`, renders `calendars.color_hex` / Google's `colors.get` hexes directly). No custom hex picker UI.

### 2.7 Rate Limits, Exponential Backoff & Offline Conflict Resolution

- **Rate Limits & Transient Failures (`403 rateLimitExceeded` / `userRateLimitExceeded`, `429`, `500`–`504`):**
  - Honors `Retry-After` header when present.
  - Otherwise applies **exponential backoff with full jitter**:
    - Active mutation queue (`pending_mutations`): `1s → 2s → 4s → 8s → 16s → 32s → 60s` cap (max 8 attempts before surfacing a manual **Retry** error banner on that mutation).
    - Background polling: `30s → 1m → 2m → 5m → 15m` cap scoped strictly per failing account ([LIFECYCLE_AND_OPERATIONS.md](./LIFECYCLE_AND_OPERATIONS.md) §3.3).
- **Optimistic Concurrency & Conflict UX (`etag` / `412 Precondition Failed`):**
  - Every `PATCH` and `DELETE` from `pending_mutations` sends `If-Match: "<stored_etag>"` (unless the user explicitly chose **Re-apply mine**).
  - **On `412 Precondition Failed` (remote event changed while offline):**
    1. Fetch the latest server event via `GET /events/{remoteId}`.
    2. **Default (Server Wins):** Commit the server version into SQLite (`is_dirty = 0`), remove the stale `pending_mutations` row, and show a non-intrusive toast:
       *"‘<Event Title>’ was updated remotely; your offline edit was replaced."* with a **`Re-apply mine`** action button (no blocking modal).
    3. Clicking **`Re-apply mine`** enqueues a force-update (`If-Match` omitted or updated to the new `etag`) with the user's local snapshot.
  - **On `404 Not Found` / `410 Gone` during `PATCH` / `DELETE`:**
    - For `DELETE`: treat as already deleted remotely, purge local row + clear mutation cleanly.
    - For `PATCH`: remove stale mutation and delete local event (or prompt **Recreate event** toast if the user edited a remotely deleted event).

---

## 3. Ugly MVP (Milestone 0.5) Verification Checklist

Before moving from the Ugly Functional MVP ([UGLY_MVP_FIRST_BUILD.md](./UGLY_MVP_FIRST_BUILD.md)) to Milestone 1 UI craft, `GoogleOAuthClient` and `GoogleSyncActor` must pass real-world checks against live Google accounts:
1. Sign in via `127.0.0.1` loopback (both built-in and BYO `client_secret_*.json`) for **2+ Google accounts**, quit app, relaunch, and verify Keychain token load + single-flight refresh works silently.
2. Initial full pull (`singleEvents=false`), incremental `syncToken` delta pull, and simulated `410 Gone` full resync complete without duplicate rows or lost local changes.
3. Two-way create, edit, and delete of single events + recurring events (`This`, `This and following`, `All`) + deleted Google occurrences (`status: "cancelled"`) round-trip accurately with `sendUpdates=none` default.
4. Offline mutations queue in `pending_mutations`, flush automatically when `NWPathMonitor` regains `.satisfied`, and surface `412` conflicts cleanly in the debug log / toast.
