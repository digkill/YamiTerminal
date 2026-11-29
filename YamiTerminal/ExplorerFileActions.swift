import AppKit
import UniformTypeIdentifiers

/// File URLs are interoperable with Finder. Only a cut initiated by this app can request a move.
final class ExplorerClipboard {
    static let shared = ExplorerClipboard(.general)
    static let didChangeFiles = Notification.Name("YamiExplorerDidChangeFiles")
    private let pasteboard: NSPasteboard
    private let queue = DispatchQueue(label: "dev.yami.explorer.transfers", qos: .userInitiated)
    private var cutItem: (url: URL, changeCount: Int)?
    private var movingChangeCount: Int?

    init(_ pasteboard: NSPasteboard) { self.pasteboard = pasteboard }

    func write(_ url: URL, cut: Bool) {
        pasteboard.clearContents()
        let written = pasteboard.writeObjects([url as NSURL])
        cutItem = cut && written ? (url, pasteboard.changeCount) : nil
    }

    private var files: [URL] {
        pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    var canPaste: Bool {
        movingChangeCount != pasteboard.changeCount &&
            pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
    }

    func paste(into folder: URL, completion: @escaping (Error?) -> Void) {
        let count = pasteboard.changeCount
        let sources = files
        guard movingChangeCount != count, pasteboard.changeCount == count, !sources.isEmpty else { return }
        let moving = cutItem?.changeCount == count && sources.count == 1 && sources[0].path == cutItem?.url.path
        if moving { movingChangeCount = count }
        transferFiles(sources, into: folder, moving: moving) { error in
            if moving, self.movingChangeCount == count { self.movingChangeCount = nil }
            if moving, error == nil, self.pasteboard.changeCount == count {
                self.pasteboard.clearContents()
                self.cutItem = nil
            }
            completion(error)
        }
    }

    func transferFiles(_ sources: [URL], into folder: URL, moving: Bool, completion: @escaping (Error?) -> Void) {
        queue.async {
            var last: URL?
            let result = Result {
                for source in sources { last = try Self.transfer(source, into: folder, moving: moving) }
            }
            let reveal = last
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: Self.didChangeFiles, object: reveal)
                switch result {
                case .success: completion(nil)
                case .failure(let error): completion(error)
                }
            }
        }
    }

    static func copyDestination(for source: URL, into folder: URL, isDirectory: Bool, exists: (URL) -> Bool) -> URL {
        let ext = isDirectory ? "" : source.pathExtension
        let stem = ext.isEmpty ? source.lastPathComponent : source.deletingPathExtension().lastPathComponent
        let suffix = ext.isEmpty ? "" : "." + ext
        var candidate = folder.appendingPathComponent(source.lastPathComponent, isDirectory: isDirectory)
        var index = 2
        while exists(candidate) {
            candidate = folder.appendingPathComponent("\(stem) \(index)\(suffix)", isDirectory: isDirectory)
            index += 1
        }
        return candidate
    }

    private static func transfer(_ source: URL, into folder: URL, moving: Bool) throws -> URL {
        let fm = FileManager.default
        let info = try source.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        if info.isDirectory == true, info.isSymbolicLink != true {
            var relation = FileManager.URLRelationship.other
            try fm.getRelationship(&relation, ofDirectoryAt: source.resolvingSymlinksInPath(), toItemAt: folder.resolvingSymlinksInPath())
            guard relation == .other else {
                throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteInvalidFileNameError,
                              userInfo: [NSLocalizedDescriptionKey: String(localized: "Choose a destination outside the source folder.")])
            }
        }
        let destination = folder.appendingPathComponent(source.lastPathComponent)
        if moving {
            if source.standardizedFileURL.path != destination.standardizedFileURL.path {
                try fm.moveItem(at: source, to: destination)
            }
            return destination
        } else {
            let candidate = copyDestination(for: source, into: folder, isDirectory: info.isDirectory == true) {
                (try? fm.attributesOfItem(atPath: $0.path)) != nil
            }
            try fm.copyItem(at: source, to: candidate)
            return candidate
        }
    }
}

/// Context menu actions capture their clicked URL, even if the shell changes directories.
private final class ExplorerMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: nil, keyEquivalent: "")
        target = self
        action = #selector(invoke)
    }

    required init(coder: NSCoder) { fatalError("Use init(_:handler:)") }
    @objc private func invoke() { handler() }
}

