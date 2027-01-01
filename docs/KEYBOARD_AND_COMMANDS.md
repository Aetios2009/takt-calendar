# Keyboard Navigation & Shortcuts

A core differentiator over classic macOS calendars is **keyboard-first speed**: every navigation, creation, search, and view-switching action is reachable via single-key grid shortcuts and native macOS menu shortcuts—without needing a `Cmd+K` command palette.

---

## 1. MVP Keyboard Shortcuts (Grid Focus)

When no text field is focused:

| Shortcut | Action |
| :--- | :--- |
| `T` | Jump to **Today** |
| `D` | Switch to **Day** view |
| `W` | Switch to **Week** view |
| `9` | Switch to **9-Day** view |
| `M` | Switch to **Month** view |
| `A` | Switch to **Agenda** view |
| `Right` / `Left` | Next / Previous day, week, or month |
| `C` or `Cmd+N` | Quick-create new event |
| `Return` | Edit/inspect selected event |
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
- **Vim-Style & N-Day Switching:** `J` / `L` (Next), `K` / `H` (Previous), `1`–`8` (arbitrary N-day view).
- **Calendar Sets (`Ctrl+1`–`Ctrl+9`):** Switch presets (*Work*, *Personal*, *Focus*) from the Left Sidebar preset switcher or `View → Calendar Sets`.
- **Secondary Timezones:** Click the `+` button in the Primary Time Gutter (`+ PST`) or use `View → Timezones`.
- **Join Current/Next Meeting (`Cmd+Shift+J`):** Global shortcut to open the detected video link from anywhere.
- **Copy Free Availability (`Shift+Option + Drag`):** Drag across open grid slots to copy formatted availability text.
- **Toggle Menu Bar Popover:** User-configurable global hotkey (e.g., `Ctrl+Opt+C`, disabled by default).
- **Custom Shortcut Editor:** Interactive editing inside `Settings → Shortcuts`.

---

## 4. Focus & Esc-Key Semantics

- `Esc` follows a strict, predictable stack:
  1. Cancel active drag/resize or inline edit
  2. Dismiss floating Event Popover *(or Milestone 2 Go-to-Date popover / Top Bar search)*
  3. Deselect currently selected event
  4. Return focus to the main time grid
