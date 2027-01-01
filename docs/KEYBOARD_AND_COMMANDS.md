# Keyboard Navigation & Shortcuts

A core differentiator over classic macOS calendars is **keyboard-first speed**: every navigation, creation, search, and view-switching action is reachable via single-key grid shortcuts and native macOS menu shortcuts—without needing a `Cmd+K` command palette.

---

## 1. MVP Keyboard Shortcuts (Grid Focus)

When no text field is focused:

| Shortcut | Action |
| :--- | :--- |
| `T` | Jump to **Today** |
| `D` or `1` | Switch to **Day** (`1`-day) view |
| `W` | Switch to **Week** (`7`-day) view |
| `2`–`8` | Switch to **N-Day** (`2`–`8` column) view |
| `9` | Switch to **9-Day** view |
| `M` | Switch to **Month** view |
| `A` | Switch to **Agenda** view |
| `Right` / `Left` | Next / Previous full period (`1d` Day, `7d` Week & 9-Day, `Nd` 2–8 Day, `1m` Month) |
| `Shift + Right` / `Left` | Slide multi-day grid by `±1` day (`Week` / `2–9 Days`) |
| `C` or `Cmd+N` | Quick-create new event |
| `Space` | Quick-Look toggle Floating Popover on selected event (when Right Inspector is closed) |
| `Return` | Edit/inspect selected event (focuses title in Popover or Docked Inspector) |
| `Backspace` / `Delete` | Delete selected event (with confirmation for recurring/shared) |
| `[` or `Cmd+\` | Toggle left sidebar |
| `]` | Toggle right inspector |
| `Cmd+R` | Force sync all accounts |
| `Cmd+,` | Open Settings |

---

## 2. Post-MVP Navigation, Search & Power Shortcuts (Milestone 2)

Planned for Milestone 2 (see [FUTURE_FEATURES.md](./FUTURE_FEATURES.md)):
- **Search Events (`/` or `Cmd+F`):** Expands an inline search field in the Top Bar backed by SQLite `events_fts` to jump to any event across history.
- **Jump to Date (`Cmd+G` or click Month/Year title):** Opens a compact native date-picker popover (`"today"`, `"next friday"`, `"jan 15"`, or calendar picker).
- **Vim-Style Navigation:** `J` / `L` (Next), `K` / `H` (Previous).
- **Calendar Sets (`Ctrl+1`–`Ctrl+9`):** Switch presets (*Work*, *Personal*, *Focus*) from the Left Sidebar preset switcher or `View → Calendar Sets`.
- **Secondary Timezones:** Click the `+` button in the Primary Time Gutter (`+ PST`) or use `View → Timezones`.
- **Join Current/Next Meeting (`Cmd+Shift+J`):** Global shortcut to open the detected video link from anywhere.
- **Copy Free Availability (`Shift+Option + Drag`):** Drag across open grid slots to copy formatted availability text.
- **Toggle Menu Bar Popover:** User-configurable global hotkey (e.g., `Ctrl+Opt+C`, disabled by default).
- **Custom Shortcut Editor:** Interactive editing inside `Settings → Shortcuts`.

---

## 3. Trackpad Gestures & Mouse Navigation Physics (MVP)

- **Two-Finger Horizontal Trackpad Swipe (`Day`, `Week`, `2–9 Days`):**
  - **Continuous 1:1 Day-by-Day Panning:** Horizontal two-finger trackpad swipes smoothly pan day-by-day across `TimeGridView` using buffered offscreen day columns, keeping the `54 pt` time gutter, current-time badge, and Top Bar pinned.
  - **Axis-Lock & Snap-to-Day Deceleration:** Engages only when horizontal gesture intent dominates vertical delta (preventing accidental drift while scrolling hours vertically), tracks 1:1 with native momentum, and snaps smoothly to the nearest whole day-column boundary on release. Top Bar month/week badge and mini-month highlight update live during the pan.
- **Day Column Header (`Thu 31`) Clicks (`Week`, `2–9 Days`):**
  - **Single-click:** Selects that date (syncs mini-month selection ring) without leaving the current view.
  - **Double-click:** Switches to **Day** view (`D`) on that date.
- **Month Cell Clicks (`M`):**
  - **Single-click event pill:** Selects event and opens Floating Popover / updates Docked Inspector.
  - **Single-click empty cell:** Selects date; **double-click empty cell:** creates a new event on that date.

---

## 4. Focus & Esc-Key Semantics

- `Esc` follows a strict, predictable stack:
  1. Cancel active drag/resize or inline edit
  2. Dismiss floating Event Popover *(or Milestone 2 Go-to-Date popover / Top Bar search)*
  3. Deselect currently selected event
  4. Return focus to the main time grid
