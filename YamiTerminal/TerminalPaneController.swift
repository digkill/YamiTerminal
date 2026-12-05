import AppKit
import Combine
import SwiftTerm

private final class ExplorerSplitView: NSSplitView {
    var dividerDidMove: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        let before = arrangedSubviews.first?.frame.width
        super.mouseDown(with: event)
        if arrangedSubviews.first?.frame.width != before || event.clickCount == 2 { dividerDidMove?() }
    }
}

final class TerminalPaneController: NSViewController, LocalProcessTerminalViewDelegate, NSMenuItemValidation {
    private var terminal = ShellView(frame: NSRect(x: 0, y: 0, width: 640, height: 400))
    private let statusBar = TerminalStatusBar(frame: .zero)
    private let explorer = FolderExplorer()
    private let split = NSSplitViewController()
    private var explorerItem: NSSplitViewItem?
    private var collapseObservation: NSKeyValueObservation?
    private var appearanceSubscription: AnyCancellable?
    private var zoom = 0
    private let shell = ShellSession.executable
    private struct DirectoryRequest {
        let id = UUID()
        let url: URL
        let trailIndex: Int?
        let command: String
        var sent = false
    }
    private var pending: DirectoryRequest?
    private let recentFolders: DirectoryHistory
    private var trail: DirectoryTrail
    private var directory: URL
    private(set) var target: SessionTarget
    private var pendingReconnect: SSHSession?
    private var shellTitle = ""
    private var sshPreparation: Task<Void, Never>?
    private var sftpTimer: Timer?
    private var statusTimer: Timer?
    private var activity: TerminalStatusBar.Activity
    private var lastShellDirectory: URL?
    private var finished = false
    private(set) var closed = false
    var onClose: (() -> Void)?
    weak var host: TerminalWindowController?
    private var window: NSWindow? { view.window }
    private var reconnectButton: NSButton?
    var onEditFile: ((URL) -> Void)?

