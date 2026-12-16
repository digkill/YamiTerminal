import AppKit

private final class TerminalWindow: NSWindow {
    private var tabController: TerminalWindowController? { windowController as? TerminalWindowController }

    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        let changed = super.makeFirstResponder(responder)
        if changed, let view = firstResponder as? NSView { tabController?.selectPane(containing: view) }
        return changed
    }

    override func sendEvent(_ event: NSEvent) {
        let contextClick = event.type == .rightMouseDown
            || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
        if contextClick, attachedSheet == nil, let button = newTabButton(at: event.locationInWindow),
           let menu = tabController?.sshTabMenu?() {
            NSMenu.popUpContextMenu(menu, with: event, for: button)
            return
        }
        if [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type),
           let contentView, let parent = contentView.superview,
           let hit = contentView.hitTest(parent.convert(event.locationInWindow, from: nil)) {
            tabController?.selectPane(containing: hit, focus: true)
        }
        super.sendEvent(event)
    }

    private func newTabButton(at point: NSPoint) -> NSButton? {
        guard tabGroup?.isTabBarVisible == true, let frameView = contentView?.superview else { return nil }
        var view = frameView.hitTest(frameView.superview?.convert(point, from: nil) ?? point)
        while let hit = view {
            // The add button belongs directly to the window's accessible tab group.
            // Close and reconnect controls belong to individual tabs.
            if let button = hit as? NSButton,
               let group = button.accessibilityParent() as? NSView, group.accessibilityRole() == .tabGroup,
               group.accessibilityParent() as? NSWindow === self {
                return button
            }
            view = hit.superview
        }
        return nil
    }
}

final class TerminalWindowController: NSWindowController, NSWindowDelegate, NSMenuItemValidation {
    private let layout = NSSplitViewController()
    private var closingPanes: [TerminalPaneController] = []
    private(set) var activePane: TerminalPaneController
    private(set) var closed = false
    var onClose: (() -> Void)?
    var onNewTab: (() -> Void)?
    var sshTabMenu: (() -> NSMenu?)?
    var onEditFile: ((URL) -> Void)?
    private var panes: [TerminalPaneController] {
        layout.splitViewItems.compactMap { $0.viewController as? TerminalPaneController }
    }
    var isSplit: Bool { layout.splitViewItems.count == 2 }
    var hasForegroundJob: Bool { panes.contains { $0.hasForegroundJob } }

    init(directory: URL, target: SessionTarget = .local) {
        activePane = TerminalPaneController(directory: directory, target: target)
        let size = activePane.view.frame.size
        let window = TerminalWindow(contentRect: NSRect(origin: .zero, size: size),
                                    styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                    backing: .buffered, defer: false)
        super.init(window: window)
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingIdentifier = "YamiTerminal"
        layout.splitView.isVertical = true
        layout.splitView.dividerStyle = .thin
        install(activePane)
        window.contentViewController = layout
        window.setContentSize(size)
        updateMinimumSize()
        activePane.updateWindowInfo()
    }

    required init?(coder: NSCoder) { fatalError("Use init(directory:)") }

    private func install(_ pane: TerminalPaneController) {
        pane.host = self
        pane.onEditFile = { [weak self] url in self?.onEditFile?(url) }
        pane.onClose = { [weak self, weak pane] in
            guard let self else { return }
            self.closingPanes.removeAll { $0 === pane }
            if self.closed && self.closingPanes.isEmpty { self.onClose?() }
        }
        let item = NSSplitViewItem(viewController: pane)
        item.minimumThickness = layout.splitView.isVertical ? 280 : 150 + TerminalStatusBar.height
        layout.addSplitViewItem(item)
    }

    func workspaceTab() -> Workspace.Tab {
        let split = layout.splitView
        let frames = split.arrangedSubviews.map(\.frame)
        let lengths = frames.map { split.isVertical ? $0.width : $0.height }
        let total = lengths.reduce(0, +)
        let fraction = total > 0 ? (lengths.first ?? 0) / total : 0.5
        return Workspace.Tab(panes: panes.map(\.workspacePane), activePane: panes.firstIndex { $0 === activePane } ?? 0,
                             vertical: split.isVertical, dividerFraction: fraction)
    }

