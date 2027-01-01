# macOS App Lifecycle, Background Sync & Operations Specification

This document locks down how the **Calendar** macOS app behaves as a native desktop process—covering window closing vs. quitting, Menu Bar & Dock behavior, `SMAppService` Launch at Login on `$0` ad-hoc builds, adaptive sync & sleep/wake handling, account disconnect/recovery flows, and zero-telemetry diagnostics.

> **Design Rule (Anti-Bloat & Transparency):** There is **no hidden background daemon** and **no menu bar item when the app is quit (`Cmd+Q`)**. Everything lives inside one lightweight `.app` process; closing the Main Window (`×` / `Cmd+W`) keeps the app and Menu Bar companion running for the current session, while `Cmd+Q` / **Quit Completely** terminates the process and removes the Menu Bar icon immediately.

---

## 1. Process Lifecycle, Window Close & Menu Bar Persistence

### 1.1 Window Close (`×` / `Cmd+W`) vs. Quit (`Cmd+Q`)
| User Action | Process State | Main Window (`NSWindow`) | Menu Bar (`NSStatusItem`) | Sync & Local Alerts |
| :--- | :--- | :--- | :--- | :--- |
| **Click Red `×` or press `Cmd+W`** | **Stays running** (`applicationShouldTerminateAfterLastWindowClosed` returns `false`) | **Closed & released** (frees AppKit/Metal `TimeGridCanvasView` surfaces) | **Remains active** in the macOS top menu bar | Continues lightweight background sync & local notifications for the active session |
| **Press `Cmd+Q` or click `Quit Completely`** | **Terminates completely** (`NSApp.terminate`) | Closed | **Removed immediately** (no orphaned helper process) | Stopped cleanly after active SQLite write transaction finishes |

- **Memory Reclamation on Window Close:** Closing the Main Window destroys the window controller / SwiftUI hosting hierarchy rather than merely ordering the window out (`orderOut`). Re-opening restores the view state (active view mode, visible date, sidebar state) from lightweight persisted state (`UserDefaults` / `@AppStorage`) while `DatabasePool` (SQLite WAL) and `NSStatusItem` keep idle RAM low (~15–35 MB).

### 1.2 Dock Icon & `NSApplication.ActivationPolicy`
Closest to **Notion Calendar** while avoiding hidden background processes and `.accessory` menu-bar quirks:

- **Default Mode — Dock + Menu Bar While Running (`.regular`):**
  - As long as the app is running (even after closing the Main Window with red `×`), the Dock icon and Menu Bar item both remain visible.
  - Why default to `.regular`:
    1. **Zero surprise background state:** Users can always see in the Dock and `Cmd+Tab` that the app is still open until they press `Cmd+Q`.
    2. **Clean AppKit/SwiftUI behavior:** `.regular` guarantees the top macOS menu bar (`File | Edit | View | Window`) and `Cmd+,` Settings window focus/activation work reliably with zero `LSUIElement` activation hacks.
- **Optional Setting (`Settings → General → Dock & Menu Bar`):**
  - **Show in Dock & Menu Bar** *(Default)* — Always `.regular` while running; `Cmd+Q` exits both.
  - **Hide Dock Icon When Window Closed** *(Optional)* — Switches to `NSApp.setActivationPolicy(.accessory)` when all windows close, and back to `.regular` + `NSApp.activate(ignoringOtherApps: true)` when Main Window, Settings, or Welcome opens.
  - **Show Menu Bar Icon** *(Toggle, Default `ON`)* — Allows hiding `NSStatusItem` if the user only wants a standard Dock app.
  - **Zombie-State Guard:** Settings enforces that **Dock Icon and Menu Bar Icon cannot both be hidden when windows are closed** (if the user disables the Menu Bar icon, Dock visibility is forced to **Always Show in Dock**).

### 1.3 Single Main Window Architecture
- The app uses a **single Main Window** (`Window("Calendar", id: "main")` in SwiftUI on macOS 14+, not a multi-instance `WindowGroup`).
- `Cmd+N` is reserved exclusively for **File → New Event** (per [APP_STRUCTURE.md](./APP_STRUCTURE.md)).
- Clicking the Dock icon (`applicationShouldHandleReopen`), clicking **Open Calendar** in the Menu Bar popover, or clicking a local notification (**Open in Calendar**) focuses/recreates the single Main Window and navigates to the relevant date/event.
- **Settings Window (`Cmd+,`) & Welcome Screen:** Managed as singletons; if triggered while the Main Window is closed, the app ensures `.regular` activation (if dynamic mode is enabled) and calls `NSApp.activate(ignoringOtherApps: true)` so the window always opens in the foreground.

