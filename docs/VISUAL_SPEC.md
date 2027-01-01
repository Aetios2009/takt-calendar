# 1:1 Visual Specification

> **Scope:** Exhaustive, visuals-only technical specification for **Takt**, the native macOS Calendar app. Contains every layout dimension, typographic token, SwiftUI/AppKit color value, opacity, border radius, event card state, and view/surface spec required to replicate **Notion Calendar (Cron)**'s visual craft—paired with **Horin Calendar**'s ultra-clean left sidebar and curated theme presets—while stripping out all Notion/Tasks/Docs/scheduling-portal bloat.

---

## 1. Minimal Surface Inventory (4 Primary Surfaces + First-Launch Welcome)

No recurring onboarding walls, no Notion workspace/database pages, no hosted scheduling portals, no account billing screens, and no `Cmd+K` command palette.

| # | Surface | Container | Dimensions | Purpose |
| :--- | :--- | :--- | :--- | :--- |
| **0** | **Welcome Screen** *(First launch only)* | `NSWindow` (`hiddenTitleBar`) | `460 × 380 pt` fixed | Connect Google Calendar, import `.ics`, or start locally (never shown once configured) |
| **1** | **Main Calendar Window** | `NSWindow` (`hiddenTitleBar`) | Min `920 × 620 pt`, Default `1240 × 800 pt` | Left sidebar + Top bar + `Day \| Week \| 2–9 Days \| Month \| Agenda` canvas |
| **2** | **Hybrid Event Editor** | Docked right panel **or** anchored `NSPopover` | Docked `280 pt` wide / Popover `300 pt` wide (max `440 pt` tall) | View/edit title, date/time, repeat, video link, location, RSVP, notes, metadata |
| **3** | **Menu Bar Companion** | `NSStatusItem` + `NSPanel` | Popover `320 pt` wide × max `440 pt` tall | Live countdown title, read-only upcoming agenda, `Open Takt`, `Settings…`, `Quit` |
| **4** | **Settings (`Cmd+,`)** | `Settings` `NSWindow` | `540 × 440 pt` fixed | 3 tabs only: **General** *(incl. Theme Picker)*, **Accounts**, **Shortcuts** |

---

## 2. Welcome Screen (`460 × 380 pt`, First Launch Only)

Shown **only** when `accounts.count == 0 && localCalendars.count == 0`. Closes permanently as soon as a Google account is connected, an `.ics` file is imported, or local mode is chosen.

```text
┌─────────────────────────────────────────────┐
│ ● ● ●                                       │
│                                             │
│               [ App Icon 56pt ]             │
│                                             │
│                    Takt                     │  20pt Semibold
│   A native macOS calendar. Local-first,     │  12.5pt text.secondary
│    zero telemetry, no Takt account required.│
│                                             │
│   ┌─────────────────────────────────────┐   │
│   │  G   Connect Google Calendar        │   │  38pt accent.primary CTA
│   └─────────────────────────────────────┘   │
│                                             │
│     Import .ics File…  ·  Start Locally     │  12.5pt muted text buttons
│                                             │
│   ▸ Custom Google OAuth Client ID (Optional)│  collapsed disclosure
└─────────────────────────────────────────────┘
```

### Welcome Layout & Button States
- **Window Chrome:** `460 × 380 pt` centered `NSWindow`, `hiddenTitleBar`, `bg.canvas` background, `12 pt` corner radius, non-resizable.
- **Identity Header:** `56 × 56 pt` `assets/icon.svg` mark, `14 pt` gap to `"Takt"` (`20 pt` `Semibold`, `text.primary`), `6 pt` gap to subtitle (`12.5 pt` `text.secondary`, centered, max width `340 pt`).
- **Primary CTA — `Connect Google Calendar` (`312 × 38 pt`, `cornerRadius: 8 pt`):**
  1. **Idle:** Fill `accent.primary`, label `#FFFFFF` `13 pt` `Medium` (`G` glyph + `"Connect Google Calendar"`).
  2. **Loading / Authorizing:** Disabled primary fill at `0.78` opacity, inline `14 pt` `ProgressView`, label `"Waiting for Google sign-in…"` + secondary `"Cancel"` text button (`12 pt` `text.muted`) underneath so users can abort if they closed their browser.
  3. **Cancelled:** Returns cleanly to Idle with muted helper text `"Sign-in cancelled"` (`11.5 pt` `text.muted`) for 4 seconds or until next action.
  4. **Error:** Inline `1 px` error banner (`accent.nowLine` @ `12%` fill, `1 px` `accent.nowLine` @ `35%` border, `cornerRadius: 6 pt`) explaining the failure (e.g., network offline / token exchange error) + button switches to `"Try Again"`.
- **Secondary Skip / Local Actions (`12.5 pt` `Medium` `text.secondary`, `bg.hover` pill on hover):**
  - **`Import .ics File…`:** Opens native `NSOpenPanel` (`allowedContentTypes: [.ics]`), creates a `Local` calendar, imports events into SQLite, and transitions straight to the Main Window focused on Today.
  - **`Start Locally`:** Immediately creates one `"Personal"` local calendar (`provider = 'local'`) with zero confirmation dialogs and opens the Main Window.
- **Optional BYO Client Disclosure:** Collapsed `▸ Custom Google OAuth Client ID (Optional)` row (`11.5 pt` `text.muted`). Expanding reveals a compact drop/browse button for Google's `client_secret_*.json` (or `Client ID` + `Client Secret` fields) before clicking Connect.

---

## 3. Main Window Architecture & Exact Geometry

