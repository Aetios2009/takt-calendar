# Design System & 60Hz Time-Grid Canvas

This document defines the visual language and rendering architecture that give the app a "Swiss-watch" dark-first aesthetic while sustaining smooth 60Hz native performance and low battery usage.

---

## 1. Visual Aesthetic ("Swiss-Watch" Craft)

- **Dark-First, Light-Supported:** Designed primarily around deep neutral charcoal surfaces (`#111214` / `#16171A`) with crisp hairline dividers (`1px` at `0.08`–`0.12` opacity), while fully supporting macOS Light Mode and system accent preferences.
- **Typography:**
  - UI & Event Titles: `SF Pro Text` / `SF Pro Display` (`12px`–`13px` regular/medium for dense readability).
  - Time Gutter, Countdowns & Durations: `.monospacedDigit()` so numbers never jitter when ticking or dragging.
- **Materials & Depth:** Subtle `NSVisualEffectView` (`sidebar` / `hudWindow`) vibrancy for the left sidebar, floating popovers, and menu bar popover; solid high-contrast canvas for the time grid so text stays razor-sharp.
- **Color Discipline:**
  - Chrome, gridlines, and text remain strictly neutral.
  - Color is reserved for **calendar identity** (desaturated/tuned event fills with a crisp `2.5px` left accent bar) and the **current-time indicator** (red/orange hairline).

---

## 2. Why the Time Grid Uses AppKit (Not Pure SwiftUI)

Pure SwiftUI `ForEach` + `GeometryReader` grids struggle when rendering 200+ overlapping events with continuous hover, drag, and 60Hz scrolling due to view-graph diffing and `sizeThatFits` passes.

Therefore, `CalendarUI` splits responsibilities:
- **SwiftUI (~85%):** Sidebar, mini-month, inspector panel, settings window, welcome screen, menu bar popover, and *(Milestone 2)* top bar search.
- **AppKit (~15%):** `TimeGridView` (`NSView` wrapped via `NSViewRepresentable`) inside an `NSScrollView` for the Day/Week time grid.

---

## 3. AppKit Time-Grid Architecture

- **Scrolling:** Standard `NSScrollView` with vertical (hours) and optional horizontal (days) scroll, giving native macOS momentum, rubber-banding, and smooth 60Hz frame pacing with low battery draw.
- **Rendering:**
  - Background hour/half-hour hairlines and past-time shading drawn via lightweight `CALayer`s or `draw(_:)` dirty-rect invalidation.
  - Event blocks rendered as pooled/reused `CALayer` or lightweight `NSView` sublayers with Core Text (`CTFramesetter`) for crisp, zero-overhead text truncation.
  - Current-time line animated via a dedicated `CALayer` updated on a 60-second timer.
- **Hit Testing & Dragging:**
  - Direct `mouseDown` / `mouseDragged` / `mouseUp` handling on `TimeGridView` converts points directly to `(dayIndex, minuteOffset)` in O(1) math.
  - Snap granularity: 15 minutes by default, 5 minutes when holding `Option`.

---

## 4. Overlapping Event Layout Algorithm

Concurrent events in the same day column are laid out deterministically:
1. Sort events by `startDate` ascending, then `duration` descending.
2. Partition into connected overlap clusters (any two events whose intervals intersect belong to the same cluster).
3. Assign each event the lowest available column index (greedy interval coloring).
4. Compute `width = columnWidth / totalColumnsInCluster` and `x = columnIndex * width` (with a `2px` inner gutter).
5. Cache layout frames per cluster; recompute **only** when events in that day change or the viewport resizes.

---

## 5. Motion & Accessibility

- Respect `NSWorkspace.shared.accessibilityDisplayShouldReduceMotion` (instant transitions instead of spring animations).
- Support Dynamic Type / user-configurable grid density (*Compact*, *Default*, *Comfortable* hour heights).
- Expose `NSAccessibility` elements on AppKit event blocks so VoiceOver users can navigate day columns and event times seamlessly.
