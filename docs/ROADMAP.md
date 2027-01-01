# Project Roadmap & Milestones

This roadmap breaks the project into incremental, shippable milestones. Each milestone produces a working, testable build on GitHub.

---

## Milestone 0 — Design Freeze, Repository & CI Scaffold *(Complete)*
- Complete all design specifications (App Structure, Visual Spec, [Google OAuth & API Spec](./GOOGLE_OAUTH_AND_API_SPEC.md), Event/Recurrence workflows, macOS Lifecycle, Brand & Identity, Menu Bar & Notifications).
- `Package.swift` (`Takt` with `CalendarCore`, `CalendarStorage`, `CalendarSync`, `CalendarUI`), `project.yml` (`TaktApp`), `.gitignore`, `ci.yml`, and `GRDB.swift` schema (`v1_initial`, `v2_fts`, `v3_google_and_invites`) are scaffolded.

## Milestone 0.5 — Ugly Functional MVP ("Tracer Bullet" First Build) *(Complete — `v0.5.0`, tag `v0.5.0`)*
- See [UGLY_MVP_FIRST_BUILD.md](./UGLY_MVP_FIRST_BUILD.md) for the blueprint, BYO OAuth setup, and verification checklist.
- Live-verified end-to-end checkpoint released as **`v0.5.0`** (tag `v0.5.0`, commit `67ba20c`):
  - Google OAuth2 PKCE sign-in, macOS Keychain persistence, and token refresh.
  - Multi-account `GoogleSyncActor` with incremental `syncToken` syncing, `SyncCoordinator`, live `NWPathMonitor` network badge, and offline `pending_mutations` reconnect flush.
  - SQLite persistence via `GRDB.swift` with visible-calendar & upcoming filters, timezone-safe all-day handling, and `RRULE` recurrence expansion (`recurrenceID`/exception-aware).
  - Two-way single and recurring event create/edit/delete (`This`, `This and following`, `All`) with master `eTag` refresh after instance edits/deletes and regression test coverage (`Milestone05RegressionTests`).
  - Versioned DMG packaging in CI (`v0.2.0` → `v0.3.0` → `v0.5.0`).

## Milestone 1 — Core Native Grid & Direct Google Calendar MVP *(In Progress)*
- **Stage 0 — Shared Theme, State Contracts & Roadmap Sync *(Active)*:** All 8 curated `TaktTheme` presets + `TaktColor` SwiftUI/AppKit tokens, typography/layout/density metrics, Google `colorId` (1–11 event, 1–24 calendar) mapping, `CalendarUIContracts` (`CalendarViewMode`, `GridDensity`, `TimeFormatPreference`, `MenuBarTitleMode`, `SettingsTab`, `EventEditorPresentation`, `TaktPreferences`, `CalendarDataProviding`, `CalendarUIActionDelegate`, `CalendarAppState`), and non-colliding `CalendarUI` folder structure.
- **Storage & Core:** `Event`, `CalendarSource`, `Account`, `EventAttendee` models, `RRULE` expansion (`recurrenceID`-aware), and local `.ics` import/export.
- **Direct Google Calendar REST API (`GoogleSyncActor`):** Multi-account OAuth2 PKCE flow + macOS Keychain token storage, incremental `syncToken` sync, offline `pending_mutations` queue, native Google Meet links, Focus Time, Working Locations, and Google event color palettes.
- **AppKit Time Grid (`TimeGridView`):** 60Hz `NSScrollView` Day/Week/2–9 Day views, Month view, Agenda view, all-day header, working location pills, current-time hairline + gutter badge, hybrid overlapping event layout, trackpad horizontal panning, drag-to-create/move/resize.
- **SwiftUI Chrome & Brand Assets:** Welcome screen, collapsible left sidebar (mini-month + Google/Local calendar toggles), hybrid right-side event inspector + floating popover, `AppIcon` Asset Catalog exported from `assets/icon.svg` (supporting macOS Dark/Light/Tinted icon modes), and `assets/menubar-icon.svg` template glyph.
- **Menu Bar, Reminders & Settings MVP:** `Icon + Countdown` default menu bar item (`1 hour` lookahead threshold, configurable `30m`/`1h`/`2h` or icon-only; All-Day events in popover only), read-only `NSStatusItem` upcoming-events popover (with `No upcoming events` empty state), **basic local `UNUserNotificationCenter` reminder banners** (`10 min before` / custom offset, `UNNotificationSound.default`, strict Focus/DND `.active` respect, sync deduplication), and 3-tab Settings window (`General` with 4×2 curated theme picker, `Accounts`, `Shortcuts`).
- **Parallel Public Launch Track *(In Progress)*:** GitHub Pages site (`site/`), Privacy Policy, `Aetios2009/homebrew-tap` cask preparation, and Google OAuth Sensitive-Scope Verification submission running in parallel with Milestone 1.

## Milestone 2 — "Swiss-Watch" Craft, Search & Keyboard Ergonomics
- **Top Bar Search & Go to Date:** Inline `Cmd+F` / `/` event search (`events_fts`) and `Cmd+G` Go-to-Date popover.
- **Single-Key & Global Shortcuts:** Customizable `J`/`K`, `[`/`]`, global `Cmd+Shift+J` (join next meeting), global menu bar hotkey, and editable **Shortcuts** tab.
- **Power-User Scheduling & Chrome:** Calendar Set Presets (`Ctrl+1`–`Ctrl+9`), Drag-to-Copy Availability, Secondary Timezone Rail (`+ PST`) & Sidebar World Clock, and optional offline Natural-Language Quick Add.
- **Menu Bar & Actionable Notifications:** One-click **Join Meeting** & Quick-Add in the menu bar popover; actionable `UNUserNotificationCenter` categories (**Join Meeting**, **Snooze 5m/10m**, **Open in Takt**) plus opt-in `timeSensitive` interruption level.

## Milestone 3 — Additional Calendar & Task Providers
- **Apple `EventKit` (`EventKitSyncActor`):** Native macOS Calendar & Reminders read/write (`EKEventStore` + `EKEventStoreChanged` + Reminders toggle).
- **CalDAV (`CalDAVSyncActor`):** RFC 4791/5545 support for Fastmail, iCloud, Nextcloud, Radicale, and self-hosted servers.
- **Notion Integration (`NotionSyncActor`):** Attach Notion pages to events + optional SQLite-cached Notion database sync (3 req/s token-bucket rate-limited).

## Milestone 4 — Public Distribution & Auto-Updates
- **Distribution Pipeline:** `release.yml` GitHub Releases (`.zip`/`.dmg` + ad-hoc signing), `Aetios2009/homebrew-tap` Cask formula (`takt`), a clean `Takt Dark` hero screenshot in `README.md`, and optional Sparkle EdDSA auto-updates.
