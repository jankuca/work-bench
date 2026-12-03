import AppKit
import SwiftUI
import PRStackCore

/// Owns the menu bar item and the popover attached to it.
///
/// `NSStatusItem` + `NSPopover` rather than `MenuBarExtra`, per
/// docs/IMPLEMENTATION_PLAN.md §1: the icon is drawn per state — badge count composited
/// into the image, dashed disconnected glyph — and the popover's dismissal has to be
/// predictable. `MenuBarExtra(.window)` makes both awkward.
///
/// What the icon shows is decided in core (``IconState``) and drawn by ``StatusItemIcon``.
/// This class only routes: it is the ``IconPresenter`` the event bus's one sink pushes to.
@MainActor
final class StatusItemController: NSObject {
    private let statusItem: NSStatusItem
    private let popover: NSPopover
    private let controller: PanelController
    private let hosting: PanelHostingController<PanelView>
    /// The room the screen has for the panel, measured here because this is where the icon is.
    private let layout: PanelLayout
    private let events: EventBus
    /// The hovered-row key handler. One instance for the life of the process, started when
    /// the popover opens and stopped when it closes — never re-created, so there is one
    /// monitor to own rather than one per open.
    private let keys = HoverKeyMonitor()
    /// The activation and screen-change observers, held only because
    /// `addObserver(forName:)` hands them back.
    ///
    /// Never removed: this object is built in `applicationDidFinishLaunching` and held for
    /// the life of the process, exactly like the status item it owns, so there is no moment
    /// at which unregistering them would be anything but ceremony.
    private var activationTokens: [any NSObjectProtocol] = []
    /// The outside-click monitor, live only while an autoclosing panel is on screen.
    ///
    /// Owned exactly the way ``HoverKeyMonitor`` owns its own: one optional token, cleared
    /// before it is removed, and every teardown through one place. Removing a token twice
    /// over-releases, and a close and a resign fire for the same user action.
    private var outsideClickMonitor: Any?
    /// The observers that follow the menu bar icon while the panel is open, live only then.
    /// See ``startFollowingIcon()``.
    private var iconObservers: [any NSObjectProtocol] = []
    /// How the panel currently on screen was opened, which is not always what the preference
    /// says *now* — the preference is read once per open and everything about that open then
    /// answers to this.
    private var dismissal: AppDefaults.PanelDismissal = .onBlur
    /// Built the first time Settings is asked for, and kept from then on.
    ///
    /// Lazily, because building it reads the Keychain to say where each credential is
    /// coming from, and a menu bar app that never has its settings opened should not do
    /// that at launch on top of the poll that already does.
    private lazy var settings: SettingsWindowController = {
        let window = SettingsWindowController(events: events)
        // Settings can change what a poll covers — the repository scope, a tag pattern, a
        // credential — so an edit brings the next poll forward instead of leaving the panel
        // on data gathered under the old settings.
        window.onChange = { [weak self] in self?.controller.settingsDidChange() }
        return window
    }()