    init(directory: URL, target: SessionTarget = .local, recentFolders: DirectoryHistory = .shared) {
        self.target = target
        self.recentFolders = recentFolders
        self.trail = DirectoryTrail(directory)
        self.directory = directory
        switch target {
        case .local: activity = .shell(URL(fileURLWithPath: shell).lastPathComponent)
        case .ssh: activity = .command("ssh")
        case .editor: activity = .command("nano")
        }
        super.init(nibName: nil, bundle: nil)

        configureTerminal()
        let grid = terminal.getOptimalFrameSize().size
        let inset = TerminalProfile.inset
        let barHeight = TerminalStatusBar.height
        let frame = NSRect(x: 0, y: 0, width: ceil(grid.width) + 2 * inset,
                           height: ceil(grid.height) + 2 * inset + barHeight)
        let content = NSView(frame: frame)
        view = content
        let (footer, viewport) = content.bounds.divided(atDistance: barHeight, from: .minYEdge)
        statusBar.frame = footer
        statusBar.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(statusBar)
        let terminalPane = ShellViewport(frame: NSRect(origin: .zero, size: viewport.size), shell: terminal, inset: inset)
        let body: NSView
        if case .ssh(let session) = target { explorer.remote = SFTPService(session) }
        if target.isLocal || explorer.remote != nil {
            let sidebar = NSSplitViewItem(sidebarWithViewController: explorer)
            sidebar.minimumThickness = 130
            sidebar.maximumThickness = 420
            sidebar.preferredThicknessFraction = 0.30
            sidebar.collapseBehavior = .preferResizingSiblingsWithFixedSplitView
            sidebar.isCollapsed = true
            let paneController = NSViewController()
            paneController.view = terminalPane
            let editor = NSSplitViewItem(viewController: paneController)
            editor.minimumThickness = 120
            let divider = ExplorerSplitView()
            divider.dividerDidMove = { [weak self] in
                guard let self, let sidebar = self.explorerItem else { return }
                UserSettings.shared.rememberExplorer(visible: !sidebar.isCollapsed,
                                                     width: sidebar.isCollapsed ? nil : self.explorer.view.frame.width)
            }
            split.splitView = divider
            split.splitView.isVertical = true
            split.splitView.dividerStyle = .thin
            split.addSplitViewItem(sidebar)
            split.addSplitViewItem(editor)
            explorerItem = sidebar
            explorer.openInNano = { [weak self] url in self?.onEditFile?(url) }
            explorer.directoryMenu = { [weak self] url in self?.directoryMenu(for: url) }
            collapseObservation = sidebar.observe(\.isCollapsed, options: [.new]) { [weak self] item, _ in
                guard let self, !item.isCollapsed else { return }
                if self.explorer.remote != nil { self.explorer.showRemote() }
                else { self.explorer.show(directory: self.currentDirectory) }
            }
            body = split.view
        } else {
            body = terminalPane
        }
        body.frame = viewport
        body.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(body)
        let footerHeight = statusBar.heightAnchor.constraint(equalToConstant: barHeight)
        NSLayoutConstraint.activate([
            footerHeight,
            statusBar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            statusBar.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            body.topAnchor.constraint(equalTo: content.topAnchor),
            body.bottomAnchor.constraint(equalTo: statusBar.topAnchor),
            body.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            body.trailingAnchor.constraint(equalTo: content.trailingAnchor)
        ])
        explorer.onTransferUpdate = { [weak self] status in
            let height = barHeight + (status == nil ? 0 : TerminalStatusBar.transferHeight)
            if footerHeight.constant != height { footerHeight.constant = height }
            self?.statusBar.showTransfer(status)
        }
        statusBar.controller = self
        switch target {
        case .ssh(let destination):
            statusBar.showLocationLabel(destination.profile.address)
            let label = String(localized: "Reconnect")
            let button = NSButton(image: NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: label)!,
                                  target: self, action: #selector(reconnectSSH))
            button.isBordered = false
            button.toolTip = label
            button.setAccessibilityLabel(label)
            button.symbolConfiguration = .init(pointSize: 12, weight: .medium)
            reconnectButton = button
            NSLayoutConstraint.activate([button.widthAnchor.constraint(equalToConstant: 24),
                                         button.heightAnchor.constraint(equalToConstant: 20)])
        case .editor(let file): statusBar.showLocationLabel(file.path)
        case .local: break
        }
        appearanceSubscription = AppearanceStore.shared.$preferences.sink { [weak self] preferences in
            guard let self else { return }
            self.terminal.apply(preferences, zoom: self.zoom)
            self.statusBar.apply(preferences)
            if self.explorerItem != nil {
                self.explorer.view.appearance = preferences.theme == .system && preferences.profile.background == nil
                    ? nil : preferences.colors(dark: false).background.matchingAppearance
            }
            self.updateWindowInfo()
        }
        updateWindowInfo()
    }

    private func configureTerminal() {
        terminal.apply(AppearanceStore.shared.preferences, zoom: zoom)
        terminal.changeScrollback(TerminalProfile.scrollback)
        terminal.optionAsMetaKey = false
        terminal.resize(cols: TerminalProfile.columns, rows: TerminalProfile.rows)
        terminal.registerForDraggedTypes([.fileURL, FolderExplorer.itemType])
        terminal.fileDropShell = target.isLocal ? shell : nil
        terminal.processDelegate = self
        terminal.localLinkDirectory = { [weak self] in
            guard let self else { return nil }
            if case .ssh = self.target { return nil }
            return self.currentDirectory
        }
        terminal.onShellOutput = { [weak self] in self?.handleNavigationOutput() }
        terminal.onTerminalInput = { [weak self] in self?.cancelPendingInput() }
    }

    required init?(coder: NSCoder) { fatalError("Use init(directory:)") }

    var currentDirectory: URL {
        ShellSession.directory(of: terminal.process) ?? directory
    }

    var hasForegroundJob: Bool {
        target.isLocal ? ShellSession.foregroundJob(in: terminal.process) != nil : terminal.process.running
    }

    var workspacePane: Workspace.Pane {
        let location: Workspace.Location
        switch target {
        case .local: location = .local(directory: currentDirectory.path)
        case .ssh(let session): location = .ssh(profile: session.profile.id)
        case .editor(let file): location = .editor(file: file.path)
        }
        return Workspace.Pane(location: location, explorerVisible: explorerItem?.isCollapsed == false)
    }

