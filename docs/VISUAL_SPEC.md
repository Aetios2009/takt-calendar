# 1:1 Visual Specification

> **Scope:** Exhaustive, visuals-only technical specification for the native macOS Calendar app. Contains every layout dimension, typographic token, CSS/SwiftUI color value, opacity, border radius, event card state, and component spec required to replicate **Notion Calendar (Cron)** 1:1—paired with **Horin Calendar**'s ultra-clean left sidebar, bottom world clock, and curated theme presets—while stripping out all Notion/Tasks/Docs/scheduling-portal bloat.

---

## 1. Minimal Surface Inventory (4 Surfaces Only)

No onboarding walls, no Notion workspace/database pages, no hosted scheduling portals, no account billing screens, and no `Cmd+K` command palette.

| # | Surface | Container | Dimensions | Purpose |
| :--- | :--- | :--- | :--- | :--- |
| **1** | **Main Calendar Window** | `NSWindow` (`hiddenTitleBar`) | Min `920 × 620 pt`, Default `1240 × 800 pt` | Left sidebar + Top bar (with inline `Cmd+F` search & `Cmd+G` date jump) + Day/Week/Month/Year canvas + Timezone columns |
| **2** | **Right Context Inspector** | Docked right panel (or floating popover when closed) | `280 pt` fixed width (`0 pt` when closed) | View/edit title, date/time, calendar, video link, location, RSVP, notes |
| **3** | **Menu Bar Companion** | `NSStatusItem` + `NSPanel` | Popover `320 pt` wide × max `440 pt` tall | Live countdown title, upcoming agenda, `Open`, `Settings…`, `Quit` |
| **4** | **Preferences (`Cmd+,`)** | `Settings` `NSWindow` | `520 × 380 pt` fixed | 3 tabs only: **General**, **Accounts**, **Shortcuts** |

---

## 2. Main Window Architecture & Exact Geometry

```text
┌──────────────────────────────────────────────────────────────────────────────────────────┐
│ ● ● ●                │  December 2026                 [Day|Week|Month|Year] [Today] < >  │ 48pt Top Bar
│                      ├───────┬────────┬────────┬────────┬────────┬────────┬────────┬─────┤
│  December      2026  │ + PST │ Mon 28 │ Tue 29 │ Wed 30 │Thu [31]│ Fri 1  │ Sat 2  │Sun 3│ 34pt Day Header
│  M  T  W  T  F  S  S ├───────┼────────┼────────┼────────┼────────┼────────┼────────┼─────┤
│ 30  1  2  3  4  5  6 │       │All-day │        │        │        │        │        │     │ 24pt/row (0pt if empty)
│  7  8  9 10 11 12 13 ├───────┼────────┼────────┼────────┼────────┼────────┼────────┼─────┤
│ 14 15 16 17 18 19 20 │ 09:00 │[Event] │[Event] │[Event] │[Event] │[Event] │        │     │
│ 21 22 23 24 25 26 27 │       │        │        │        │        │        │        │     │ 52pt / hour
│ 28 29 30[31] 1  2  3 │ 10:00 │        │        │        │        │        │        │     │ (default)
│                      │       │        │        │        │        │        │        │     │
│  GOOGLE              │ 11:00 │        │        │        │        │        │        │     │
│  ■ Work              │       │        │        │        │        │        │        │     │
│  ■ Team              │ 14:23●──────────────────────────────────────────────────────│     │ Current Time
│                      │       │        │        │        │        │        │        │     │
│  ICLOUD              │ 18:00 │        │        │        │        │        │        │     │
│  ■ Personal          │       │        │        │        │        │        │        │     │
│  ■ Home              │       │        │        │        │        │        │        │     │
│                      │       │        │        │        │        │        │        │     │
│  Warsaw       03:39  │       │        │        │        │        │        │        │     │
│  New York     21:39  │       │        │        │        │        │        │        │     │
│  Tokyo        11:39  │       │        │        │        │        │        │        │     │
└──────────────────────┴───────┴────────┴────────┴────────┴────────┴────────┴────────┴─────┘
     220pt Sidebar        54pt                     Equal-width Day Columns
```

