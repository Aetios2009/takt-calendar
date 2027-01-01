# Future Features Backlog (Post-MVP)

Features intentionally deferred from the MVP to keep the initial release fast, minimal, and visually polished.

---

## 1. Keyboard & Command Palette
- **`Cmd+K` Command Palette:** Floating `NSPanel` for jumping to dates, switching views, toggling calendar sets, pinning timezones, and running actions.
- **Single-Key & Custom Hotkeys:** Full customizable keyboard shortcuts (e.g., `D` / `W` / `M` / `A`, `1`–`9` day counts, `T` for today, global `Cmd+Shift+J` to join next meeting) + interactive **Shortcuts** tab in Settings.

## 2. Menu Bar Enhancements
- One-click **Join Meeting** button directly inside the menu bar popover for events with Zoom/Meet/Teams links.
- Optional Quick-Add input in the menu bar popover.

## 3. Additional Calendar Providers
- **Apple `EventKit` Integration:** Native macOS Calendar & Reminders read/write (note: works locally via Xcode/SPM without a $99 Apple Developer Program membership; only iCloud App Store distribution requires a paid account).
- **CalDAV Support:** Fastmail, iCloud, Nextcloud, and generic CalDAV servers.

## 4. Power-User Scheduling & Views
- **Drag-to-Copy Availability:** Modifier-drag across open grid slots to copy formatted free time blocks to clipboard.
- **Calendar Set Presets:** One-click switching between *Work*, *Personal*, and *Focus* calendar groups.
- **Optional Natural-Language Date/Time Parsing:** Offline local parser (no cloud AI).
