<div align="center">
  <img src="assets/icon.svg" width="76" height="76" alt="Takt">
  <h1>Takt</h1>
  <p>A fast, local-first native macOS calendar built in Swift 6 — zero web runtime, zero telemetry, zero subscriptions.</p>
</div>

---

Takt pairs a 120Hz AppKit/SwiftUI planning grid with a lightweight native menu bar companion in a single 5–20 MB binary (~30–80 MB idle RAM). Everything reads from local SQLite, credentials stay in macOS Keychain, and your calendar stays on your Mac.

## Installation

### Homebrew (Recommended)
```bash
brew tap Aetios2009/tap
brew install --cask --no-quarantine takt
```

### Direct Download (GitHub Releases)
Takt is distributed 100% free and open source using **ad-hoc signing ($0)** rather than paid Apple notarization. macOS Gatekeeper will prompt once after downloading from a browser:
1. Open **System Settings → Privacy & Security** and click **Open Anyway**, or
2. Clear the quarantine attribute in Terminal:
   ```bash
   xattr -cr /Applications/Takt.app
   ```

## Build Locally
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
- [Design System & 120Hz Time-Grid Canvas](docs/DESIGN_SYSTEM.md)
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

---

Released under the [MIT License](LICENSE). Created in [T3 Code](https://t3.codes).