### Window & Pane Chrome
- **Window Corner Radius:** `12 pt` (native macOS `NSWindow`).
- **Traffic Lights (`● ● ●`):** Inset `16 pt` from top, `16 pt` from left.
- **Pane Dividers:** `1 px` (`0.5 pt` on 2× Retina) solid hairline at `0.07` white opacity (dark) / `0.08` black opacity (light). **Zero drop shadows** between sidebar, canvas, and inspector—depth is strictly tonal.
- **Scrollbars:** Native macOS overlay style (`NSScroller.Style.overlay`), `6 pt` thumb width, `3 pt` radius, `0.22` opacity on scroll, auto-hidden at rest.

---

## 3. Typography System (Exact Metrics)

Cron / Notion Calendar uses `Inter` / `-apple-system` (`SF Pro Text` & `SF Pro Display` on macOS) with **tight negative tracking** on headings/titles and **tabular numerals (`.monospacedDigit()`)** on every time, date, and countdown so digits never jitter.

- **Font Stack:** `SF Pro Text` (`<= 19 pt`) and `SF Pro Display` (`>= 20 pt`) natively via `.system(...)`, with `-webkit-font-smoothing: antialiased` / CoreGraphics subpixel smoothing.
- **Numeral Rule:** Apply `.monospacedDigit()` (`font-variant-numeric: tabular-nums`) to **all** time gutter labels, mini-month days, day-column numbers, event time ranges, world clock times, and menu bar countdowns.

| UI Element | Size (`pt`) | Weight | Line Height (`pt`) | Tracking (`em`) | Case / Modifiers |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Top Bar Month** (`December`) | `20` | `Semibold` (600) | `24` (1.20) | `-0.020` | Title case |
| **Top Bar Year** (`2026`) | `20` | `Regular` (400) | `24` (1.20) | `-0.020` | `.monospacedDigit()`, `text.muted` |
| **Sidebar Mini-Month Title** | `13` | `Semibold` (600) | `18` (1.38) | `-0.010` | Year in `Regular` `text.muted` |
| **Sidebar Weekday Strip** | `10.5` | `Medium` (500) | `14` (1.33) | `+0.020` | Uppercase (`M T W T F S S`) |
| **Sidebar Mini-Month Day** | `11.5` | `Regular` (400)* | `16` (1.39) | `0.000` | `.monospacedDigit()`, *`Semibold` on Today |
| **Sidebar Account Header** | `10` | `Semibold` (600) | `14` (1.40) | `+0.070` | Uppercase (`GOOGLE`, `ICLOUD`) |
| **Sidebar Calendar Row** | `12.5` | `Regular` (400) | `18` (1.44) | `-0.008` | `Medium` on hover, single-line tail ellipsis |
| **Sidebar World Clock** | `12` | `Regular` / `Medium` | `16` (1.33) | `-0.006` | City `Regular` `text.muted`; Time `Medium` `.monospacedDigit()` |
| **Top Bar Controls / Segmented** | `12` | `Medium` (500) | `16` (1.33) | `-0.006` | `Day`, `Week`, `Month`, `Year`, `Today` |
| **Day Column Weekday** (`Mon`) | `11.5` | `Regular` (400) | `16` (1.39) | `-0.006` | `text.muted` (`text.primary` on Today) |
| **Day Column Number** (`31`) | `13.5` | `Semibold` (600) | `18` (1.33) | `-0.010` | `.monospacedDigit()` |
| **Time Gutter Hour** (`09:00`) | `10.5` | `Regular` (400) | `14` (1.33) | `0.000` | `.monospacedDigit()`, `text.muted` |
| **Timezone Column Acronym** | `10` | `Semibold` (600) | `12` (1.20) | `+0.040` | Uppercase (`PST`, `UTC`, `JST`) |
| **Event Card Title (Standard)** | `12` | `Semibold` (600) | `15` (1.25) | `-0.008` | Max 1–3 lines depending on duration |
| **Event Card Time (Standard)** | `10.5` | `Regular` (400) | `13` (1.24) | `0.000` | `.monospacedDigit()`, `0.72` title opacity, en-dash `–` |
| **Event Card (Compact ≤ 30m)** | `11.5` | `Semibold` (600) | `14` (1.22) | `-0.008` | Single-line `Title` + `10.5pt` start time |
| **All-Day Event Pill** | `11.5` | `Medium` (500) | `14` (1.22) | `-0.006` | Single-line tail ellipsis |
| **Inspector Title Input** | `15` | `Semibold` (600) | `20` (1.33) | `-0.015` | Borderless, auto-focused on create |
| **Inspector Field / Notes** | `12.5` | `Regular` (400) | `18` (1.44) | `-0.008` | Times use `.monospacedDigit()` |
| **Top Bar Search Input (`Cmd+F`)** | `13` | `Regular` (400) | `18` (1.38) | `-0.008` | Placeholder `text.muted` |
| **Keycap Shortcut Badge** | `10.5` | `Medium` (500) | `12` (1.14) | `+0.020` | `.monospacedDigit()`, uppercase |

