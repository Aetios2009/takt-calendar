# Future Features Backlog (Post-MVP)

Features intentionally deferred from the MVP to keep the initial release fast, minimal, and visually polished.

---

## 1. Keyboard, Search & Shortcuts
- **Single-Key & Custom Hotkeys:** Full customizable keyboard shortcuts (e.g., `D` / `W` / `M` / `A`, `1`–`9` day counts, `T` for today, `Cmd+G` Go to Date, `Cmd+R` force sync, global `Cmd+Shift+J` to join next meeting) + interactive **Shortcuts** tab in Settings.
- **Inline Event Search (`/` or `Cmd+F`):** Expandable search field in the Top Bar backed by SQLite `events_fts` across years of history.
- **Global Menu Bar Hotkey:** User-configurable global shortcut (e.g., `Ctrl+Opt+C`) to toggle the Menu Bar Popover from anywhere.

## 2. Menu Bar, Dock & Notifications
- **Menu Bar Popover Actions:** One-click **Join Meeting** button for events with Zoom/Meet/Teams/FaceTime links, plus an optional single-line **Quick-Add** input.
- **Actionable Local Notifications (`UNUserNotificationCenter`):** Meeting alerts with **Join Meeting**, **Snooze (5m / 10m)**, and **Open in Calendar** actions, smart deduplication on background sync, and opt-in `timeSensitive` interruption level.
- **Dynamic Live-Date Dock Icon (Opt-In):** Optional preference in `Settings → General` to dynamically render the current day number inside the Dock icon tile (via `NSApp.applicationIconImage` updated at midnight/wake), while keeping the static Anodized Grid vector mark as the clean default.

## 3. Additional Calendar & Task Providers
- **Apple `EventKit` Integration (`EventKitSyncActor`):** Native macOS Calendar & Reminders read/write (`EKEventStore` + `EKEventStoreChanged` observation + optional Reminders toggle). Works locally via Xcode/SPM without a $99 Apple Developer Program membership; only iCloud App Store distribution requires a paid account.
- **CalDAV Support (`CalDAVSyncActor`):** Direct RFC 4791/5545 sync for Fastmail, iCloud, Nextcloud, Radicale, and self-hosted CalDAV servers.
- **Notion Integration (`NotionSyncActor`):** Attach Notion pages to events (`notion_links`) and optionally pull dated Notion database items into the grid, backed by SQLite caching and a strict 3 req/s token-bucket rate limiter.

## 4. Power-User Scheduling & Views
- **Drag-to-Copy Availability:** Modifier-drag across open grid slots to copy formatted free time blocks to clipboard.
- **Calendar Set Presets:** One-click switching between *Work*, *Personal*, and *Focus* calendar groups (`Ctrl+1`–`Ctrl+9`).
- **Optional Natural-Language Date/Time Parsing:** Offline local parser (no cloud AI).
- **Quick Timezone Switch / Preview & Secondary Timezone Rail:** Search and pin temporary travel or teammate timezones via `+` in the Primary Time Gutter (`+ PST`) without changing macOS system timezone.
- **Sidebar Bottom World Clock:** Optional compact 1–4 city time list pinned at the bottom of the Left Sidebar (`Warsaw`, `New York`, `Tokyo`).

## 5. Distribution & Auto-Updates
- **Automated Release Pipeline:** GitHub Actions `release.yml` producing `.zip`/`.dmg` artifacts with ad-hoc signing, `Aetios2009/homebrew-tap` Cask formula, and optional Sparkle EdDSA auto-updates.