    override init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        popover = NSPopover()
        let events = EventBus()
        self.events = events
        // Through locals: the hosting controller is built from the panel controller and the
        // layout, and phase one may write stored properties but not read them back.
        let controller = PanelController(source: GitHubPanelSource(), events: events)
        let layout = PanelLayout()
        self.controller = controller
        self.layout = layout
        hosting = PanelHostingController(rootView: PanelView(controller: controller, layout: layout))
        super.init()
        // One sink today, and the list is what makes a `UserNotificationSink` a drop-in
        // later (IMPLEMENTATION_PLAN §1). Registered before anything can publish.
        events.register(IconSink(presenter: self))
        controller.onOpenSettings = { [weak self] in self?.showSettings() }
        // `terminate` rather than `stop`: this is the user asking the app to go away, and
        // it runs the delegate's `applicationShouldTerminate` path like ⌘Q does.
        controller.onQuit = { NSApp.terminate(nil) }
        configure()
    }

    private func configure() {
        // The panel sizes itself: 440 pt wide, height to content up to 800 (§5), and takes
        // the click that activates the app rather than swallowing it — both are
        // ``PanelHostingController``'s doing, and the second is what makes a panel left open
        // in the background clickable the first time.
        popover.contentViewController = hosting
        // Re-read on every open; see ``togglePopover(_:)``. Set here as well so the popover
        // is never briefly configured for a behaviour the user did not choose.
        dismissal = AppDefaults.panelDismissal()
        popover.behavior = dismissal.behavior
        popover.animates = false
        popover.delegate = self

        guard let button = statusItem.button else { return }
        button.imagePosition = .imageOnly
        button.target = self
        button.action = #selector(togglePopover(_:))
        // Nothing has been derived yet, so the honest first frame is the first-run one:
        // not connected, nothing verified, dashed.
        show(.disconnected)

        // The panel is open for as long as the user leaves it open, so "open" and "being
        // looked at" are two questions rather than one.
        observeActivation()

        // Starts the scheduler, which polls once immediately and then on the interval table
        // — sleep, battery, panel state and all. Nothing else in this class has a timer.
        controller.start()
    }

    @objc private func togglePopover(_ sender: Any?) {
        guard let button = statusItem.button else { return }

        if popover.isShown {
            closePanel()
            return
        }

        // Read per open rather than held, for the same reason the poll reads its scope per
        // poll: there is then no second copy to keep in step. The open is also the moment
        // AppKit acts on it — a popover arms its dismissal when it is shown — and the only
        // place the preference is edited closes the panel to get at itself, so the next open
        // is always the first moment a change could matter.
        dismissal = AppDefaults.panelDismissal()
        popover.behavior = dismissal.behavior

        // A status-item popover does not receive key events unless the app is active.
        // Activating on open is the standard arrangement, and it is what makes the
        // hovered-row keyboard actions work.
        NSApp.activate()
        fitPanelToScreen()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        controller.panelDidOpen()
        // After `show`, because the popover has no window before it. Scoping the monitor to
        // that window is what keeps a keystroke aimed at Settings from dismissing a row
        // behind it.
        //
        // `esc` comes through the same monitor. `.transient` would close on it by itself;
        // a panel set to stay open has nobody to do that, and the key has to mean the same
        // thing under both.
        keys.start(
            on: popover.contentViewController?.view.window,
            controller: controller,
            onCancel: { [weak self] in self?.closePanel() }
        )
        startOutsideClickMonitor()
        startFollowingIcon()
    }

    /// Keeps the popover under the icon when the icon moves while the panel is open.
    ///
    /// The icon moves more than it looks like it does. Its own width follows the badge
    /// counts, and opening the panel starts a poll that can change them; and every status
    /// item to its right — a meeting reminder whose label counts down, a timer — pushes it
    /// sideways whenever that item's own width changes. Each status item is a window of its
    /// own, so all of it arrives as that window moving or resizing.
    ///
    /// NSPopover does not follow: it keeps the frame it was placed at and pulls only the
    /// arrow towards the icon's new position, as far as the frame's edge — a panel off to
    /// one side with its arrow bent into a corner, which is the bug this answers.
    private func startFollowingIcon() {
        stopFollowingIcon()
        guard let button = statusItem.button, let window = button.window else { return }
        button.postsFrameChangedNotifications = true
        let sources: [(Notification.Name, AnyObject)] = [
            (NSWindow.didMoveNotification, window),
            (NSWindow.didResizeNotification, window),
            (NSView.frameDidChangeNotification, button),
        ]
        iconObservers = sources.map { name, object in
            NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                // `queue: .main`, as with the activation observers: the block is delivered on
                // the main queue, which is the main actor's executor.
                MainActor.assumeIsolated { self?.reanchor() }
            }
        }
    }

    private func stopFollowingIcon() {
        let observers = iconObservers
        iconObservers = []
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    /// Places the open popover against the icon where the icon is now.
    ///
    /// `show` on a popover that is already shown places it again against the anchor rather
    /// than opening a second one. Setting `positioningRect` instead would not do: the icon's
    /// *bounds* have not changed, only where its window is, so there is no new rect to set.
    private func reanchor() {
        guard popover.isShown, let button = statusItem.button else { return }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    /// Tells the panel how tall it may be on the screen the icon is on, and settles its size
    /// before AppKit places it.
    ///
    /// `preferredEdge: .minY` is a preference, not a promise: a popover too tall to fit below
    /// its status item is put beside it instead and clamped against the top of the screen —
    /// arrow at a corner, header under the menu bar. Measured per open because the answer
    /// moves: which display was clicked, whether the Dock is showing, the resolution.
    private func fitPanelToScreen() {
        guard let button = statusItem.button,
              let window = button.window,
              let screen = window.screen
        else { return }
        let icon = window.convertToScreen(button.convert(button.bounds, to: nil))
        // `visibleFrame` is the screen less the menu bar and the Dock — the room a popover
        // can actually use. The overhead is the arrow and the gap AppKit leaves around the
        // popover's frame; not published anywhere, and generous rather than exact, because
        // a few points short is a scroll and a few points over is the bug.
        layout.update(availableHeight: icon.minY - screen.visibleFrame.minY - Self.popoverOverhead)
        hosting.layoutNow()
    }

    /// The popover's arrow plus its margin to the screen edge, in points.
    private static let popoverOverhead: CGFloat = 24

    /// Closes an autoclosing panel on a click in another app, which is `.transient`'s own
    /// job and is done here as well because it has not proved reliable on a status item:
    /// AppKit closes a transient popover in response to events it is in a position to see,
    /// and an app whose activation quietly did not take is in no position to see any of
    /// them. The observed behaviour — a panel that stayed open on click-away whatever the
    /// code asked for — is what this exists to answer.
    ///
    /// Only for the autoclosing choice: a panel asked to stay open is the one thing this
    /// must never close. Clicks *inside* the popover and on the menu bar icon are the app's
    /// own events and a global monitor never sees them, so the two paths cannot fight;
    /// ``closePanel()`` is idempotent besides, for the case where `.transient` got there
    /// first.
    private func startOutsideClickMonitor() {
        stopOutsideClickMonitor()
        guard dismissal == .onBlur else { return }
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            // A hop to the main actor rather than `MainActor.assumeIsolated` as the key
            // monitor does: that one has to answer *now* whether it swallowed the event and
            // is documented onto the main thread by the local-monitor contract, while this
            // one only has a popover to close and nothing to hand back. A wrong assumption
            // there would be a crash on a click in another app.
            Task { @MainActor [weak self] in self?.closePanel() }
        }
    }

    private func stopOutsideClickMonitor() {
        guard let token = outsideClickMonitor else { return } // already stopped
        outsideClickMonitor = nil                             // clear BEFORE removing
        NSEvent.removeMonitor(token)
    }

    /// Every dismissal that is not AppKit's own: the menu bar icon, `esc`, and Settings
    /// taking over. `performClose` rather than `close` so the delegate hears it — that is
    /// what stops the key monitor and tells the panel controller.
    private func closePanel() {
        guard popover.isShown else { return }
        popover.performClose(nil)
    }

    /// Watches the app moving in and out of the foreground, so an open panel can say whether
    /// it is being *looked at*.
    ///
    /// With the panel closing on blur the two are the same thing and nothing here ever
    /// changes the answer. With it set to stay open they come apart: the panel sits on screen
    /// while the user works in another app, and a poll landing behind it has not been seen —
    /// which is the difference between the menu bar lighting up for new activity and never
    /// lighting up again.
    private func observeActivation() {
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            let token = NotificationCenter.default.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                // `queue: .main` is what makes this assertion true rather than hopeful: the
                // block is delivered on the main queue, which is the main actor's executor.
                MainActor.assumeIsolated {
                    self?.applicationActivationChanged(
                        isActive: name == NSApplication.didBecomeActiveNotification
                    )
                }
            }
            activationTokens.append(token)
        }
        // A display unplugged, the resolution changed, the Dock moved — any of which can take
        // room from a panel that is already open. Kept with the observers above for the same
        // reason they are kept: held for the life of the process.
        let screens = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.popover.isShown else { return }
                self.fitPanelToScreen()
            }
        }
        activationTokens.append(screens)
    }

    private func applicationActivationChanged(isActive: Bool) {
        // Activation happens all day with the panel closed — Settings, a resign the panel is
        // already gone for — and none of it is about the panel.
        guard popover.isShown else { return }
        // The second half of the same belt and braces as the outside-click monitor: losing
        // the foreground is the plainest statement there is that the user's attention has
        // gone elsewhere, and an autoclosing panel is meant to be gone with it. Ordinarily
        // `.transient` has already closed it and this finds nothing to do.
        if !isActive, dismissal == .onBlur {
            closePanel()
            return
        }
        controller.panelDidChangeFocus(isActive)
    }

    /// Settings is a window, so it needs the app in front — with `.accessory` there is no
    /// Dock icon to bring it there.
    private func showSettings() {
        // Closed explicitly rather than left to AppKit: a transient popover would go on its
        // own the moment the window took over, but one set to stay open would sit in front
        // of the window that was asked for — and this way the monitor comes down through the
        // same path as every other dismissal rather than on a resign nobody routed.
        closePanel()
        NSApp.activate()
        settings.show()
    }
}