---

## 4. Left Sidebar (`220 pt` Fixed Width, Collapsible via `Cmd+\`)

Combines Horin Calendar's ultra-clean vertical rhythm with Cron's `220–240 pt` density:
- **Background:** `bg.sidebar` (optional `NSVisualEffectView(.sidebar)` at `0.88` opacity).
- **Horizontal Padding:** `16 pt` left & right (inner content width `188 pt`).
- **Top Clearance:** `44 pt` from window top edge (clears traffic lights).

### 4.1 Mini-Month Picker
- **Header Row (`24 pt` height):** `December` (`text.primary`) on left, `2026` (`text.muted`) on right. Hovering the header fades in `<` and `>` chevrons (`16 × 16 pt` hit targets, `10 pt` SF Symbol `chevron.left` / `chevron.right`, `0.15s` ease).
- **Weekday Strip (`20 pt` height):** 7 equal `26.8 pt` columns (`M T W T F S S`).
- **Day Grid (`22 pt` row height × 6 rows):**
  - Current-month days: `text.secondary`.
  - Overflow days (prev/next month): `text.muted` at `0.38` opacity.
  - **Today:** `22 × 20 pt` rounded pill (`cornerRadius: 5 pt`), fill `accent.todayPill`, text `accent.todayText` (`Semibold`).
  - **Selected (non-today):** `22 × 20 pt` rounded pill (`cornerRadius: 5 pt`), `1 px` border `text.muted` at `0.45` opacity, transparent fill.
  - **Hover:** `bg.hover` rounded pill (`cornerRadius: 5 pt`).

### 4.2 Calendar Account Groups (`20 pt` below Mini-Month)
- **Group Header (`22 pt` height, `12 pt` top gap between groups):** `GOOGLE`, `ICLOUD`, `LOCAL` (`10 pt` `Semibold`, `+0.07em` tracking, `text.muted`).
- **Calendar Row (`24 pt` height, `2 pt` vertical gap):**
  - **Color Swatch:** `11 × 11 pt` rounded square (`cornerRadius: 3 pt`).
    - *Visible:* Solid fill in calendar color.
    - *Hidden:* Transparent fill, `1.5 px` stroke in calendar color at `0.65` opacity; label dims to `0.45` opacity.
  - **Gap:** `9 pt` between swatch and label.
  - **Hover:** Full-row rounded highlight (`cornerRadius: 5 pt`, `bg.hover`, `-6 pt` horizontal bleed).