    func start(explorerVisible: Bool = UserSettings.shared.explorerVisible) {
        if explorerVisible { setExplorerVisible(true) }
        window?.makeFirstResponder(terminal)
        launchSession()
    }

    private func launchSession() {
        if case .ssh(let session) = target {
            reconnectButton?.isEnabled = true
            sshPreparation = Task { @MainActor [weak self] in
                do {
                    try await session.prepare()
                    guard let self, !self.closed, case .ssh(let current) = self.target, current === session else { return }
                    self.startProcess()
                } catch {
                    session.close()
                    guard let self, !self.closed, case .ssh(let current) = self.target, current === session else { return }
                    self.activity = .failed
                    self.explorer.remote?.stop()
                    if self.explorerItem?.isCollapsed == false { self.explorer.showRemote() }
                    self.finish(message: error.localizedDescription)
                }
            }
        } else { startProcess() }
    }

    private func startProcess() {
        ShellSession.start(in: terminal, shell: shell, directory: directory, target: target)
        if terminal.process.running {
            if target.isLocal { recentFolders.record(directory) }
            if case .ssh(let session) = target {
                sftpTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] timer in
                    guard let self else { timer.invalidate(); return }
                    if self.explorer.remote?.hasSeenControlSocket == true {
                        timer.invalidate()
                        self.sftpTimer = nil
                        session.authenticated()
                        if self.explorerItem?.isCollapsed == false { self.explorer.showRemote() }
                    }
                }
            }
            updateMonitoring()
        } else {
            if case .ssh(let session) = target { session.close(); explorer.remote?.stop() }
            activity = .failed
            let executable: String
            switch target {
            case .local: executable = shell
            case .ssh: executable = "/usr/bin/ssh"
            case .editor: executable = ShellSession.nanoExecutable
            }
            finish(message: String(localized: "Could not start \(executable)."))
        }
    }

    @objc func reconnectSSH() {
        guard case .ssh = target, pendingReconnect == nil, !closed, let window,
              window.attachedSheet == nil else { return }
        if terminal.process.running || !finished {
            let alert = NSAlert()
            alert.messageText = String(localized: "Reconnect to SSH?")
            alert.informativeText = String(localized: "This will close the current connection and its file transfers.")
            alert.addButton(withTitle: String(localized: "Cancel"))
            alert.addButton(withTitle: String(localized: "Reconnect"))
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        do {
            guard case .ssh(let next) = try duplicateTarget() else { return }
            pendingReconnect = next
            reconnectButton?.isEnabled = false
            let running = terminal.process.running
            stop()
            if !running { restartSSH() }
        } catch { window.presentError(error) }
    }

    private func restartSSH() {
        guard let next = pendingReconnect, let pane = terminal.superview as? ShellViewport, !closed else { return }
        pendingReconnect = nil
        let old = terminal
        old.processDelegate = nil
        terminal = ShellView(frame: old.frame)
        configureTerminal()
        pane.replaceShell(with: terminal)
        target = .ssh(next)
        explorer.remote = SFTPService(next)
        if explorerItem?.isCollapsed == false { explorer.showRemote() }
        statusBar.showLocationLabel(next.profile.address)
        finished = false
        shellTitle = ""
        activity = .command("ssh")
        if host?.activePane === self { focus() }
        updateWindowInfo()
        launchSession()
    }

    func focus() { window?.makeFirstResponder(terminal) }

    func indicateFocus(_ highlighted: Bool) { statusBar.highlightsPane = highlighted }

    func duplicateTarget() throws -> SessionTarget {
        guard case .ssh(let session) = target else { return .local }
        let profiles = try SSHProfiles.shared.all()
        let profile = profiles.first { $0.id == session.profile.id } ?? session.profile
        return .ssh(try SSHSession.connection(to: profile, profiles: profiles))
    }

    func stop() {
        sshPreparation?.cancel()
        sftpTimer?.invalidate()
        explorer.remote?.stop()
        ShellSession.hangUp(terminal.process)
        if case .ssh(let session) = target { session.close() }
    }

    func closePane() {
        pending = nil
        closed = true
        updateMonitoring()
        let running = terminal.process.running
        stop()
        if !running { onClose?() }
    }

    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        shellTitle = title
        updateWindowInfo()
    }

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) { updateWindowInfo() }

    func hostCurrentDirectoryUpdate(source: TerminalView, directory location: String?) {
        guard source === terminal, !closed, !finished else { return }
        if case .ssh = target {
            explorer.receiveRemoteDirectory(location, explorerVisible: explorerItem?.isCollapsed == false)
            return
        }
        guard target.isLocal, let location, let url = URL(string: location), url.isFileURL else { return }
        // A remote OSC 7 announcement must not become a local Finder or shell target.
        guard url.host == nil || url.host == "" || url.host == "localhost" || url.host == ProcessInfo.processInfo.hostName else { return }
        didVisit(ShellSession.directory(of: terminal.process) ?? url)
        updateWindowInfo()
    }

    func processTerminated(source: TerminalView, exitCode: Int32?) {
        guard source === terminal else { return }
        if case .ssh(let session) = target {
            sftpTimer?.invalidate()
            sftpTimer = nil
            explorer.resetRemoteDirectory()
            explorer.remote?.stop()
            session.close()
            if !closed, explorerItem?.isCollapsed == false { explorer.showRemote() }
        }
        if closed { onClose?(); return }
        if pendingReconnect != nil { restartSSH(); return }
        if case .ssh = target, let status = exitCode, status != 0 {
            // SwiftTerm passes the raw waitpid status on macOS.
            let signal = status & 0x7f
            let code = (status >> 8) & 0xff
            activity = signal != 0 || code == 255 ? .failed : .finished
            let message = signal == 0 ? String(localized: "OpenSSH exit code") : String(localized: "OpenSSH terminated by signal")
            finish(message: message + " " + String(signal == 0 ? code : signal))
        } else {
            activity = .finished
            finish(message: String(localized: "Process completed"))
        }
    }

    private func finish(message: String) {
        pending = nil
        finished = true
        updateMonitoring()
        terminal.feed(text: "\r\n[\(message)]\r\n")
        updateWindowInfo()
    }

    func updateMonitoring() {
        guard target.isLocal, !closed, !finished, terminal.process.running, window?.occlusionState.contains(.visible) == true else {
            statusTimer?.invalidate()
            statusTimer = nil
            return
        }
        refreshSession()
        guard statusTimer == nil else { return }
        // A foreground job such as sleep may never write anything to the PTY.
        let timer = Timer(timeInterval: 0.75, repeats: true) { [weak self] _ in self?.refreshSession() }
        timer.tolerance = 0.15
        RunLoop.main.add(timer, forMode: .common)
        statusTimer = timer
    }

    private func refreshSession() {
        let process = terminal.process!
        var changed = false
        if let url = ShellSession.directory(of: process), url != lastShellDirectory {
            lastShellDirectory = url
            didVisit(url)
            changed = true
        }
        let next: TerminalStatusBar.Activity
        if let group = ShellSession.foregroundJob(in: process) {
            next = .command(ShellSession.processName(group) ?? String(localized: "Running Command"))
        } else {
            next = .shell(URL(fileURLWithPath: shell).lastPathComponent)
        }
        if activity != next {
            activity = next
            changed = true
        }
        if changed { updateWindowInfo() }
    }

    func updateWindowInfo() {
        updateNavigation()
        let grid = terminal.getTerminal().getDims()
        statusBar.update(directory: directory, activity: activity, columns: grid.cols, rows: grid.rows)
        guard let host, host.activePane === self, let window else { return }
        if window.tab.accessoryView !== reconnectButton { window.tab.accessoryView = reconnectButton }
        let name = URL(fileURLWithPath: shell).lastPathComponent
        let folder = (directory.path as NSString).abbreviatingWithTildeInPath
        let shortFolder = folder == "~" ? folder : directory.lastPathComponent
        let title: String
        switch target {
        case .local:
            title = shellTitle.isEmpty ? "\(shortFolder) — \(name)" : shellTitle
            window.tab.title = shortFolder.isEmpty ? "/" : shortFolder
            window.tab.toolTip = directory.path
        case .editor(let file):
            title = "nano · " + file.lastPathComponent
            window.tab.title = title
            window.tab.toolTip = file.path
        case .ssh(let destination):
            title = "SSH · " + destination.profile.title
            window.tab.title = title
            window.tab.toolTip = title
        }
        window.title = "\(title) — \(grid.cols)×\(grid.rows)" + (finished ? " — " + String(localized: "Completed") : "")
    }

    // Recheck the live process group at dispatch time, including when a menu or sheet was open.
    private var shellOwnsTerminal: Bool {
        guard target.isLocal, !closed, !finished, let process = terminal.process, process.running, process.childfd >= 0,
              tcgetpgrp(process.childfd) == process.shellPid, !terminal.getTerminal().isCurrentBufferAlternate else { return false }
        return ShellSession.processName(process.shellPid) == URL(fileURLWithPath: shell).resolvingSymlinksInPath().lastPathComponent
    }

    func navigateHistory(offset: Int) {
        refreshSession()
        guard let url = trail.destination(offset: offset) else { return }
        changeDirectory(to: url, restoring: trail.index + offset)
    }

    func changeDirectory(to url: URL, restoring target: Int? = nil) {
        guard pending == nil, shellOwnsTerminal else { NSSound.beep(); return }
        guard isDirectory(url) else { reportMissing(url); return }
        let current = currentDirectory
        didVisit(current)
        updateWindowInfo()
        if url.resolvingSymlinksInPath().path == current.resolvingSymlinksInPath().path { return }
        guard let command = ShellSession.changeDirectoryCommand(path: url.path, shell: shell) else { NSSound.beep(); return }
        let request = DirectoryRequest(url: url, trailIndex: target, command: command)
        pending = request
        window?.makeFirstResponder(terminal)
        // Ask the shell for a fresh prompt. In particular, never append cd to a partially typed command.
        let pid = terminal.process.shellPid
        if kill(pid, SIGINT) != 0 {
            pending = nil
            NSSound.beep()
            return
        }
        updateNavigation()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.pending?.id == request.id else { return }
            self.refreshSession()
            if self.pending?.id == request.id {
                self.pending = nil
                self.updateNavigation()
                NSSound.beep()
            }
        }
    }

    private func handleNavigationOutput() {
        guard let request = pending else { return }
        if request.sent {
            refreshSession()
            return
        }
        guard shellOwnsTerminal else { cancelPendingInput(); return }
        pending?.sent = true
        terminal.send(txt: request.command + "\r")
    }

    private func cancelPendingInput() {
        guard pending?.sent == false else { return }
        pending = nil
        updateNavigation()
    }

    private func didVisit(_ url: URL) {
        guard directory.path != url.path else { return }
        let arrived = pending.map { request in
            request.url.path == url.path || request.url.resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path
        } ?? false
        trail.visit(url, restoring: arrived ? pending?.trailIndex : nil)
        if arrived { pending = nil }
        directory = url
        if explorerItem?.isCollapsed == false { explorer.show(directory: url) }
        recentFolders.record(url)
    }

    private func updateNavigation() {
        let canNavigate: Bool
        if case .shell = activity { canNavigate = !finished && pending == nil } else { canNavigate = false }
        statusBar.updateNavigation(backAvailable: trail.destination(offset: -1) != nil,
                                   forwardAvailable: trail.destination(offset: 1) != nil, canNavigate: canNavigate)
    }

    @objc func chooseDirectory(_ sender: Any?) {
        guard let window, shellOwnsTerminal else { NSSound.beep(); return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.directoryURL = currentDirectory
        panel.prompt = String(localized: "Go to Folder")
        panel.beginSheetModal(for: window) { [weak self] response in
            if response == .OK, let url = panel.url { self?.changeDirectory(to: url) }
        }
    }

    func directoryMenu(for url: URL) -> NSMenu {
        let menu = NSMenu()
        if url.path != currentDirectory.path {
            add(String(localized: "Go to Folder"), to: menu, action: #selector(goToMenuDirectory(_:)), url: url)
        }
        add(String(localized: "Choose Folder…"), to: menu, action: #selector(chooseDirectory(_:)))
        menu.addItem(.separator())
        add(String(localized: "Open in Finder"), to: menu, action: #selector(openDirectoryInFinder(_:)), url: url)
        add(String(localized: "Copy Path"), to: menu, action: #selector(copyDirectoryPath(_:)), url: url)
        return menu
    }

    func historyMenu() -> NSMenu {
        let menu = NSMenu(title: String(localized: "Folder History"))
        let currentPath = currentDirectory.path
        for url in recentFolders.recent() {
            let item = add((url.path as NSString).abbreviatingWithTildeInPath, to: menu, action: #selector(goToMenuDirectory(_:)), url: url)
            item.state = url.path == currentPath ? .on : .off
            item.toolTip = url.path
        }
        return menu
    }

    @discardableResult
    private func add(_ title: String, to menu: NSMenu, action: Selector, url: URL? = nil) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = url
        return item
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(toggleExplorer(_:)):
            item.title = explorerItem?.isCollapsed == false ? String(localized: "Hide File Explorer") : String(localized: "Show File Explorer")
            return explorerItem != nil
        case #selector(openDirectoryInFinder(_:)): return target.isLocal
        case #selector(goToMenuDirectory(_:)), #selector(chooseDirectory(_:)): return pending == nil && shellOwnsTerminal
        default: return true
        }
    }

    @objc private func goToMenuDirectory(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { changeDirectory(to: url) }
    }

    @objc private func copyDirectoryPath(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
    }

    @objc func openDirectoryInFinder(_ sender: Any?) {
        guard target.isLocal else { return }
        let url = ((sender as? NSMenuItem)?.representedObject as? URL) ?? currentDirectory
        guard isDirectory(url) else { reportMissing(url); return }
        let workspace = NSWorkspace.shared
        guard let finder = workspace.urlForApplication(withBundleIdentifier: "com.apple.finder") else { NSSound.beep(); return }
        workspace.open([url], withApplicationAt: finder, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if let error { DispatchQueue.main.async { NSApp.presentError(error) } }
        }
    }

    private func isDirectory(_ url: URL) -> Bool {
        url.isFileURL && (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    private func reportMissing(_ url: URL) {
        let error = NSError(domain: NSCocoaErrorDomain, code: NSFileNoSuchFileError, userInfo: [NSFilePathErrorKey: url.path])
        window?.presentError(error)
    }

    @objc func toggleExplorer(_ sender: Any?) {
        guard let explorerItem else { return }
        let visible = explorerItem.isCollapsed
        setExplorerVisible(visible)
        UserSettings.shared.rememberExplorer(visible: visible, width: nil)
        window?.makeFirstResponder(terminal)
    }

    private func setExplorerVisible(_ visible: Bool) {
        guard let sidebar = explorerItem else { return }
        sidebar.isCollapsed = !visible
        guard visible else { return }
        split.view.layoutSubtreeIfNeeded()
        let width = split.splitView.bounds.width
        let preferred = UserSettings.shared.explorerWidth ?? min(245, width * 0.32)
        let available = width - split.splitViewItems[1].minimumThickness - split.splitView.dividerThickness
        split.splitView.setPosition(max(sidebar.minimumThickness, min(preferred, sidebar.maximumThickness, available)), ofDividerAt: 0)
    }

    @objc func zoomIn(_ sender: Any?) { changeZoom(to: Int(terminal.font.pointSize) + 1) }
    @objc func zoomOut(_ sender: Any?) { changeZoom(to: Int(terminal.font.pointSize) - 1) }
    @objc func resetZoom(_ sender: Any?) { changeZoom(to: AppearanceStore.shared.preferences.profile.fontSize) }
    @objc func clearHistory(_ sender: Any?) { terminal.clearScrollback() }

    private func changeZoom(to size: Int) {
        let preferences = AppearanceStore.shared.preferences
        zoom = min(40, max(8, size)) - preferences.profile.fontSize
        terminal.apply(preferences, zoom: zoom)
        updateWindowInfo()
    }
}