extension FolderExplorer {
    func contextMenu(item: URL?, isFolder: Bool, destination: URL) -> NSMenu {
        let menu = NSMenu()
        // Other items inherited from the terminal use its own dynamic validation.
        if let item, !isFolder {
            menu.addItem(ExplorerMenuItem(String(localized: "Open")) {
                NSWorkspace.shared.open(item, configuration: .init()) { _, error in self.report(error) }
            })
            let with = menu.addItem(withTitle: String(localized: "Open With"), action: nil, keyEquivalent: "")
            with.submenu = openWithMenu(for: item)
            menu.addItem(.separator())
        }

        if let item {
            menu.addItem(ExplorerMenuItem(String(localized: "Cut")) { ExplorerClipboard.shared.write(item, cut: true) })
            menu.addItem(ExplorerMenuItem(String(localized: "Copy")) { ExplorerClipboard.shared.write(item, cut: false) })
        }
        let paste = ExplorerMenuItem(String(localized: "Paste")) { self.pasteFiles(into: destination) }
        // AppKit autoenables targeted items. Remove the action when the pasteboard has no file URLs.
        if !ExplorerClipboard.shared.canPaste { paste.action = nil; paste.isEnabled = false }
        menu.addItem(paste)
        menu.addItem(ExplorerMenuItem(String(localized: "New Folder…")) { self.promptForName(in: destination, renaming: nil) })
        if let item {
            menu.addItem(ExplorerMenuItem(String(localized: "menu.rename", defaultValue: "Rename…")) {
                self.promptForName(in: item.deletingLastPathComponent(), renaming: item)
            })
            menu.addItem(ExplorerMenuItem(String(localized: "Move to Trash")) {
                NSWorkspace.shared.recycle([item]) { _, error in self.filesChanged(error) }
            })
            menu.addItem(.separator())
            if isFolder, let navigation = directoryMenu?(item) {
                for entry in navigation.items {
                    navigation.removeItem(entry)
                    menu.addItem(entry)
                }
            } else {
                menu.addItem(ExplorerMenuItem(String(localized: "Show in Finder")) {
                    NSWorkspace.shared.activateFileViewerSelecting([item])
                })
                menu.addItem(ExplorerMenuItem(String(localized: "Copy Path")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(item.path, forType: .string)
                })
            }
        }
        return menu
    }

    private func openWithMenu(for file: URL) -> NSMenu {
        let menu = NSMenu()
        let nano = ExplorerMenuItem(String(localized: "nano in Yami Terminal")) { self.openInNano?(file) }
        if (try? file.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) != true {
            nano.action = nil
            nano.isEnabled = false
        }
        menu.addItem(nano)
        menu.addItem(.separator())
        let workspace = NSWorkspace.shared
        let apps = Set(workspace.urlsForApplications(toOpen: file))
        let sorted = apps.map { (url: $0, name: FileManager.default.displayName(atPath: $0.path)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        for app in sorted {
            let option = ExplorerMenuItem(app.name) { self.open(file, using: app.url) }
            let icon = workspace.icon(forFile: app.url.path)
            icon.size = NSSize(width: 16, height: 16)
            option.image = icon
            option.toolTip = app.url.path
            menu.addItem(option)
        }
        if !apps.isEmpty { menu.addItem(.separator()) }
        menu.addItem(ExplorerMenuItem(String(localized: "Other Application…")) {
            guard let window = self.view.window else { return }
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.applicationBundle]
            panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
            panel.beginSheetModal(for: window) { response in
                if response == .OK, let app = panel.url { self.open(file, using: app) }
            }
        })
        return menu
    }

    private func open(_ file: URL, using app: URL) {
        NSWorkspace.shared.open([file], withApplicationAt: app, configuration: .init()) { _, error in self.report(error) }
    }

    private func pasteFiles(into destination: URL) {
        ExplorerClipboard.shared.paste(into: destination) { self.report($0) }
    }

    func promptForName(in folder: URL, renaming item: URL?) {
        guard let window = view.window, window.attachedSheet == nil else { return }
        let session = remote
        let alert = NSAlert()
        alert.messageText = item == nil ? String(localized: "New Folder…") : String(localized: "menu.rename", defaultValue: "Rename…")
        alert.addButton(withTitle: item == nil ? String(localized: "Create") : String(localized: "Rename"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.stringValue = item?.lastPathComponent ?? String(localized: "Untitled Folder")
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn, self.remote === session else { return }
            let name = field.stringValue
            do {
                guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.utf8.contains(0) else {
                    throw CocoaError(.fileWriteInvalidFileName)
                }
                let destination = folder.appendingPathComponent(name)
                if let item {
                    if name.utf8.elementsEqual(item.lastPathComponent.utf8) { return }
                    if session != nil {
                        self.renameRemote(item, to: destination)
                        return
                    }
                    try FileManager.default.moveItem(at: item, to: destination)
                } else {
                    try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
                }
                NotificationCenter.default.post(name: ExplorerClipboard.didChangeFiles, object: destination)
            } catch { self.report(error) }
        }
    }

    private func filesChanged(_ error: Error?) {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: ExplorerClipboard.didChangeFiles, object: nil)
            self.report(error)
        }
    }

    private func report(_ error: Error?) {
        guard let error else { return }
        DispatchQueue.main.async { NSApp.presentError(error) }
    }
}