### 4.3 Bottom World Clock (`16 pt` bottom padding, pinned to bottom)
- Borderless 1–4 row stack (default 3 cities), `20 pt` row height.
- Left: City name (`Warsaw`, `New York`, `Tokyo`) in `12 pt` `Regular` `text.muted`.
- Right: 24h/locale time (`03:39`, `21:39`, `11:39`) in `12 pt` `Medium` `.monospacedDigit()` `text.secondary`.

---

## 5. Top Bar, Day Header & Multi-Timezone ("Time Travel") Columns

### 5.1 Top Bar (`48 pt` height)
- **Left (`16 pt` padding):** Month + Year (`December` `Semibold` + `2026` `Regular` `text.muted`).
- **Right (`16 pt` padding, `8 pt` gap between control groups):**
  - **Segmented View Switcher:** Height `26 pt`, `cornerRadius: 7 pt`, fill `bg.elevated`, `1 px` border `border.subtle`.
    - Items: `Day` | `Week` | `Month` | `Year` (`10 pt` horizontal padding each).
    - Active segment: `bg.segmentActive` inner pill (`cornerRadius: 5 pt`, `2 pt` inset), `text.primary`. Inactive: `text.muted`.
  - **Today Button:** Height `26 pt`, `padding: 0 11 pt`, `cornerRadius: 6 pt`, fill `bg.elevated`, `1 px` border `border.subtle`, `text.primary`.
  - **Prev / Next Chevrons:** `26 × 26 pt` each, `cornerRadius: 6 pt`, `11 pt` `chevron.left` / `chevron.right`, `bg.hover` on hover.

### 5.2 Day Column Header (`34 pt` height) & Timezone Columns
- **Primary Time Gutter (`54 pt` wide):** Top-left cell shows `+` button (`18 × 18 pt`, `cornerRadius: 4 pt`, `bg.hover` on hover) to add secondary timezones, plus primary timezone acronym (`PST`) in `10 pt` `Semibold` `text.muted`.
- **Secondary Timezone Columns ("Time Travel"):** Each added timezone renders a `44 pt` column to the **left** of the primary time gutter, with its acronym header (`EST`, `UTC`) and `.monospacedDigit()` hour labels at `0.65` opacity of `text.muted`. Clicking the header opens a compact popover to rename or set as primary.
- **Day Columns:** Equal-width columns separated by `1 px` `border.gridVertical`.
  - Weekday (`Mon`) + `5 pt` gap + Day number (`28`).
  - **Today Header:** Day number inside a `26 × 22 pt` rounded pill (`cornerRadius: 6 pt`), fill `accent.todayPill`, text `accent.todayText`.

### 5.3 All-Day Strip (Collapsible, `0 pt` when empty)
- `24 pt` per row (max 3 visible rows before `+N more` pill in `10.5 pt` `text.muted`), `4 pt` vertical padding, `1 px` bottom border `border.subtle`.

---

## 6. Time-Grid Canvas (1:1 Cron / Notion Calendar Precision)

- **Hour Height:** `52 pt` default (user-selectable density: **Compact** `40 pt`, **Default** `52 pt`, **Comfortable** `68 pt`).
- **Gridlines (Sub-Pixel Restraint):**
  - **Hour Lines:** `1 px` solid `border.gridHour` (`0.06`–`0.08` white in dark mode; `#E5E7EB` / `0.07` black in light mode).
  - **Half-Hour Lines:** `1 px` solid `border.gridHalfHour` (`0.03`–`0.04` opacity).
  - **Vertical Day Dividers:** `1 px` solid `border.gridVertical` (`0.05`–`0.06` opacity).
- **Working Hours & Weekend Shading:**
  - Hours outside configured working hours (e.g., `00:00–09:00` and `18:00–24:00`) and weekend columns (`Sat`, `Sun`) receive a subtle `bg.offHours` tint (`rgba(0,0,0,0.14)` in dark mode / `rgba(0,0,0,0.025)` in light mode) so core work hours pop cleanly.
