import Testing
@testable import CalendarSync

@Suite("CalendarSync Scaffold Tests")
struct CalendarSyncTests {
    @Test("Module version is defined")
    func moduleVersion() {
        #expect(CalendarSyncModule.version == "0.1.0")
    }
}
