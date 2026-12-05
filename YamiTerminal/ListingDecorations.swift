import AppKit
import SwiftTerm

/// Terminal output has no file metadata. Recognize names in plain columns and the name field of ls -l.
enum ListingDecorations {
    enum Kind: Equatable { case folder, file(String) }
    struct Entry {
        let kind: Kind
        let range: NSRange
        var iconInGutter = false
    }

    private static let folders: Set<String> = [
        "Desktop", "Documents", "Downloads", "Library", "Applications", "Pictures", "Music",
        "Movies", "Public", "Sites", "Users", "System", "Volumes", "Projects", "Developer",
        "bin", "sbin", "etc", "usr", "var", "opt", "tmp", "home", "dev", "lib", "lib64",
        "boot", "media", "mnt", "proc", "root", "run", "srv", "sys", "private", "cores",
        "src", "test", "tests", "docs", "build", "dist", "node_modules", ".git", ".config", ".ssh"
    ]
    private static let longListing = try! NSRegularExpression(pattern:
        #"^\s*([bcdlps-])[rwxStTs-]{9}[+@.]?\s+\d+\s+\S+\s+\S+\s+\S+\s+(?:\d{4}-\d\d-\d\d\s+\S+|\S+\s+\S+\s+\S+)\s+(.+)$"#)
    private static let columns = try! NSRegularExpression(pattern: #"\S+(?: \S+)*"#)
    private static let words = try! NSRegularExpression(pattern: #"\S+"#)

    static func entries(in text: String) -> [Entry] {
        let source = text as NSString
        let all = NSRange(location: 0, length: source.length)
        func entry(_ range: NSRange, type: String? = nil) -> Entry? {
            var name = source.substring(with: range)
            if let quote = name.first, (quote == "\"" || quote == "'"), name.count >= 2, name.last == quote {
                name = String(name.dropFirst().dropLast())
            }
            guard !name.contains("://"), !name.contains("=") else { return nil }
            let isFolder = type == "d" || name.hasSuffix("/")
            if isFolder && name.hasSuffix("/") { name.removeLast() }
            if !isFolder, let last = name.last, "*@|".contains(last) { name.removeLast() }
            guard let component = name.split(separator: "/").last else { return nil }
            if (isFolder || type == nil), folders.contains(String(component)) { return Entry(kind: .folder, range: range) }
            guard !isFolder else { return nil }
            if type == "-" || FileIcons.shared?.hasKnownIcon(for: String(component)) == true {
                return Entry(kind: .file(String(component)), range: range)
            }
            let ext = (String(component) as NSString).pathExtension
            guard ext.contains(where: \.isLetter), ext.allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
            return Entry(kind: .file(String(component)), range: range)
        }
        if let match = longListing.firstMatch(in: text, range: all) {
            var range = match.range(at: 2)
            let type = source.substring(with: match.range(at: 1))
            if type == "l" {
                let arrow = source.range(of: " -> ", options: [], range: range)
                if arrow.location != NSNotFound { range.length = arrow.location - range.location }
            }
            guard var item = entry(range, type: type) else { return [] }
            item.iconInGutter = true
            return [item]
        }

        let fields = columns.matches(in: text, range: all)
        return fields.flatMap { field -> [Entry] in
            let parts = words.matches(in: text, range: field.range)
            if parts.count > 1 {
                let individual = parts.compactMap { entry($0.range) }
                if individual.count == parts.count { return individual }
                // Keep a multi-word filename together. Split mixed entries at shell prompts
                // and when another recognizable name precedes the final word.
                let prompt = parts.contains { ["%", "$", "#", "❯", "➜", ">"].contains(source.substring(with: $0.range)) }
                if prompt || individual.contains(where: { $0.range != parts.last?.range }) { return individual }
            }
            return entry(field.range).map { [$0] } ?? []
        }
    }

    /// Map UTF-16 ranges back to terminal cells, including wide glyphs and soft wraps.
    static func visible(in terminal: Terminal, rows: ClosedRange<Int>, visit: (Kind, Int, Range<Int>, Int?) -> Void) {
        let cols = terminal.cols
        let top = terminal.getTopVisibleRow()
        let visible = (top + rows.lowerBound)...(top + rows.upperBound)
        let limit = max(1, 8192 / max(1, cols))
        var row = visible.lowerBound
        while row > max(0, visible.lowerBound - limit), terminal.bufferLine(atRow: row)?.isWrapped == true { row -= 1 }
        while row <= visible.upperBound {
            let start = row
            var text = ""
            var positions: [Int] = []
            var end = 0
            var complete = terminal.bufferLine(atRow: row)?.isWrapped == false
            repeat {
                guard let line = terminal.bufferLine(atRow: row) else { return }
                if row - start >= limit { complete = false }
                if complete {
                    let length = min(cols, line.getTrimmedLength())
                    var col = 0
                    while col < length {
                        let cell = line[col]
                        if cell.attribute.style.contains(.invisible) { complete = false; break }
                        let ch = terminal.getCharacter(for: cell)
                        let value = ch == "\0" ? " " : String(ch)
                        text += value
                        positions.append(contentsOf: repeatElement(row * cols + col, count: value.utf16.count))
                        col += max(1, Int(cell.width))
                    }
                    end = row * cols + length
                }
                row += 1
            } while row <= visible.upperBound + limit && terminal.bufferLine(atRow: row)?.isWrapped == true
            guard complete, !positions.isEmpty else { continue }
            positions.append(end)
            for entry in entries(in: text) {
                let first = positions[entry.range.location], last = positions[NSMaxRange(entry.range)]
                let lo = max(visible.lowerBound, first / cols), hi = min(visible.upperBound, (last - 1) / cols)
                guard lo <= hi else { continue }
                for r in lo...hi {
                    let origin = r * cols
                    let columns = max(0, first - origin)..<min(cols, last - origin)
                    let iconColumn = entry.iconInGutter ? 0 : columns.lowerBound
                    visit(entry.kind, r - top, columns, r == first / cols ? iconColumn : nil)
                }
            }
        }
    }
}

/// Reserve space outside column zero for icons. SwiftTerm continues to own the text grid and mouse input.
final class ShellViewport: NSView {
    private(set) var shell: ShellView
    private let overlay = ListingOverlay()
    private let inset: CGFloat
    private var gutter: CGFloat = 0

    init(frame: NSRect, shell: ShellView, inset: CGFloat) {
        self.shell = shell
        self.inset = inset
        super.init(frame: frame)
        addSubview(shell)
        overlay.wantsLayer = true
        overlay.setAccessibilityElement(false)
        addSubview(overlay)
        updateDecorations()
        arrangeSubviews()
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:shell:inset:)") }

    func replaceShell(with newShell: ShellView) {
        replaceSubview(shell, with: newShell)
        shell = newShell
        updateDecorations()
        needsLayout = true
    }

    func updateDecorations() {
        let settings = shell.preferences
        let nextGutter = settings.showFileIcons ? ceil(shell.font.pointSize) + 3 : 0
        if nextGutter != gutter { gutter = nextGutter; needsLayout = true }
        overlay.isHidden = !settings.showFileIcons && !settings.highlightFolders
        refreshDecorations()
    }

    func refreshDecorations() {
        if !overlay.isHidden { overlay.needsDisplay = true }
    }

    override func layout() {
        super.layout()
        arrangeSubviews()
    }

    private func arrangeSubviews() {
        let area = bounds.insetBy(dx: inset, dy: inset)
        let frame = NSRect(x: area.minX + gutter, y: area.minY, width: max(0, area.width - gutter), height: max(0, area.height))
        if shell.frame != frame { shell.frame = frame }
        overlay.frame = bounds
        refreshDecorations()
    }
}

private final class ListingOverlay: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let shell = (superview as? ShellViewport)?.shell, !shell.selectionActive else { return }
        let terminal = shell.getTerminal()
        guard !terminal.isCurrentBufferAlternate, !terminal.synchronizedOutputActive, terminal.cols > 0,
              let metrics = shell.cellSizeInPixels(source: terminal), metrics.width > 0, metrics.height > 0 else { return }
        let scale = window?.backingScaleFactor ?? 1
        let w = CGFloat(metrics.width) / scale, h = CGFloat(metrics.height) / scale
        let grid = shell.frame
        let first = max(0, Int(floor((grid.maxY - dirtyRect.maxY) / h)))
        let last = min(terminal.rows - 1, Int(floor((grid.maxY - dirtyRect.minY) / h)))
        guard first <= last else { return }
        let prefs = shell.preferences
        let appearance = shell.nativeBackgroundColor.matchingAppearance ?? effectiveAppearance
        appearance.performAsCurrentDrawingAppearance {
            ListingDecorations.visible(in: terminal, rows: first...last) { kind, row, cols, iconColumn in
                let x = grid.minX + CGFloat(cols.lowerBound) * w
                let y = grid.maxY - CGFloat(row + 1) * h
                switch kind {
                case .folder where prefs.highlightFolders:
                    let rect = NSRect(x: x, y: y, width: CGFloat(cols.count) * w, height: h)
                    NSColor.systemTeal.withAlphaComponent(0.20).setFill()
                    rect.fill(using: .sourceOver)
                    NSColor.systemTeal.setFill()
                    NSRect(x: x, y: y, width: rect.width, height: 1).fill()
                case .file(let name) where prefs.showFileIcons:
                    guard let column = iconColumn, let icon = FileIcons.shared?.icon(for: name),
                          let line = terminal.bufferLine(atRow: terminal.getTopVisibleRow() + row) else { return }
                    let anchor = grid.minX + CGFloat(column) * w
                    var previous = column
                    while previous > 0 && column - previous < 3 {
                        let cell = line[previous - 1]
                        let ch = terminal.getCharacter(for: cell)
                        guard cell.width == 1, ch == " " || ch == "\0" else { break }
                        previous -= 1
                    }
                    let room = previous == 0 ? anchor : CGFloat(column - previous) * w
                    let size = min(h - 2, room - 1)
                    if size > 1 { icon.draw(in: NSRect(x: anchor - size - 1, y: y + (h - size) / 2, width: size, height: size)) }
                default: break
                }
            }
        }
    }
}
