# Build, CI/CD & Distribution ($0 Open-Source Pipeline)

This project is designed so heavy builds, tests, packaging, and releases run on **GitHub Actions**, keeping the developer's MacBook lightweight and requiring **$0** in Apple Developer fees.

---

## 1. Local & CI Build Setup

- **Swift Package Manager (`Package.swift`):** Houses `CalendarCore`, `CalendarStorage`, `CalendarSync`, `CalendarUI`, and unit test targets—runnable directly via `swift test` without opening Xcode.
- **XcodeGen (`project.yml`):** Generates the `.xcodeproj` cleanly on demand without committing noisy `.pbxproj` merge conflicts to GitHub.
- **Minimal Local Footprint:** `.gitignore` excludes `.build/`, `DerivedData/`, `.xcodeproj` (if generated), and build artifacts.

---

## 2. GitHub Actions Workflows (`.github/workflows/`)

1. **`ci.yml` (Currently paused on `workflow_dispatch:` until Milestone 0.5 build begins; re-enable `push`/`pull_request` then):**
   - Runs on `macos-latest` (Apple Silicon).
   - Executes `swift test` across all SPM modules.
   - Runs `xcodebuild` release build verification.
   - Runs SwiftLint / SwiftFormat checks.
2. **`release.yml` (On Git Tag `v*.*.*`):**
   - Builds universal/arm64 `Release` `.app` bundle.
   - Applies free ad-hoc signing: `codesign --force --deep --sign - Takt.app`.
   - Packages `.zip` and `.dmg` archives with SHA-256 checksums.
   - Creates a **GitHub Release** with auto-generated release notes.
   - Opens a PR or pushes an updated Cask formula to `Aetios2009/homebrew-tap`.

---

## 3. Homebrew & Gatekeeper UX

- **Homebrew Cask Tap (`Aetios2009/homebrew-tap`):**
  ```bash
  brew tap Aetios2009/tap
  brew install --cask --no-quarantine takt
  ```
- **Direct GitHub Release Download:**
  - Since ad-hoc signed apps are not notarized by Apple, macOS Gatekeeper flags browser-downloaded `.app` bundles once on first launch.
  - Clear README + Release notes instructions: **System Settings → Privacy & Security → Open Anyway** (or `xattr -cr /Applications/Takt.app`).
- **Auto-Updates (Optional):** **Sparkle** framework using free, locally generated EdDSA keys hosted via an `appcast.xml` on GitHub Releases.
