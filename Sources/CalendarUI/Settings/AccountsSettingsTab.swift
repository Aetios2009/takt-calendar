import CalendarCore
import SwiftUI

/// `Settings → Accounts` tab styled with Notion Calendar's borderless row rhythm.
/// Supports multiple Google accounts, local `.ics` import/export, and collapsed BYO OAuth config.
struct AccountsSettingsTab: View {
    @Bindable var state: CalendarAppState
    weak var actionDelegate: (any CalendarUIActionDelegate)?
    var authState: WelcomeAuthState = .idle
    var oauthClientSourceLabel: String?
    let onSelectBYOOAuthFile: (() -> Void)?
    let onResetBYOClient: (() -> Void)?
    let onCancelGoogleSignIn: (() -> Void)?

    @Environment(\.taktTheme) private var theme
    @State private var isAdvancedExpanded = false
    @State private var accountPendingSignOut: Account?
    @State private var localCalendarPendingDelete: CalendarSource?

    private var googleAccounts: [Account] {
        state.accounts.filter { $0.provider == .google }
    }

    private var localCalendars: [CalendarSource] {
        let localAccountIDs = Set(state.accounts.filter { $0.provider == .local }.map(\.id))
        return state.calendars.filter { localAccountIDs.contains($0.accountID) }
    }

    private var exportableCalendars: [CalendarSource] {
        localCalendars.isEmpty ? state.calendars : localCalendars
    }

    private var isOffline: Bool {
        !state.isOnline || state.syncStatus == .offline
    }

    private var isCustomOAuthClientConfigured: Bool {
        guard let label = oauthClientSourceLabel?
            .trimmingCharacters(in: .whitespacesAndNewlines) else {
            return false
        }
        return label.localizedCaseInsensitiveCompare("Status: Custom OAuth client configured") == .orderedSame
    }

