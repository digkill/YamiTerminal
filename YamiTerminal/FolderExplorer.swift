import AppKit

private final class ExplorerEntry {
    let name: String
    let url: URL?
    let isFolder: Bool
    let downloadable: Bool
    var children: [ExplorerEntry]?

    init(name: String, url: URL? = nil, isFolder: Bool = false, downloadable: Bool = false) {
        self.downloadable = downloadable
        self.name = name
        self.url = url
        self.isFolder = isFolder
    }

    static func contents(of directory: URL, revealing file: URL?) throws -> [ExplorerEntry] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .localizedNameKey]
        var urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys),
                                                               options: .skipsHiddenFiles)
        // A freshly downloaded dotfile (or its hidden parent) should be visible in the refreshed tree.
        if let file {
            let prefix = directory.path == "/" ? "/" : directory.path + "/"
            if file.path.hasPrefix(prefix), let next = file.path.dropFirst(prefix.count).split(separator: "/").first {
                let child = directory.appendingPathComponent(String(next))
                if !urls.contains(where: { $0.path == child.path }), FileManager.default.fileExists(atPath: child.path) {
                    urls.append(child)
                }
            }
        }
        return urls.map { url in
            let values = try? url.resourceValues(forKeys: keys)
            return ExplorerEntry(name: values?.localizedName ?? url.lastPathComponent, url: url,
                                 isFolder: values?.isDirectory == true && values?.isSymbolicLink != true)
        }.sorted { lhs, rhs in
            if lhs.isFolder != rhs.isFolder { return lhs.isFolder }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }
}

private final class ExplorerOutline: NSOutlineView {
    var makeMenu: ((ExplorerEntry?, URL?) -> NSMenu?)?

    static let itemType = NSPasteboard.PasteboardType("org.mediarise.YamiTerminal.explorer-item")
    weak var owner: FolderExplorer?
    var draggedEntries: [ExplorerEntry] = []
    var renameSelection: (() -> Void)?
    var deleteSelection: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36, event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty,
           let renameSelection {
            renameSelection()
        } else if event.keyCode == 51, event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           let deleteSelection {
            deleteSelection()
        } else { super.keyDown(with: event) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let row = row(at: convert(event.locationInWindow, from: nil))
        guard row >= 0, let entry = item(atRow: row) as? ExplorerEntry else {
            deselectAll(nil)
            return makeMenu?(nil, nil)
        }
        selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        return makeMenu?(entry, (parent(forItem: entry) as? ExplorerEntry)?.url)
    }
}