- **Current-Time Indicator:**
  - **Today Column:** `1.5 px` solid horizontal line in `accent.nowLine` + `7 × 7 pt` solid circle anchored at the left edge of Today's column (`-3.5 pt` x-offset).
  - **Time Gutter Badge (Cron style):** Optional `42 × 16 pt` rounded pill (`cornerRadius: 4 pt`, fill `accent.nowLine`, text `#FFFFFF` `10 pt` `Semibold` `.monospacedDigit()`, e.g., `14:23`) centered over the current-time line in the primary gutter.
  - **Non-Today Columns:** `1 px` hairline at `0.22` opacity of `accent.nowLine`.

---

## 7. Event Card Anatomy & Color-Family Derivation

### 7.1 Geometry & Padding
- **Outer Insets:** `2 pt` horizontal inset from column dividers (`2 pt` gutter between overlapping columns); `1 pt` top/bottom gap between back-to-back events.
- **Corner Radius:** `5 pt` (all 4 corners).
- **Left Accent Bar:** `3 pt` wide solid strip along the left edge, clipped to the card's `5 pt` left corners.
- **Standard Padding (`>= 45 min`):** `5 pt` top/bottom, `8 pt` left (after the `3 pt` bar), `6 pt` right.
- **Compact Padding (`15–30 min`):** `0 pt` top/bottom, `6 pt` left/right, single-line vertically centered.

### 7.2 Color-Family Derivation Formula
Every calendar color (`baseAccent` hex) derives its card tokens deterministically over `bg.canvas`:

| Token | Formula (Dark Themes) | Formula (Light Themes) |
| :--- | :--- | :--- |
| `card.bar` | `baseAccent` @ `100%` | `baseAccent` @ `100%` |
| `card.fillDefault` | `baseAccent` @ `20%` over `bg.canvas` | `baseAccent` @ `14%` over `bg.canvas` |
| `card.fillHover` | `baseAccent` @ `28%` over `bg.canvas` | `baseAccent` @ `22%` over `bg.canvas` |
| `card.fillSelected` | `baseAccent` @ `34%` over `bg.canvas` | `baseAccent` @ `28%` over `bg.canvas` |
| `card.borderDefault` | `baseAccent` @ `22%` | `baseAccent` @ `25%` |
| `card.borderHover` | `baseAccent` @ `48%` | `baseAccent` @ `50%` |
| `card.borderSelected` | `baseAccent` @ `100%` (`1.5 px`) | `baseAccent` @ `100%` (`1.5 px`) |
| `card.textTitle` | `baseAccent` mixed `78%` toward `#FFFFFF` | `baseAccent` mixed `65%` toward `#111214` |
| `card.textMeta` | `card.textTitle` @ `72%` opacity | `card.textTitle` @ `72%` opacity |

### 7.3 All 9 Event Card Visual States

| State | Visual Specification |
| :--- | :--- |
| **1. Default** | `card.fillDefault`, `3 pt` `card.bar`, `1 px` `card.borderDefault`, `0` shadow |
| **2. Hover** | `card.fillHover`, `1 px` `card.borderHover`, `pointingHand` cursor |
| **3. Selected** | `card.fillSelected`, `1.5 px` `card.borderSelected` focus ring, shadow `0 2px 8px rgba(0,0,0,0.28)` |
| **4. Past / Dimmed** | Entire card opacity `0.48` (recedes completed events into background) |
| **5. Tentative / Unresponded** | `45°` diagonal stripe pattern (`2 pt` stripe, `6 pt` pitch, `baseAccent` @ `10%` opacity) + `3 pt` bar at `50%` opacity |
| **6. Declined** | Transparent fill, `1 px` `card.borderDefault`, `40%` card opacity, `strikethrough` on title |
| **7. All-Day** | `20 pt` height pill, `cornerRadius: 4 pt`, `3 pt` left bar, single-line `11.5 pt` `Medium` title |
| **8. Overlapping** | Greedy interval-coloring split (`width = colWidth / N`, `2 pt` inner gutter) |
| **9. Dragging / Resizing** | `0.85` opacity card + `1.5 px` dashed origin ghost (`baseAccent` @ `40%`) + floating `10.5 pt` `.monospacedDigit()` time-range pill at cursor |