---

## 2. Launch at Login (`SMAppService`) on $0 Ad-Hoc Signed Builds

### 2.1 Strictly Opt-In, Single-Bundle Registration
- **Default:** `OFF`. The app never auto-registers itself as a login item on install or first run.
- **Mechanism:** Uses `SMAppService.mainApp` (macOS 13+) directly in `Settings → General → Launch at Login`. No separate Login Item helper bundle or LaunchAgent plist is shipped.
- Toggling `OFF` calls `try await SMAppService.mainApp.unregister()` cleanly so nothing lingers in macOS Login Items.

### 2.2 $0 Ad-Hoc Signing Realities & Edge Cases
Because releases are ad-hoc signed (`CODE_SIGN_IDENTITY: "-"`, no paid Developer ID or Team ID, per [BUILD_CI_AND_DISTRIBUTION.md](./BUILD_CI_AND_DISTRIBUTION.md)):
1. **Never cache status in `UserDefaults`:** Always read `SMAppService.mainApp.status` live when `Settings → General` appears and on `NSApplication.didBecomeActiveNotification` (in case the user changed Login Items in macOS System Settings).
2. **Ad-hoc `CDHash` rotation on upgrades:** Upgrading via `brew upgrade` or GitHub Releases replaces the `.app` with a new ad-hoc `CDHash`. macOS may notify the user (*"Login Item Added"*) or transition `status` to `.requiresApproval`.
   - When `status == .requiresApproval`, display an inline status badge (*"Requires approval in System Settings"*) and a button calling `SMAppService.openSystemSettingsLoginItems()`.
3. **Invalid Bundle Location Guard:**
   - Check `Bundle.main.bundleURL`: if running as a bare CLI binary (`swift run`, where `status == .notFound`) or from a read-only DMG volume / `~/Downloads`, disable or warn before registering (*"Move Calendar.app to /Applications for reliable Launch at Login"*).
4. **Startup Window Behavior When Enabled:**
   - If the user explicitly enabled Launch at Login, add a simple companion option: **Open Main Window on Launch** *(Default)* vs. **Start Minimized to Menu Bar** (detected via launch-at-login heuristic or dedicated preference; if onboarding has 0 accounts/calendars, always show the Welcome Screen).

---

## 3. Background Sync Cadence, Battery & Sleep/Wake

Because `$0` distribution has no APNs push server ([TECH_STACK.md](./TECH_STACK.md)), remote changes from other devices are fetched via lightweight Google Calendar `syncToken` incremental polling inside `GoogleSyncActor`, orchestrated by a single `SyncCoordinator` actor.

### 3.1 Adaptive Polling Intervals (Low-Bloat & Battery-Aware)
| App State | Normal Power | Low Power Mode (`isLowPowerModeEnabled`) | Notes |
| :--- | :--- | :--- | :--- |
| **Main Window active / key** | Every **5 min** | Every **10 min** | Plus immediate delta sync on focus if stale (>60s) |
| **Main Window closed (Menu Bar active)** | Every **15 min** | Every **30 min** | Coalesced via `NSBackgroundActivityScheduler` (with 60–180s tolerance) so macOS batches radio wakes |
| **App Quit (`Cmd+Q`)** | **None (0)** | **None (0)** | Process is terminated; no background daemon |

- **Menu Bar Countdown Timer:** Updates on a **30-second** timer (switching to **1-second** only in the final 60 seconds before a meeting—and staying at **30-second** ticks when Low Power Mode is enabled).

### 3.2 Focus, Sleep/Wake & Network Path Triggers
1. **Window Focus & Menu Bar Popover Open:**
   - On `NSWindow.didBecomeKeyNotification` or Menu Bar popover open, check `lastSuccessfulSync` per enabled account. If older than **60 seconds**, trigger a silent incremental sync immediately.
2. **System Sleep (`NSWorkspace.willSleepNotification`):**
   - Cancel/suspend scheduled polling timers cleanly. Allow any in-progress SQLite write transaction to finish (WAL mode preserves atomicity if sleep interrupts network requests; unsent edits remain in `pending_mutations`).
3. **System Wake (`NSWorkspace.didWakeNotification`):**
   - **Immediate local refresh:** Recompute the Menu Bar countdown, red current-time hairline in `TimeGridView`, and upcoming `UNUserNotificationCenter` alerts immediately from SQLite (using wall-clock time via `ContinuousClock` / `Date()`).
   - **Network settle before sync:** Wait **2–3 seconds** (and require `NWPathMonitor` `.satisfied`) before firing Google API requests so Wi-Fi/DHCP reconnects cleanly without transient `NSURLErrorNotConnectedToInternet` errors.
