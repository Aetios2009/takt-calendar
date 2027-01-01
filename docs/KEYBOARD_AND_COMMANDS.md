# Keyboard Navigation, Shortcuts & Command Palette

A core differentiator over classic macOS calendars is **keyboard-first speed**: every navigation, creation, and view-switching action should be reachable without touching the mouse.

---

## 1. Command Palette (`Cmd+K`)

A floating, Spotlight-style modal (`NSPanel` / SwiftUI) centered over the active window:
- **Fuzzy Search:** Search across all commands, calendar presets, timezones, and upcoming events.
- **Instant Actions:**
  - Jump to any date (`"next friday"`, `"jan 15"`, `"today"`)
  - Create event via natural language (`"Lunch with Sam 12:30pm"`)
  - Switch views (`Day`, `3-Day`, `Week`, `Month`, `Agenda`)
  - Toggle specific calendars or Calendar Sets (`Work`, `Personal`)
  - Add/toggle secondary timezone
  - Join next/current video meeting
  - Copy free availability slots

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
| `/` or `Cmd+F` | Search events |
| `Cmd+K` | Open Command Palette |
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
  2. Close `Cmd+K` Command Palette or Quick Add popover
  3. Deselect currently selected event
  4. Return focus to the main time grid
