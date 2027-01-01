# Project Roadmap & Milestones

This roadmap breaks the project into incremental, shippable milestones. Each milestone produces a working, testable build on GitHub.

---

## Milestone 0 — Repository, SPM & CI Scaffold
- Initialize `Package.swift` (`CalendarCore`, `CalendarStorage`, `CalendarSync`, `CalendarUI`) and `XcodeGen` (`project.yml`).
- Set up `.gitignore` and GitHub Actions `ci.yml` (`swift test` + `xcodebuild` on `macos-latest`).
- Add `GRDB.swift` dependency and initial SQLite schema + migrations.

## Milestone 1 — Core Native Grid & EventKit MVP
- **Storage & Core:** `Event`, `Calendar`, `Account` models, basic `EventKit` (`EKEventStore`) read/write sync actor, and `RRULE` expansion.
- **AppKit Time Grid (`TimeGridView`):** 120Hz `NSScrollView` Day/Week grid, all-day header, current-time hairline, overlapping event column layout, drag-to-create/move/resize.
- **SwiftUI Chrome:** Collapsible left sidebar (mini-month + calendar visibility toggles) and right-side event inspector.
- **Menu Bar MVP:** `NSStatusItem` with next-meeting countdown and quick-join popover.

## Milestone 2 — "Swiss-Watch" Craft & Keyboard Ergonomics
- **Top Bar Search & Go to Date:** Inline `Cmd+F` / `/` event search (`events_fts`) and `Cmd+G` Go-to-Date popover.
- **Single-Key Shortcuts:** `T`, `D`, `W`, `M`, `A`, `1`–`9`, `J`/`K`, `C`, `[`/`]`.
- **Natural-Language Quick Add:** Local parser (`"Sync with Maya tomorrow 2pm-3pm"`).
- **Secondary Timezone Rail:** Dual-timezone left gutter + quick timezone preview.
- **Drag-to-Copy Availability:** Copy formatted free slots to clipboard.
- **Local Notifications:** `UNUserNotificationCenter` alerts with **Join Meeting** & **Snooze** actions.

## Milestone 3 — Direct Google Calendar REST API
- OAuth2 PKCE flow + macOS Keychain token storage.
- Incremental `syncToken` sync actor (`GoogleSyncActor`) with offline `pending_mutations` queue.
- Native Google Meet link creation/detection, Focus Time, Working Locations, and Google event color palettes.

## Milestone 4 — CalDAV, Notion & Public Distribution
- **CalDAV (`CalDAVSyncActor`):** RFC 4791/5545 support for Fastmail, Nextcloud, and self-hosted servers.
- **Notion Integration:** Attach Notion pages to events + optional SQLite-cached Notion database sync (3 req/s rate-limited).
- **Distribution Pipeline:** `release.yml` GitHub Releases (`.zip`/`.dmg` + ad-hoc signing), `Aetios2009/homebrew-tap` Cask formula, and optional Sparkle EdDSA auto-updates.