---

## 8. Right Context Inspector (`280 pt` Width)

Slides in on the right when an event is clicked or created (`Cmd+E` / `Return`), **without** shifting the left sidebar:
- **Background:** `bg.sidebar`, `1 px` left border `border.subtle`.
- **Padding:** `16 pt` horizontal, `12 pt` vertical rhythm, `1 px` `border.subtle` section dividers.
- **Sections (Top to Bottom):**
  1. **Top Action Row (`28 pt`):** Calendar color pill dropdown (`■ Work ▾`, `24 pt` height, `cornerRadius: 5 pt`, `bg.elevated`) on left; `Trash` & `Close (×)` icon buttons (`24 × 24 pt`, `cornerRadius: 5 pt`) on right.
  2. **Title Input:** Borderless `15 pt` `Semibold` `text.primary` (auto-focused on new event).
  3. **Date & Time Block:**
     - Row 1: `clock` SF Symbol (`12 pt`) + `Thu, Dec 31` · `11:00` `→` `12:30` (`.monospacedDigit()`, `12.5 pt`).
     - Row 2: `All-day` compact switch + `Timezone` badge (`PST`, `bg.elevated`, `cornerRadius: 4 pt`).
  4. **Video Link / Location:**
     - Detected link: Prominent `Join Meeting` button (`28 pt` height, `cornerRadius: 6 pt`, `accent.primary` fill, `#FFFFFF` `12.5 pt` `Medium`) + copy-link icon button.
     - Empty/Physical: Single-line `Add location or video link` (`12.5 pt`, `text.muted`).
  5. **Attendees & RSVP (when invited):**
     - `20 × 20 pt` initial avatars + email/name + `8 pt` RSVP status dot (Green `#34C759`, Amber `#FF9F0A`, Red `#FF453A`).
     - Bottom RSVP bar (for invites): Segmented `Yes` | `No` | `Maybe` buttons (`26 pt` height, `cornerRadius: 6 pt`).
  6. **Notes:** Clean plain-text/markdown-lite editor (`12.5 pt`, `18 pt` line height, `text.secondary`).

---

## 9. Top Bar Search (`Cmd+F`) & Go to Date (`Cmd+G`)

Instead of a `Cmd+K` command palette modal, quick search and date jumping live directly in the Top Bar:
- **Inline Search (`/` or `Cmd+F`):** Clicking the magnifying glass icon (or pressing `/` / `Cmd+F`) expands a `220 pt` compact search field (`26 pt` height, `cornerRadius: 6 pt`, `bg.elevated`, `1 px` `border.subtle`) with a floating `320 pt` results popover backed by SQLite `events_fts`. Pressing `Esc` collapses the field.
- **Go to Date (`Cmd+G` or click Month/Year title):** Opens a compact `260 pt` native date-picker popover anchored under the Top Bar Month/Year label (`"today"`, `"next friday"`, `"jan 15"`, or mini-month click).

---

## 10. Menu Bar Companion & Popover

