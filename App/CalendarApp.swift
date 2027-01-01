import SwiftUI
import CalendarCore
import CalendarStorage
import CalendarSync
import CalendarUI

@main
struct CalendarApp: App {
    var body: some Scene {
        WindowGroup {
            CalendarRootView()
                .frame(minWidth: 900, minHeight: 600)
        }
    }
}
