# Keyboard Navigation & Shortcuts

A core differentiator over classic macOS calendars is **keyboard-first speed**: every navigation, creation, search, and view-switching action is reachable via single-key grid shortcuts and native macOS menu shortcuts—without needing a `Cmd+K` command palette.

---

## 1. Native Quick Navigation & Search

Instead of a separate command palette modal, quick actions live directly in the window chrome and standard macOS menu bar:
- **Search Events (`/` or `Cmd+F`):** Expands an inline search field in the Top Bar backed by SQLite `events_fts` to jump to any event across history.
- **Jump to Date (`Cmd+G` or click Month/Year title):** Opens a compact native date-picker popover (`"today"`, `"next friday"`, `"jan 15"`, or calendar picker).
- **Create Event (`C` or `Cmd+N`):** Opens the Hybrid Event Inspector / Floating Popover with the title auto-focused (or click/drag directly on the grid).
- **Switch Views (`D`, `W`, `M`, `A`, `1`–`9`):** Instant switching via single-key shortcuts, Top Bar segmented control, or `View` menu.
- **Calendar Sets (`Ctrl+1`–`Ctrl+9`):** Switch presets (*Work*, *Personal*, *Focus*) from the Left Sidebar preset switcher or `View → Calendar Sets`.
- **Secondary Timezones:** Click the `+` button in the Primary Time Gutter (`+ PST`) or use `View → Timezones`.
- **Join Current/Next Meeting (`Cmd+Shift+J`):** Opens the detected video link from anywhere.
- **Copy Free Availability:** Hold `Shift+Option` (or toggle Availability Mode) and drag across open grid slots.

---

## 2. Single-Key & Modifier Shortcuts (Grid Focus)

When no text field is focused:

| Shortcut | Action |
| :--- | :--- |
| `T` | Jump to **Today** |
| `D` | Switch to **Day** view |
| `W` | Switch to **Week** view |
| `M` | Switch to **Month** view |
| `A` | Switch to **Agenda** view |
| `1` – `9` | Show `N` days in grid |
| `J` / `Right` / `L` | Next day / week / month |
| `K` / `Left` / `H` | Previous day / week / month |
| `C` or `Cmd+N` | Quick-create new event |
| `Space` or `Enter` | Open/inspect selected event |
| `Backspace` / `Delete` | Delete selected event (with confirmation for recurring/shared) |
| `[` | Toggle left sidebar |
| `]` | Toggle right inspector |
| `/` or `Cmd+F` | Focus Top Bar event search |
| `Cmd+G` | Open Go to Date popover |
| `Cmd+R` | Force sync all accounts |
| `Cmd+,` | Open Settings |

---

## 3. Global Shortcuts (Configurable, Optional)

- **Toggle Menu Bar Popover:** e.g., `Ctrl+Opt+C` (user-configurable, disabled by default until enabled in Settings).
- **Join Current/Next Meeting:** e.g., `Cmd+Shift+J` (works from anywhere when a meeting is starting soon or in progress).

---

## 4. Focus & Esc-Key Semantics

- `Esc` follows a strict, predictable stack:
  1. Cancel active drag/resize or inline edit
  2. Dismiss floating Event Popover, Go-to-Date popover, or collapse Top Bar search
  3. Deselect currently selected event
  4. Return focus to the main time grid
