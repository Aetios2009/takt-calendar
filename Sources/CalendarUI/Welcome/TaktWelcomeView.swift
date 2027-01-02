import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Transient authorization state displayed by `TaktWelcomeView`.
public enum WelcomeAuthState: Equatable, Sendable {
    case idle
    case authorizing
    case cancelled
    case error(String)
}

/// Minimal geometric anodized-grid + now-line emblem matching `assets/icon.svg`
/// without requiring bundled raster/SVG resources.
struct TaktAppMarkView: View {
    @Environment(\.taktTheme) private var theme
    let size: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            theme.bgElevated.color,
                            theme.bgSidebar.color
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                        .strokeBorder(theme.borderStrong.color, lineWidth: 1)
                )

            GeometryReader { proxy in
                let w = proxy.size.width
                let h = proxy.size.height
                let inset = w * 0.22
                let frameRect = CGRect(
                    x: inset,
                    y: inset,
                    width: max(0, w - inset * 2),
                    height: max(0, h - inset * 2)
                )

                Path { path in
                    path.addRoundedRect(in: frameRect, cornerSize: CGSize(width: w * 0.08, height: w * 0.08))
                }
                .stroke(theme.textPrimary.color, lineWidth: max(1.5, w * 0.06))

                Path { path in
                    let colStep = frameRect.width / 3.0
                    path.move(to: CGPoint(x: frameRect.minX + colStep, y: frameRect.minY))
                    path.addLine(to: CGPoint(x: frameRect.minX + colStep, y: frameRect.maxY))
                    path.move(to: CGPoint(x: frameRect.minX + colStep * 2, y: frameRect.minY))
                    path.addLine(to: CGPoint(x: frameRect.minX + colStep * 2, y: frameRect.maxY))
                    let midRow = frameRect.minY + frameRect.height * 0.36
                    path.move(to: CGPoint(x: frameRect.minX, y: midRow))
                    path.addLine(to: CGPoint(x: frameRect.maxX, y: midRow))
                }
                .stroke(theme.textPrimary.withOpacity(0.18).color, lineWidth: 1)

                let nowY = frameRect.minY + frameRect.height * 0.62
                Path { path in
                    path.move(to: CGPoint(x: frameRect.minX - w * 0.02, y: nowY))
                    path.addLine(to: CGPoint(x: frameRect.maxX + w * 0.02, y: nowY))
                }
                .stroke(theme.nowLine.color, style: StrokeStyle(lineWidth: max(1.5, w * 0.05), lineCap: .round))

                Circle()
                    .fill(theme.nowLine.color)
                    .frame(width: w * 0.11, height: w * 0.11)
                    .position(x: frameRect.minX, y: nowY)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// First-launch Welcome surface (`VISUAL_SPEC.md` §2, `BRAND_AND_IDENTITY.md` §2).
/// Shown only when no accounts or local calendars exist yet.
public struct TaktWelcomeView: View {
    @Bindable private var state: CalendarAppState
    private let actionDelegate: any CalendarUIActionDelegate
    private let authState: WelcomeAuthState
    private let onImportBYOClientJSON: ((URL) -> Void)?
    private let onSaveBYOClientCredentials: ((String, String) -> Void)?

    private enum BYOField: Hashable {
        case clientID
        case clientSecret
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focusedBYOField: BYOField?
    @State private var isBYOExpanded = false
    @State private var byoClientID = ""
    @State private var byoClientSecret = ""
    @State private var byoStatusMessage: String?

    public init(
        state: CalendarAppState,
        actionDelegate: any CalendarUIActionDelegate,
        authState: WelcomeAuthState = .idle,
        onImportBYOClientJSON: ((URL) -> Void)? = nil,
        onSaveBYOClientCredentials: ((String, String) -> Void)? = nil
    ) {
        self.state = state
        self.actionDelegate = actionDelegate
        self.authState = authState
        self.onImportBYOClientJSON = onImportBYOClientJSON
        self.onSaveBYOClientCredentials = onSaveBYOClientCredentials
    }

    private var theme: TaktTheme { state.resolvedTheme }

    private var primaryCTAForeground: Color {
        theme.accent.contrastRatio(with: .white) >= 3.2
            ? TaktColor.white.color
            : theme.todayText.color
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(spacing: 0) {
                TaktAppMarkView(size: 56)
                    .padding(.top, 38)

                Text("Takt")
                    .font(.system(size: 20, weight: .semibold))
                    .tracking(-0.4)
                    .foregroundStyle(theme.textPrimary.color)
                    .padding(.top, 14)

                Text("A native macOS calendar. Local-first,\nzero telemetry, no Takt account required.")
                    .font(.system(size: 12.5, weight: .regular))
                    .lineSpacing(2)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(theme.textSecondary.color)
                    .frame(maxWidth: 340)
                    .padding(.top, 6)

                if case let .error(message) = authState {
                    errorBanner(message: message)
                        .padding(.top, 16)
                }

                primaryConnectButton
                    .padding(.top, isErrorState ? 12 : 24)

                if case .authorizing = authState {
                    Button("Cancel") {
                        actionDelegate.cancelGoogleSignIn()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(theme.textMuted.color)
                    .padding(.top, 8)
                } else if case .cancelled = authState {
                    Text("Sign-in cancelled")
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(theme.textMuted.color)
                        .padding(.top, 8)
                }

                secondaryActionsRow
                    .padding(.top, authState == .idle ? 18 : 12)

                byoDisclosureSection
                    .padding(.top, 18)
                    .padding(.bottom, 22)
            }
            .padding(.horizontal, 28)
            .frame(maxWidth: .infinity)
        }
        .frame(width: TaktMetrics.welcomeWidth, height: TaktMetrics.welcomeHeight)
        .background(theme.bgCanvas.color)
        .clipShape(RoundedRectangle(cornerRadius: TaktMetrics.windowCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: TaktMetrics.windowCornerRadius, style: .continuous)
                .strokeBorder(theme.borderSubtle.color, lineWidth: TaktMetrics.hairlineWidth())
        )
        .taktTheme(theme)
        .preferredColorScheme(theme.colorScheme)
    }

    private var isErrorState: Bool {
        if case .error = authState { return true }
        return false
    }

    private var isAuthorizing: Bool {
        if case .authorizing = authState { return true }
        return false
    }

    private var primaryConnectButton: some View {
        Button {
            actionDelegate.connectGoogleAccount()
        } label: {
            HStack(spacing: 8) {
                if isAuthorizing {
                    ProgressView()
                        .controlSize(.small)
                        .tint(primaryCTAForeground)
                    Text("Waiting for Google sign-in…")
                        .font(.system(size: 13, weight: .medium))
                } else {
                    Text("G")
                        .font(.system(size: 13.5, weight: .bold))
                        .frame(width: 18, height: 18)
                        .background(primaryCTAForeground.opacity(0.16))
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    Text(isErrorState ? "Try Again" : "Connect Google Calendar")
                        .font(.system(size: 13, weight: .medium))
                }
            }
            .foregroundStyle(primaryCTAForeground)
            .frame(width: 312, height: 38)
            .background(theme.accent.withOpacity(isAuthorizing ? 0.78 : 1.0).color)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isAuthorizing)
    }

    private func errorBanner(message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11.5))
                .foregroundStyle(theme.nowLine.color)
            Text(message)
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(theme.textPrimary.color)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(width: 312)
        .background(theme.nowLine.withOpacity(0.12).color)
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(theme.nowLine.withOpacity(0.35).color, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private var secondaryActionsRow: some View {
        HStack(spacing: 8) {
            WelcomeLinkButton(title: "Import .ics File…") {
                actionDelegate.importICS()
            }
            Text("·")
                .font(.system(size: 12.5))
                .foregroundStyle(theme.textMuted.color)
            WelcomeLinkButton(title: "Start Locally") {
                actionDelegate.createLocalCalendar(title: "Personal")
            }
        }
    }

    private var byoDisclosureSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                if reduceMotion {
                    isBYOExpanded.toggle()
                } else {
                    withAnimation(.easeOut(duration: TaktMetrics.popoverAnimationDuration)) {
                        isBYOExpanded.toggle()
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: isBYOExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text("Custom Google OAuth Client ID (Optional)")
                        .font(.system(size: 11.5, weight: .regular))
                }
                .foregroundStyle(theme.textMuted.color)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, alignment: .center)

            if isBYOExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Import Google client_secret.json")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(theme.textSecondary.color)
                        Spacer()
                        Button("Browse…") {
                            presentClientSecretOpenPanel()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.textPrimary.color)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(theme.bgElevated.color)
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .strokeBorder(theme.borderSubtle.color, lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }

                    TextField("Client ID", text: $byoClientID)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5).monospaced())
                        .foregroundStyle(theme.textPrimary.color)
                        .focused($focusedBYOField, equals: .clientID)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(theme.bgElevated.color)
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .strokeBorder(
                                    focusedBYOField == .clientID
                                        ? theme.accentPrimary.color.opacity(0.75)
                                        : theme.borderSubtle.color,
                                    lineWidth: 1
                                )
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))

                    SecureField("Client Secret (Optional)", text: $byoClientSecret)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5).monospaced())
                        .foregroundStyle(theme.textPrimary.color)
                        .focused($focusedBYOField, equals: .clientSecret)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(theme.bgElevated.color)
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .strokeBorder(
                                    focusedBYOField == .clientSecret
                                        ? theme.accentPrimary.color.opacity(0.75)
                                        : theme.borderSubtle.color,
                                    lineWidth: 1
                                )
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))

                    HStack {
                        if let byoStatusMessage {
                            Text(byoStatusMessage)
                                .font(.system(size: 11))
                                .foregroundStyle(theme.textMuted.color)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button("Save") {
                            let trimmedID = byoClientID.trimmingCharacters(in: .whitespacesAndNewlines)
                            let trimmedSecret = byoClientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !trimmedID.isEmpty else { return }
                            onSaveBYOClientCredentials?(trimmedID, trimmedSecret)
                            byoStatusMessage = "Credentials saved"
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.textPrimary.color)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(theme.bgSegmentActive.color)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .disabled(byoClientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(10)
                .frame(width: 312)
                .background(theme.bgSidebar.color)
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(theme.borderSubtle.color, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .frame(maxWidth: .infinity, alignment: .center)
            }
        }
    }

    private func presentClientSecretOpenPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "Select Google OAuth client_secret.json"
        if panel.runModal() == .OK, let url = panel.url {
            onImportBYOClientJSON?(url)
            byoStatusMessage = url.lastPathComponent
        }
    }
}

private struct WelcomeLinkButton: View {
    @Environment(\.taktTheme) private var theme
    let title: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(theme.textSecondary.color)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(isHovered ? theme.bgHover.color : .clear)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