    func start(explorerVisible: Bool = UserSettings.shared.explorerVisible) { activePane.start(explorerVisible: explorerVisible) }
    func stop() { panes.forEach { $0.stop() } }
    override func newWindowForTab(_ sender: Any?) { onNewTab?() }

    fileprivate func selectPane(containing view: NSView, focus: Bool = false) {
        guard let pane = panes.first(where: { view === $0.view || view.isDescendant(of: $0.view) }),
              pane !== activePane else { return }
        select(pane, focus: focus)
    }

    private func select(_ pane: TerminalPaneController, focus: Bool) {
        activePane = pane
        for item in panes { item.indicateFocus(isSplit && item === pane) }
        pane.updateWindowInfo()
        if focus { pane.focus() }
    }

    @objc func showCommandPalette(_ sender: Any?) {
        guard let window, window.attachedSheet == nil, let menu = NSApp.mainMenu else { return }
        CommandPalette(commands: PaletteCommand.available(in: menu)).present(in: window)
    }

    @objc func splitSideBySide(_ sender: Any?) { split(vertical: true) }
    @objc func splitTopAndBottom(_ sender: Any?) { split(vertical: false) }

    private func split(vertical: Bool) {
        guard panes.count == 1, let window, window.attachedSheet == nil else { return }
        do {
            let target = try activePane.duplicateTarget()
            let directory = activePane.currentDirectory
            addPane(directory: directory, target: target, vertical: vertical)
        } catch { window.presentError(error) }
    }

    func addPane(directory: URL, target: SessionTarget, vertical: Bool, fraction: CGFloat = 0.5, explorerVisible: Bool = false) {
        let pane = TerminalPaneController(directory: directory, target: target)
        layout.splitView.isVertical = vertical
        layout.splitViewItems[0].minimumThickness = vertical ? 280 : 150 + TerminalStatusBar.height
        install(pane)
        updateMinimumSize()
        layout.view.layoutSubtreeIfNeeded()
        let split = layout.splitView
        let length = vertical ? split.bounds.width : split.bounds.height
        split.setPosition((length - split.dividerThickness) * fraction, ofDividerAt: 0)
        select(pane, focus: true)
        pane.start(explorerVisible: explorerVisible)
    }

    private func updateMinimumSize() {
        guard let window else { return }
        let size = NSSize(width: 280, height: 150 + TerminalStatusBar.height)
        let divider = layout.splitView.dividerThickness
        let minimum = NSSize(width: isSplit && layout.splitView.isVertical ? size.width * 2 + divider : size.width,
                             height: isSplit && !layout.splitView.isVertical ? size.height * 2 + divider : size.height)
        window.contentMinSize = minimum
        let current = window.contentRect(forFrameRect: window.frame).size
        if current.width < minimum.width || current.height < minimum.height {
            window.setContentSize(NSSize(width: max(current.width, minimum.width), height: max(current.height, minimum.height)))
        }
    }

    @objc func switchPane(_ sender: Any?) {
        if let other = panes.first(where: { $0 !== activePane }) { select(other, focus: true) }
    }

    func closeSelection(_ sender: Any?) {
        guard let other = panes.first(where: { $0 !== activePane }),
              let item = layout.splitViewItems.first(where: { $0.viewController === activePane }) else {
            window?.performClose(sender)
            return
        }
        let removed = activePane
        guard !removed.hasForegroundJob || AppDelegate.confirmEndingJobs() else { return }
        closingPanes.append(removed)
        layout.removeSplitViewItem(item)
        select(other, focus: true)
        updateMinimumSize()
        removed.closePane()
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(splitSideBySide(_:)), #selector(splitTopAndBottom(_:)): return !isSplit
        case #selector(switchPane(_:)): return isSplit
        default: return true
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { !hasForegroundJob || AppDelegate.confirmEndingJobs() }
    func windowWillClose(_ notification: Notification) {
        closed = true
        let remaining = panes
        closingPanes.append(contentsOf: remaining)
        remaining.forEach { $0.closePane() }
    }
    func windowDidChangeOcclusionState(_ notification: Notification) { panes.forEach { $0.updateMonitoring() } }
}