```text
┌─────────────────────────────────────────────────────────────────────────────────────────────────┐
│ ● ● ●  [|]  [+]   December 2026  W53                        [Week ▾]  [Today]  <  >  [|]        │ 48pt Top Bar
├──────────────────────┬───────┬────────┬────────┬────────┬────────┬────────┬────────┬────────────┤
│                      │  PST  │ Mon 28 │ Tue 29 │ Wed 30 │Thu [31]│ Fri 1  │ Sat 2  │ Sun 3      │ 34pt Day Header
│  December      2026  ├───────┼────────┼────────┼────────┼────────┼────────┼────────┼────────────┤
│  M  T  W  T  F  S  S │       │All-day │        │        │        │        │        │            │ 24pt/row (0pt if empty)
│ 30  1  2  3  4  5  6 ├───────┼────────┼────────┼────────┼────────┼────────┼────────┼────────────┤
│  7  8  9 10 11 12 13 │ 09:00 │[Event] │[Event] │[Event] │[Event] │[Event] │        │            │
│ 14 15 16 17 18 19 20 │       │        │        │        │        │        │        │            │ 52pt / hour
│ 21 22 23 24 25 26 27 │ 10:00 │        │        │        │        │        │        │            │ (default)
│ 28 29 30[31] 1  2  3 │       │        │        │        │        │        │        │            │
│                      │ 11:00 │        │        │        │        │        │        │            │
│  GOOGLE              │       │        │        │        │        │        │        │            │
│  ■ Work              │ 14:23●───────────────────────────────────────────────────────────────────│ Current Time
│  ■ Team              │       │        │        │        │        │        │        │            │
│                      │ 18:00 │        │        │        │        │        │        │            │
│  LOCAL               │       │        │        │        │        │        │        │            │
│  ■ Personal          │       │        │        │        │        │        │        │            │
│                      │       │        │        │        │        │        │        │            │
│  + Add account       │       │        │        │        │        │        │        │            │
└──────────────────────┴───────┴────────┴────────┴────────┴────────┴────────┴────────┴────────────┘
     220pt Sidebar        54pt                     Equal-width Day Columns
```

### Window & Pane Chrome
- **Window Corner Radius:** `12 pt` (native macOS `NSWindow`).
- **Traffic Lights (`● ● ●`):** Inset `16 pt` from top, `16 pt` from left.
- **Pane Dividers:** `1 px` (`0.5 pt` on 2× Retina) solid hairline at `0.07` white opacity (dark) / `0.08` black opacity (light). **Zero drop shadows** between sidebar, canvas, and inspector—depth is strictly tonal.
- **Scrollbars:** Native macOS overlay style (`NSScroller.Style.overlay`), `6 pt` thumb width, `3 pt` radius, `0.22` opacity on scroll, auto-hidden at rest.

---

## 4. Typography System (Exact Metrics)

Notion Calendar / Cron uses `Inter` / `-apple-system` (`SF Pro Text` & `SF Pro Display` on macOS) with **tight negative tracking** on headings/titles and **tabular numerals (`.monospacedDigit()`)** on every time, date, and countdown so digits never jitter.

- **Font Stack:** `SF Pro Text` (`<= 19 pt`) and `SF Pro Display` (`>= 20 pt`) natively via `.system(...)`, with CoreGraphics subpixel smoothing.
- **Numeral Rule:** Apply `.monospacedDigit()` (`font-variant-numeric: tabular-nums`) to **all** time gutter labels, mini-month days, day-column numbers, month-cell numbers, event time ranges, and menu bar countdowns.

| UI Element | Size (`pt`) | Weight | Line Height (`pt`) | Tracking (`em`) | Case / Modifiers |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Top Bar Month** (`December`) | `20` | `Semibold` (600) | `24` (1.20) | `-0.020` | Title case |
| **Top Bar Year** (`2026`) | `20` | `Regular` (400) | `24` (1.20) | `-0.020` | `.monospacedDigit()`, `text.muted` |
| **Top Bar Week Badge** (`W53`) | `11` | `Medium` (500) | `14` (1.27) | `+0.010` | `.monospacedDigit()`, `text.muted`, `bg.elevated` pill |
| **Sidebar Mini-Month Title** | `13` | `Semibold` (600) | `18` (1.38) | `-0.010` | Year in `Regular` `text.muted` |
| **Sidebar Weekday Strip** | `10.5` | `Medium` (500) | `14` (1.33) | `+0.020` | Uppercase (`M T W T F S S`) |
| **Sidebar Mini-Month Day** | `11.5` | `Regular` (400)* | `16` (1.39) | `0.000` | `.monospacedDigit()`, *`Semibold` on Today |
| **Sidebar Account Header** | `10` | `Semibold` (600) | `14` (1.40) | `+0.070` | Uppercase (`GOOGLE`, `LOCAL`) |
| **Sidebar Calendar Row** | `12.5` | `Regular` (400) | `18` (1.44) | `-0.008` | `Medium` on hover, single-line tail ellipsis |
| **Top Bar Controls / Dropdown** | `12` | `Medium` (500) | `16` (1.33) | `-0.006` | `Week ▾`, `Today` |
| **Day Column Weekday** (`Mon`) | `11.5` | `Regular` (400) | `16` (1.39) | `-0.006` | `text.muted` (`text.primary` on Today) |
| **Day Column Number** (`31`) | `13.5` | `Semibold` (600) | `18` (1.33) | `-0.010` | `.monospacedDigit()` |
| **Time Gutter Hour** (`09:00`) | `10.5` | `Regular` (400) | `14` (1.33) | `0.000` | `.monospacedDigit()`, `text.muted` |
| **Timezone Column Acronym** | `10` | `Semibold` (600) | `12` (1.20) | `+0.040` | Uppercase (`PST`, `UTC`, `JST`) |
| **Event Card Title (Standard)** | `12` | `Semibold` (600) | `15` (1.25) | `-0.008` | Max 1–3 lines depending on duration |
| **Event Card Time (Standard)** | `10.5` | `Regular` (400) | `13` (1.24) | `0.000` | `.monospacedDigit()`, `0.72` title opacity, en-dash `–` |
| **Event Card (Compact ≤ 30m)** | `11.5` | `Semibold` (600) | `14` (1.22) | `-0.008` | Single-line `Title` + `10.5pt` start time |
| **All-Day / Month Span Pill** | `11.5` | `Medium` (500) | `14` (1.22) | `-0.006` | Single-line tail ellipsis |
| **Agenda Day Header** | `13` | `Semibold` (600) | `18` (1.38) | `-0.010` | Date muted, `Today` accented |
| **Inspector / Popover Title** | `15` | `Semibold` (600) | `20` (1.33) | `-0.015` | Borderless, auto-focused on create |
| **Inspector Field / Notes** | `12.5` | `Regular` (400) | `18` (1.44) | `-0.008` | Times use `.monospacedDigit()` |
| **Keycap Shortcut Badge** | `10.5` | `Medium` (500) | `12` (1.14) | `+0.020` | `.monospacedDigit()`, uppercase |

