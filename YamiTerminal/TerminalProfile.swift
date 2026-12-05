import AppKit
import SwiftTerm

enum TerminalProfile {
    static let columns = 80
    static let rows = 24
    static let inset: CGFloat = 5
    static let scrollback = 10_000
}

final class ShellView: LocalProcessTerminalView {
    var onShellOutput: (() -> Void)?
    var onTerminalInput: (() -> Void)?

    var localLinkDirectory: (() -> URL?)?
    private var reservedCommandClick = false

    var fileDropShell: String?

    private func droppedArguments(_ sender: NSDraggingInfo) -> String? {
        guard process.running, sender.draggingSourceOperationMask.contains(.copy),
              let items = sender.draggingPasteboard.pasteboardItems, !items.isEmpty else { return nil }
        var arguments: [String] = []
        for item in items {
            let path: String
            if let explorerPath = item.string(forType: FolderExplorer.itemType) {
                path = explorerPath
            } else if let value = item.string(forType: .fileURL),
                      let url = URL(string: value), url.isFileURL,
                      let fileURL = (url as NSURL).filePathURL {
                path = fileURL.path
            } else { return nil }
            guard let argument = ShellSession.droppedPathArgument(path, shell: fileDropShell) else { return nil }
            arguments.append(argument)
        }
        return arguments.joined(separator: " ") + " "
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedArguments(sender) == nil ? [] : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let text = droppedArguments(sender) else { return false }
        window?.makeFirstResponder(self)
        var bytes = Array(text.utf8)
        if getTerminal().bracketedPasteMode {
            bytes = EscapeSequences.bracketedPasteStart + bytes + EscapeSequences.bracketedPasteEnd
        }
        send(data: bytes[...])
        return true
    }

    override func mouseDown(with event: NSEvent) {
        // A Command-click belongs to the terminal even when the TUI requests mouse events.
        if allowMouseReporting && event.modifierFlags.contains(.command) {
            reservedCommandClick = true
            allowMouseReporting = false
        }
        super.mouseDown(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            if reservedCommandClick {
                allowMouseReporting = true
                reservedCommandClick = false
            }
        }
        super.mouseUp(with: event)
    }

