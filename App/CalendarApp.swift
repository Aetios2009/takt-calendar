import AppKit
import CalendarCore
import CalendarStorage
import CalendarSync
import CalendarUI
import SwiftUI

@main
struct TaktApp: App {
    /// Milestone 0.5 toggle: defaults to `true` so Takt launches into the ugly functional MVP.
    /// Flip to `false` (or use View menu) to show the `CalendarRootView` placeholder.
    @State private var useUglyMVP = true

    init() {
        // Ensure unbundled `swift run TaktMVP` launches behave as a regular foreground macOS app.
        if !Bundle.main.bundleURL.pathExtension.lowercased().elementsEqual("app") {
            NSApplication.shared.setActivationPolicy(.regular)
            NSApplication.shared.activate(ignoringOtherApps: true)
        }
    }

    var body: some Scene {
        Window("Takt 0.3", id: "main") {
            Group {
                if useUglyMVP {
                    UglyMVPView()
                } else {
                    CalendarRootView()
                }
            }
            .frame(minWidth: 960, minHeight: 640)
        }
        .commands {
            CommandMenu("Debug") {
                Toggle("Use Ugly MVP (Milestone 0.5)", isOn: $useUglyMVP)
            }
        }
    }
}
