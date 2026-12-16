import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSMenuItemValidation {
    @MainActor lazy var updateChecker = UpdateChecker()
    weak var workspaceMenu: NSMenu?
    private var sessions: [TerminalWindowController] = []
    private lazy var settings = AppearanceWindowController()
    private var cascadePoint = NSPoint.zero

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = ApplicationMenu.make(delegate: self)
        newWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private static let donationURL = URL(string: "https://www.donationalerts.com/r/digkill")

    @objc func showProjectSupport(_ sender: Any?) {
        if let url = Self.donationURL, NSWorkspace.shared.open(url) { return }

        let address = "alexcatleva@gmail.com"
        let alert = NSAlert()
        alert.messageText = String(localized: "Support Yami Terminal")
        alert.informativeText = String(localized: "To support development, contact Vitaliy Edifanov.") + "\n" + address
        alert.addButton(withTitle: String(localized: "Write to the Author"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        if alert.runModal() == .alertFirstButtonReturn, let mail = URL(string: "mailto:" + address) {
            NSWorkspace.shared.open(mail)
        }
    }

    @objc func showSettings(_ sender: Any?) {
        settings.showWindow(sender)
        settings.window?.makeKeyAndOrderFront(sender)
    }

    @objc func chooseLanguage(_ sender: NSMenuItem) { InterfaceLanguage.select(sender) }

    @objc func newWindow(_ sender: Any?) { openSession(tabOf: nil) }

    @objc func newTab(_ sender: Any?) {
        openSession(tabOf: sourceSession(sender))
    }

    @objc func closeSelection(_ sender: Any?) {
        if let tab = NSApp.keyWindow?.windowController as? TerminalWindowController {
            tab.closeSelection(sender)
        } else {
            NSApp.keyWindow?.performClose(sender)
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(saveWorkspace(_:)) {
            return sourceSession(nil) != nil && NSApp.keyWindow?.attachedSheet == nil
        }
        guard item.action == #selector(closeSelection(_:)) else { return true }
        let window = NSApp.keyWindow
        let tab = window?.windowController as? TerminalWindowController
        item.title = tab?.isSplit == true ? String(localized: "Close Pane") : String(localized: "Close")
        return window?.styleMask.contains(.closable) == true && window?.attachedSheet == nil
    }

    private func sourceSession(_ sender: Any?) -> TerminalWindowController? {
        (sender as? NSMenuItem)?.representedObject as? TerminalWindowController
            ?? NSApp.keyWindow?.windowController as? TerminalWindowController
    }

    @objc func newSSHTab(_ sender: Any?) {
        let parent = sourceSession(sender)
        SSHConnectionPrompt().present(in: parent?.window) { [weak self, weak parent] destination in
            self?.openSession(tabOf: parent, target: .ssh(destination))
        }
    }

    private struct ProfileShortcut {
        let id: UUID
        weak var parent: TerminalWindowController?
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === workspaceMenu { populateWorkspaces(menu); return }
        // The SSH menu is rebuilt on opening, including changes saved in another window.
        menu.removeAllItems()
        appendSSHItems(to: menu, parent: sourceSession(nil))
    }

    private func appendSSHItems(to menu: NSMenu, parent: TerminalWindowController?) {
        let item = menu.addItem(withTitle: String(localized: "New SSH Tab…"), action: #selector(newSSHTab(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = parent
        menu.addItem(.separator())
        appendProfiles(to: menu, parent: parent)
    }

    private func appendProfiles(to menu: NSMenu, parent: TerminalWindowController?) {
        do {
            let groups = SSHProfileGroup.groups(in: try SSHProfiles.shared.all())
            if groups.isEmpty {
                menu.addItem(withTitle: String(localized: "No saved SSH profiles"), action: nil, keyEquivalent: "")
            }
            for group in groups {
                let section: NSMenu
                if group.id.isEmpty {
                    section = menu
                } else {
                    section = NSMenu(title: group.title)
                    let folder = menu.addItem(withTitle: group.title, action: nil, keyEquivalent: "")
                    folder.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
                    folder.submenu = section
                }
                let names = Dictionary(grouping: group.profiles, by: \.title)
                for profile in group.profiles {
                    let endpoint = profile.address + (profile.port.map { ":" + String($0) } ?? "")
                    let title = (names[profile.title]?.count ?? 0) > 1 ? profile.title + " · " + endpoint : profile.title
                    let item = section.addItem(withTitle: title, action: #selector(connectProfile(_:)), keyEquivalent: "")
                    item.target = self
                    item.toolTip = endpoint
                    item.representedObject = ProfileShortcut(id: profile.id, parent: parent)
                }
            }
        } catch {
            menu.addItem(withTitle: error.localizedDescription, action: nil, keyEquivalent: "")
        }
    }

    @objc private func connectProfile(_ sender: NSMenuItem) {
        guard let shortcut = sender.representedObject as? ProfileShortcut else { return }
        do {
            let profiles = try SSHProfiles.shared.all()
            guard let profile = profiles.first(where: { $0.id == shortcut.id }) else {
                throw SSHError(String(localized: "This SSH profile no longer exists."))
            }
            let session = try SSHSession.connection(to: profile, profiles: profiles)
            let parent = shortcut.parent
            openSession(tabOf: parent?.closed == false ? parent : nil, target: .ssh(session))
        } catch { NSApp.presentError(error) }
    }

    @objc func chooseTabType(_ sender: Any?) {
        let parent = sourceSession(sender)
        let view = (parent?.window ?? NSApp.keyWindow)?.contentView
        let anchor = view.map { NSPoint(x: $0.bounds.maxX - 24, y: $0.isFlipped ? $0.bounds.minY : $0.bounds.maxY) }
        showTabMenu(for: parent, at: anchor ?? NSEvent.mouseLocation, in: view)
    }

    private func showTabMenu(for parent: TerminalWindowController?, at point: NSPoint, in view: NSView? = nil) {
        let menu = NSMenu()
        let local = menu.addItem(withTitle: String(localized: "Local Terminal"), action: #selector(newTab(_:)), keyEquivalent: "")
        local.target = self
        local.representedObject = parent
        appendSSHItems(to: menu, parent: parent)
        menu.popUp(positioning: view == nil ? nil : menu.items.first, at: point, in: view)
    }

    @discardableResult
    private func openSession(tabOf parent: TerminalWindowController?, target: SessionTarget = .local,
                             directory requestedDirectory: URL? = nil, explorerVisible: Bool = UserSettings.shared.explorerVisible) -> TerminalWindowController {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidate: URL
        if let requestedDirectory {
            candidate = requestedDirectory
        } else if case .editor(let file) = target {
            candidate = file.deletingLastPathComponent()
        } else if target.isLocal, let parent, parent.activePane.target.isLocal {
            candidate = parent.activePane.currentDirectory
        } else {
            candidate = home
        }
        let directory = (try? candidate.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true ? candidate : home
        let session = TerminalWindowController(directory: directory, target: target)
        let window = session.window!
        sessions.append(session)
        session.onClose = { [weak self, weak session] in
            self?.sessions.removeAll { $0 === session }
        }
        session.onNewTab = { [weak self, weak session] in
            if let session { self?.openSession(tabOf: session) }
        }
        session.sshTabMenu = { [weak self, weak session] in
            guard let self, let session else { return nil }
            let menu = NSMenu()
            self.appendSSHItems(to: menu, parent: session)
            return menu
        }
        session.onEditFile = { [weak self, weak session] file in
            self?.openSession(tabOf: session, target: .editor(file))
        }
        if let parentWindow = parent?.window {
            if let group = parentWindow.tabGroup {
                group.insertWindow(window, at: group.windows.count)
            } else {
                parentWindow.addTabbedWindow(window, ordered: .above)
            }
            parentWindow.tabGroup?.selectedWindow = window
        } else {
            window.tabbingMode = .disallowed
            if sessions.filter({ !$0.closed }).count == 1 { window.center() }
            cascadePoint = window.cascadeTopLeft(from: cascadePoint == .zero
                ? NSPoint(x: window.frame.minX, y: window.frame.maxY) : cascadePoint)
        }
        window.makeKeyAndOrderFront(nil)
        window.tabbingMode = .automatic
        if window.tabGroup?.isTabBarVisible != true { window.toggleTabBar(nil) }
        session.start(explorerVisible: explorerVisible)
        return session
    }

    @discardableResult
    func restoreWorkspace(_ workspace: Workspace) throws -> [TerminalWindowController] {
        try workspace.validate()
        let profiles = workspace.sshProfileIDs.isEmpty ? [] : try SSHProfiles.shared.all()
        // Resolve every path and profile before opening the first window.
        let targets = try workspace.tabs.map { tab in try tab.panes.map { try $0.resolve(profiles: profiles) } }
        var restored: [TerminalWindowController] = []
        for (tab, locations) in zip(workspace.tabs, targets) {
            let first = locations[0]
            let session = openSession(tabOf: restored.last, target: first.target, directory: first.directory,
                                      explorerVisible: tab.panes[0].explorerVisible)
            if restored.isEmpty, let size = workspace.windowSize, let window = session.window,
               let screen = window.screen {
                let maximum = window.contentRect(forFrameRect: screen.visibleFrame).size
                window.setContentSize(NSSize(width: min(size.width, maximum.width), height: min(size.height, maximum.height)))
                window.setFrame(window.constrainFrameRect(window.frame, to: screen), display: true)
            }
            if locations.count == 2 {
                let second = locations[1]
                session.addPane(directory: second.directory, target: second.target, vertical: tab.vertical,
                                fraction: tab.dividerFraction, explorerVisible: tab.panes[1].explorerVisible)
                if tab.activePane == 0 { session.switchPane(nil) }
            }
            restored.append(session)
        }
        let selected = restored[workspace.activeTab]
        if let window = selected.window {
            window.tabGroup?.selectedWindow = window
            window.makeKeyAndOrderFront(nil)
            selected.activePane.focus()
        }
        return restored
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { newWindow(nil) }
        return true
    }

    static func confirmEndingJobs() -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "Terminate the running command?")
        alert.informativeText = String(localized: "Closing the terminal will interrupt the running command.")
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.addButton(withTitle: String(localized: "Terminate"))
        return alert.runModal() == .alertSecondButtonReturn
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if sessions.contains(where: { !$0.closed && $0.hasForegroundJob }), !Self.confirmEndingJobs() {
            return .terminateCancel
        }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        sessions.filter { !$0.closed }.forEach { $0.stop() }
        UserSettings.shared.flush()
        DirectoryHistory.shared.flush()
    }
}
