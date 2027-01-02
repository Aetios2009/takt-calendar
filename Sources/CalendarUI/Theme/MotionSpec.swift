import SwiftUI

/// Centralized motion curves and reduce-motion helpers for Takt's native UI.
public enum MotionSpec {
    /// Spring used for sidebar/inspector pane transitions and layout shifts.
    public static let paneSpring = Animation.spring(response: 0.28, dampingFraction: 0.86)

    /// Spring used for selection rings, pills, and active indicators.
    public static let selectionSpring = Animation.spring(response: 0.26, dampingFraction: 0.8)

    /// Crisp fade used for hover highlights and subtle micro-feedback.
    public static let hoverFade = Animation.easeOut(duration: 0.14)

    /// Gentle ease used for popover, sheet, and disclosure transitions.
    public static let popoverEase = Animation.easeOut(duration: 0.16)

    /// Smooth crossfade used when switching Settings tabs or root panes.
    public static let tabCrossfade = Animation.easeInOut(duration: 0.16)

    /// Smooth ease used when scrolling the time grid back to the current time.
    public static let scrollToNow = Animation.easeInOut(duration: 0.28)

    /// Returns `animation` unless Reduce Motion is enabled, in which case returns `nil`.
    public static func animation(_ animation: Animation, reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : animation
    }

    /// Runs `body` inside `withAnimation` unless Reduce Motion is enabled.
    @MainActor
    public static func withMotion<Result>(
        _ animation: Animation,
        reduceMotion: Bool,
        _ body: () -> Result
    ) -> Result {
        if reduceMotion {
            return body()
        }
        return withAnimation(animation, body)
    }
}
