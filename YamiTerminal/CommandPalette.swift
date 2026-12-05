import AppKit

/// Keep the original menu item so tags, SSH profile IDs and responder-chain actions survive selection.
struct PaletteCommand {
    let item: NSMenuItem
    let group: String
    let shortcut: String

    static func available(in mainMenu: NSMenu) -> [Self] {
        var commands: [Self] = []
        func collect(_ menu: NSMenu, path: [String]) {
            // Refresh saved profiles and workspaces before collecting their menu items.
            if let delegate = menu.delegate as? AppDelegate { delegate.menuNeedsUpdate(menu) }
            menu.update()
            for item in menu.items where !item.isHidden && !item.isSeparatorItem {
                if let submenu = item.submenu {
                    collect(submenu, path: path + [item.title])
                    continue
                }
                guard let action = item.action, item.isEnabled, !item.title.isEmpty,
                      action != #selector(TerminalWindowController.showCommandPalette(_:)) else { continue }
                if action == #selector(AppDelegate.newSSHTab(_:)), commands.contains(where: { $0.item.action == action }) { continue }
                commands.append(Self(item: item, group: path.joined(separator: " › "), shortcut: shortcut(for: item)))
            }
        }
        // Start with Shell commands. The application menu also participates in search.
        for root in Array(mainMenu.items.dropFirst()) + Array(mainMenu.items.prefix(1)) {
            if let submenu = root.submenu, !root.isHidden { collect(submenu, path: [root.title]) }
        }
        return commands
    }

    private static func shortcut(for item: NSMenuItem) -> String {
        guard !item.keyEquivalent.isEmpty else { return "" }
        let symbols: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        let modifiers = symbols.filter { item.keyEquivalentModifierMask.contains($0.0) }.map(\.1).joined()
        return modifiers + (item.keyEquivalent == "\t" ? "⇥" : item.keyEquivalent.uppercased())
    }

    func matches(_ terms: [Substring]) -> Bool {
        let text = [item.title, group, item.toolTip ?? ""].joined(separator: " ")
        return terms.allSatisfy {
            text.range(of: String($0), options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current) != nil
        }
    }

    func perform() {
        guard let action = item.action, let target = NSApp.target(forAction: action, to: item.target, from: item) else { return }
        if let validator = target as? NSMenuItemValidation {
            guard validator.validateMenuItem(item) else { return }
        } else if let validator = target as? NSUserInterfaceValidations, !validator.validateUserInterfaceItem(item) { return }
        NSApp.sendAction(action, to: target, from: item)
    }
}

private final class PaletteResultsTable: NSTableView {
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: sendAction(doubleAction, to: target) // Return and keypad Enter
        case 53:
            if let sheet = window { sheet.sheetParent?.endSheet(sheet) }
        default: super.keyDown(with: event)
        }
    }
}

final class CommandPalette: NSObject, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let sheet = NSPanel(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
    private let search = NSSearchField()
    private let table = PaletteResultsTable()
    private let empty = NSTextField(labelWithString: String(localized: "No matching commands"))
    private let commands: [PaletteCommand]
    private var results: [PaletteCommand] = []
    private var selection: PaletteCommand?

    init(commands: [PaletteCommand]) {
        self.commands = commands
        super.init()
        sheet.title = String(localized: "Command Palette")
        sheet.isReleasedWhenClosed = false
        search.placeholderString = String(localized: "Search commands…")
        search.setAccessibilityLabel(search.placeholderString)
        search.delegate = self
        table.setAccessibilityLabel(sheet.title)
        table.headerView = nil
        table.rowHeight = 28
        table.style = .inset
        table.allowsEmptySelection = false
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(acceptSelection)
        for id in ["title", "group", "shortcut"] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.width = id == "title" ? 280 : (id == "group" ? 135 : 65)
            column.minWidth = id == "title" ? 80 : 40
            column.resizingMask = id == "title" ? [.autoresizingMask] : []
            table.addTableColumn(column)
        }
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        empty.textColor = .secondaryLabelColor
        guard let content = sheet.contentView else { return }
        for view in [search, scroll, empty] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            search.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            search.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            search.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            scroll.topAnchor.constraint(equalTo: search.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -8),
            empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor)
        ])
        sheet.initialFirstResponder = search
        filter()
    }

    func present(in window: NSWindow) {
        let responder = window.firstResponder
        sheet.setContentSize(NSSize(width: min(550, max(320, window.frame.width - 24)),
                                    height: min(330, max(175, window.frame.height - 70))))
        window.beginSheet(sheet) { [self, weak window] _ in
            sheet.orderOut(nil)
            guard let window, window.isVisible else { return }
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(responder)
            selection?.perform()
        }
        sheet.makeFirstResponder(search)
    }

    func controlTextDidChange(_ notification: Notification) { filter() }

    private func filter() {
        let terms = search.stringValue.split(whereSeparator: \.isWhitespace)
        results = commands.filter { $0.matches(terms) }
        empty.isHidden = !results.isEmpty
        table.reloadData()
        if !results.isEmpty { select(row: 0) }
    }

    private func select(row: Int) {
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        switch selector {
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)):
            let delta = selector == #selector(NSResponder.moveDown(_:)) ? 1 : -1
            if !results.isEmpty { select(row: min(results.count - 1, max(0, table.selectedRow + delta))) }
        case #selector(NSResponder.insertNewline(_:)): acceptSelection()
        case #selector(NSResponder.cancelOperation(_:)): sheet.sheetParent?.endSheet(sheet)
        default: return false
        }
        return true
    }

    @objc private func acceptSelection() {
        guard results.indices.contains(table.selectedRow) else { return }
        selection = results[table.selectedRow]
        sheet.sheetParent?.endSheet(sheet)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { results.count }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard let id = column?.identifier else { return nil }
        let label = tableView.makeView(withIdentifier: id, owner: self) as? NSTextField ?? NSTextField(labelWithString: "")
        label.identifier = id
        let result = results[row]
        switch id.rawValue {
        case "title": label.stringValue = result.item.title
        case "group": label.stringValue = result.group
        default: label.stringValue = result.shortcut
        }
        label.lineBreakMode = .byTruncatingTail
        label.textColor = id.rawValue == "title" ? .labelColor : .secondaryLabelColor
        label.toolTip = label.stringValue
        return label
    }
}
