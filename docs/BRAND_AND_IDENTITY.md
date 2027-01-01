# Brand, Identity & Visual Craft Specification

> **Status:** Locked (Design & Identity Phase). Defines the product name, tone of voice, vector iconography, theme naming, and GitHub presentation for **Takt**.

---

## 1. Product Name & Identifiers

- **Product Name:** **Takt** *(German/Nordic: beat, meter, cadence)*
- **Why "Takt":**
  - **Zero macOS collision:** Avoids Apple's built-in `/System/Applications/Calendar.app` in Spotlight, Raycast, AppleScript, and terminal commands (`xattr -cr /Applications/Takt.app`).
  - **Short & tactile:** Four letters, effortless to type and say (`"Open Takt"`), and signals mechanical watchmaking / Braun-style precision without `-ly`/`-ify`/`AI` clichés.
  - **Clean ecosystem identifiers:**
    - **App Bundle:** `Takt.app`
    - **Bundle Identifier:** `com.aetios2009.takt`
    - **Homebrew Cask:** `brew install --cask takt`
    - **GitHub Repository:** [`Aetios2009/takt-calendar`](https://github.com/Aetios2009/takt-calendar)
    - **Local Workspace Folder:** `takt-calendar/`
    - **License:** [MIT License](../LICENSE)

---

## 2. Personality & Microcopy Tone ("Crafted Instrument")

Takt behaves like a **precision measuring instrument**—somewhere between a Dieter Rams / Braun desk clock and a Swiss mechanical watch. It is calm, factual, and immediate.

### Tone Rules
1. **No hype or cheerleading:** No exclamation marks, no emoji celebrations, no `"Supercharge your day"` marketing copy.
2. **Neutral, concise labels:** State facts clearly with tabular numbers (`.monospacedDigit()`).
3. **Zero AI/SaaS jargon:** No `"copilot"`, `"magic"`, `"workspace"`, or `"smart"` prefixes.

### Surface Microcopy Reference

| Surface | Copy Standard |
| :--- | :--- |
| **macOS App Menu** | `About Takt` · `Settings…` (`⌘,`) · `Hide Takt` (`⌘H`) · `Quit Takt` (`⌘Q`) |
| **Welcome Screen (Title)** | `Takt` |
| **Welcome Screen (Subtitle)** | `A native macOS calendar. Local-first, zero telemetry, no Takt account required.` |
| **Welcome Actions** | `Connect Google Calendar` · `Import .ics File…` · `Start Locally` |
| **Empty Day / Agenda** | `No events` |
| **Empty Search (`Cmd+F`, Post-MVP)** | `No matching events` |
| **Menu Bar Title** | `Standup in 12m` · `Design Review · 4m left` *(timed events within `1h` default lookahead; icon-only outside lookahead; All-Day events in popover only)* |
| **Menu Bar Popover Empty State** | `No upcoming events` |
| **Menu Bar Footer** | `Open Takt` (`⌘O`) · `Settings…` (`⌘,`) · `Quit` (`⌘Q`) |
| **Settings Tabs** | `General` *(incl. Theme Picker)* · `Accounts` · `Shortcuts` |
| **Settings Labels** | `Grid density` (`Compact` / `Default` / `Comfortable`) · `Launch at login` |

---

## 3. App Icon (`assets/icon.svg`)

**Selected Direction:** **Anodized Grid + Now-Line** ([`assets/icon.svg`](../assets/icon.svg))

### Design Rules
- **Pure vector SVG:** Lightweight (< 1 KB), resolution-independent, and exports cleanly to `AppIcon.icns` / Asset Catalog with zero multi-megabyte raster bloat.
- **Zero date numbers:** Static geometric mark so the Dock icon never goes stale or requires background tile updates *(an opt-in live-date Dock icon is tracked in [`FUTURE_FEATURES.md`](./FUTURE_FEATURES.md))*.
- **1-color foreground:** All foreground strokes and the now-line use a single color (`#ECECEC` in the default dark icon) over a dark anodized squircle (`#1E1E20` → `#111113`, `1.5 px` top/edge rim).
- **Theme-adaptable by design:** Because the mark is monochrome, switching foreground/background colors across light mode or any curated theme preserves visual balance without redesigning the glyph.

### Theme-Aligned Color Variants

| Theme Preset | Squircle Background | 1-Color Foreground |
| :--- | :--- | :--- |
| **Takt Dark** *(Default)* | `#1E1E20` → `#111113` | `#ECECEC` |
| **Takt Light** | `#F5F5F7` | `#111214` |
| **Sage Tint** *(Optional)* | `#161616` | `#8FA89B` |
| **Nord** | `#2E3440` | `#88C0D0` |
| **Catppuccin** *(Mocha)* | `#1E1E2E` | `#CBA6F7` |
| **Gruvbox** *(Dark)* | `#1D2021` | `#EBDBB2` |
| **Rosé Pine** | `#191724` | `#EBBCBA` |
| **Solarized** *(Dark)* | `#002B36` | `#268BD2` |
| **Tokyo Night** | `#1A1B26` | `#7AA2F7` |

### macOS Platform Considerations
- **macOS Dark / Tinted Icons:** Provide an Asset Catalog icon entry that preserves the dark anodized surface in standard/dark appearances and cleanly masks the 1-color grid foreground for tinted system appearances.
- **Small-size legibility (`16–32 px`):** Subtle interior grid hairlines sit at `0.16` opacity so the outer frame (`5 px` stroke) and now-line (`4.5 px` stroke + `6 pt` anchor dot) remain unmistakable in Finder list views and Spotlight.

---

## 4. Menu Bar Glyph (`assets/menubar-icon.svg`)

**Selected Direction:** **Frame + Now-Line** ([`assets/menubar-icon.svg`](../assets/menubar-icon.svg))

- **Format:** `16 × 16` viewBox rendered at **`14 × 14 pt`** as a macOS template image (`NSImage.isTemplate = true`).
- **Visual alignment:** Matches Apple SF Symbols stroke weight (`1.35 pt`) and rounded corners (`rx="2.2"`) so it blends naturally beside macOS Wi-Fi, Battery, and Control Center—while echoing Takt's signature anchor dot + now-line inside the frame.
- **Pairing:** Sits immediately to the left of the `.monospacedDigit()` countdown (`Standup in 12m`) by default when a timed event is within the `1 hour` lookahead window (configurable `30m` / `1h` / `2h`, or icon-only in Settings; All-Day events stay inside the popover only), with `5 pt` spacing.

---

## 5. Theme Naming

The default dark and light palettes in [`VISUAL_SPEC.md`](./VISUAL_SPEC.md) are named **Takt Dark** *(Default)* and **Takt Light**, alongside the 6 community presets (`Catppuccin`, `Gruvbox`, `Nord`, `Rosé Pine`, `Solarized`, `Tokyo Night`).

---

## 6. GitHub Repository & Release Presentation

- **README Philosophy:** Open with the centered `72 px` `assets/icon.svg`, wordmark (`Takt`), and **one** concise sentence explaining what it is (native Swift macOS calendar, local-first, zero web runtime). Follow with **one** clean full-resolution screenshot on `Takt Dark` (no angled 3D device mockups, no badge walls, no emoji bullet lists).
- **Transparent $0 Distribution:** Clearly explain the ad-hoc signing / Gatekeeper `xattr -cr /Applications/Takt.app` step right alongside the Homebrew Cask command so power users trust the binary immediately.
- **Release Notes:** Plain, factual changelog sections (`Added`, `Changed`, `Fixed`, SHA-256 checksum, and Gatekeeper note)—zero marketing fluff.

---

## 7. Deferred Implementation Milestones (Not Built Yet)

Tracked in [`ROADMAP.md`](./ROADMAP.md) for the coding & distribution phases:
1. **Milestone 1 (Core UI):** Export `assets/icon.svg` into an Xcode `AppIcon` Asset Catalog supporting macOS Dark, Light, and Tinted icon modes; load `assets/menubar-icon.svg` as a template `NSImage`; update `Settings → General` theme names to `Takt Dark` and `Takt Light`.
2. **Code/Build Config Alignment:** Update `project.yml` (`name: Takt`, `PRODUCT_NAME: Takt`, `PRODUCT_BUNDLE_IDENTIFIER: com.aetios2009.takt`) and `.github/workflows/` app bundle names (`Takt.app`).
3. **Milestone 4 (Distribution):** Capture and add a single full-resolution `Takt Dark` screenshot to `README.md`, publish `release.yml` builds, and ship the `takt` Homebrew cask.