4. **Network Path Changes (`NWPathMonitor`):**
   - Transitioning `.unsatisfied → .satisfied` (e.g., laptop wakes on new Wi-Fi or exits airplane mode): reset per-account exponential backoff, drain `pending_mutations` immediately, and pull incremental deltas for stale accounts.
   - **Constrained vs. Expensive Networks:**
     - **Low Data Mode (`path.isConstrained`):** Pause automatic background polling (manual `Cmd+R` and explicit user edits still run).
     - **Personal Hotspot (`path.isExpensive`):** Keep lightweight `syncToken` delta polling active (typically <2 KB), while deferring non-essential heavy operations (e.g., optional attachment/full-history backfills).

### 3.3 Multi-Account Isolation & Rate-Limit Backoff
- **Staggered Jitter:** Add ±10–15% jitter and slight staggering across multiple Google accounts so accounts don't burst simultaneously.
- **Per-Account Fault Isolation:**
  - **HTTP `429` / `503`:** Honor `Retry-After` header if present, otherwise exponential backoff (`30s → 1m → 2m → 5m → 15m` cap) scoped strictly to the failing account.
  - **HTTP `410 Gone` (`syncToken` invalidated):** Automatically clear `sync_token` for that calendar and perform a clean full-window resync inside one SQLite transaction.
  - **HTTP `401` / OAuth `invalid_grant` (revoked/expired refresh token):** Stop background polling for that account immediately, mark `needsReauth = true` in account state, and show a non-intrusive **"Reconnect Account"** indicator in Settings / sidebar / Menu Bar without spamming Google or blocking other accounts.

---

## 4. Destructive Actions & Recovery Edge Cases

### 4.1 Account Disconnect / Sign-Out
When a user disconnects an account in `Settings → Accounts`, execute the following ordered sequence:
1. **Pending Mutations Pre-Check:** Query `pending_mutations` for `account_id`. If `count > 0`, prompt the user:
   - *"You have N unsynced local changes for [Account]."* → **Sync & Disconnect** (if online) / **Discard & Disconnect** / **Cancel**.
2. **Cancel In-Flight Sync:** Cancel and await termination of active `GoogleSyncActor` tasks for `account_id` so an in-flight response cannot re-insert rows after deletion.
3. **Best-Effort Token Revocation:** Send `POST https://oauth2.googleapis.com/revoke` (with the refresh token, or access token fallback). **Never fail or block local sign-out** if offline, timed out, or returning `400 invalid_token`.
4. **Keychain Cleanup:** Delete all `kSecClassGenericPassword` entries (access token, refresh token, token expiry/metadata) scoped to `account_id`.
5. **Atomic SQLite Purge:** Inside a single GRDB write transaction (`PRAGMA foreign_keys = ON`):
   - `DELETE FROM accounts WHERE id = ?` (cascades automatically to `calendars`, `events`, `notion_links`, and updates `events_fts` via SQLite delete triggers).
   - `DELETE FROM pending_mutations WHERE account_id = ?` *(required explicitly because `pending_mutations.account_id` does not have a foreign key constraint in [Migrations.swift](../Sources/CalendarStorage/Migrations.swift))*.
