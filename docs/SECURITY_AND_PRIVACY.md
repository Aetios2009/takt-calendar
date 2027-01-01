# Security, Privacy & Permissions

---

## 1. Privacy Guarantees

- **Zero Telemetry & Zero Analytics:** The app makes **no** outbound network requests except to calendar/integration endpoints explicitly configured by the user (e.g., Google Calendar, CalDAV server, Notion API, or user-initiated update checks).
- **Local-First Storage:** All cached events, search indexes, and preferences live strictly on the user's Mac (`~/Library/Application Support/<AppName>/`).
- **No Proprietary Backend:** No intermediate proxy servers see your calendar events, tokens, or availability.

---

## 2. Credential Management

- **macOS Keychain (`Security.framework`):** All OAuth2 access/refresh tokens and CalDAV passwords are stored in the user's login Keychain, never in `UserDefaults`, SQLite, or plain-text config files.
- **OAuth2 PKCE:** Uses ephemeral `S256` code verifiers, cryptographic `state`, and `127.0.0.1:<ephemeral_port>` loopback redirects (`NWListener`) via the system browser. Because Google's token endpoint mandates a non-confidential Desktop `client_secret` even with PKCE, Takt also supports **Bring Your Own Google Cloud OAuth Client** (`client_secret_*.json`) in `Settings → Accounts` for zero embedded client credentials (see [GOOGLE_OAUTH_AND_API_SPEC.md](./GOOGLE_OAUTH_AND_API_SPEC.md)).

---

## 3. macOS System Permissions (`Info.plist`)

The app requests only the minimum permissions needed for enabled features:
- `NSCalendarsFullAccessUsageDescription` — Requested only when the user enables Apple `EventKit` integration.
- `NSRemindersFullAccessUsageDescription` — Requested only when the user enables macOS Reminders integration.
- **Notifications (`UNUserNotificationCenter`)** — Requested on first launch or in Settings for upcoming meeting alerts.
- **Zero Invasive Permissions:** No Accessibility permission required for core features, no Screen Recording, no Microphone/Camera access.

---

## 4. Open-Source & Ad-Hoc Signing Considerations

- Because the app is distributed **unsandboxed and ad-hoc signed** ($0 Apple Developer setup), macOS Keychain items are scoped to the app's bundle identifier and ad-hoc signature.
- Users who upgrade via Homebrew or GitHub Releases keep their local SQLite database seamlessly; if an ad-hoc signature changes across builds, macOS may prompt once to allow Keychain access ("Always Allow").
