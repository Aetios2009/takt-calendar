import CalendarCore
import CalendarStorage

/// Namespace for Takt sync infrastructure, starting with Milestone 0.5
/// (`KeychainStore`, `GoogleOAuthClient`, `GoogleSyncActor`, `NetworkPathMonitor`,
/// and `SyncCoordinator`), followed by EventKit, CalDAV, and Notion in Milestone 3.
public enum CalendarSyncModule {
    public static let version = "0.5.0"
    public static let targetMilestone = "0.5"
}
