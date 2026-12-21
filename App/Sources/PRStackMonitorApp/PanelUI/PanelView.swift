import AppKit
import SwiftUI
import PRStackCore

/// The panel: header, optional banner, scrolling body, footer.
///
/// 440 pt wide, height to content up to 800 pt — or less, when the screen has less room below
/// the menu bar than that (see ``PanelLayout``) — and then it scrolls. Stacks never collapse on
/// request; the one fold of rows is adjacent snoozed stack layers, decided by core from the
/// snooze state alone. Headings are different: the user can fold any section or milestone
/// heading by clicking it, which leaves the heading and its status counts in place of its
/// rows. That gives up position stability below the heading, but only on the user's own
/// click — nothing folds or unfolds on a poll (IMPLEMENTATION_PLAN §5).
struct PanelView: View {
    @ObservedObject var controller: PanelController
    @ObservedObject var layout: PanelLayout

    @ViewState private var contentHeight: CGFloat = Tokens.Panel.minBodyHeight
    /// Header, banner and footer together: everything that is not the scrolling body, and so
    /// what has to come off the screen's room before the body gets the rest.
    @ViewState private var chromeHeight: CGFloat = 0
    /// Whether the sync-step card is showing. Owned here rather than in the footer so the card
    /// can float over the rows as a panel-wide overlay instead of being clipped inside the
    /// footer's own row.
    @ViewState private var showingProgress = false

    private var progressSteps: [SyncStepPresentation] { controller.panel.footer.progressSteps }

    var body: some View {
        VStack(spacing: 0) {
            PanelHeaderView(
                header: controller.panel.header,
                onRefresh: { controller.refresh() },
                onMarkAllRead: { controller.markAllRead() },
                onOpenSettings: { controller.openSettings() },
                onQuit: { controller.quit() }
            )
            .measuringChromeHeight()

            if let banner = controller.panel.banner {
                PanelBannerView(banner: banner, onReconnect: { controller.openSettings() })
                    .measuringChromeHeight()
            }

            content(for: controller.panel.body)

            PanelFooterView(
                footer: controller.panel.footer,
                onMarkAllRead: { controller.markAllRead() },
                onOpenSettings: { controller.openSettings() },
                onToggleProgress: { showingProgress.toggle() },
                isProgressShown: showingProgress
            )
            .measuringChromeHeight()
        }
        .onPreferenceChange(ChromeHeightKey.self) { chromeHeight = $0 }
        .frame(width: Tokens.Panel.width)
        .background(Tokens.field.color)
        // The step card, floated over the panel: a dim scrim to catch the click that
        // dismisses it, and the card itself just above the footer. Never shown once the steps
        // are gone, so a dismissable card can never strand itself over an empty list.
        .overlay {
            if showingProgress, !progressSteps.isEmpty {
                ZStack(alignment: .bottomLeading) {
                    Color.black.opacity(0.12)
                        .contentShape(Rectangle())
                        .onTapGesture { showingProgress = false }
                    SyncProgressPopover(
                        steps: progressSteps,
                        isSyncing: controller.panel.footer.isSyncing
                    )
                    .padding(.leading, 10)
                    // Clears the footer, so the card sits above the label that opened it.
                    .padding(.bottom, 34)
                }
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.12), value: showingProgress)
    }

