# First Build: Ugly Functional MVP ("Tracer Bullet")

> **CRITICAL BUILD RULE:** Do **not** build the polished visual UI first. Before any custom AppKit styling, themes, or visual polish, our **very first build** will be an intentionally **ugly, barebones functional MVP** designed solely to prove that the hardest real-world plumbing—especially **Google OAuth2 PKCE + two-way Google Calendar REST API sync + SQLite persistence**—actually works reliably on macOS.

> **Status:** Ready to build once remaining UI/UX design threads are locked down. SQLite schema `v3_google_and_invites`, domain models, and `EventStore` helpers (`replaceAttendees`, `fetchAttendees`, `deleteAccountAndData`, `resetCloudCache`) are already prepared.

---

## 1. Why Build the Ugly MVP First?

1. **De-risk the hardest external dependency early:** Google OAuth consent, localhost loopback redirects, Keychain token refresh, `syncToken` incremental sync, and two-way mutations are where silent bugs hide.
2. **Fast iteration loop:** A plain SwiftUI `List` / `Form` lets us inspect raw events, sync tokens, errors, and HTTP status codes immediately without fighting layout math.
3. **Clean separation:** Once Google OAuth + `GoogleSyncActor` + `CalendarStorage` are battle-tested in the ugly MVP, we layer the polished `CalendarUI` (`TimeGridView`, themes, sidebar, inspector) right on top of the exact same `CalendarCore`, `CalendarStorage`, and `CalendarSync` modules.

---

## 2. 5-Minute Google Cloud Setup (BYO OAuth Desktop Client, `$0`)

Before running Milestone 0.5 locally, create a free personal OAuth client so you avoid the 7-day Testing token expiry and 100-user public cap (per [GOOGLE_OAUTH_AND_API_SPEC.md](./GOOGLE_OAUTH_AND_API_SPEC.md) §1.3):

