import AppKit
import UniformTypeIdentifiers

struct Workspace: Codable {
    enum Location: Codable {
        case local(directory: String)
        case editor(file: String)
        case ssh(profile: UUID)
    }

    struct Pane: Codable {
        let location: Location
        let explorerVisible: Bool

        func resolve(profiles: [SSHProfile]) throws -> (directory: URL, target: SessionTarget) {
            switch location {
            case .local(let path), .editor(let path):
                guard path.hasPrefix("/") else { throw CocoaError(.fileReadCorruptFile) }
                let url = URL(fileURLWithPath: path)
                let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey])
                if case .local = location, values.isDirectory == true { return (url, .local) }
                if case .editor = location, values.isRegularFile == true { return (url.deletingLastPathComponent(), .editor(url)) }
                throw CocoaError(.fileReadUnknown, userInfo: [NSFilePathErrorKey: path])
            case .ssh(let id):
                guard let profile = profiles.first(where: { $0.id == id }) else {
                    throw SSHError(String(localized: "This SSH profile no longer exists."))
                }
                return (FileManager.default.homeDirectoryForCurrentUser, .ssh(try SSHSession.connection(to: profile, profiles: profiles)))
            }
        }
    }

    struct Tab: Codable {
        let panes: [Pane]
        let activePane: Int
        let vertical: Bool
        let dividerFraction: Double
    }

    let version: Int
    let tabs: [Tab]
    let activeTab: Int
    var windowSize: CGSize?

    static var folder: URL { UserSettings.folder.appendingPathComponent("workspaces", isDirectory: true) }

    static func capture(from controller: TerminalWindowController) throws -> Workspace {
        guard let window = controller.window else { throw CocoaError(.fileWriteUnknown) }
        let windows = window.tabbedWindows ?? [window]
        let tabs = windows.compactMap { $0.windowController as? TerminalWindowController }
        guard let selected = tabs.firstIndex(where: { $0 === controller }) else { throw CocoaError(.fileWriteUnknown) }
        let workspace = Workspace(version: 1, tabs: tabs.map { $0.workspaceTab() }, activeTab: selected, windowSize: window.contentView?.bounds.size)
        let required = workspace.sshProfileIDs
        if !required.isEmpty {
            let saved = try SSHProfiles.shared.all().map(\.id)
            guard required.isSubset(of: saved) else {
                throw SSHError(String(localized: "Save the SSH connection as a profile before saving this workspace."))
            }
        }
        return workspace
    }

    var sshProfileIDs: Set<UUID> {
        Set(tabs.flatMap(\.panes).compactMap { pane in
            if case .ssh(let id) = pane.location { return id }
            return nil
        })
    }

    func validate() throws {
        if let size = windowSize, !(size.width.isFinite && size.height.isFinite && size.width > 0 && size.height > 0) {
            throw CocoaError(.fileReadCorruptFile)
        }
        guard version == 1, tabs.indices.contains(activeTab),
              tabs.allSatisfy({ (1...2).contains($0.panes.count) && $0.panes.indices.contains($0.activePane)
                  && (0...1).contains($0.dividerFraction) }) else { throw CocoaError(.fileReadCorruptFile) }
    }

    func write(to url: URL) throws {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(self).write(to: url, options: .atomic)
    }

    static func read(from url: URL) throws -> Workspace {
        let workspace = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        try workspace.validate()
        return workspace
    }

    static func savedFiles() throws -> [URL] {
        do {
            let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: .skipsHiddenFiles)
            return urls.filter { $0.pathExtension.lowercased() == "json" && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [] }
    }
}

extension AppDelegate {
    func populateWorkspaces(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(withTitle: String(localized: "Save Workspace…"), action: #selector(saveWorkspace(_:)), keyEquivalent: "").target = self
        menu.addItem(withTitle: String(localized: "Open Workspace…"), action: #selector(openWorkspace(_:)), keyEquivalent: "").target = self
        do {
            let files = try Workspace.savedFiles()
            if !files.isEmpty { menu.addItem(.separator()) }
            for file in files {
                let item = menu.addItem(withTitle: file.deletingPathExtension().lastPathComponent, action: #selector(openWorkspace(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = file
            }
        } catch { menu.addItem(withTitle: error.localizedDescription, action: nil, keyEquivalent: "") }
    }

    @objc func saveWorkspace(_ sender: Any?) {
        guard let window = NSApp.keyWindow, let tab = window.windowController as? TerminalWindowController else { return }
        do {
            let snapshot = try Workspace.capture(from: tab)
            try FileManager.default.createDirectory(at: Workspace.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let panel = NSSavePanel()
            panel.title = String(localized: "Save Workspace…")
            panel.allowedContentTypes = [.json]
            panel.directoryURL = Workspace.folder
            panel.nameFieldStringValue = tab.window?.tab.title ?? ""
            panel.beginSheetModal(for: window) { response in
                guard response == .OK, let url = panel.url else { return }
                do { try snapshot.write(to: url) } catch { NSApp.presentError(error) }
            }
        } catch { window.presentError(error) }
    }

    @objc func openWorkspace(_ sender: NSMenuItem) {
        func open(_ url: URL) {
            do { try restoreWorkspace(Workspace.read(from: url)) } catch { NSApp.presentError(error) }
        }
        if let file = sender.representedObject as? URL { open(file); return }
        let panel = NSOpenPanel()
        panel.title = String(localized: "Open Workspace…")
        panel.directoryURL = Workspace.folder
        panel.allowedContentTypes = [.json]
        panel.begin { response in
            if response == .OK, let url = panel.url { open(url) }
        }
    }
}
