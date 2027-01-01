import SwiftUI

/// Floating `300 pt` Event Popover & `Space` Quick-Look card (`VISUAL_SPEC.md` §9.1).
/// Includes the **Dock to Right Panel** (`rectangle.righthalf.inset.filled`) button.
public struct TaktEventPopoverView: View {
    @Bindable private var state: CalendarAppState
    private let actionDelegate: any CalendarUIActionDelegate
    public let isQuickLook: Bool
    public let onClose: () -> Void
    public let onDockToInspector: () -> Void

    public init(
        state: CalendarAppState,
        actionDelegate: any CalendarUIActionDelegate,
        isQuickLook: Bool = false,
        onClose: @escaping () -> Void,
        onDockToInspector: @escaping () -> Void
    ) {
        self.state = state
        self.actionDelegate = actionDelegate
        self.isQuickLook = isQuickLook
        self.onClose = onClose
        self.onDockToInspector = onDockToInspector
    }

    private var theme: TaktTheme { state.resolvedTheme }

    public var body: some View {
        TaktEventEditorView(
            state: state,
            actionDelegate: actionDelegate,
            layoutMode: isQuickLook ? .quickLook : .floatingPopover,
            onClose: onClose,
            onDockToInspector: onDockToInspector
        )
        .frame(width: TaktMetrics.popoverWidth)
        .frame(minHeight: TaktMetrics.popoverMinHeight, maxHeight: TaktMetrics.popoverMaxHeight)
        .background(theme.bgSidebar.color)
        .clipShape(RoundedRectangle(cornerRadius: TaktMetrics.popoverCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: TaktMetrics.popoverCornerRadius, style: .continuous)
                .strokeBorder(theme.borderStrong.color, lineWidth: 1)
        )
        .shadow(
            color: Color.black.opacity(theme.isDark ? 0.38 : 0.16),
            radius: 16,
            x: 0,
            y: 8
        )
    }
}