- **Menu Bar Item (`NSStatusItem`):** `12 × 12 pt` template calendar icon + live `.monospacedDigit()` countdown (`Standup in 12m`, `Design review · 18m left`, or icon-only outside lookahead).
- **Popover (`320 pt` wide × max `440 pt` tall):**
  - `cornerRadius: 12 pt`, `NSVisualEffectView(.popover)` + `bg.sidebar`, `1 px` `border.strong`.
  - **Header (`36 pt`):** `Today, Dec 31` (`13 pt` `Semibold`) on left; `+` (Quick Add) & `Open (⌘O)` icon buttons on right.
  - **Next-Up Hero Card (`12 pt` margin, `cornerRadius: 8 pt`, `bg.elevated`, `1 px` `border.subtle`):** `3 pt` left calendar bar, `13.5 pt` `Semibold` title, `.monospacedDigit()` countdown (`Starts in 12m · 14:00–15:00`), and `Join` button (`26 pt` height, `cornerRadius: 6 pt`, `accent.primary`).
  - **Today / Tomorrow Agenda:** `32 pt` rows (`12 pt` `.monospacedDigit()` time + `3 pt` color bar + `12.5 pt` title; past events at `0.45` opacity).

---

## 11. Motion & Iconography

- **Icons:** Exclusively **SF Symbols** (`Regular` weight for chrome, `Medium` inside `26 pt` buttons).
- **Transitions:**
  - Sidebar collapse & Inspector slide: `0.18s` cubic-bezier `(0.2, 0.0, 0.0, 1.0)` (instant when `Reduce Motion` is enabled).
  - Popover & Search dropdown open: `0.12s` scale (`0.98 → 1.0`) + opacity.
  - Event drag & resize: **0 ms** direct 120Hz cursor tracking.

---

## 12. Color Architecture: Notion Calendar Baseline + 8 Curated Presets

### 12.1 Notion Calendar (Cron) Reference Baseline
For 1:1 parity with Notion Calendar's native neutral palette:
- **Notion Dark Baseline:** Canvas `#191919`, Sidebar/Elevated `#202020`, Hover/Menus `#2F2F2F`, Borders `#373737`, Primary Text `#D4D4D4` / `#FFFFFFCF`, Muted Text `#7F7F7F`, Today/Accent `#2483E2`, Now-Line Red `#EB5757`.
- **Notion Light Baseline:** Canvas `#FFFFFF`, Sidebar `#F7F6F3`, Elevated `#EFEFED`, Hover `#0000000A`, Gridlines `#E5E7EB`, Primary Text `#37352F`, Muted Text `#787774`, Today/Accent `#2383E2`, Now-Line Red `#E5484D`.

### 12.2 Curated Theme Presets (Selectable in `Settings → Appearance`, No Custom Hex Builder)

