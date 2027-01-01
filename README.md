<img src="assets/icon.svg" width="64" height="64" alt="">

# Calendar

A fast, ultra-low-bloat, open-source native macOS calendar built in **Swift 6** (`SwiftUI` + selective `AppKit`)—combining "Swiss-watch" dark-first visual craft and keyboard-first speed with ~30–80 MB idle RAM and $0 GitHub/Homebrew distribution.

Created in [T3 Code](https://t3.codes).

## Installation & First-Run (macOS Gatekeeper)

### Homebrew (Recommended)
```bash
brew tap Aetios2009/tap
brew install --cask --no-quarantine calendar
```

### Direct Download (GitHub Releases)
Because this open-source app is **ad-hoc signed ($0)** and not notarized by Apple, macOS Gatekeeper will flag browser-downloaded `.app` bundles once on first launch:
1. Open **System Settings → Privacy & Security** and click **Open Anyway**, **or**
2. Clear the quarantine attribute in Terminal:
   ```bash
   xattr -cr /Applications/Calendar.app
   ```

### Build & Test Locally
```bash
swift test --parallel
xcodegen generate
open Calendar.xcodeproj
```

## Planning & Architecture Documentation

### Product & Strategy
- [Product Vision & Anti-Bloat Principles](docs/VISION_AND_PRINCIPLES.md)
- [Competitive Landscape & Architectural Differentiation](docs/COMPETITIVE_LANDSCAPE.md)
- [App Structure & Minimal Surfaces (MVP)](docs/APP_STRUCTURE.md)
- [Features & User Experience Specification](docs/FEATURES_AND_UX.md)
- [First Build: Ugly Functional MVP](docs/UGLY_MVP_FIRST_BUILD.md)
- [Project Roadmap & Milestones](docs/ROADMAP.md)
- [Future Features Backlog (Post-MVP)](docs/FUTURE_FEATURES.md)

### Design & Ergonomics
- [1:1 Visual Specification](docs/VISUAL_SPEC.md)
- [Design System & 120Hz Time-Grid Canvas](docs/DESIGN_SYSTEM.md)
- [Event Lifecycle, Recurrence UI, Invites & `.ics` Workflows](docs/EVENT_WORKFLOWS_AND_ICS.md)
- [Keyboard Navigation & Shortcuts](docs/KEYBOARD_AND_COMMANDS.md)
- [Menu Bar Companion & Notifications](docs/MENU_BAR_AND_NOTIFICATIONS.md)

### Engineering & Infrastructure
- [Technical Stack & Free Distribution Specification](docs/TECH_STACK.md)
- [Architecture & Module Boundaries](docs/ARCHITECTURE_AND_MODULES.md)
- [Data Model & Local Storage (SQLite + GRDB)](docs/DATA_MODEL_AND_STORAGE.md)
- [Sync & External Integrations](docs/SYNC_AND_INTEGRATIONS.md)
- [Security, Privacy & Permissions](docs/SECURITY_AND_PRIVACY.md)
- [Build, CI/CD & Distribution ($0 Open-Source Pipeline)](docs/BUILD_CI_AND_DISTRIBUTION.md)
- [macOS App Lifecycle, Background Sync & Operations](docs/LIFECYCLE_AND_OPERATIONS.md)
- [Testing & Quality Strategy](docs/TESTING_STRATEGY.md)