1. Open [Google Cloud Console](https://console.cloud.google.com/) and create a project (e.g., `takt-dev`).
2. **APIs & Services → Library:** Enable **Google Calendar API**.
3. **OAuth Consent Screen (Google Auth Platform):** Choose **External** (or Internal for Workspace), fill app name `Takt Dev` and your email, add the 5 minimal scopes (`calendar.events`, `calendar.calendarlist.readonly`, `openid`, `userinfo.email`, `userinfo.profile`), and publish to **Production** (unverified personal use avoids 7-day refresh-token expiry).
4. **Clients / Credentials → Create Credentials → OAuth client ID:** Select **Desktop app**, name it `Takt macOS`, and download `client_secret_*.json`.
5. Keep that JSON outside the repo (never commit it!). You will import it right inside the Ugly MVP window, and `KeychainStore` stores it securely in your login Keychain.

---

## 3. File Blueprint for Milestone 0.5

| Module / Path | Responsibility |
| :--- | :--- |
| `Sources/CalendarSync/KeychainStore.swift` | `kSecClassGenericPassword` (`com.aetios2009.takt.oauth`) storing tokens & optional BYO client credentials per `account_uuid`. |
| `Sources/CalendarSync/GoogleOAuthClient.swift` | PKCE (`S256`) + cryptographic `state`, `NWListener` loopback on `127.0.0.1:0`, system browser launch, 180s timeout/cancel, token exchange & refresh, `userinfo` fetch, revoke. |
| `Sources/CalendarSync/GoogleCalendarDTOs.swift` | `Codable` DTOs for `calendarList`, `events` (`singleEvents=false`), `recurrence`, `conferenceData`, `attendees`, `eventType`, `colorId`, `etag`. |
| `Sources/CalendarSync/GoogleSyncActor.swift` | Single-flight token refresh, `calendarList` sync, full + `syncToken` incremental pull, `410 Gone` recovery, two-way `POST`/`PATCH`/`DELETE` (`If-Match` `etag`, `412` detection, `sendUpdates=none` default). |
| `Sources/CalendarSync/NetworkPathMonitor.swift` | `NWPathMonitor` wrapper exposing `.satisfied` / `.isConstrained` / `.isExpensive` to flush `pending_mutations` on reconnect. |
| `Sources/CalendarSync/SyncCoordinator.swift` | Multi-account isolation, exponential backoff with jitter, and live redacted diagnostic log stream. |
| `App/UglyMVPView.swift` | Barebones plain SwiftUI debug window (account status, BYO JSON picker, calendar checkboxes, raw event list, create/edit/delete form, live HTTP/`pending_mutations` log drawer). |

---

## 4. Scope of the Ugly Functional MVP

### Included (Must Work End-to-End)
- **Google OAuth2 PKCE Login:** Sign in via system browser + `127.0.0.1` loopback listener (`NWListener`), BYO `client_secret_*.json` picker, Keychain token storage, single-flight refresh, and clean sign-out (`deleteAccountAndData`).
- **Multi-Account Support:** Connect 2+ Google accounts and list all calendars (`calendarList.list`).
- **Incremental Sync (`syncToken`):** Initial pull (`singleEvents=false`) into SQLite (`GRDB.swift` `v3_google_and_invites`), subsequent delta sync, and `410 Gone` automatic recovery.
- **Ugly Barebones UI (`App/UglyMVPView.swift`):**
  - Account status + `Import client_secret.json` / `Sign in with Google` / `Sync Now` / `Sign Out` / `Reset Cloud Cache` buttons.
  - Plain list of calendars with checkboxes + `accessRole` & `syncToken` length debug info.
  - Plain chronological list of upcoming events (title, start/end, calendar, `recurringEventId`, `recurrenceID`, `status`, `etag`).
  - Ugly create / edit / delete form (`TextField` + `DatePicker` + `sendUpdates=none` default checkbox + `Save` / `Delete`) writing to SQLite + `pending_mutations` and pushing to Google REST API.
- **Debug / Diagnostics Log Drawer:** Live redacted stream of OAuth state, HTTP status codes, backoff timers, and `pending_mutations` queue depth.

### Explicitly Excluded from the Ugly MVP
- Custom AppKit `TimeGridView`, themes (`Gruvbox`, `Catppuccin`, etc.), typography polish, or animations.
- Mini-month picker, Month/Agenda/9-Day views, floating inspector popover.
- Menu bar countdown popover, shortcuts, or `.ics` import/export.

---

## 5. Step-by-Step Build & Verification Checklist

1. **Auth & Keychain:** Import `client_secret_*.json`, sign in with **2 Google accounts**, quit app (`Cmd+Q`), relaunch, and verify tokens load & refresh silently without re-prompting.
2. **Calendar Discovery:** Verify `calendarList.list` populates `calendars` (`color_id`, `access_role`, `is_read_only`, `is_primary`) cleanly per account.
3. **`syncToken` Pull & `410 Gone`:** Run initial full pull (`singleEvents=false`), confirm zero duplicate rows on delta sync, and simulate clearing/corrupting `sync_token` (`410 Gone`) to verify clean atomic rebuild.
4. **Two-Way Single & Recurring Events:** Create, edit, and delete single events + recurring events (`This`, `This and following`, `All`) and verify deleted single Google occurrences (`status: "cancelled"`) suppress the base slot in `RecurrenceEngine` (using `recurrenceID`). Default `sendUpdates=none` so real contacts are never emailed during testing.
5. **Offline Queue, `412` Conflict & Sign-Out:** Disconnect network, edit an event (confirm `pending_mutations` queues it), edit the same event on Google Web, reconnect (confirm `NWPathMonitor` flushes & surfaces `412 Precondition Failed`), then sign out of one account (confirm Keychain + SQLite + `pending_mutations` clean up without affecting the second account).

---

## 6. Exit Criteria (When We Move to Milestone 1 Visual Craft)

We re-enable automatic `ci.yml` triggers when Milestone 0.5 implementation starts, and we only move on to Milestone 1 polished UI once all 5 checklist steps above pass against live Google accounts.
