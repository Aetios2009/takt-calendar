# Product Vision & Anti-Bloat Principles

## 1. Vision

Build a **fast, ultra-low-bloat, open-source macOS calendar** that matches the visual craft and keyboard-first ergonomics of Notion Calendar—without Electron, without a web runtime, without subscriptions, and without cloud lock-in.

---

## 2. Target User

- **macOS power users, engineers, designers, and students** who live in their calendar all day and care about both **speed/battery life** and **visual calm**.
- People who love the dark-first "Swiss-watch" aesthetic and keyboard-first speed of Notion Calendar / Cron, but refuse to run a 500 MB–1 GB Chromium process just to view their schedule.
- Users who want **one native app** that combines a full-window planning grid with a lightweight menu bar countdown and quick-join utility.

---

## 3. Core Design Principles

1. **Zero Web Runtime Bloat:** Pure Swift 6 + SwiftUI + AppKit. No Electron, no `WKWebView`, no Node.js, no bundled JS/CSS frameworks.
2. **Local-First & Instant:** Every view reads from local SQLite (`GRDB.swift` in WAL mode). Switching weeks, searching events (`Cmd+F`), or jumping dates (`Cmd+G`) happens in <16 ms (120Hz frame budget), even offline.
3. **Visual Restraint ("Swiss-Watch" Craft):** Hairline borders, high-contrast typography (`SF Pro` + `.monospacedDigit()`), purposeful color reserved for calendar categories and current-time indicators, and zero 2010s toolbar clutter.
4. **Keyboard-First, Mouse-Fluid:** Everything reachable via single-key shortcuts (`T`, `D`, `W`, `M`, `A`, `J`/`K`, `/`) and native menu shortcuts (`Cmd+F`, `Cmd+G`, `Cmd+N`), while preserving 120Hz direct manipulation (drag-to-create, drag-to-resize, drag-to-copy availability).
5. **100% Free & Open Source ($0 Stack):** Buildable from source with Xcode/SPM and distributable via GitHub Releases and Homebrew with zero Apple Developer Program fees.
6. **Privacy by Default:** Zero telemetry, zero analytics, zero proprietary backend servers. Credentials stay in macOS Keychain; calendar data stays on your Mac and your chosen providers.

---

## 4. Explicit Non-Goals

To prevent feature creep and bloat, this project will **not**:
- Bundle a browser engine or cross-platform UI abstraction (macOS-only by design).
- Become an all-in-one workspace, email client, or AI meeting-recording bot.
- Require a proprietary account, sign-in wall, or paid subscription.
- Run a hosted backend server for booking links or cloud settings sync.

---

## 5. Performance & Footprint Budgets

| Metric | Target Budget |
| :--- | :--- |
| **Idle RAM (Main Window + Menu Bar)** | **30–80 MB** |
| **Menu Bar Only (Window Closed)** | **15–35 MB** |
| **`.app` Bundle Size** | **5–20 MB** |
| **Cold Launch to Interactive Grid** | **< 250 ms** |
| **Grid Scroll & Drag Frame Rate** | **120 fps** (ProMotion) |
| **SQLite Date-Range Query (1 week)** | **< 1 ms** |