extension StatusItemController: IconPresenter {
    /// The one place an ``IconState`` becomes something on screen.
    func show(_ state: IconState) {
        guard let button = statusItem.button else { return }
        button.image = StatusItemIcon.image(for: state)
        // A new count is a new image width, which moves the icon under an open panel. The
        // window notifications in ``startFollowingIcon()`` would report it too; this is the
        // one move the app causes itself, so it does not wait on them.
        reanchor()
        // The badge is drawn into the image, so it is not an accessibility element of its
        // own — the button's label has to carry the state or VoiceOver reads a bare
        // "Pull requests" whatever the icon says.
        button.setAccessibilityLabel(state.accessibilityLabel)
        button.toolTip = state.accessibilityLabel
    }
}

extension StatusItemController: NSPopoverDelegate {
    func popoverDidClose(_ notification: Notification) {
        // Every half of the same dismissal, and all of them idempotent: a close and a resign
        // fire for one user action, and each `stop` is written to survive being called twice.
        keys.stop()
        stopOutsideClickMonitor()
        stopFollowingIcon()
        controller.panelDidClose()
    }
}

private extension AppDefaults.PanelDismissal {
    /// `.transient` is AppKit closing the popover on anything outside it — the standard menu
    /// bar arrangement, and what the app has always done. `.applicationDefined` is the same
    /// popover with nobody closing it, which leaves ``StatusItemController`` holding every
    /// dismissal there is: the menu bar icon, `esc`, and Settings.
    ///
    /// Not `.semitransient`: it closes on interaction elsewhere *in this app*, and this app
    /// is a popover plus a settings window that already closes the popover itself. It would
    /// be `.applicationDefined` with a footnote.
    var behavior: NSPopover.Behavior {
        switch self {
        case .onBlur: return .transient
        case .manual: return .applicationDefined
        }
    }
}
