import AppKit
import CoreText

/// The Seti outlines stay vector-based at all display scales. Only the tint changes with appearance.
final class FileIcons {
    struct Icon {
        let image: NSImage
        let tint: NSColor
    }

    private struct Definition: Decodable {
        let character: UInt16
        let dark: UInt32?
        let light: UInt32?
    }

    private struct Associations: Decodable {
        let file: String
        let fileNames: [String: String]
        let fileExtensions: [String: String]
        let icons: [String: Definition]

        func identifier(for name: String) -> String {
            let name = name.lowercased()
            if let exact = fileNames[name] { return exact }
            var suffix = name[...]
            while let dot = suffix.firstIndex(of: ".") {
                suffix = suffix.suffix(from: suffix.index(after: dot))
                if let id = fileExtensions[String(suffix)] { return id }
            }
            return file
        }
    }

    static let shared = FileIcons()
    private let associations: Associations
    private let font: CTFont
    private var cache: [String: Icon] = [:]

    private init?() {
        guard let map = Bundle.main.url(forResource: "associations", withExtension: "json", subdirectory: "Seti"),
              let data = try? Data(contentsOf: map),
              let associations = try? JSONDecoder().decode(Associations.self, from: data),
              let url = Bundle.main.url(forResource: "seti", withExtension: "ttf", subdirectory: "Seti"),
              let provider = CGDataProvider(url: url as CFURL), let face = CGFont(provider) else { return nil }
        self.associations = associations
        font = CTFontCreateWithGraphicsFont(face, 16, nil, nil)
    }

    func icon(for name: String) -> Icon? {
        let id = associations.identifier(for: name)
        if let icon = cache[id] { return icon }
        guard let definition = associations.icons[id] else { return nil }
        var character = definition.character
        var glyph: CGGlyph = 0
        guard CTFontGetGlyphsForCharacters(font, &character, &glyph, 1),
              let path = CTFontCreatePathForGlyph(font, glyph, nil) else { return nil }
        let bounds = path.boundingBoxOfPath
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let scale = min((rect.width - 1) / bounds.width, (rect.height - 1) / bounds.height)
            context.saveGState()
            context.translateBy(x: rect.midX, y: rect.midY)
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -bounds.midX, y: -bounds.midY)
            context.setFillColor(NSColor.black.cgColor)
            context.addPath(path)
            context.fillPath()
            context.restoreGState()
            return true
        }
        image.isTemplate = true
        let tint = NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return (dark ? definition.dark : definition.light).map(NSColor.init(rgb:)) ?? .labelColor
        }
        let icon = Icon(image: image, tint: tint)
        cache[id] = icon
        return icon
    }
}
