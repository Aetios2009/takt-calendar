# Project Roadmap & Milestones

This roadmap breaks the project into incremental, shippable milestones. Each milestone produces a working, testable build on GitHub.

---

## Milestone 0 — Design Freeze, Repository & CI Scaffold *(Complete)*
- Complete all design specifications (App Structure, Visual Spec, [Google OAuth & API Spec](./GOOGLE_OAUTH_AND_API_SPEC.md), Event/Recurrence workflows, macOS Lifecycle, Brand & Identity, Menu Bar & Notifications).
- `Package.swift` (`Takt` with `CalendarCore`, `CalendarStorage`, `CalendarSync`, `CalendarUI`), `project.yml` (`TaktApp`), `.gitignore`, `ci.yml` (paused on `workflow_dispatch:` until Milestone 0.5 starts), and `GRDB.swift` schema (`v1_initial`, `v2_fts`, `v3_google_and_invites`) are scaffolded.

## Milestone 0.5 — Ugly Functional MVP ("Tracer Bullet" First Build) *(Next Up)*
- See [UGLY_MVP_FIRST_BUILD.md](./UGLY_MVP_FIRST_BUILD.md) for the complete blueprint, BYO OAuth setup, file map, and 5-step verification checklist.
- Barebones, unstyled SwiftUI window solely to prove **Google OAuth2 PKCE**, Keychain token refresh, multi-account `GoogleSyncActor` (`syncToken`), SQLite persistence, and two-way event create/edit/delete work reliably before building the pretty UI.

## Milestone 1 — Core Native Grid & Direct Google Calendar MVP *(Planned)*
- **Storage & Core:** `Event`, `CalendarSource`, `Account`, `EventAttendee` models, `RRULE` expansion (`recurrenceID`-aware), and local `.ics` import/export.
- **Direct Google Calendar REST API (`GoogleSyncActor`):** Multi-account OAuth2 PKCE flow + macOS Keychain token storage, incremental `syncToken` sync, offline `pending_mutations` queue, native Google Meet links, Focus Time, Working Locations, and Google event color palettes.
- **AppKit Time Grid (`TimeGridView`):** 60Hz `NSScrollView` Day/Week/9-Day views, Month view, Agenda view, all-day header, current-time hairline, overlapping event column layout, drag-to-create/move/resize.
- **SwiftUI Chrome & Brand Assets:** Welcome screen, collapsible left sidebar (mini-month + Google/Local calendar toggles), hybrid right-side event inspector + floating popover, `AppIcon` Asset Catalog exported from `assets/icon.svg` (supporting macOS Dark/Light/Tinted icon modes), and `assets/menubar-icon.svg` template glyph.
- **Menu Bar, Reminders & Settings MVP:** `Icon + Countdown` default menu bar item (`1 hour` lookahead threshold, configurable `30m`/`1h`/`2h` or icon-only; All-Day events in popover only), read-only `NSStatusItem` upcoming-events popover (with `No upcoming events` empty state), **basic local `UNUserNotificationCenter` reminder banners** (`10 min before` / custom offset, `UNNotificationSound.default`, strict Focus/DND `.active` respect, sync deduplication), and 3-tab Settings window (`General` with 4×2 curated theme picker, `Accounts`, `Shortcuts`).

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
