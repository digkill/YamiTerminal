import AppKit
import SwiftTerm

enum ApplicationMenu {
    @MainActor static func make(delegate: AppDelegate) -> NSMenu {
        let bar = NSMenu()
        func menu(_ title: String) -> NSMenu {
            let item = bar.addItem(withTitle: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            item.submenu = menu
            return menu
        }

        let app = menu("Yami Terminal")
        app.addItem(withTitle: String(localized: "About Yami Terminal"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(withTitle: String(localized: "Check for Updates…"), action: #selector(UpdateChecker.checkForUpdates(_:)), keyEquivalent: "").target = delegate.updateChecker
        let support = app.addItem(withTitle: String(localized: "Support the Project…"), action: #selector(AppDelegate.showProjectSupport(_:)), keyEquivalent: "")
        support.target = delegate
        support.image = NSImage(systemSymbolName: "heart", accessibilityDescription: nil)
        app.addItem(.separator())
        app.addItem(withTitle: String(localized: "menu.settings", defaultValue: "Settings…"), action: #selector(AppDelegate.showSettings(_:)), keyEquivalent: ",").target = delegate
        let language = InterfaceLanguage.menu(target: delegate)
        app.addItem(withTitle: language.title, action: nil, keyEquivalent: "").submenu = language
        app.addItem(.separator())
        app.addItem(withTitle: String(localized: "Hide Yami Terminal"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: String(localized: "Quit Yami Terminal"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let file = menu(String(localized: "Shell"))
        file.addItem(withTitle: String(localized: "New Window"), action: #selector(AppDelegate.newWindow(_:)), keyEquivalent: "n").target = delegate
        file.addItem(withTitle: String(localized: "New Tab"), action: #selector(AppDelegate.newTab(_:)), keyEquivalent: "t").target = delegate
        let ssh = file.addItem(withTitle: String(localized: "New SSH Tab…"), action: #selector(AppDelegate.newSSHTab(_:)), keyEquivalent: "t")
        ssh.keyEquivalentModifierMask = [.command, .shift]
        ssh.target = delegate
        let chooser = file.addItem(withTitle: String(localized: "Choose Tab Type…"), action: #selector(AppDelegate.chooseTabType(_:)), keyEquivalent: "t")
        chooser.keyEquivalentModifierMask = [.command, .option]
        chooser.target = delegate
        file.addItem(.separator())
        let finder = file.addItem(withTitle: String(localized: "Open in Finder"), action: #selector(TerminalPaneController.openDirectoryInFinder(_:)), keyEquivalent: "o")
        finder.keyEquivalentModifierMask = [.command, .shift]
        file.addItem(.separator())
        file.addItem(withTitle: String(localized: "Close"), action: #selector(AppDelegate.closeSelection(_:)), keyEquivalent: "w").target = delegate

        let workspaces = menu(String(localized: "Workspaces"))
        delegate.workspaceMenu = workspaces
        workspaces.delegate = delegate
        delegate.populateWorkspaces(workspaces)

        let profiles = menu("SSH")
        profiles.delegate = delegate
        delegate.menuNeedsUpdate(profiles)

        let edit = menu(String(localized: "Edit"))
        edit.addItem(withTitle: String(localized: "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: String(localized: "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: String(localized: "Select All"), action: #selector(NSResponder.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        let find = edit.addItem(withTitle: String(localized: "menu.find", defaultValue: "Find…"), action: #selector(TerminalView.performFindPanelAction(_:)), keyEquivalent: "f")
        find.tag = Int(NSFindPanelAction.showFindPanel.rawValue)
        edit.addItem(withTitle: String(localized: "Clear Scrollback"), action: #selector(TerminalPaneController.clearHistory(_:)), keyEquivalent: "k")

        let view = menu(String(localized: "View"))
        let palette = view.addItem(withTitle: String(localized: "Command Palette"), action: #selector(TerminalWindowController.showCommandPalette(_:)), keyEquivalent: "p")
        palette.keyEquivalentModifierMask = [.command, .shift]
        view.addItem(.separator())
        view.addItem(withTitle: String(localized: "Split Side by Side"), action: #selector(TerminalWindowController.splitSideBySide(_:)), keyEquivalent: "d")
        let topBottom = view.addItem(withTitle: String(localized: "Split Top and Bottom"), action: #selector(TerminalWindowController.splitTopAndBottom(_:)), keyEquivalent: "d")
        topBottom.keyEquivalentModifierMask = [.command, .shift]
        let switchPane = view.addItem(withTitle: String(localized: "Switch Pane"), action: #selector(TerminalWindowController.switchPane(_:)), keyEquivalent: "]")
        switchPane.keyEquivalentModifierMask = [.command, .option]
        view.addItem(.separator())
        view.addItem(withTitle: String(localized: "Show File Explorer"), action: #selector(TerminalPaneController.toggleExplorer(_:)), keyEquivalent: "b")
        view.addItem(.separator())
        view.addItem(withTitle: String(localized: "Increase Font Size"), action: #selector(TerminalPaneController.zoomIn(_:)), keyEquivalent: "+")
        let alsoZoom = view.addItem(withTitle: String(localized: "Increase Font Size"), action: #selector(TerminalPaneController.zoomIn(_:)), keyEquivalent: "=")
        alsoZoom.isHidden = true
        alsoZoom.allowsKeyEquivalentWhenHidden = true
        view.addItem(withTitle: String(localized: "Decrease Font Size"), action: #selector(TerminalPaneController.zoomOut(_:)), keyEquivalent: "-")
        view.addItem(withTitle: String(localized: "Default Font Size"), action: #selector(TerminalPaneController.resetZoom(_:)), keyEquivalent: "0")
        view.addItem(.separator())
        let full = view.addItem(withTitle: String(localized: "Full Screen"), action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        full.keyEquivalentModifierMask = [.command, .control]

        let window = menu(String(localized: "Window"))
        window.addItem(withTitle: String(localized: "Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        let next = window.addItem(withTitle: String(localized: "Next Tab"), action: #selector(NSWindow.selectNextTab(_:)), keyEquivalent: "\t")
        next.keyEquivalentModifierMask = .control
        let previous = window.addItem(withTitle: String(localized: "Previous Tab"), action: #selector(NSWindow.selectPreviousTab(_:)), keyEquivalent: "\t")
        previous.keyEquivalentModifierMask = [.control, .shift]
        NSApp.windowsMenu = window
        return bar
    }
}
