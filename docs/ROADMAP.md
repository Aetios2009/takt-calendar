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

## Milestone 1 — Core Native Grid & Direct Google Calendar MVP *(Stage 2 Integrated — `v0.9.0` QA Pre-Release)*
- **Stage 0 — Shared Theme, State Contracts & Roadmap Sync *(Complete)*:** All 8 curated `TaktTheme` presets + `TaktColor` SwiftUI/AppKit tokens, typography/layout/density metrics, Google `colorId` (1–11 event, 1–24 calendar) mapping, `CalendarUIContracts`, and non-colliding `CalendarUI` folder structure.
- **Stage 1 — Parallel Feature Branches *(Complete & Merged)*:**
  - `feat/m1-ics-brand`: Pure-Swift RFC 5545 `ICSParser` / `ICSExporter` (`PRODID:-//Takt//macOS//EN`), `App/Assets.xcassets/` (`AppIcon.appiconset` + `MenuBarIcon.imageset`), and `project.yml` icon configuration.
  - `feat/m1-grid-views`: Upgraded AppKit `TaktTimeGridView`, `TaktMonthView`, `TaktAgendaView`, and `TaktEventContextMenuBuilder`.
  - `feat/m1-shell-editor`: `TaktWelcomeView`, `TaktMainShellView<Canvas>`, `TaktTopBarView`, `TaktKeyboardRouter`, `TaktSidebarView`, `MiniMonthView`, `TaktEventEditorView`, `TaktEventPopoverView`, and `TimeComboBox`.
  - `feat/m1-menubar-settings`: `TaktMenuBarFormatter`, `TaktMenuBarPopoverView`, `TaktMenuBarController`, `TaktSettingsView`, `ReminderSchedulePlanner`, and `App/NotificationScheduler.swift`.
- **Stage 2 — Integration, Wiring & Build *(Complete — `v0.9.0`)*:** Wired `TaktAppController` (`CalendarUIActionDelegate`), real Takt v1.0 `CalendarApp.swift` (`Window("Takt", id: "main")`, `Settings` scene, native menu bar, `Debug → Open Ugly MVP Diagnostics Window` escape hatch), built-in injected Google OAuth secret resolution with BYO fallback, `.ics` import/export panels, live Menu Bar & local notification reconciliation, and `v0.9.0` pre-release packaging prior to final `v1.0.0` public tag.
- **v1.0 Craft, Edge Cases & Pure-Swift Pass *(Complete)*:**
  - **Time Grid & All-Day:** Ultra-quiet hour lines (fixed `withOpacity` alpha replacement bug), resting half-hour lines hidden until drag/create/resize, matte borderless cards with `1.5 pt` breathing gap, live drag duration/time pill, glowing now-line dot halo, DST spring-forward/fall-back safeguards, compact mode bottom-void fix, scrollable theme-matched All-Day `+N more` popover, and `Day X/Y` clipped span badges.
  - **Shell, Sidebar, Views & Overlays:** Unified spring pane collapse, inactive window dimming, floating conflict toast, fuzzy `⌘K` search with match highlights/scopes/recents/live theme preview, searchable `?` shortcuts sheet, animated Mini-Month with clickable ISO week numbers and contextual `Today` pill, `13 pt` animated calendar checkboxes + hover `⋯` menus, editorial Agenda with `Now` rule/gap pills/filter chips/earlier-today collapse/Markdown copy, calmer Month View with `+ Add event` overflow footer and span continuation cues.
  - **Inspector, Menu Bar, Settings & Welcome:** Provider-aware Join buttons, attendee initials chips, secondary timezone converter caption, zero-padded tabular menu bar countdown, live meeting progress bar + right-click quick menu, Settings black-bottom fix + live menu bar preview pill + searchable Shortcuts tab + danger-zone split, atmospheric Welcome screen with theme peek toggle.
  - **Pure-Swift & Architecture Housekeeping:** `#if DEBUG`-gated `ugly-mvp`, removed 9 empty `*ModuleMarker.swift` stubs, added `MotionSpec`/`TaktSymbol`/`TaktAccessibilityID`, zero-web CI guardrail in `.github/workflows/ci.yml`, and deterministic `scripts/build-and-install.sh`.
- **Parallel Public Launch Track *(In Progress)*:** GitHub Pages site (`site/`), Privacy Policy, `Aetios2009/homebrew-tap` cask preparation, and Google OAuth Sensitive-Scope Verification submission running in parallel with Milestone 1 QA.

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