final class FolderExplorer: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate {
    private let heading = NSTextField(labelWithString: "")
    private let outline = ExplorerOutline()
    private var root: ExplorerEntry?
    private var restoreExpanded: Set<String> = []
    private var fileToReveal: URL?
    private var dismissTransfer: DispatchWorkItem?
    var onTransferUpdate: ((SFTPTransferStatus?) -> Void)?
    var remote: SFTPService? {
        didSet {
            outline.draggedEntries = []
            dismissTransfer?.cancel()
            onTransferUpdate?(nil)
            fileToReveal = nil
            transferName = nil
            restoreExpanded.removeAll()
            root = nil
            if isViewLoaded { outline.reloadData() }
        }
    }
    private var transferName: String?
    private let listingQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 3
        queue.qualityOfService = .userInitiated
        return queue
    }()
    private var headerTitle: String {
        transferName ?? remote.map { "SFTP · " + $0.session.profile.title } ?? root?.name ?? ""
    }

    func showRemote() { show(directory: URL(string: "sftp://yami/")!) }

    var directoryMenu: ((URL) -> NSMenu?)?
    var openInNano: ((URL) -> Void)?

    override func loadView() {
        let panel = NSVisualEffectView()
        panel.material = .sidebar
        panel.blendingMode = .withinWindow
        view = panel

        heading.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
        heading.lineBreakMode = .byTruncatingMiddle
        heading.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let refreshTitle = String(localized: "Refresh Folder Tree")
        let refresh = NSButton(image: NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: refreshTitle)!,
                               target: self, action: #selector(refreshTree))
        refresh.isBordered = false
        refresh.toolTip = refreshTitle
        refresh.setAccessibilityLabel(refreshTitle)

        let column = NSTableColumn(identifier: .init("name"))
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.style = .sourceList
        outline.rowSizeStyle = .small
        outline.allowsEmptySelection = true
        outline.allowsMultipleSelection = true
        outline.owner = self
        outline.registerForDraggedTypes([ExplorerOutline.itemType])
        outline.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        outline.setDraggingSourceOperationMask([], forLocal: false)
        outline.renameSelection = { [weak self] in
            guard let self, self.transferName == nil, self.outline.numberOfSelectedRows == 1,
                  let entry = self.outline.item(atRow: self.outline.selectedRow) as? ExplorerEntry,
                  let url = entry.url else { return }
            self.promptForName(in: url.deletingLastPathComponent(), renaming: url)
        }
        outline.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        outline.setAccessibilityLabel(String(localized: "File Explorer"))
        outline.makeMenu = { [weak self] entry, parent in
            guard let self, let root = self.root?.url else { return nil }
            let destination = entry?.isFolder == true ? entry?.url : parent
            if self.remote != nil { return self.remoteMenu(entry, directory: destination ?? root) }
            return self.contextMenu(item: entry?.url, isFolder: entry?.isFolder == true, destination: destination ?? root)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(filesDidChange(_:)),
                                               name: ExplorerClipboard.didChangeFiles, object: nil)
        if remote != nil {
            outline.deleteSelection = { [weak self] in
                guard let self, self.outline.numberOfSelectedRows == 1,
                      let entry = self.outline.item(atRow: self.outline.selectedRow) as? ExplorerEntry else { return }
                self.confirmRemoteDelete(entry)
            }
        }
        outline.dataSource = self
        outline.delegate = self
        outline.target = self
        outline.doubleAction = #selector(activateRow)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        outline.backgroundColor = .clear
        scroll.documentView = outline

        let buttons = NSStackView()
        if remote != nil {
            let label = String(localized: "Upload File…")
            let upload = NSButton(image: NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: label)!,
                                  target: self, action: #selector(uploadSelected))
            upload.toolTip = label
            upload.isBordered = false
            buttons.addArrangedSubview(upload)
        }
        for child in [heading, buttons, refresh, scroll] as [NSView] {
            child.translatesAutoresizingMaskIntoConstraints = false
            panel.addSubview(child)
        }
        NSLayoutConstraint.activate([
            heading.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 12),
            heading.trailingAnchor.constraint(lessThanOrEqualTo: buttons.leadingAnchor, constant: -4),
            buttons.trailingAnchor.constraint(equalTo: refresh.leadingAnchor),
            buttons.centerYAnchor.constraint(equalTo: refresh.centerYAnchor),
            heading.centerYAnchor.constraint(equalTo: refresh.centerYAnchor),
            refresh.topAnchor.constraint(equalTo: panel.topAnchor, constant: 4),
            refresh.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -6),
            refresh.widthAnchor.constraint(equalToConstant: 24), refresh.heightAnchor.constraint(equalToConstant: 24),
            scroll.topAnchor.constraint(equalTo: refresh.bottomAnchor, constant: 4),
            scroll.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: panel.bottomAnchor)
        ])
    }

    func show(directory: URL) {
        if root?.url?.path == directory.path {
            refreshTree()
            return
        }
        restoreExpanded.removeAll()
        fileToReveal = nil
        resetRoot(to: directory)
    }

    private func resetRoot(to url: URL) {
        let name = url.path == "/" ? "/" : url.lastPathComponent
        root = ExplorerEntry(name: name, url: url, isFolder: true)
        heading.stringValue = headerTitle
        heading.toolTip = url.path
        outline.reloadData()
    }

    @objc private func filesDidChange(_ notification: Notification) {
        guard remote == nil else { return }
        if let url = notification.object as? URL { revealOnRefresh(url) }
        refreshTree()
    }

    private func revealOnRefresh(_ file: URL) {
        guard let directory = root?.url, file.scheme == directory.scheme else { return }
        let rootPath = directory.path
        var parent = file.deletingLastPathComponent()
        guard parent.path == rootPath || rootPath == "/" || parent.path.hasPrefix(rootPath + "/") else { return }
        fileToReveal = file
        while parent.path != rootPath && parent.path != "/" {
            restoreExpanded.insert(parent.path)
            parent.deleteLastPathComponent()
        }
    }

    @objc private func refreshTree() {
        guard let url = root?.url else { return }
        restoreExpanded.formUnion((0..<outline.numberOfRows).compactMap { row in
            guard let entry = outline.item(atRow: row) as? ExplorerEntry, outline.isItemExpanded(entry) else { return nil }
            return entry.url?.path
        })
        resetRoot(to: url)
    }

    // AppKit asks for children as folders expand. Only enumerate one directory at a time per request.
    private func children(of entry: ExplorerEntry?) -> [ExplorerEntry] {
        guard let entry, entry.isFolder, let url = entry.url, let currentRoot = root else { return [] }
        if let children = entry.children { return children }
        let loading = [ExplorerEntry(name: String(localized: "Loading…"))]
        entry.children = loading
        let remote = self.remote
        let reveal = fileToReveal
        listingQueue.addOperation { [weak self, weak currentRoot, weak entry] in
            let children: [ExplorerEntry]
            do {
                let items: [ExplorerEntry]
                if let remote {
                    items = try remote.run { try $0.list(url.path) }.map { file in
                        ExplorerEntry(name: file.name, url: url.appendingPathComponent(file.name, isDirectory: file.folder),
                                      isFolder: file.folder, downloadable: file.downloadable)
                    }.sorted {
                        if $0.isFolder != $1.isFolder { return $0.isFolder }
                        return $0.name.localizedStandardCompare($1.name) == .orderedAscending
                    }
                } else {
                    items = try ExplorerEntry.contents(of: url, revealing: reveal)
                }
                children = items.isEmpty ? [ExplorerEntry(name: String(localized: "Empty Folder"))] : items
            } catch {
                children = [ExplorerEntry(name: error.localizedDescription)]
            }
            DispatchQueue.main.async {
                guard let self, let currentRoot, self.root === currentRoot, let entry else { return }
                entry.children = children
                self.outline.reloadItem(entry === currentRoot ? nil : entry, reloadChildren: true)
                for child in children where child.isFolder {
                    if let url = child.url, self.restoreExpanded.remove(url.path) != nil { self.outline.expandItem(child) }
                }
                if let target = self.fileToReveal, target.deletingLastPathComponent().path == url.path {
                    self.fileToReveal = nil
                    if let match = children.first(where: { $0.url?.path == target.path }) {
                        let row = self.outline.row(forItem: match)
                        if row >= 0 {
                            self.outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                            self.outline.scrollRowToVisible(row)
                        }
                    }
                }
            }
        }
        return loading
    }

    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard transferName == nil, let entry = item as? ExplorerEntry, entry.url != nil else { return nil }
        let writer = NSPasteboardItem()
        writer.setString(entry.name, forType: ExplorerOutline.itemType)
        return writer
    }

    func outlineView(_ outlineView: NSOutlineView, draggingSession session: NSDraggingSession,
                     willBeginAt screenPoint: NSPoint, forItems draggedItems: [Any]) {
        let entries = draggedItems.compactMap { $0 as? ExplorerEntry }
        let folders = Set(entries.filter(\.isFolder).compactMap { $0.url?.path })
        // Moving a selected folder already moves every selected descendant.
        outline.draggedEntries = entries.filter { entry in
            guard var parent = entry.url?.deletingLastPathComponent() else { return false }
            while parent.path != "/" && !parent.path.isEmpty {
                if folders.contains(parent.path) { return false }
                parent.deleteLastPathComponent()
            }
            return true
        }
    }

    func outlineView(_ outlineView: NSOutlineView, draggingSession session: NSDraggingSession,
                     endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        outline.draggedEntries = []
    }

    private struct Drop {
        let folder: URL
        let sources: [URL]
        let operation: NSDragOperation
    }

    private func drop(_ info: NSDraggingInfo, on item: ExplorerEntry?) -> Drop? {
        guard transferName == nil, let source = info.draggingSource as? ExplorerOutline,
              let owner = source.owner, owner.remote === remote, !source.draggedEntries.isEmpty,
              item == nil || item?.isFolder == true, let folder = item?.url ?? root?.url else { return nil }
        let mask = info.draggingSourceOperationMask
        let copying = NSEvent.modifierFlags.contains(.option) || !mask.contains(.move)
        let operation: NSDragOperation = copying ? .copy : .move
        guard mask.contains(operation) else { return nil }
        var sources: [URL] = []
        for entry in source.draggedEntries {
            guard let url = entry.url else { return nil }
            if entry.isFolder && (folder.path == url.path || folder.path.hasPrefix(url.path + "/")) { return nil }
            if copying && remote != nil && !entry.downloadable { return nil }
            if copying || url.deletingLastPathComponent().path != folder.path { sources.append(url) }
        }
        return sources.isEmpty ? nil : Drop(folder: folder, sources: sources, operation: operation)
    }

    private func dropTarget(_ item: Any?) -> ExplorerEntry? {
        guard let entry = item as? ExplorerEntry, entry.url == nil else { return item as? ExplorerEntry }
        return outline.parent(forItem: entry) as? ExplorerEntry
    }

    func outlineView(_ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo,
                     proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        let target = dropTarget(item)
        guard let drop = drop(info, on: target) else { return [] }
        outlineView.setDropItem(target, dropChildIndex: NSOutlineViewDropOnItemIndex)
        return drop.operation
    }

    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo,
                     item: Any?, childIndex index: Int) -> Bool {
        guard let drop = drop(info, on: dropTarget(item)) else { return false }
        if remote == nil {
            ExplorerClipboard.shared.transferFiles(drop.sources, into: drop.folder, moving: drop.operation == .move) { error in
                if let error { NSApp.presentError(error) }
            }
        } else {
            let copying = drop.operation == .copy
            let title = copying ? String(localized: "Copying") : String(localized: "Moving")
            transfer(title) { client, _ in
                var names = copying ? Set(try client.list(drop.folder.path).map(\.name)) : []
                var last: URL?
                for source in drop.sources {
                    if copying {
                        let target = ExplorerClipboard.copyDestination(for: source, into: drop.folder, isDirectory: false) {
                            names.contains($0.lastPathComponent)
                        }
                        try client.copyFile(source.path, to: target.path)
                        names.insert(target.lastPathComponent)
                        last = target
                    } else {
                        let target = drop.folder.appendingPathComponent(source.lastPathComponent, isDirectory: source.hasDirectoryPath)
                        try client.rename(source.path, to: target.path)
                        last = target
                    }
                }
                return last
            }
        }
        return true
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        children(of: item as? ExplorerEntry ?? root).count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        children(of: item as? ExplorerEntry ?? root)[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? ExplorerEntry)?.isFolder == true
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let entry = item as? ExplorerEntry else { return nil }
        let id = NSUserInterfaceItemIdentifier("explorerEntry")
        let cell: NSTableCellView
        if let reused = outlineView.makeView(withIdentifier: id, owner: self) as? NSTableCellView {
            cell = reused
        } else {
            cell = NSTableCellView()
            cell.identifier = id
            let icon = NSImageView()
            let label = NSTextField(labelWithString: "")
            label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            label.lineBreakMode = .byTruncatingMiddle
            for view in [icon, label] as [NSView] {
                view.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(view)
            }
            cell.imageView = icon
            cell.textField = label
            NSLayoutConstraint.activate([
                icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor),
                icon.widthAnchor.constraint(equalToConstant: 16), icon.heightAnchor.constraint(equalToConstant: 16),
                icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
                label.trailingAnchor.constraint(equalTo: cell.trailingAnchor),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
        }
        cell.textField?.stringValue = entry.name
        cell.textField?.textColor = entry.url == nil ? .secondaryLabelColor : .labelColor
        if entry.isFolder {
            cell.imageView?.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
            cell.imageView?.contentTintColor = .controlAccentColor
        } else if let url = entry.url {
            let icon = FileIcons.shared?.icon(for: url.lastPathComponent)
            cell.imageView?.image = icon?.image ?? NSImage(systemSymbolName: "doc", accessibilityDescription: nil)
            cell.imageView?.contentTintColor = icon?.tint ?? .secondaryLabelColor
        } else {
            cell.imageView?.image = nil
        }
        cell.toolTip = entry.url?.path ?? entry.name
        return cell
    }

    @objc private func activateRow() {
        guard outline.clickedRow >= 0, let entry = outline.item(atRow: outline.clickedRow) as? ExplorerEntry, let url = entry.url else { return }
        if entry.isFolder {
            if outline.isItemExpanded(entry) { outline.collapseItem(entry) } else { outline.expandItem(entry) }
        } else if remote != nil {
            if entry.downloadable { downloadFile(url) }
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    private func remoteMenu(_ entry: ExplorerEntry?, directory: URL) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        if let entry, entry.downloadable, let url = entry.url {
            let item = menu.addItem(withTitle: String(localized: "Download File…"), action: #selector(downloadItem(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = url
            item.isEnabled = transferName == nil
        }
        let item = menu.addItem(withTitle: String(localized: "Upload File…"), action: #selector(uploadItem(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = directory
        item.isEnabled = transferName == nil
        menu.addItem(withTitle: String(localized: "Refresh Folder Tree"), action: #selector(refreshTree), keyEquivalent: "").target = self
        if let entry, let url = entry.url {
            menu.addItem(.separator())
            let rename = menu.addItem(withTitle: String(localized: "menu.rename", defaultValue: "Rename…"),
                                      action: #selector(renameItem(_:)), keyEquivalent: "")
            rename.target = self
            rename.representedObject = url
            rename.isEnabled = transferName == nil
            let remove = menu.addItem(withTitle: String(localized: "menu.deleteRemote", defaultValue: "Delete from Server…"), action: #selector(deleteItem(_:)), keyEquivalent: "")
            remove.target = self
            remove.representedObject = entry
            remove.isEnabled = transferName == nil
        }
        return menu
    }

    @objc private func renameItem(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL, transferName == nil else { return }
        promptForName(in: url.deletingLastPathComponent(), renaming: url)
    }

    func renameRemote(_ url: URL, to destination: URL) {
        transfer(String(localized: "Rename") + " · " + url.lastPathComponent) { client, _ in
            try client.rename(url.path, to: destination.path)
            return destination
        }
    }

    @objc private func deleteItem(_ sender: NSMenuItem) {
        if let entry = sender.representedObject as? ExplorerEntry { confirmRemoteDelete(entry) }
    }

    private func confirmRemoteDelete(_ entry: ExplorerEntry) {
        guard let url = entry.url, let remote, transferName == nil, let window = view.window,
              window.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = entry.isFolder ? String(localized: "Permanently delete this folder and its contents?")
                                           : String(localized: "Permanently delete this item?")
        alert.informativeText = remote.session.profile.address + "\n" + url.path
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.addButton(withTitle: String(localized: "Delete from Server")).hasDestructiveAction = true
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertSecondButtonReturn, let self, self.remote === remote else { return }
            self.transfer("− " + entry.name) { client, _ in
                try client.remove(url.path, recursively: entry.isFolder)
                return nil
            }
        }
    }

    @objc private func downloadItem(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { downloadFile(url) }
    }

    @objc private func uploadItem(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { uploadFile(into: url) }
    }

    @objc private func uploadSelected() {
        guard let root = root?.url else { return }
        let entry = outline.selectedRow < 0 ? nil : outline.item(atRow: outline.selectedRow) as? ExplorerEntry
        let directory = entry?.isFolder == true ? entry?.url : entry?.url?.deletingLastPathComponent()
        uploadFile(into: directory ?? root)
    }

    private func downloadFile(_ url: URL) {
        guard transferName == nil, let window = view.window else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = url.lastPathComponent
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let target = panel.url else { return }
            self?.transferFile(.download, local: target, remoteFile: url)
        }
    }

    private func uploadFile(into directory: URL) {
        guard transferName == nil, let window = view.window else { return }
        let panel = NSOpenPanel()
        panel.prompt = String(localized: "Upload")
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let source = panel.url else { return }
            self?.transferFile(.upload, local: source, remoteFile: directory.appendingPathComponent(source.lastPathComponent, isDirectory: false))
        }
    }

    func transferFile(_ direction: SFTPTransferStatus.Direction, local: URL, remoteFile: URL) {
        guard let profile = remote?.session.profile else { return }
        let host = profile.address + (profile.port.map { ":" + String($0) } ?? "")
        let status = SFTPTransferStatus(direction: direction, localFile: local, remoteFile: remoteFile, host: host)
        switch direction {
        case .upload:
            transfer("↑ " + status.name, status: status) { client, progress in
                try client.upload(local, into: remoteFile.deletingLastPathComponent().path, progress: progress)
                return remoteFile
            }
        case .download:
            let replacing = FileManager.default.fileExists(atPath: local.path)
            transfer("↓ " + status.name, status: status) { client, progress in
                try client.download(remoteFile.path, to: local, replacing: replacing, progress: progress)
                return nil
            }
        }
    }

    private func transfer(_ title: String, status: SFTPTransferStatus? = nil,
                          operation: @escaping (SFTPClient, SFTPClient.ProgressHandler) throws -> URL?) {
        guard transferName == nil, let remote else { return }
        dismissTransfer?.cancel()
        onTransferUpdate?(status)
        transferName = title
        heading.stringValue = title
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var latest = status
            var lastUpdate = -Double.infinity
            let result = Result {
                try remote.run { client in
                    try operation(client) { bytes, total in
                        latest?.bytes = bytes
                        latest?.total = total
                        let now = ProcessInfo.processInfo.systemUptime
                        guard now - lastUpdate >= 0.10, let snapshot = latest else { return }
                        lastUpdate = now
                        DispatchQueue.main.async { [weak self] in
                            if let self, self.remote === remote { self.onTransferUpdate?(snapshot) }
                        }
                    }
                }
            }
            let last = latest
            DispatchQueue.main.async {
                if case .success = result, let last, last.direction == .download {
                    NotificationCenter.default.post(name: ExplorerClipboard.didChangeFiles, object: last.localFile)
                }
                guard let self, self.remote === remote else { return }
                self.transferName = nil
                if case .success(let file?) = result { self.revealOnRefresh(file) }
                if var last {
                    switch result {
                    case .success:
                        last.phase = .completed
                        last.total = last.bytes
                    case .failure: last.phase = .failed
                    }
                    self.onTransferUpdate?(last)
                    let hide = DispatchWorkItem { [weak self] in self?.onTransferUpdate?(nil) }
                    self.dismissTransfer = hide
                    DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: hide)
                }
                self.refreshTree()
                if case .failure(let error) = result, let window = self.view.window, window.isVisible {
                    NSAlert(error: error).beginSheetModal(for: window)
                }
            }
        }
    }
}
