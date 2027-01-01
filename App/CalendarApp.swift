import SwiftUI
import CalendarCore
import CalendarStorage
import CalendarSync
import CalendarUI

@main
struct TaktApp: App {
    var body: some Scene {
        Window("Takt", id: "main") {
            CalendarRootView()
                .frame(minWidth: 920, minHeight: 620)
        }
    }
}