    @ViewBuilder
    private func content(for body: PanelPresentation.Body) -> some View {
        switch body {
        case .sections(let sections):
            ScrollView(.vertical) {
                // A plain `VStack`, not `LazyVStack`: the height below is measured from
                // this stack, and a lazy one only lays out what is on screen — it would
                // measure one screenful and report that as the whole list.
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(sections.enumerated()), id: \.offset) { item in
                        section(item.element, isFirst: item.offset == 0)
                    }
                }
                .padding(.bottom, 8)
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(key: ContentHeightKey.self, value: proxy.size.height)
                    }
                )
            }
            // Height to content, capped. `.frame(maxHeight:)` on its own would stretch a
            // three-row panel to the full 800.
            .frame(height: min(max(contentHeight, Tokens.Panel.minBodyHeight), maxBodyHeight))
            .onPreferenceChange(ContentHeightKey.self) { contentHeight = $0 }

        case .allClear(let message):
            AllClearView(message: message)
                .frame(minHeight: Tokens.Panel.minBodyHeight)

        case .connect(let prompt):
            ConnectPromptView(
                prompt: prompt,
                onConnectGitHub: { controller.openSettings() },
                onConnectLinear: { controller.openSettings() }
            )
            .frame(minHeight: Tokens.Panel.minBodyHeight)
        }
    }

    /// The tallest the scrolling body may be: 800 pt, or whatever the screen has room for once
    /// the header, banner and footer are taken off — whichever is less.
    ///
    /// The second half is the one that matters. A popover that does not fit below its status
    /// item is not shortened by AppKit, it is *moved* — to a side edge, clamped against the
    /// top of the screen — which is a panel beside the icon with its arrow drawn at a corner
    /// and its header under the menu bar. On a laptop screen with the Dock showing, 800 pt of
    /// rows plus the chrome is already more than there is.
    ///
    /// Never below ``Tokens/Panel/minBodyHeight``: on a screen that small the panel will not
    /// fit whatever this answers, and a body with no rows in it is no answer at all.
    private var maxBodyHeight: CGFloat {
        let room = layout.availableHeight - chromeHeight
        return max(Tokens.Panel.minBodyHeight, min(Tokens.Panel.maxHeight, room))
    }

    @ViewBuilder
    private func section(_ section: SectionPresentation, isFirst: Bool) -> some View {
        SectionHeaderView(
            section: section,
            isFirst: isFirst,
            onToggle: { controller.toggleCollapsed(section.id) },
            onClearAll: { controller.clearDone() }
        )
        // A folded section draws its heading alone. Its milestones keep whatever fold they
        // had, for when the section is opened again.
        if !section.isCollapsed {
            if section.subsections.isEmpty {
                rows(section.rows)
            } else {
                // Keyed by position, like the sections above: a subsection has no id of its
                // own beyond its milestone, and the rows inside are keyed by `PRID` either way.
                ForEach(Array(section.subsections.enumerated()), id: \.offset) { item in
                    SubsectionHeaderView(
                        subsection: item.element,
                        isFirst: item.offset == 0,
                        onToggle: { controller.toggleCollapsed(item.element.id) }
                    )
                    if !item.element.isCollapsed {
                        rows(item.element.rows)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func rows(_ rows: [RowPresentation]) -> some View {
        // Keyed by `PRID`, not by position. With the offset as identity SwiftUI reuses the
        // view at each index for whatever row lands there, so a poll that inserts or
        // removes one moves every row below it into a neighbour's view — and the hover
        // highlight, which is now also the keyboard's target, would stay where the pointer
        // is not.
        ForEach(rows, id: \.id) { row in
            PRRowView(
                row: row,
                isHovered: controller.hovered == row.id,
                fieldColor: Tokens.field.color,
                onOpen: { controller.open(row: row) },
                onOpenIssue: { controller.open($0.url) },
                // `memberIDs` rather than `id`: on a collapsed row these reach every layer
                // folded into it, and on any other row it is the row's own id.
                onMarkRead: { controller.markRead(row.memberIDs) },
                onSnooze: { controller.snooze(row.memberIDs, $0) },
                onWake: { controller.wake(row.memberIDs) },
                onOpenMember: { controller.open(member: $0) },
                onWakeMember: { controller.wake($0.id) },
                onDismiss: { controller.dismiss(row.id) },
                onShowMenu: { controller.rowMenus.presentRowMenu(for: row) }
            )
            // Skips the body of every row whose inputs did not change — see `PRRowView`'s
            // `Equatable` conformance. A hover change re-evaluates this whole list.
            .equatable()
            // The hovered row lives on the controller, not in this view: it is the target
            // of the key monitor, which is an AppKit object outside the view tree.
            .onContinuousHover { phase in
                switch phase {
                case .active:
                    // `.active` arrives on every pointer move inside the row, and the
                    // hovered id is published — assigning the same value again would
                    // re-render the whole panel per mouse move.
                    if controller.hovered != row.id { controller.hovered = row.id }
                case .ended:
                    // Only clear what this row set. As the pointer crosses a boundary the
                    // two rows' `ended` and `active` can arrive in either order, and
                    // clearing unconditionally would drop the highlight the row below
                    // just claimed.
                    if controller.hovered == row.id { controller.hovered = nil }
                }
            }
        }
    }
}

private struct ContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// The summed height of the panel's fixed parts — header, banner, footer — each reporting its
/// own through ``SwiftUI/View/measuringChromeHeight()``.
private struct ChromeHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value += nextValue()
    }
}

private extension View {
    /// Reports this view's height as part of the panel's chrome. A background rather than a
    /// wrapper, so it measures without taking part in the layout it measures.
    func measuringChromeHeight() -> some View {
        background(
            GeometryReader { proxy in
                Color.clear.preference(key: ChromeHeightKey.self, value: proxy.size.height)
            }
        )
    }
}