6. **Notification Cleanup:** Remove pending `UNNotificationRequest` items matching the removed account's events (`UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers:)`), then re-evaluate remaining alerts.
7. **Post-Disconnect UI State:** If zero accounts and zero local/ICS calendars remain, present the **Welcome Screen** cleanly (matching Notion Calendar's signed-out state); otherwise stay on the Main Window / Settings.

### 4.2 "Reset Local Cache" & SQLite Corruption Recovery
- **Important Constraint:** Local-only and imported `.ics` calendars (`provider == 'local'`) live in the same SQLite database ([DATA_MODEL_AND_STORAGE.md](./DATA_MODEL_AND_STORAGE.md)). A naive file delete would destroy user-created local events.
- **Settings Action 1 — "Reset Local Cache" (Safe Cloud Resync):**
  - **Preserves:** Keychain OAuth tokens, `UserDefaults` preferences (theme, density, week start, shortcuts), and all `local` / `.ics` accounts, calendars, and events.
  - **Wipes (in one transaction after pausing sync actors):** All non-`local` `calendars` (cascading to remote `events` and `notion_links`), `sync_token` cursors, and remote `pending_mutations` (after warning if `pending_mutations` is non-empty).
  - **Resyncs:** Immediately runs a fresh initial pull from Google using the preserved Keychain tokens.
- **Settings Action 2 — "Factory Reset App Data" (Explicit Destructive Option):**
  - Separate confirmation dialog warning that **local `.ics` calendars and preferences will also be deleted**; revokes/deletes Keychain items, removes the SQLite files + `UserDefaults` domain, and returns to the Welcome Screen.
- **Startup Database Corruption / Migration Failure:**
  - Run `PRAGMA quick_check` / `DatabaseMigrator` on launch inside `DatabaseManager`.
  - If opening or migrating fails:
    1. Move `calendar.sqlite`, `-wal`, and `-shm` to a timestamped recovery file (`calendar-corrupted-YYYYMMDD-HHMMSS.sqlite`).
    2. Present a clear recovery sheet: *"Your local calendar cache appears damaged. Your Google calendars are safe in the cloud—rebuild the local cache without signing in again."* (with buttons: **Rebuild Local Cache**, **Export Debug Logs**, and **Reveal Damaged File in Finder**).
    3. Initialize a fresh SQLite database and resync remote accounts automatically.

---

## 5. Zero-Telemetry Diagnostics & Redacted Debug Export

Consistent with [SECURITY_AND_PRIVACY.md](./SECURITY_AND_PRIVACY.md), diagnostics are **100% local and user-initiated**.

### 5.1 Dual Logging Strategy
Why `os.Logger` alone isn't enough: `OSLogStore(scope: .currentProcessIdentifier)` loses logs across crashes or restarts—meaning sleep/wake, startup, and ad-hoc upgrade issues vanish when the user reopens the app.
- **Live System Console:** `os.Logger` (`subsystem: "com.aetios2009.calendar"`, categories: `lifecycle`, `sync`, `oauth`, `storage`, `notifications`, `ui`) using `.private` privacy annotations for any dynamic identifiers.
- **Local Rolling File Logger (`~/Library/Logs/Calendar/`):**
  - Asynchronous serial logger writing structured plain-text lines to rotating files: **5 files × 1 MB max = 5 MB total cap**.

### 5.2 Strict Redaction Rules (Safe by Construction)
**Never logged to disk (not even redacted post-hoc—excluded at the call site):**
- OAuth `access_token`, `refresh_token`, PKCE `code_verifier`, `authCode`, `Authorization` headers, or client secrets.
- Event `title`, `notes`, `location`, `meeting_url`, attendee names/emails, calendar names, or account email addresses.

**Safe diagnostic fields allowed:**
- Timestamp (ISO-8601), app version/build, macOS version & architecture (`arm64`/`x86_64`), signing mode (`ad-hoc`), `SMAppService.mainApp.status`.
- Sync phase, HTTP status codes (`200`, `401`, `410`, `429`, `503`), `syncToken` presence/length (never token value), retry/backoff counters, `pending_mutations` queue depth.
- Opaque short `SHA-256` identifiers (e.g., `acct#9f2a1c`, `cal#4b10e8`, `evt#7c3d02`) so multi-account/calendar bugs can be traced without revealing identities.
- `NWPathMonitor` status (`satisfied`/`unsatisfied`, `constrained`, `expensive`), `isLowPowerModeEnabled`, SQLite schema version & DB file size.

### 5.3 "Export Debug Logs (Redacted)" UX
- Exposed via **Settings → General (Diagnostics)** and **Help → Export Redacted Debug Logs…**.
- Generates a single plain-text `.txt` diagnostic report (environment header + DB/sync health summary + concatenated rolling logs) via `NSSavePanel` so users can inspect every line and drag-and-drop it straight into a GitHub Issue.

---

## 6. Module Ownership Map (Implementation Reference)

| Responsibility | Target / Module | Key Components |
| :--- | :--- | :--- |
| App lifecycle, `NSApplicationDelegate`, Dock policy, `Window` & `Settings`, `SMAppService` | `CalendarApp` ([App/](../App/)) | `AppDelegate`, `LifecycleManager`, `Info.plist` |
| Menu Bar `NSStatusItem` & countdown timer | `CalendarUI` + `CalendarApp` | `MenuBarController`, `MenuBarPopoverView` |
| Sync scheduling, `NWPathMonitor`, sleep/wake, backoff | `CalendarSync` | `SyncCoordinator`, `GoogleSyncActor` |
| Account purge, safe cache reset, corruption quarantine | `CalendarStorage` + `CalendarSync` | `DatabaseManager`, `EventStore`, `KeychainStore` |
| Rolling redacted logger & `.txt` export | `CalendarCore` / `CalendarSync` | `DiagnosticLogger`, `RedactedLogExporter` |