---

## 5. Left Sidebar (`220 pt` Fixed Width, Collapsible via `[` / `Cmd+\`)

Combines Horin Calendar's ultra-clean vertical rhythm with Cron's `220 pt` density:
- **Background:** `bg.sidebar` (optional `NSVisualEffectView(.sidebar)` at `0.88` opacity).
- **Horizontal Padding:** `16 pt` left & right (inner content width `188 pt`).
- **Top Clearance:** `44 pt` from window top edge (clears traffic lights).

### 5.1 Mini-Month Picker
- **Header Row (`24 pt` height):** `December` (`text.primary`) on left, `2026` (`text.muted`) on right. Hovering the header fades in `<` and `>` chevrons (`16 × 16 pt` hit targets, `10 pt` SF Symbol `chevron.left` / `chevron.right`, `0.15s` ease).
- **Weekday Strip (`20 pt` height):** 7 equal `26.8 pt` columns (`M T W T F S S`).
- **Day Grid (`22 pt` row height × 6 rows):**
  - Current-month days: `text.secondary`.
  - Overflow days (prev/next month): `text.muted` at `0.38` opacity.
  - **Today:** `22 × 20 pt` rounded pill (`cornerRadius: 5 pt`), fill `accent.todayPill`, text `accent.todayText` (`Semibold`).
  - **Selected (non-today):** `22 × 20 pt` rounded pill (`cornerRadius: 5 pt`), `1 px` border `text.muted` at `0.45` opacity, transparent fill.
  - **Hover:** `bg.hover` rounded pill (`cornerRadius: 5 pt`).

### 5.2 Calendar Account Groups (`20 pt` below Mini-Month)
- **Group Header (`22 pt` height, `12 pt` top gap between groups):** `GOOGLE` (with subtle email sub-label or tooltip per account) and `LOCAL` (`10 pt` `Semibold`, `+0.07em` tracking, `text.muted`).
  - If an account requires re-authentication (`needsReauth == true`), show a subtle `14 × 14 pt` amber warning badge (`exclamationmark.triangle.fill`) next to the header that opens `Settings → Accounts`.
- **Calendar Row (`24 pt` height, `2 pt` vertical gap):**
  - **Color Swatch:** `11 × 11 pt` rounded square (`cornerRadius: 3 pt`).
    - *Visible:* Solid fill in calendar color.
    - *Hidden:* Transparent fill, `1.5 px` stroke in calendar color at `0.65` opacity; label dims to `0.45` opacity.
  - **Gap:** `9 pt` between swatch and label.
  - **Hover:** Full-row rounded highlight (`cornerRadius: 5 pt`, `bg.hover`, `-6 pt` horizontal bleed).
  - **Right-Click Context Menu:** `Show Only This Calendar` *(flips to `Show All Calendars` when isolated)*, `Hide / Show Calendar`, separator, `Export .ics…`, `Copy Calendar ID`, plus `Rename…` and `Delete Calendar…` *(for `LOCAL` calendars only)*.
- **Footer Action (`+ Add account`):** Subtle `24 pt` row pinned above bottom padding (`16 pt`) opening Google OAuth or `.ics` import.

---

## 6. Top Bar & View Switcher (`48 pt` Height)

- **Left (`16 pt` padding, after `78 pt` traffic-light clearance when sidebar is collapsed):**
  - **Sidebar Toggle:** `26 × 26 pt` icon button (`sidebar.left`, `cornerRadius: 6 pt`, `bg.hover` on hover).
  - **New Event (`+`):** `26 × 26 pt` icon button (`plus`, `cornerRadius: 6 pt`, `bg.hover` on hover, triggers `Cmd+N` draft).
  - **Date Header:** Month + Year (`December` `Semibold` + `2026` `Regular` `text.muted`) + `8 pt` gap + subtle Week pill (`W53`, `20 pt` height, `6 pt` horizontal padding, `cornerRadius: 5 pt`, `bg.elevated`).
- **Right (`16 pt` padding, `6 pt` gap between controls):**
  - **Compact View Dropdown (`Week ▾`):** Height `26 pt`, `padding: 0 10 pt`, `cornerRadius: 6 pt`, fill `bg.elevated`, `1 px` border `border.subtle`, `12 pt` `Medium` label + `9 pt` `chevron.down`.
    - Menu items (with right-aligned muted shortcut glyphs):
      - `Day` (`D` / `1`)
      - `Week` (`W`)
      - `9 Days` (`9`)
      - `Month` (`M`)
      - `Agenda` (`A`)
    - *Dynamic N-Day label:* Pressing `2`–`8` sets an arbitrary `N`-day column count and displays `N Days` (e.g., `3 Days`, `5 Days`) on the dropdown button.
    - *Why dropdown over segmented pill:* Keeps the Top Bar uncluttered and prevents collision with `December 2026  W53` at the `920 pt` minimum window width (matching Notion Calendar).
  - **Today Button:** Height `26 pt`, `padding: 0 11 pt`, `cornerRadius: 6 pt`, fill `bg.elevated`, `1 px` border `border.subtle`, `text.primary`.
  - **Prev / Next Chevrons:** `26 × 26 pt` each, `cornerRadius: 6 pt`, `11 pt` `chevron.left` / `chevron.right`, `bg.hover` on hover.
  - **Right Inspector Toggle:** `26 × 26 pt` icon button (`sidebar.right`, `cornerRadius: 6 pt`, `bg.segmentActive` when Inspector is docked open).