    override func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        let url = URL(string: link)
        if let url, let scheme = url.scheme?.lowercased(), !url.isFileURL {
            if ["https", "http", "mailto"].contains(scheme) {
                NSWorkspace.shared.open(url)
                return
            }
            // Bare source locations such as README.md:12 also parse as URL schemes.
            if link.contains("://") || link.range(of: #":[0-9]+(?::[0-9]+)?$"#, options: .regularExpression) == nil {
                if reservedCommandClick { NSWorkspace.shared.open(url) }
                return
            }
        }
        guard let directory = localLinkDirectory?() else { return }
        let path: String
        if let url, url.isFileURL {
            guard [nil, "", "localhost", ProcessInfo.processInfo.hostName.lowercased()].contains(url.host?.lowercased()) else { return }
            path = url.path
        } else {
            path = (link as NSString).expandingTildeInPath
        }
        var file = URL(fileURLWithPath: path, relativeTo: directory).standardizedFileURL
        if !FileManager.default.fileExists(atPath: file.path),
           let location = path.range(of: #":[0-9]+(?::[0-9]+)?$"#, options: .regularExpression) {
            file = URL(fileURLWithPath: String(path[..<location.lowerBound]), relativeTo: directory).standardizedFileURL
        }
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        if file.pathExtension.lowercased() == "app" ||
            (!file.hasDirectoryPath && FileManager.default.isExecutableFile(atPath: file.path)) {
            NSWorkspace.shared.activateFileViewerSelecting([file])
        } else {
            NSWorkspace.shared.open(file)
        }
    }

    override func send(source: TerminalView, data: ArraySlice<UInt8>) {
        onTerminalInput?()
        super.send(source: source, data: data)
    }

    // SwiftTerm 1.20 builds its find bar in code with English control labels.
    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        guard subview is NSVisualEffectView,
              let stack = subview.subviews.compactMap({ $0 as? NSStackView }).first,
              let field = stack.arrangedSubviews.compactMap({ $0 as? NSSearchField }).first else { return }
        field.placeholderString = String(localized: "Find")
        field.setAccessibilityLabel(String(localized: "Find"))
        for button in stack.arrangedSubviews.compactMap({ $0 as? NSButton }) {
            guard let key = button.toolTip else { continue }
            let label = Bundle.main.localizedString(forKey: key, value: key, table: nil)
            button.toolTip = label
            button.setAccessibilityLabel(label)
            if key == "Whole Word" { button.title = String(localized: "Word") }
        }
    }

    override func dataReceived(slice: ArraySlice<UInt8>) {
        super.dataReceived(slice: slice)
        let mode: LinkHighlightMode = getTerminal().mouseMode == .off ? .hover : .hoverWithModifier
        if linkHighlightMode != mode { linkHighlightMode = mode }
        onShellOutput?()
        keywordOverlay.needsDisplay = true
        (superview as? ShellViewport)?.refreshDecorations()
    }

    private var appliedTheme: TerminalTheme?

    private let keywordOverlay = KeywordOverlay()
    private(set) var preferences = AppearancePreferences()
    private var keywords = KeywordHighlights(ThemeSettings().keywords)
    private var highlightColor = NSColor.controlAccentColor
    var paintsWindowBackground = true

    func apply(_ newPreferences: AppearancePreferences, zoom: Int = 0) {
        if keywordOverlay.superview == nil {
            keywordOverlay.wantsLayer = true
            keywordOverlay.frame = bounds
            keywordOverlay.autoresizingMask = [.width, .height]
            keywordOverlay.setAccessibilityElement(false)
            addSubview(keywordOverlay, positioned: .below, relativeTo: nil)
        }
        if newPreferences.profile.keywords != preferences.profile.keywords {
            keywords = KeywordHighlights(newPreferences.profile.keywords)
        }
        if newPreferences.theme != appliedTheme {
            let colors = newPreferences.theme.ansiColors?.map { rgb in
                SwiftTerm.Color(red8: UInt16((rgb >> 16) & 255), green8: UInt16((rgb >> 8) & 255), blue8: UInt16(rgb & 255))
            }
            installColors(colors ?? SwiftTerm.Color.terminalAppColors)
            appliedTheme = newPreferences.theme
        }
        preferences = newPreferences
        let selectedFont = preferences.font(zoom: zoom)
        if font != selectedFont { font = selectedFont }
        (superview as? ShellViewport)?.updateDecorations()
        updateColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let colors = preferences.colors(dark: dark)
        if nativeBackgroundColor != colors.background { nativeBackgroundColor = colors.background }
        if nativeForegroundColor != colors.foreground { nativeForegroundColor = colors.foreground }
        caretColor = colors.foreground.withAlphaComponent(0.75)
        caretTextColor = colors.background
        highlightColor = colors.highlight
        if paintsWindowBackground { window?.backgroundColor = colors.background }
        keywordOverlay.needsDisplay = true
        (superview as? ShellViewport)?.refreshDecorations()
        needsDisplay = true
    }

    override func scrolled(source: TerminalView, position: Double) {
        super.scrolled(source: source, position: position)
        keywordOverlay.needsDisplay = true
        (superview as? ShellViewport)?.refreshDecorations()
    }

    override func rangeChanged(source: TerminalView, startY: Int, endY: Int) {
        super.rangeChanged(source: source, startY: startY, endY: endY)
        keywordOverlay.needsDisplay = true
        (superview as? ShellViewport)?.refreshDecorations()
    }

    override func selectionChanged(source: Terminal) {
        super.selectionChanged(source: source)
        keywordOverlay.needsDisplay = true
        (superview as? ShellViewport)?.refreshDecorations()
    }

    fileprivate func drawHighlights(_ dirtyRect: NSRect) {
        let terminal = getTerminal()
        guard preferences.profile.highlightEnabled,
              let metrics = cellSizeInPixels(source: terminal), metrics.width > 0, metrics.height > 0 else { return }
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1
        let width = CGFloat(metrics.width) / scale
        let height = CGFloat(metrics.height) / scale
        let first = max(0, Int(floor((bounds.maxY - dirtyRect.maxY) / height)))
        let last = min(terminal.rows - 1, Int(floor((bounds.maxY - dirtyRect.minY) / height)))
        guard first <= last else { return }

        if preferences.theme == .mocha {
            guard !selectionActive, !isUsingMetalRenderer, let context = NSGraphicsContext.current?.cgContext else { return }
            var spans: [(CGRect, NSColor)] = []
            keywords.syntax(in: terminal, rows: first...last) { row, columns, ink in
                let rect = CGRect(x: CGFloat(columns.lowerBound) * width, y: bounds.maxY - CGFloat(row + 1) * height,
                                  width: CGFloat(columns.count) * width, height: height)
                spans.append((rect, ink.color(keyword: highlightColor)))
            }
            guard !spans.isEmpty else { return }

            // SwiftTerm draws default-background glyphs onto a transparent surface.
            // Use their actual alpha as the mask, including font fallback and CJK glyphs.
            context.saveGState()
            context.addRects(spans.map { $0.0 })
            context.clip()
            context.setFillColor(nativeBackgroundColor.cgColor)
            context.fill(dirtyRect)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            draw(dirtyRect)
            context.setBlendMode(.sourceIn)
            for (rect, color) in spans {
                context.saveGState()
                context.clip(to: rect)
                context.setFillColor(color.cgColor)
                context.fill(rect)
                context.restoreGState()
            }
            context.endTransparencyLayer()
            context.restoreGState()
            return
        }

        let tint = highlightColor.withAlphaComponent(0.20)
        keywords.matches(in: terminal, rows: first...last) { row, span in
            let rect = NSRect(x: CGFloat(span.lowerBound) * width, y: bounds.maxY - CGFloat(row + 1) * height,
                              width: CGFloat(span.count) * width, height: height)
            tint.setFill()
            rect.fill(using: .sourceOver)
            self.highlightColor.setFill()
            NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: 1).fill(using: .sourceOver)
        }
    }
}

private final class KeywordOverlay: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        (superview as? ShellView)?.drawHighlights(dirtyRect)
    }
}
