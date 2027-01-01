# Technical Stack & Free Distribution Specification

This document defines the core technology choices, system integrations, local persistence, project structure, and **$0 / open-source** build and distribution model for the macOS Calendar app.

---

## 1. Design Goals & Constraints

- **Platform:** macOS (Apple Silicon / universal native `.app`).
- **Low-bloat & minimal footprint:** Zero bundled browser engines or runtimes (no Electron, no Chromium, no Node). Target ~30–80 MB idle RAM and ~5–20 MB `.app` size.
- **Single-language codebase:** **Swift (Swift 6)** end-to-end.
- **High visual craft:** Native macOS typography (`SF Pro` with `.monospacedDigit()`), SF Symbols, Dark Mode, vibrancy/materials, and smooth 60Hz native responsiveness.
- **100% Free & Open Source:** Buildable, runnable, and distributable via GitHub Releases and Homebrew with **$0** in Apple Developer fees.

---

## 2. Core Technology Stack

| Layer | Choice | Rationale |
| :--- | :--- | :--- |
| **Language** | **Swift 6** | Compiles via LLVM to native machine code with ARC (deterministic memory, no GC pauses) and direct access to all macOS frameworks. |
| **UI Framework** | **SwiftUI + Selective AppKit** | **SwiftUI (~85%)** for sidebars, inspectors, settings, `NSStatusItem` popover, transitions, and SF Symbols. **AppKit (~15%)** (`NSViewRepresentable`, `NSPanel`, `NSStatusItem`) for a custom 60Hz day/week/9-day time-grid canvas (drag-to-create, resize, multi-day spanning) and instant menu bar popovers. |
| **Local Storage** | **SQLite via `GRDB.swift`** | WAL mode allows background sync actors to write without blocking the main UI thread. Explicit indexes on `(startDate, endDate, calendarID)` keep date-range queries in microseconds, and Swift `struct` mapping keeps RAM usage low. |
| **Credentials** | **macOS Keychain (`Security`)** | Stores OAuth tokens and CalDAV credentials in the user's login Keychain without requiring paid provisioning profiles. |
| **Notifications** | **`UNUserNotificationCenter`** | Local meeting alerts, snooze, and 1-click "Join Meeting" actions. |
| **Build System** | **Swift Package Manager (SPM) + Xcode/XcodeGen** | Modular SPM packages for core logic (storage, `RRULE` parsing, sync) + a lightweight app target for `.app` bundling, `Info.plist`, and assets. |

---

## 3. System & Calendar Integrations

1. **Google Calendar REST API v3 *(MVP)***
   - Direct HTTPS via `URLSession` + OAuth2 PKCE (`http://127.0.0.1:<port>/callback`) for instant `syncToken` updates, multi-account two-way sync, native Google Meet links, Focus Time, Working Locations, and exact event colors.
2. **Local & `.ics` Calendars *(MVP)***
   - Zero-account local calendars plus RFC 5545 `.ics` file import/export.
3. **Post-MVP Providers *(Milestone 3 — [FUTURE_FEATURES.md](./FUTURE_FEATURES.md))***
   - **macOS `EventKit` (`EKEventStore`):** Access Apple Calendar and Reminders (`NSCalendarsFullAccessUsageDescription` / `NSRemindersFullAccessUsageDescription`).
   - **Direct CalDAV (RFC 4791 / 5545):** Independent sync for Fastmail, iCloud, Nextcloud, and self-hosted servers.
   - **Notion REST API:** Link Notion pages and cache dated Notion database items locally in SQLite (3 req/s rate-limit).
4. **Global Ergonomics**
   - Menu bar countdown & read-only upcoming popover (`NSStatusItem`, with quick-join and quick-add in Milestone 2).
   - MVP single-key & native shortcuts (with Top Bar `Cmd+F` search, `Cmd+G` date jump, and global hotkeys in Milestone 2).

---

## 4. Proposed Repository Structure

```text
takt-calendar/
├── Package.swift                 # Modular SPM packages (Core, Storage, Sync, Recurrence)
├── App/                          # macOS .app target (SwiftUI/AppKit entry, Info.plist, assets)
├── Sources/
│   ├── CalendarCore/             # Domain models, timezones, RRULE math
│   ├── CalendarStorage/          # GRDB/SQLite schema, migrations, date-range queries
│   ├── CalendarSync/             # Google REST & .ics (MVP); EventKit/CalDAV/Notion (Post-MVP)
│   └── CalendarUI/               # Shared SwiftUI views & AppKit time-grid canvas
├── Tests/                        # Unit tests (RRULE edge cases, SQLite queries, sync)
├── docs/
│   └── TECH_STACK.md             # This specification
└── .github/workflows/            # CI build, test, and GitHub Release packaging
```

---

## 5. Free ($0) Build, Signing & Distribution

This project intentionally avoids requiring a paid **$99/yr Apple Developer Program** membership:

- **Code Signing:** Ad-hoc signing (`codesign --force --deep --sign - Takt.app`), which is free and built into Xcode/macOS.
- **CI & Releases:** GitHub Actions (`macos-latest`) builds the release `.app`, packages it as a `.zip` / `.dmg`, and attaches it to **GitHub Releases**.
- **Homebrew Distribution:** Distributed via a Homebrew Cask (custom Tap initially):
  ```bash
  brew install --cask --no-quarantine takt
  ```
- **First-Run Gatekeeper Flow (Browser Downloads):**
  - Because the binary is ad-hoc signed (not Apple-notarized), macOS Gatekeeper flags browser-downloaded `.app` bundles on first launch.
  - Users allow it once via **System Settings → Privacy & Security → Open Anyway** (or `xattr -cr /Applications/Takt.app`).
  - Users who clone the repo and build locally in Xcode with a free Apple ID encounter **no** Gatekeeper prompt.
- **Updates:** Users update via `brew upgrade --cask takt` or GitHub Releases (optional **Sparkle** integration later using free EdDSA keys).

---

## 6. Known Trade-offs of $0 Distribution

| Capability | Status on $0 Setup | Workaround / Notes |
| :--- | :--- | :--- |
| **Native UI, Menu Bar, Global Hotkeys, EventKit, Keychain, SQLite, Local Notifications** | **Fully Supported** | Works out of the box with ad-hoc signing and an unsandboxed `.app`. |
| **Zero-warning Gatekeeper install** | **Not Available** | Requires one-time **Open Anyway** in System Settings or `--no-quarantine` in Homebrew. |
| **Mac App Store** | **Not Available** | Distributed via GitHub Releases & Homebrew instead. |
| **iCloud / CloudKit app-settings sync** | **Not Available** | Calendar events still sync via `EventKit` / CalDAV / Google; app preferences stay local (or exportable as JSON). |
| **Remote Push Notifications (APNs)** | **Not Available** | The menu bar app polls/syncs periodically in the background and fires local `UNUserNotificationCenter` alerts. |
| **Desktop Widgets (`WidgetKit`)** | **Restricted** | Widget extensions rely on provisioned App Groups; the **Menu Bar popover** serves as the primary always-accessible surface. |
| **Google OAuth Verification** | **External (Google)** | Google shows an "Unverified App" warning for shared public OAuth client IDs unless verified with Google (free, requires privacy policy/domain) or users supply their own client ID. |
| **Hosted Booking Links** | **Requires Server** | No backend server by default; can offer local "copy free slots as text" instead. |