    private var hasCustomOAuthClient: Bool {
        googleAccounts.contains { account in
            guard let id = account.oauthClientID else { return false }
            return !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 24) {
                googleAccountsSection
                localCalendarsSection
                advancedSection
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
        }
        .scrollContentBackground(.hidden)
        .tint(theme.accentPrimary.color)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.bgCanvas.color)
        .alert(
            "Sign out of Google account?",
            isPresented: Binding(
                get: { accountPendingSignOut != nil },
                set: { if !$0 { accountPendingSignOut = nil } }
            ),
            presenting: accountPendingSignOut
        ) { account in
            Button("Cancel", role: .cancel) {}
            Button("Sign Out", role: .destructive) {
                actionDelegate?.signOutAccount(accountID: account.id)
                accountPendingSignOut = nil
            }
        } message: { account in
            let label = account.emailOrHandle ?? account.displayName
            Text("Removes \(label) and its cached Google events from this Mac. Remote calendars remain untouched.")
        }
        .alert(
            "Delete local calendar?",
            isPresented: Binding(
                get: { localCalendarPendingDelete != nil },
                set: { if !$0 { localCalendarPendingDelete = nil } }
            ),
            presenting: localCalendarPendingDelete
        ) { calendar in
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                actionDelegate?.deleteLocalCalendar(calendarID: calendar.id)
                localCalendarPendingDelete = nil
            }
        } message: { calendar in
            Text("Removes \"\(calendar.title)\" and its local events from Takt.")
        }
    }

    // MARK: - Google Accounts

    private var googleAccountsSection: some View {
        SettingsSectionGroup(title: "Google Accounts") {
            if isOffline {
                HStack(spacing: 6) {
                    Image(systemName: "wifi.slash")
                        .font(.system(size: 10.5))
                    Text(
                        state.pendingMutationCount > 0
                            ? "Offline · \(state.pendingMutationCount) pending change(s)"
                            : "Offline — changes will sync when reconnected"
                    )
                    .font(.system(size: 11))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(theme.textMuted.color)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(theme.bgElevated.color)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(theme.borderSubtle.color.opacity(0.65), lineWidth: 1)
                )
                .padding(.bottom, 6)
            }

            if googleAccounts.isEmpty {
                Text("No Google accounts connected.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(theme.textMuted.color)
                    .padding(.vertical, 10)
            } else {
                ForEach(Array(googleAccounts.enumerated()), id: \.element.id) { index, account in
                    if index > 0 {
                        SettingsRowDivider()
                    }
                    googleAccountRow(account)
                }
            }

            SettingsRowDivider()

            if case let .error(message) = authState {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.nowLine.color)
                        .padding(.top, 1)
                    Text(message)
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.textPrimary.color)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(theme.nowLine.withOpacity(0.1).color)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(theme.nowLine.withOpacity(0.28).color, lineWidth: 1)
                )
                .padding(.top, 8)
            }

            HStack(spacing: 8) {
                if case .authorizing = authState {
                    ProgressView()
                        .controlSize(.small)
                    Text("Waiting for Google sign-in in browser…")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.textSecondary.color)
                    Spacer()
                    Button("Cancel") {
                        if let onCancelGoogleSignIn {
                            onCancelGoogleSignIn()
                        } else {
                            actionDelegate?.cancelGoogleSignIn()
                        }
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .controlSize(.small)
                } else {
                    Button {
                        actionDelegate?.connectGoogleAccount()
                    } label: {
                        Label("Connect Google Account", systemImage: "plus")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .controlSize(.small)

                    if case .cancelled = authState {
                        Text("Sign-in cancelled")
                            .font(.system(size: 11))
                            .foregroundStyle(theme.textMuted.color)
                    }

                    Spacer()
                }
            }
            .padding(.top, 10)
        }
    }

    private func googleAccountRow(_ account: Account) -> some View {
        let summary = state.accountSyncSummaries[account.id]
        let needsReauth = summary?.needsReauth == true
        let calendarCount = state.calendars.filter { $0.accountID == account.id }.count

        return HStack(spacing: 10) {
            AccountAvatarView(
                url: account.avatarURL,
                displayName: account.emailOrHandle ?? account.displayName
            )

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(account.displayName)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(theme.textPrimary.color)
                        .lineLimit(1)

                    if calendarCount > 0 {
                        Text("\(calendarCount) \(calendarCount == 1 ? "cal" : "cals")")
                            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(theme.textMuted.color)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(theme.bgElevated.color)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .strokeBorder(theme.borderSubtle.color.opacity(0.65), lineWidth: 1)
                            )
                    }
                }

                if let email = account.emailOrHandle, !email.isEmpty {
                    Text(email)
                        .font(.system(size: 11))
                        .foregroundStyle(theme.textSecondary.color)
                        .lineLimit(1)
                }

                syncStatusLabel(for: summary)
            }

            Spacer(minLength: 6)

            if needsReauth {
                Button("Reconnect") {
                    actionDelegate?.reconnectAccount(accountID: account.id)
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(theme.todayText.color)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(theme.rsvpTentative.color)
                )
                .buttonStyle(.plain)
            } else {
                Button("Sync") {
                    actionDelegate?.syncAllNow()
                }
                .font(.system(size: 11.5, weight: .medium))
                .controlSize(.small)
                .disabled(summary?.isSyncing == true)
            }

            Button("Sign Out", role: .destructive) {
                accountPendingSignOut = account
            }
            .font(.system(size: 11.5, weight: .medium))
            .controlSize(.small)
        }
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private func syncStatusLabel(for summary: AccountSyncSummary?) -> some View {
        if let summary {
            if summary.needsReauth {
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9.5))
                    Text("Sign-in expired — reconnect required")
                        .font(.system(size: 11))
                }
                .foregroundStyle(theme.rsvpTentative.color)
            } else if summary.isSyncing {
                HStack(spacing: 5) {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.65)
                        .frame(width: 11, height: 11)
                    Text("Syncing…")
                        .font(.system(size: 11))
                }
                .foregroundStyle(theme.textMuted.color)
            } else if isOffline {
                HStack(spacing: 4) {
                    Image(systemName: "wifi.slash")
                        .font(.system(size: 9.5))
                    Text("Offline")
                        .font(.system(size: 11))
                }
                .foregroundStyle(theme.textMuted.color)
            } else if let error = summary.lastErrorSummary, !error.isEmpty {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(theme.rsvpDeclined.color)
                    .lineLimit(1)
            } else if let lastSync = summary.lastSuccessfulSync {
                Text("Synced \(Self.relativeFormatter.localizedString(for: lastSync, relativeTo: Date()))")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.textMuted.color)
            } else {
                Text("Connected")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.textMuted.color)
            }
        } else {
            Text("Connected")
                .font(.system(size: 11))
                .foregroundStyle(theme.textMuted.color)
        }
    }

    // MARK: - Local & .ics Calendars

    private var localCalendarsSection: some View {
        SettingsSectionGroup(title: "Local & .ics Calendars") {
            HStack(spacing: 8) {
                Button("Import .ics…") {
                    actionDelegate?.importICS()
                }
                .font(.system(size: 12, weight: .medium))
                .controlSize(.small)

                if exportableCalendars.count <= 1 {
                    Button("Export .ics…") {
                        if let only = exportableCalendars.first {
                            actionDelegate?.exportCalendarICS(calendarID: only.id)
                        }
                    }
                    .font(.system(size: 12, weight: .medium))
                    .controlSize(.small)
                    .disabled(exportableCalendars.isEmpty)
                } else {
                    Menu("Export .ics…") {
                        ForEach(exportableCalendars) { calendar in
                            Button(calendar.title) {
                                actionDelegate?.exportCalendarICS(calendarID: calendar.id)
                            }
                        }
                    }
                    .font(.system(size: 12, weight: .medium))
                    .controlSize(.small)
                    .fixedSize()
                }

                Spacer()
            }
            .padding(.vertical, 8)

            if !localCalendars.isEmpty {
                ForEach(localCalendars) { calendar in
                    SettingsRowDivider()
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(state.color(for: calendar).color)
                            .frame(width: 10, height: 10)

                        Text(calendar.title)
                            .font(.system(size: 12.5))
                            .foregroundStyle(theme.textPrimary.color)
                            .lineLimit(1)

                        Spacer()

                        Text(calendar.isReadOnly ? "Read-only" : "Local")
                            .font(.system(size: 11))
                            .foregroundStyle(theme.textMuted.color)

                        Button("Delete", role: .destructive) {
                            localCalendarPendingDelete = calendar
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .controlSize(.small)
                    }
                    .padding(.vertical, 9)
                }
            }
        }
    }

    // MARK: - Advanced (BYO Google OAuth)

    private var advancedSection: some View {
        SettingsSectionGroup(title: "Advanced") {
            SettingsRowDivider()

            DisclosureGroup(isExpanded: $isAdvancedExpanded) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(
                        "Optionally supply your own Google Cloud Desktop OAuth client_secret.json file. "
                            + "Credentials are stored securely and secrets are never displayed here."
                    )
                    .font(.system(size: 11))
                    .foregroundStyle(theme.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        Text(
                            oauthClientSourceLabel
                                ?? (hasCustomOAuthClient
                                    ? "Status: Custom OAuth client configured"
                                    : "Status: Default Takt OAuth client")
                        )
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(theme.textMuted.color)

                        Spacer()

                        if let onResetBYOClient,
                           isCustomOAuthClientConfigured {
                            Button("Clear") {
                                onResetBYOClient()
                            }
                            .font(.system(size: 11.5, weight: .medium))
                            .controlSize(.small)
                        }

                        Button("Import client_secret.json…") {
                            onSelectBYOOAuthFile?()
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .controlSize(.small)
                        .disabled(onSelectBYOOAuthFile == nil)
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 4)
            } label: {
                Text("Custom Google OAuth client")
                    .font(.system(size: 12.5))
                    .foregroundStyle(theme.textPrimary.color)
            }
            .padding(.vertical, 10)
        }
    }

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()
}

// MARK: - Account Avatar (`28 × 28 pt` with Initials Fallback)

private struct AccountAvatarView: View {
    let url: URL?
    let displayName: String

    @Environment(\.taktTheme) private var theme

    private var initials: String {
        let cleaned = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "?" }
        let parts = cleaned
            .components(separatedBy: CharacterSet(charactersIn: " ._@-"))
            .filter { !$0.isEmpty }
        if parts.count >= 2, let first = parts[0].first, let second = parts[1].first {
            return "\(first)\(second)".uppercased()
        }
        return String(cleaned.prefix(2)).uppercased()
    }

    var body: some View {
        Group {
            if let url {
                AsyncImage(url: url) { phase in
                    if case let .success(image) = phase {
                        image
                            .resizable()
                            .scaledToFill()
                    } else {
                        initialsCircle
                    }
                }
            } else {
                initialsCircle
            }
        }
        .frame(width: 28, height: 28)
        .clipShape(Circle())
    }

    private var initialsCircle: some View {
        ZStack {
            Circle()
                .fill(theme.accentPrimary.color.opacity(theme.isDark ? 0.25 : 0.14))
            Text(initials)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(theme.accentPrimary.color)
        }
    }
}