| Token | **Takt Dark** *(Default)* | **Takt Light** | **Catppuccin** *(Mocha)* | **Gruvbox** *(Dark)* | **Nord** | **Rosé Pine** | **Solarized** *(Dark)* | **Tokyo Night** |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `bg.canvas` | `#161616` | `#FFFFFF` | `#1E1E2E` | `#1D2021` | `#2E3440` | `#191724` | `#002B36` | `#1A1B26` |
| `bg.sidebar` | `#111111` | `#F5F5F7` | `#181825` | `#18191A` | `#272C36` | `#1F1D2E` | `#073642` | `#16161E` |
| `bg.elevated` | `#202020` | `#EBEBED` | `#313244` | `#282828` | `#3B4252` | `#26233A` | `#094352` | `#24283B` |
| `bg.segmentActive` | `#2C2C2E` | `#FFFFFF` | `#45475A` | `#3C3836` | `#434C5E` | `#403D52` | `#0D5263` | `#3B4261` |
| `bg.hover` | `#FFFFFF0D` | `#0000000A` | `#CDD6F40F` | `#EBDBB20F` | `#ECEFF40F` | `#E0DEF40F` | `#93A1A114` | `#C0CAF50F` |
| `bg.offHours` | `#00000024` | `#00000006` | `#11111B33` | `#00000024` | `#24293333` | `#110F1A2E` | `#001E262E` | `#13141C33` |
| `border.subtle` | `#FFFFFF12` | `#00000012` | `#CDD6F414` | `#EBDBB214` | `#ECEFF414` | `#E0DEF414` | `#93A1A11A` | `#C0CAF514` |
| `border.strong` | `#FFFFFF1F` | `#0000001F` | `#CDD6F424` | `#EBDBB224` | `#ECEFF424` | `#E0DEF424` | `#93A1A129` | `#C0CAF524` |
| `border.gridHour` | `#FFFFFF10` | `#E5E7EB` | `#CDD6F412` | `#EBDBB212` | `#ECEFF412` | `#E0DEF412` | `#93A1A114` | `#C0CAF512` |
| `border.gridHalfHour` | `#FFFFFF08` | `#F3F4F6` | `#CDD6F408` | `#EBDBB208` | `#ECEFF408` | `#E0DEF408` | `#93A1A10A` | `#C0CAF508` |
| `border.gridVertical` | `#FFFFFF0D` | `#EAECEF` | `#CDD6F40F` | `#EBDBB20F` | `#ECEFF40F` | `#E0DEF40F` | `#93A1A112` | `#C0CAF50F` |
| `text.primary` | `#ECECEC` | `#111214` | `#CDD6F4` | `#EBDBB2` | `#ECEFF4` | `#E0DEF4` | `#EEE8D5` | `#C0CAF5` |
| `text.secondary` | `#A1A1A6` | `#52525B` | `#BAC2DE` | `#BDAE93` | `#D8DEE9` | `#908CAA` | `#93A1A1` | `#A9B1D6` |
| `text.muted` | `#6E6E73` | `#8E8E93` | `#6C7086` | `#928374` | `#7B88A1` | `#6E6A86` | `#586E75` | `#565F89` |
| `accent.primary` | `#2483E2` | `#2383E2` | `#89B4FA` | `#83A598` | `#88C0D0` | `#31748F` | `#268BD2` | `#7AA2F7` |
| `accent.todayPill` | `#8FA89B` | `#1D1D1F` | `#CBA6F7` | `#8EC07C` | `#88C0D0` | `#EBBCBA` | `#268BD2` | `#7AA2F7` |
| `accent.todayText` | `#111111` | `#FFFFFF` | `#11111B` | `#1D2021` | `#2E3440` | `#191724` | `#FDF6E3` | `#1A1B26` |
| `accent.nowLine` | `#EB5757` | `#E5484D` | `#F38BA8` | `#FB4934` | `#BF616A` | `#EB6F92` | `#DC322F` | `#F7768E` |

### 12.3 Per-Theme 6-Color Calendar Event Palette (`baseAccent` Values)

| Theme | Blue | Purple | Green | Amber | Red | Teal |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Takt Dark** | `#5B82C4` | `#8970B8` | `#56996A` | `#B87D4B` | `#C25D5D` | `#569B99` |
| **Takt Light** | `#2B6CB0` | `#6B46C1` | `#2F855A` | `#C05621` | `#C53030` | `#2C7A7B` |
| **Catppuccin** | `#89B4FA` | `#CBA6F7` | `#A6E3A1` | `#FAB387` | `#F38BA8` | `#94E2D5` |
| **Gruvbox** | `#83A598` | `#D3869B` | `#B8BB26` | `#FE8019` | `#FB4934` | `#8EC07C` |
| **Nord** | `#81A1C1` | `#B48EAD` | `#A3BE8C` | `#D08770` | `#BF616A` | `#88C0D0` |
| **Rosé Pine** | `#31748F` | `#C4A7E7` | `#9CCFD8` | `#F6C177` | `#EB6F92` | `#EBBCBA` |
| **Solarized** | `#268BD2` | `#6C71C4` | `#859900` | `#B58900` | `#DC322F` | `#2AA198` |
| **Tokyo Night** | `#7AA2F7` | `#BB9AF7` | `#9ECE6A` | `#E0AF68` | `#F7768E` | `#73DACA` |