---

## 7. Center Canvas Views (`Day`, `Week`, `2–9 Days`, `Month`, `Agenda`)

### 7.1 Day (`D` / `1`), Week (`W`), and 2–9 Day (`2`–`9`) Time-Grid Views
All multi-day and day views share the single AppKit `TimeGridView` engine (`columnCount = 1...9`):

- **Day Column Header (`34 pt` height; `52 pt` when `Working Location` is present):**
  - **Primary Time Gutter (`54 pt` wide):** Shows primary local timezone acronym (`PST`) in `10 pt` `Semibold` `text.muted`.
  - **Day Columns:** Equal-width columns separated by `1 px` `border.gridVertical`.
    - Weekday (`Mon`) + `5 pt` gap + Day number (`28`). Weekend columns show clean `Sat 2` / `Sun 3` (no `(off)` label).
    - **Today Header:** Day number inside a `26 × 22 pt` rounded pill (`cornerRadius: 6 pt`), fill `accent.todayPill`, text `accent.todayText`.
    - **Working Location Pill (`eventType == "workingLocation"`):** Slim, muted chip tucked below the date (`18 pt` height, `cornerRadius: 4 pt`, `bg.elevated` fill, `10 pt` `house.fill` / `building.2.fill` / `mappin` icon + `10.5 pt` `Medium` label in `text.secondary`). Keeps the All-Day strip strictly for actual all-day events; header remains `34 pt` when no visible calendar has a Working Location in the active week.
    - **Header Click & Hover Semantics:** Subtle `bg.hover` pill on hover. **Single-click** selects that date (syncs mini-month selection ring without leaving the view); **double-click** switches to **Day** view (`D`) focused on that date.
- **All-Day / Multi-Day Strip (Collapsible, `0 pt` when empty):**
  - `24 pt` per row (max 3 visible rows before `+N more` pill in `10.5 pt` `text.muted`), `4 pt` vertical padding, `1 px` bottom border `border.subtle`.
- **Hour Height, Time Format & Gridlines:**
  - `52 pt` default (user-selectable density: **Compact** `40 pt`, **Default** `52 pt`, **Comfortable** `68 pt`).
  - **Time Format (`12h / 24h`):** Follows the macOS system `12h / 24h` preference automatically by default, with an explicit override (`System` / `12-hour` / `24-hour`) in `Settings → General`.
  - **Initial Launch Scroll Anchor:** Opens at `now - 2h` clamped between `07:00` and `15:00` so Today's current-time line and upcoming workday sit comfortably in view without opening to empty late-night hours (`T` / `Today` scrolls Today's now-line into view).
  - **Declined Events Visibility:** Rendered struck-through at `0.40` opacity by default, with a persisted **`View → Show Declined Events`** menu toggle (`ON` by default).
  - **Hour Lines:** `1 px` solid `border.gridHour`.
  - **Half-Hour Lines:** `1 px` solid `border.gridHalfHour`.
  - **Vertical Day Dividers:** `1 px` solid `border.gridVertical`.
- **Working Hours & Weekend Shading:**
  - Hours outside configured working hours (e.g., `00:00–09:00` and `18:00–24:00`) and weekend columns (`Sat`, `Sun`) receive a subtle `bg.offHours` tint (`rgba(0,0,0,0.14)` dark / `rgba(0,0,0,0.025)` light) without any text labels.
- **Current-Time Indicator:**
  - **Today Column:** `1.5 px` solid horizontal line in `accent.nowLine` + `7 × 7 pt` solid circle anchored at the left edge of Today's column (`-3.5 pt` x-offset).
  - **Time Gutter Badge:** `42 × 16 pt` rounded pill (`cornerRadius: 4 pt`, fill `accent.nowLine`, text `#FFFFFF` `10 pt` `Semibold` `.monospacedDigit()`, e.g., `14:23`) centered over the current-time line in the primary gutter.
  - **Non-Today Columns:** `1 px` hairline at `0.22` opacity of `accent.nowLine`.
- **Continuous Trackpad Panning & Keyboard Stepping:**
  - **Two-Finger Horizontal Swipe:** Continuous, 1:1 day-by-day horizontal panning across `TimeGridView` using pre-rendered buffered columns while the `54 pt` time gutter, current-time badge, and Top Bar remain pinned. Engages via a directional axis-lock threshold (so fast vertical hour scrolling never drifts sideways), tracks native momentum, and snaps cleanly to the nearest whole day-column boundary on deceleration. Top Bar month/year/week badge (`W53`) and mini-month highlight update live during the pan.
  - **Period & Day Stepping:** `←` / `→` (and Top Bar `<` / `>`) step by a full period (`1` day in Day, `7` days in Week & 9-Day to preserve weekday alignment, `N` days in `2`–`8` Day views). `Shift + ←` / `→` slides the window by `±1` day.
- **9-Day & N-Day Specifics (`2`–`9`):**
  - **9-Day Anchor Window (`9`):** Defaults to rolling **Yesterday through +7 days** (`Today - 1` … `Today + 7`) so Today sits prominently near the left with 1 day of backward context and a full week ahead.
  - **2–8 Day Anchor Window (`2`–`8`):** Anchors on the currently selected date (or `Today` if none).
  - **Compact Width Adaptation:** At `920 pt` minimum window width (`~71 pt` per column in 9-Day when sidebar is open), weekday header abbreviates to 3 letters (`Thu 31`) and event cards automatically collapse to single-line compact mode (`Title`, full time range on hover tooltip).

---

### 7.2 Month View (`M`)
Full-month canvas designed for dense scanning with calm multi-day spanning bars and clean overflow handling:

