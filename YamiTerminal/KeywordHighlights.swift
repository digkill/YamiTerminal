import AppKit
import SwiftTerm

/// Matches whole words in terminal cells, joining soft wraps and preserving wide-character columns.
struct KeywordHighlights {
    private let words: Set<String>
    private let longest: Int

    init(_ list: String) {
        words = Set(list.split(whereSeparator: { !Self.isWordCharacter($0) }).map(String.init))
        longest = words.map(\.count).max() ?? 0
    }

    private static func isWordCharacter(_ ch: Character) -> Bool {
        ch.isLetter || ch.isNumber || ch == "_"
    }

    func matches(in terminal: Terminal, rows: ClosedRange<Int>, visit: (Int, Range<Int>) -> Void) {
        guard longest > 0, !terminal.isCurrentBufferAlternate, !terminal.synchronizedOutputActive else { return }
        let columns = terminal.cols
        let top = terminal.getTopVisibleRow()
        let visible = (top + rows.lowerBound)...(top + rows.upperBound)
        // Inspect just enough context to disambiguate a word crossing the dirty rectangle.
        let context = 1 + 2 * longest / columns
        var first = visible.lowerBound
        while first > max(0, visible.lowerBound - context), terminal.bufferLine(atRow: first)?.isWrapped == true { first -= 1 }
        var last = visible.upperBound
        while last < visible.upperBound + context, terminal.bufferLine(atRow: last + 1)?.isWrapped == true { last += 1 }

        var word = ""
        var count = 0
        var start = 0
        var hidden = false
        func finish(at end: Int) {
            if count > 0, count <= longest, !hidden, words.contains(word) {
                let firstRow = max(visible.lowerBound, start / columns)
                let lastRow = min(visible.upperBound, (end - 1) / columns)
                if firstRow <= lastRow {
                    for row in firstRow...lastRow {
                        let origin = row * columns
                        visit(row - top, max(0, start - origin)..<min(columns, end - origin))
                    }
                }
            }
            word.removeAll(keepingCapacity: true)
            count = 0
            hidden = false
        }

        for row in first...last {
            guard let line = terminal.bufferLine(atRow: row) else { break }
            let origin = row * columns
            if !line.isWrapped { finish(at: origin) }
            var column = 0
            let length = min(columns, line.getTrimmedLength())
            while column < length {
                let cell = line[column]
                let ch = terminal.getCharacter(for: cell)
                if Self.isWordCharacter(ch) {
                    if count == 0 { start = origin + column }
                    count += 1
                    if count <= longest { word.append(ch) }
                    hidden = hidden || cell.attribute.style.contains(.invisible)
                } else {
                    finish(at: origin + column)
                }
                column += max(1, Int(cell.width))
            }
            if length < columns { finish(at: origin + length) }
        }
        finish(at: (last + 1) * columns)
    }
}

// Syntax colors are a display preference. The lexer only reads cells, so shell input,
// copied text and the program's own SGR attributes retain their original values.
extension KeywordHighlights {
    private static let shellTokens = try! NSRegularExpression(
        pattern: #"\\.|(?<![^\s;|&()])#.*|"(?:\\.|[^"\\])*"?|'[^']*'?|\$(?:\{[\p{L}_][\p{L}\p{N}_]*\}|[\p{L}_][\p{L}\p{N}_]*)|[\p{L}\p{M}\p{N}_]+"#
    )

    private func ink(for token: String) -> MochaInk? {
        switch token.first {
        case "#": return .comment
        case "'", "\"": return .string
        case "$": return .variable
        default:
            if token.allSatisfy(\.isNumber) { return .number }
            guard words.contains(token) else { return nil }
            switch token {
            case "ERROR": return .error
            case "WARN": return .warning
            default: return .keyword
            }
        }
    }

    func syntax(in terminal: Terminal, rows: ClosedRange<Int>, visit: (Int, Range<Int>, MochaInk) -> Void) {
        guard !terminal.isCurrentBufferAlternate, !terminal.synchronizedOutputActive else { return }
        let top = terminal.getTopVisibleRow()
        let columns = terminal.cols
        let visible = (top + rows.lowerBound)...(top + rows.upperBound)
        var row = visible.lowerBound
        // Recover the quote/comment state at the top of the viewport without walking
        // an unbounded scrollback if a program printed a single enormous line.
        let limit = max(1, 8192 / columns)
        while row > max(0, visible.lowerBound - limit), terminal.bufferLine(atRow: row)?.isWrapped == true { row -= 1 }
        var hasStart = terminal.bufferLine(atRow: row)?.isWrapped != true

        while row <= visible.upperBound {
            var text = ""
            var positions: [Int] = []
            var end = row * columns
            repeat {
                guard let line = terminal.bufferLine(atRow: row) else { return }
                if hasStart {
                    let length = min(columns, line.getTrimmedLength())
                    var col = 0
                    while col < length {
                        let cell = line[col]
                        let ch = terminal.getCharacter(for: cell)
                        let value = ch == "\0" ? " " : String(ch)
                        text += value
                        positions.append(contentsOf: repeatElement(row * columns + col, count: value.utf16.count))
                        col += max(1, Int(cell.width))
                    }
                    end = row * columns + length
                }
                row += 1
            } while row <= visible.upperBound + 1 + 2 * longest / columns && terminal.bufferLine(atRow: row)?.isWrapped == true

            hasStart = true
            guard !positions.isEmpty else { continue }
            positions.append(end)
            let source = text as NSString
            for match in Self.shellTokens.matches(in: text, range: NSRange(location: 0, length: source.length)) {
                let range = match.range
                guard let ink = self.ink(for: source.substring(with: range)) else { continue }
                let start = positions[range.location]
                let stop = positions[NSMaxRange(range)]
                guard start < stop else { continue }
                let first = max(visible.lowerBound, start / columns)
                let last = min(visible.upperBound, (stop - 1) / columns)
                guard first <= last else { continue }
                for index in first...last {
                    guard let line = terminal.bufferLine(atRow: index) else { continue }
                    let begin = max(0, start - index * columns)
                    let finish = min(columns, stop - index * columns, line.getTrimmedLength())
                    var run = begin
                    var col = begin
                    while col < finish {
                        let cell = line[col]
                        let width = max(1, Int(cell.width))
                        let attr = cell.attribute
                        if attr.fg != .defaultColor || attr.bg != .defaultColor || !attr.style.isEmpty || cell.hasPayload {
                            if run < col { visit(index - top, run..<col, ink) }
                            run = col + width
                        }
                        col += width
                    }
                    if run < finish { visit(index - top, run..<finish, ink) }
                }
            }
        }
    }
}
