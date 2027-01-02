<div align="center">
  <img src="assets/icon.svg" width="76" height="76" alt="Takt">
  <h1>Takt</h1>
  <p>A fast, local-first native macOS calendar built in Swift 6 — zero web runtime, zero telemetry, zero subscriptions.</p>
  <p>
    <a href="https://aetios2009.github.io/takt-calendar/">Website</a> ·
    <a href="https://github.com/Aetios2009/takt-calendar/releases/latest">Releases</a> ·
    <a href="https://aetios2009.github.io/takt-calendar/privacy.html">Privacy Policy</a> ·
    <a href="https://aetios2009.github.io/takt-calendar/support.html">Support</a>
  </p>
</div>

---

Takt pairs a 60Hz AppKit/SwiftUI planning grid with a lightweight native menu bar companion in a single native binary. Events sync directly with Google Calendar into local SQLite, OAuth tokens live in macOS Keychain, and there are no Takt servers, accounts, or analytics.

> **Pure Swift app:** The `site/` directory is only the external GitHub Pages website (landing, privacy, and support docs). The macOS app itself (`Sources/` and `App/`) is 100% pure Swift with zero web runtime.

## Installation

### Homebrew (Recommended)
```bash
brew tap Aetios2009/tap
brew install --cask --no-quarantine takt
```
> On Homebrew 7.0+, run `brew trust --cask aetios2009/tap/takt` once if prompted about third-party taps.

### Direct Download (GitHub Releases)
Download the latest `.dmg` or `.zip` from [GitHub Releases](https://github.com/Aetios2009/takt-calendar/releases/latest).

Takt is distributed free and open source using **ad-hoc signing ($0)** rather than paid Apple notarization. macOS Gatekeeper will prompt once after downloading from a browser:
1. Open **System Settings → Privacy & Security** and click **Open Anyway**, or
2. Clear the quarantine attribute in Terminal:
   ```bash
   xattr -cr /Applications/Takt.app
   ```

## Privacy & Google Calendar OAuth

- **Zero servers, zero telemetry:** Takt connects directly from your Mac to Google Calendar APIs. Nothing passes through third-party infrastructure.
- **Minimal OAuth scopes:** `calendar.events`, `calendar.calendarlist.readonly`, `openid`, `userinfo.email`, and `userinfo.profile`.
- **Local storage:** Events are cached in `~/Library/Application Support/Takt/` and OAuth credentials stay in macOS Keychain (`com.aetios2009.takt.oauth`).
- **Bring Your Own OAuth Client:** Users who prefer zero shared client credentials can import their own Google Cloud Desktop `client_secret_*.json` in **Settings → Accounts**.

Read the full [Privacy Policy](https://aetios2009.github.io/takt-calendar/privacy.html) and [Terms of Service](https://aetios2009.github.io/takt-calendar/terms.html).

## Build Locally
Requires macOS 14+, Swift 6, and XcodeGen (`brew install xcodegen`).

```bash
swift test --parallel
xcodegen generate
open Takt.xcodeproj
```

## Documentation

### Product, Brand & Design
- [Brand, Identity & Visual Craft](docs/BRAND_AND_IDENTITY.md)
- [Product Vision & Anti-Bloat Principles](docs/VISION_AND_PRINCIPLES.md)
- [1:1 Visual Specification](docs/VISUAL_SPEC.md)
- [Design System & 60Hz Time-Grid Canvas](docs/DESIGN_SYSTEM.md)
- [App Structure & Minimal Surfaces](docs/APP_STRUCTURE.md)
- [Features & User Experience Specification](docs/FEATURES_AND_UX.md)
- [Keyboard Navigation & Shortcuts](docs/KEYBOARD_AND_COMMANDS.md)
- [Menu Bar Companion & Notifications](docs/MENU_BAR_AND_NOTIFICATIONS.md)
- [Competitive Landscape](docs/COMPETITIVE_LANDSCAPE.md)
- [First Build: Ugly Functional MVP](docs/UGLY_MVP_FIRST_BUILD.md)
- [Project Roadmap & Milestones](docs/ROADMAP.md)
- [Future Features Backlog](docs/FUTURE_FEATURES.md)

### Engineering & Infrastructure
- [Technical Stack & Free Distribution](docs/TECH_STACK.md)
- [Architecture & Module Boundaries](docs/ARCHITECTURE_AND_MODULES.md)
- [Data Model & Local Storage (SQLite + GRDB)](docs/DATA_MODEL_AND_STORAGE.md)
- [Sync & External Integrations](docs/SYNC_AND_INTEGRATIONS.md)
- [Google OAuth & Calendar API Spec](docs/GOOGLE_OAUTH_AND_API_SPEC.md)
- [Security, Privacy & Permissions](docs/SECURITY_AND_PRIVACY.md)
- [Build, CI/CD & Distribution](docs/BUILD_CI_AND_DISTRIBUTION.md)
- [Testing & Quality Strategy](docs/TESTING_STRATEGY.md)
- [Public Launch Checklist](docs/PUBLIC_LAUNCH_CHECKLIST.md)

---

Released under the [MIT License](LICENSE). Created in [T3 Code](https://t3.codes).