```text
┌──────────┬──────────┬──────────┬──────────┬──────────┬──────────┬──────────┐
│ Mon      │ Tue      │ Wed      │ Thu      │ Fri      │ Sat      │ Sun      │ 24pt Weekday Strip
├──────────┼──────────┼──────────┼──────────┼──────────┼──────────┼──────────┤
│        28│        29│        30│      [31]│     Jan 1│         2│         3│ 22pt Day Header
│ ▐███████████████████████████████▎         │          │          │          │ 19pt Multi-day Bar
│ • 09:00 Standup     │ • 14:00 Sync        │          │          │          │ 18pt Timed Row
│ • 11:30 Design Rev  │          │ +2 more  │          │          │          │ 16pt Overflow Pill
└──────────┴──────────┴──────────┴──────────┴──────────┴──────────┴──────────┘
```

- **Weekday Strip (`24 pt` height):** 7 equal columns (`Mon` … `Sun` per user's Start of Week setting), `11 pt` `Medium` `text.muted`, `1 px` bottom border `border.subtle`. Weekend columns (`Sat`, `Sun`) show clean day names with zero extra tags like `(off)`.
- **Week Rows (5 or 6 equal-height rows filling remaining canvas height):**
  - `1 px` `border.gridVertical` column dividers, `1 px` `border.gridHour` row dividers.
  - **Weekend Shading:** `Sat` and `Sun` columns receive subtle `bg.offHours` tint.
  - **Day Number Row (`22 pt` height, top-right aligned with `6 pt` padding):**
    - Current-month day: `11.5 pt` `.monospacedDigit()` `text.secondary`.
    - First day of new month (e.g., `Jan 1`): month abbreviation + day (`text.secondary`).
    - Out-of-month days: `text.muted` at `0.38` opacity.
    - **Today:** `22 × 18 pt` rounded pill (`cornerRadius: 5 pt`), fill `accent.todayPill`, text `accent.todayText` (`Semibold`).
    - **Selected Day (non-today):** `22 × 18 pt` `1 px` outline `text.muted` @ `0.45` opacity.
- **Multi-Day & All-Day Spanning Bars (`19 pt` height, `2 pt` vertical gap):**
  - Fill `card.fillDefault`, `1 px` border `card.borderDefault`, `cornerRadius: 4 pt`, `3 pt` `card.bar` on the start day only.
  - **Week-Row Wrapping:** When a multi-day event spans across `Sun → Mon`, flatten the clipped inner corners (`0 pt` radius on the right edge of week N and left edge of week N+1) so the bar visually reads as a single continuous ribbon.
- **Timed Event Rows (`18 pt` height, `1 pt` vertical gap):**
  - `6 × 6 pt` solid color circle (`baseAccent`) + `5 pt` gap + start time (`10.5 pt` `.monospacedDigit()` `text.muted`) + `4 pt` gap + title (`11.5 pt` `Medium` `text.primary`, single-line tail ellipsis).
  - Hover state: `bg.hover` rounded pill (`cornerRadius: 4 pt`); Selected state: `card.fillSelected` + `1 px` `card.borderSelected`.
  - Past events render at `0.48` opacity; declined events render with strikethrough at `0.40` opacity.
- **Row Overflow (`+N more`):**
  - Compute visible slots dynamically per week row height: `maxSlots = max(1, floor((rowHeight - 26) / 20))`.
  - When total lanes/events exceed `maxSlots`, reserve the bottom slot for `+N more` (`10.5 pt` `Semibold` `text.secondary`, `bg.hover` on hover, `cornerRadius: 4 pt`).
  - Clicking `+N more` opens a **`240 pt` wide floating day popover** (`bg.sidebar`, `1 px` `border.strong`, `cornerRadius: 10 pt`) listing all events for that date in chronological order, preserving Month context.
- **Click Semantics (Notion Calendar Parity):**
  - **Single-click event pill:** Selects event and opens Floating Popover (or updates Docked Right Inspector if open).
  - **Single-click empty cell space:** Selects that date (syncs mini-month highlight).
  - **Double-click empty cell space:** Creates a new event on that date (draft opens in Inspector/Popover).

---

### 7.3 Agenda View (`A`)
Clean chronological list optimized for scanning titles, times, and locations across upcoming days:

- **Reading Measure:** Centered single column (`maxWidth: 720 pt`, `24 pt` horizontal padding, `16 pt` top/bottom padding) inside `bg.canvas` so rows never stretch awkwardly across wide monitors.
- **Minimal Top Strip (`32 pt` height):** Right-aligned `Jump to Today` pill (`24 pt` height, `bg.elevated`, `1 px` `border.subtle`) when scrolled away from Today. *(No unbacked search input in MVP.)*
- **Chronological Day Section Headers (`34 pt` height, sticky at top while scrolling):**
  - Backdrop `bg.canvas`, `1 px` `border.subtle` bottom rule.
  - Left: Day label — `Today` (`accent.primary` `Semibold`) + `Thu, Dec 31` (`13 pt` `Regular` `text.muted`), or `Fri, Jan 1, 2027` (`13 pt` `Semibold` `text.primary`).
- **Empty-Day Behavior:**
  - Skip empty future days so the schedule stays dense and scannable.
  - **Today always renders** at the top of the list; if empty, shows one subtle `36 pt` row: `"No events"` (`12.5 pt` `text.muted`).
- **Event Row (`44 pt` min height, `8 pt` horizontal padding, `6 pt` vertical padding, `cornerRadius: 6 pt`, `bg.hover` on hover):**
  - **Time Column (`104 pt` fixed width):** `.monospacedDigit()` `12 pt` `text.secondary` (`09:00 – 10:30`, or `All-day`).
  - **Color Bar:** `3 × 26 pt` vertical pill (`cornerRadius: 1.5 pt`, `baseAccent`).
  - **Details Stack (`10 pt` after bar):**
    - Line 1: Title (`13 pt` `Semibold` `text.primary`; strikethrough + `0.40` opacity if declined; `0.48` opacity if past).
    - Line 2 (only if present): Location, calendar name, or detected video link badge (`11.5 pt` `text.muted`).
  - **Selected Row:** `card.fillSelected` + `1 px` `card.borderSelected`.
- **Multi-Day Events:** Render at the top of each spanned day's section with a subtle muted badge (`Day 2 of 3`, `10.5 pt` `text.muted`, `bg.elevated`, `cornerRadius: 4 pt`).

---

## 8. Event Card Anatomy & Color-Family Derivation

### 8.1 Geometry & Padding (Time Grid)
- **Outer Insets:** `2 pt` horizontal inset from column dividers (`2 pt` gutter between overlapping columns); `1 pt` top/bottom gap between back-to-back events.
- **Corner Radius:** `5 pt` (all 4 corners).
- **Left Accent Bar:** `3 pt` wide solid strip along the left edge, clipped to the card's `5 pt` left corners.
- **Standard Padding (`>= 45 min`):** `5 pt` top/bottom, `8 pt` left (after the `3 pt` bar), `6 pt` right.
- **Compact Padding (`15–30 min`):** `0 pt` top/bottom, `6 pt` left/right, single-line vertically centered.
- **Micro-Badges (Card Content):**
  - **Compact cards (`<= 30 min`) & narrow `9-Day` fallback:** Strictly single-line `Title` + `10.5 pt` start time—zero trailing icons.
  - **Standard cards (`>= 45 min`):** At most 1–2 tiny `10 pt` trailing SF Symbols in `card.textMeta` (`0.72` opacity) on the title line for **Video Call (`video.fill`)** and **Private (`lock.fill`)**. Recurring (`repeat`) and Location (`mappin`) icons are intentionally omitted from grid cards to keep the canvas calm (details remain in the Inspector/Popover and hover tooltip).

### 8.2 Color-Family Derivation Formula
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

### 8.3 All 11 Event Card Visual States

| State | Visual Specification |
| :--- | :--- |
| **1. Default** | `card.fillDefault`, `3 pt` `card.bar`, `1 px` `card.borderDefault`, `0` shadow |
| **2. Hover** | `card.fillHover`, `1 px` `card.borderHover`, `pointingHand` cursor |
| **3. Selected** | `card.fillSelected`, `1.5 px` `card.borderSelected` focus ring, shadow `0 2px 8px rgba(0,0,0,0.28)` |
| **4. Past / Dimmed** | Entire card opacity `0.48` (recedes completed events into background) |
| **5. Tentative / Unresponded** | `45°` diagonal stripe pattern (`2 pt` stripe, `6 pt` pitch, `baseAccent` @ `10%` opacity) + `3 pt` bar at `50%` opacity |
| **6. Declined** | Transparent fill, `1 px` `card.borderDefault`, `40%` card opacity, `strikethrough` on title (hideable via `View → Show Declined Events`) |
| **7. All-Day** | `20 pt` height pill, `cornerRadius: 4 pt`, `3 pt` left bar, single-line `11.5 pt` `Medium` title |
| **8. Overlapping** | **Notion Hybrid Stagger:** When 2 events overlap with distinct start times, the earlier card spans full column width and the later card indents `~24%` from the left (`zIndex + 1`) with a `1.5 px` `bg.canvas` cutout border; simultaneous starts (`50/50`) and `3+` concurrent clusters use greedy interval-coloring equal columns (`width = colWidth / N`, `2 pt` inner gutter) |
| **9. Dragging / Resizing** | `0.85` opacity card + `1.5 px` dashed origin ghost (`baseAccent` @ `40%`) + floating `10.5 pt` `.monospacedDigit()` time-range pill at cursor |
| **10. Focus Time (`focusTime`)** | Leading `10.5 pt` `headphones` glyph + softer `baseAccent` @ `12%` fill + `1 px` dashed `card.borderDefault` + `3 pt` `card.bar` so meetings visually pop over focus blocks |
| **11. Out of Office (`outOfOffice`)** | Neutral muted fill (`bg.elevated` @ `65%` / `baseAccent` @ `8%`), subtle `45°` diagonal hatching (`2 pt` stripe, `8 pt` pitch, `text.muted` @ `0.08` opacity), leading `10.5 pt` `nosign` glyph, `text.secondary` title, and `3 pt` `text.muted` (`0.50`) bar |

### 8.4 Event Card Right-Click Context Menu
Native `NSMenu` on any Time Grid, All-Day, Month, or Agenda event card:
1. `Join Meeting` *(shown only when a video link is detected)*
2. `Copy Meeting Link` *(when video link detected)* / `Copy Event Link` *(when Google `htmlLink` exists)*
3. *(Separator, if link items shown)*
4. `RSVP ▸` (`Yes` / `Maybe` / `No` — *shown only when `is_self` is an attendee*)
5. `Duplicate` *(matches `Option + Drag` onto primary writable calendar, stripping attendees)*
6. `Move to Calendar ▸` *(or `Copy to Calendar ▸` for read-only events)*
7. `Color ▸` *(6 theme color slots — shown for writable Google events)*
8. `Export .ics…`
9. *(Separator)*
10. `Delete` *(or `Decline & Remove` for attendee-only events; omitted on read-only calendars)*

---

## 9. Hybrid Event Editor: Floating Popover vs. Docked Right Inspector

Matches Notion Calendar's dual-mode editing behavior seamlessly:

- **Routing Rule:**
  - When **Right Inspector is OPEN:** Clicking or creating an event populates the docked `280 pt` panel immediately without opening a floating popover (`Return` focuses the title).
  - When **Right Inspector is CLOSED:** Clicking, creating, or pressing `Space` (Quick-Look toggle) on a selected event opens an anchored **Floating Popover** (`NSPopover`) next to the event block (`Space` again or `Esc` dismisses; `Return` focuses the title). Clicking the **Dock to Right Panel** button transfers the active event/draft into the docked panel and closes the popover.

### 9.1 Container Dimensions & Chrome

| Property | Docked Right Inspector | Floating Event Popover |
| :--- | :--- | :--- |
| **Width** | `280 pt` fixed (`0 pt` when closed) | `300 pt` fixed |
| **Height** | Full canvas height | Dynamic (`240 pt` min, `440 pt` max; internal vertical scroll if Notes/Attendees overflow) |
| **Surface** | `bg.sidebar`, `1 px` left border `border.subtle` | `NSVisualEffectView(.popover)` + `bg.sidebar`, `1 px` `border.strong`, `cornerRadius: 10 pt`, shadow `0 8px 24px rgba(0,0,0,0.35)` |
| **Top Action Row (`32 pt`)** | Calendar pill (`■ Work ▾`) on left; `Trash` + `Close (×)` on right | Calendar pill (`■ Work ▾`) on left; **Dock** (`rectangle.righthalf.inset.filled`) + `Trash` + `Close (×)` on right |

### 9.2 Exact Field Order (Top to Bottom)
Padding: `16 pt` horizontal, `10 pt` vertical section spacing, `1 px` `border.subtle` dividers.

1. **Title:** Borderless `15 pt` `Semibold` `text.primary` field (placeholder `"New event"`, auto-focused on create). *(Read-only lock icon if calendar/event is read-only.)*
2. **Date & Time Block:**
   - Row 1: `clock` (`12 pt`) + Date button (`Thu, Dec 31`) + `TimeCombobox` pills (`11:00` `→` `12:30` in `.monospacedDigit()`) + computed duration badge (`1h 30m`, `text.muted`). *(When editing time, compact quick-duration chips `15m | 30m | 1h | 2h` appear directly below.)*
   - Row 2: `All-day` toggle | `Time zone` pill (`PST`, opens searchable IANA picker) | `Repeat` dropdown (`Does not repeat`, `Daily`, `Weekly…`, `Monthly…`, `Weekdays`, `Annually…`, `Custom…`).
3. **Conferencing / Video Link:**
   - Detected link: `Join Meeting` button (`28 pt` height, `cornerRadius: 6 pt`, `accent.primary` fill, `#FFFFFF` `12.5 pt` `Medium`) + copy-link icon button (`28 × 28 pt`).
   - No link on writable Google calendar: subtle `Add Google Meet` / `Add video link` action row.
4. **Location:** Single-line borderless field (`mapPin` icon + `"Add location"`, `12.5 pt`).
5. **Participants & RSVP:**
   - `"Add guests"` tokenized input backed by local `recent_attendees` autocomplete (no Contacts scope).
   - Attendee rows: `20 × 20 pt` initial avatar + name/email + `8 pt` RSVP status dot (Green `#34C759`, Amber `#FF9F0A`, Red `#FF453A`, Gray `text.muted`).
   - Invitee RSVP bar (`Yes | No | Maybe` segmented bar, `26 pt` height, `cornerRadius: 6 pt`) when `is_self` is an attendee.
6. **Links / Attachments:** Detected URLs / attached links list (shown when present).
7. **Description / Notes:** Borderless plain-text editor (`12.5 pt`, `18 pt` line height, `text.secondary`, placeholder `"Add description"`).
8. **Metadata Footer:**
   - Shown cleanly at the bottom of the **Docked Right Inspector** (and tucked behind a compact `"More options"` disclosure in the **Floating Popover** to keep the popover compact):
     - `Busy / Free` (`opaque` / `transparent`) picker
     - `Visibility` (`Default` / `Public` / `Private`) picker
     - `Reminders` (`10 min before`, `+ Add reminder`)

---

## 10. Menu Bar Companion & Popover (Strict Read-Only MVP)

- **Menu Bar Item (`NSStatusItem`):** `14 × 14 pt` template glyph ([`assets/menubar-icon.svg`](../assets/menubar-icon.svg), `isTemplate = true`) + `5 pt` gap + live `.monospacedDigit()` countdown (`Standup in 12m`, `Design Review · 4m left`) by default for timed events within a **`1 hour`** lookahead threshold (configurable `30m` / `1h` / `2h` or `Icon only` in `Settings → General`; icon-only outside lookahead). **All-Day events stay inside the popover only** and never occupy the top macOS menu bar title.
- **Popover (`320 pt` wide × max `440 pt` tall):**
  - `cornerRadius: 12 pt`, `NSVisualEffectView(.popover)` + `bg.sidebar`, `1 px` `border.strong`.
  - **Relative-Time Header (`38 pt`):** Current/next timed event summary & countdown (`Starting in 12 min`, `Design Review · 4m left`, or `Ending in 1 day 5 h 4 min`, `12.5 pt` `Semibold` `.monospacedDigit()` `text.primary`). When no active or upcoming timed event exists, displays `No upcoming events` (`12.5 pt` `Medium` `text.muted`).
  - **Read-Only Grouped Upcoming List:**
    - Day subheaders (`Today`, `Tomorrow`, `Sat Jan 2, 2027`, `10.5 pt` `Semibold` `text.muted`).
    - Event rows (`32 pt` height): `3 pt` vertical color bar (`baseAccent`), `.monospacedDigit()` start time (`12 pt` `text.secondary` or `All-day`), and single-line title (`12.5 pt` `text.primary`; past events at `0.45` opacity).
    - **Empty State:** When no upcoming events exist across the horizon, shows a minimal `No upcoming events` row (`12.5 pt` `text.muted`).
  - **Footer Actions (`36 pt`, `1 px` top `border.subtle`):** `Open Takt` (`⌘O`) · `Settings…` (`⌘,`) · `Quit Takt Completely` (`⌘Q`).
- *Deferred to Post-MVP (Milestone 2):* Quick-add input, inline `Join Meeting` button inside the Menu Bar popover, and actionable notification buttons (see [FUTURE_FEATURES.md](./FUTURE_FEATURES.md)).

---

## 11. Settings Window (`Cmd+,`) & 4×2 Theme Picker

Fixed `540 × 440 pt` native macOS `Settings` `NSWindow` with **3 tabs only** (`General`, `Accounts`, `Shortcuts`):

### 11.1 Tab 1 — `General`
1. **Appearance & Theme Picker (4×2 Swatch Grid):**
   - Renders the 8 curated presets (`Takt Dark`, `Takt Light`, `Catppuccin`, `Gruvbox`, `Nord`, `Rosé Pine`, `Solarized`, `Tokyo Night`) in a **4-column × 2-row grid** (`12 pt` gap).
   - Each card (`112 × 62 pt` preview + label below):
     - Miniature schematic preview inside `cornerRadius: 8 pt` frame: `26 pt` left strip in `bg.sidebar` (with tiny `accent.todayPill` dot), `86 pt` canvas in `bg.canvas` (with 2 tiny `baseAccent` event bars and a hairline `accent.nowLine`).
     - Selected preset: `1.5 px` `accent.primary` border + `2 px` outer focus halo; unselected: `1 px` `border.subtle`.
     - Preset name centered below (`11.5 pt` `Medium` `text.primary`).
   - Compact toggle directly below grid: **`Match macOS Light/Dark`** (automatically switches between `Takt Light` and the user's chosen dark preset) + optional **`Use original Google colors`** checkbox (`OFF` by default).
2. **Calendar Preferences:**
   - `Start week on` (`Monday` / `Sunday`), `Default view` (`Week` / `Day` / `9 Days` / `Month` / `Agenda`), `Default event duration` (`30 min` / `45 min` / `60 min`), `Time format` (`System` / `12-hour` / `24-hour`), `Grid density` (`Compact 40 pt` / `Default 52 pt` / `Comfortable 68 pt`).
3. **System & Diagnostics:**
   - `Dock & Menu Bar` mode (`Show in Dock & Menu Bar` / `Hide Dock Icon When Window Closed` + `Show Menu Bar Icon`), `Menu bar countdown` (`Icon + Countdown` default / `Icon only`; lookahead `30 min` / `1 hour` default / `2 hours`), `Launch at login` (`SMAppService.mainApp`), and compact `Export Redacted Debug Logs…` / `Reset Local Cache…` buttons.

### 11.2 Tab 2 — `Accounts`
- **Google Accounts:** List of connected accounts (`28 pt` avatar, email, last-synced timestamp, sync status badge / `Reconnect` button if `needsReauth`, `Sign Out`) + `+ Add Google Account` button.
- **Local & `.ics` Calendars:** `Import .ics…` and `Export .ics…` buttons + list of local calendars.
- **Advanced (Collapsed Disclosure):** `▸ Custom Google OAuth Client ID (BYO)` allowing power users to import `client_secret_*.json` (per [GOOGLE_OAUTH_AND_API_SPEC.md](./GOOGLE_OAUTH_AND_API_SPEC.md)).

### 11.3 Tab 3 — `Shortcuts` (MVP Read-Only Reference)
- Clean 2-column grouped table of **MVP-active shortcuts only** using keycap badges (`10.5 pt` `.monospacedDigit()`, `bg.elevated`, `1 px` `border.strong`, `cornerRadius: 4 pt`, `5 pt` horizontal padding):
  - **Navigation:** `T` (Today), `D` / `W` / `1`–`9` / `M` / `A` (Views), `←` / `→` (Prev / Next period), `Shift + ←` / `→` (`±1` day slide), `[` / `Cmd+\` (Sidebar), `]` (Inspector).
  - **Events & App:** `C` / `Cmd+N` (New Event), `Space` (Quick-Look popover), `Return` (Edit selected), `Delete` (Delete selected), `Cmd+R` (Sync now), `Cmd+,` (Settings), `Esc` (Dismiss / Cancel).
- Muted footer note (`11.5 pt` `text.muted`): *"Custom shortcut editing, inline search (`Cmd+F`), and Go to Date (`Cmd+G`) are planned for a future release."*

---

## 12. Motion & Iconography

- **Icons:** Exclusively **SF Symbols** (`Regular` weight for chrome, `Medium` inside `26 pt` buttons).
- **Transitions:**
  - Sidebar collapse & Inspector slide: `0.18s` cubic-bezier `(0.2, 0.0, 0.0, 1.0)` (instant when `Reduce Motion` is enabled).
  - Popover open: `0.12s` scale (`0.98 → 1.0`) + opacity.
  - Event drag & resize: **0 ms** direct 60Hz cursor tracking (battery-friendly native AppKit pacing).

---

## 13. Post-MVP Visual Chrome (Milestone 2 Backlog — Not in MVP)

Tracked in [FUTURE_FEATURES.md](./FUTURE_FEATURES.md) so MVP remains minimal and low-bloat:
- **Top Bar Inline Search (`Cmd+F` / `/`) & Go to Date (`Cmd+G`):** Expandable `220 pt` search field (`bg.elevated`) with `320 pt` FTS5 results popover, plus `260 pt` Go-to-Date popover anchored under Month/Year.
- **Secondary Timezone Columns (`+ PST`):** `44 pt` secondary timezone column(s) left of the `54 pt` primary time gutter with `+` quick-pin popover.
- **Sidebar Bottom World Clock:** 1–4 borderless `20 pt` city/time rows pinned at the bottom of the Left Sidebar.
- **Menu Bar Quick-Add & Join Button:** Inline `Join` CTA on the Menu Bar next-up card and single-line Quick-Add field.

---

## 14. Color Architecture: Notion Calendar Baseline + 8 Curated Presets

### 14.1 Notion Calendar (Cron) Reference Baseline
For 1:1 parity with Notion Calendar's native neutral palette:
- **Notion Dark Baseline:** Canvas `#191919`, Sidebar/Elevated `#202020`, Hover/Menus `#2F2F2F`, Borders `#373737`, Primary Text `#D4D4D4` / `#FFFFFFCF`, Muted Text `#7F7F7F`, Today/Accent `#2483E2`, Now-Line Red `#EB5757`.
- **Notion Light Baseline:** Canvas `#FFFFFF`, Sidebar `#F7F6F3`, Elevated `#EFEFED`, Hover `#0000000A`, Gridlines `#E5E7EB`, Primary Text `#37352F`, Muted Text `#787774`, Today/Accent `#2383E2`, Now-Line Red `#E5484D`.

### 14.2 Curated Theme Presets (Selectable in `Settings → General`, No Custom Hex Builder)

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

### 14.3 Per-Theme 6-Color Calendar Event Palette (`baseAccent` Values)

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
