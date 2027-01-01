# First Build: Ugly Functional MVP ("Tracer Bullet")

> **CRITICAL BUILD RULE:** Do **not** build the polished Notion Calendar / Horin visual UI first. Before any custom AppKit styling, themes, or visual polish, our **very first build** will be an intentionally **ugly, barebones functional MVP** designed solely to prove that the hardest real-world plumbing—especially **Google OAuth2 PKCE + two-way Google Calendar REST API sync + SQLite persistence**—actually works reliably on macOS.

---

## 1. Why Build the Ugly MVP First?

1. **De-risk the hardest external dependency early:** Google OAuth consent, localhost loopback redirects, Keychain token refresh, `syncToken` incremental sync, and two-way mutations are where silent bugs hide.
2. **Fast iteration loop:** A plain SwiftUI `List` / `Form` lets us inspect raw events, sync tokens, errors, and HTTP status codes immediately without fighting layout math.
3. **Clean separation:** Once Google OAuth + `GoogleSyncActor` + `CalendarStorage` are battle-tested in the ugly MVP, we swap/layer the polished `CalendarUI` (`TimeGridView`, themes, sidebar, inspector) right on top of the exact same `CalendarCore`, `CalendarStorage`, and `CalendarSync` modules.

---

## 2. Scope of the Ugly Functional MVP

### Included (Must Work End-to-End)
- **Google OAuth2 PKCE Login:** Sign in via system browser + `127.0.0.1` loopback listener (`NWListener`), exchange auth code (with Desktop `client_secret` + PKCE `code_verifier`, supporting BYO `client_secret_*.json`) for access + refresh tokens, store securely in macOS Keychain, and handle single-flight token refresh + sign-out.
- **Multi-Account Support:** Connect 1+ Google accounts and list all calendars (`calendarList.list`).
- **Incremental Sync (`syncToken`):** Initial pull into SQLite (`GRDB.swift`), subsequent delta sync, and `410 Gone` automatic recovery.
- **Ugly Barebones UI (Plain SwiftUI):**
  - Simple account status & "Sign in with Google" / "Sync Now" / "Sign Out" buttons.
  - Plain list of calendars with basic checkboxes.
  - Plain chronological list of upcoming events (title, start/end, calendar name, `recurringEventId` / `status` debug info).
  - Ugly create / edit / delete form (`TextField` + `DatePicker` + "Save" / "Delete") that writes locally to SQLite (`pending_mutations`) and pushes to Google Calendar REST API (`POST` / `PATCH` / `DELETE`).
- **Debug / Diagnostics Log Drawer:** Live visible log of OAuth state, sync HTTP codes, and `pending_mutations` queue so issues are obvious immediately.

### Explicitly Excluded from the Ugly MVP
- Custom AppKit `TimeGridView`, themes (`Gruvbox`, `Catppuccin`, etc.), typography polish, or animations.
- Mini-month picker, world clock, Month/Agenda/9-Day views, floating inspector popover.
- Menu bar countdown popover, shortcuts, or `.ics` import/export (can be added right after or as Phase 1b).

---

## 3. Exit Criteria (When We Move to the Pretty App)

We only move on from the Ugly MVP to Milestone 1 visual craft when we have verified in real usage against a real Google account:
1. Signing in, closing the app, reopening, and refreshing expired tokens works without re-prompting.
2. Creating, editing, and deleting single + recurring events syncs accurately both ways (App → Google and Google Web → App).
3. Offline edits queue in `pending_mutations` and flush cleanly once network returns.
4. Multiple Google accounts stay cleanly isolated in Keychain and SQLite.
