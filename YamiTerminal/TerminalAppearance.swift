import AppKit
import Combine
import CoreText

enum TerminalTheme: String, Codable, CaseIterable {
    case mocha, ubuntu, system, paper, midnight, phosphor

    var title: String {
        switch self {
        case .mocha: "Catppuccin Mocha"
        case .ubuntu: "Ubuntu Terminal"
        case .system: String(localized: "Match macOS Appearance")
        case .paper: String(localized: "Paper")
        case .midnight: String(localized: "Midnight")
        case .phosphor: String(localized: "Phosphor")
        }
    }

    var defaultProfile: ThemeSettings {
        self == .ubuntu ? ThemeSettings(fontName: "UbuntuMono-Regular") : ThemeSettings()
    }

    var ansiColors: [UInt32]? {
        switch self {
        case .mocha: MochaInk.ansi
        case .ubuntu: [
            0x2e3436, 0xcc0000, 0x4e9a06, 0xc4a000, 0x3465a4, 0x75507b, 0x06989a, 0xd3d7cf,
            0x555753, 0xef2929, 0x8ae234, 0xfce94f, 0x729fcf, 0xad7fa8, 0x34e2e2, 0xeeeeec
        ]
        default: nil
        }
    }

    func palette(dark: Bool) -> (background: UInt32, foreground: UInt32, highlight: UInt32) {
        switch self {
        case .mocha: (0x1e1e2e, 0xcdd6f4, 0xcba6f7)
        case .ubuntu: (0x300a24, 0xeeeeec, 0xe9a47b)
        case .system: dark ? (0x141414, 0xffffff, 0x9cbcff) : (0xffffff, 0x000000, 0x3257ad)
        case .paper: (0xf6f2e8, 0x332f2a, 0xa04b27)
        case .midnight: (0x161b29, 0xd9e3f4, 0xb69cff)
        case .phosphor: (0x101c17, 0xc0edbc, 0xf7d67e)
        }
    }
}

enum MochaInk {
    case keyword, string, variable, number, comment, error, warning

    func color(keyword: NSColor) -> NSColor {
        switch self {
        case .keyword: keyword
        case .string: NSColor(rgb: 0xa6e3a1)
        case .variable: NSColor(rgb: 0xf5e0dc)
        case .number: NSColor(rgb: 0xfab387)
        case .comment: NSColor(rgb: 0x9399b2)
        case .error: NSColor(rgb: 0xf38ba8)
        case .warning: NSColor(rgb: 0xf9e2af)
        }
    }

    // The normal and bright ANSI slots from Catppuccin's official Alacritty port.
    static let ansi: [UInt32] = [
        0x45475a, 0xf38ba8, 0xa6e3a1, 0xf9e2af, 0x89b4fa, 0xf5c2e7, 0x94e2d5, 0xa6adc8,
        0x585b70, 0xf37799, 0x89d88b, 0xebd391, 0x74a8fc, 0xf2aede, 0x6bd7ca, 0xbac2de
    ]
}

struct ThemeSettings: Codable, Equatable {
    var fontName = "Menlo-Regular"
    var fontSize = 13
    var background: UInt32?
    var foreground: UInt32?
    var highlight: UInt32?
    var highlightEnabled = true
    var keywords = "if then else elif fi for in do done while case esac function return ERROR WARN"
}

struct AppearancePreferences: Codable, Equatable {
    var theme = TerminalTheme.mocha
    private var profiles: [String: ThemeSettings] = [:]

    var highlightFolders = false
    var showFileIcons = false

    init() {}

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        theme = try values.decode(TerminalTheme.self, forKey: .theme)
        profiles = try values.decode([String: ThemeSettings].self, forKey: .profiles)
        highlightFolders = try values.decodeIfPresent(Bool.self, forKey: .highlightFolders) ?? false
        showFileIcons = try values.decodeIfPresent(Bool.self, forKey: .showFileIcons) ?? false
    }

    var profile: ThemeSettings {
        get { profiles[theme.rawValue] ?? theme.defaultProfile }
        set { profiles[theme.rawValue] = newValue }
    }

    func font(zoom: Int = 0) -> NSFont {
        let size = CGFloat(min(40, max(8, profile.fontSize + zoom)))
        return NSFont(name: profile.fontName, size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
    }

    func colors(dark: Bool) -> (background: NSColor, foreground: NSColor, highlight: NSColor) {
        let palette = theme.palette(dark: dark)
        return (NSColor(rgb: profile.background ?? palette.background),
                NSColor(rgb: profile.foreground ?? palette.foreground),
                NSColor(rgb: profile.highlight ?? palette.highlight))
    }
}

final class AppearanceStore: ObservableObject {
    static let shared = AppearanceStore()
    @Published var preferences: AppearancePreferences {
        didSet { if preferences != oldValue { UserSettings.shared.appearance = preferences } }
    }

    private init() {
        for url in Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: "UbuntuMono") ?? [] {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        preferences = UserSettings.shared.appearance
    }
}

extension NSColor {
    convenience init(rgb: UInt32) {
        self.init(srgbRed: CGFloat((rgb >> 16) & 255) / 255,
                  green: CGFloat((rgb >> 8) & 255) / 255,
                  blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    var matchingAppearance: NSAppearance? {
        guard let rgb = usingColorSpace(.sRGB) else { return nil }
        let luminance = 0.2126 * rgb.redComponent + 0.7152 * rgb.greenComponent + 0.0722 * rgb.blueComponent
        return NSAppearance(named: luminance < 0.5 ? .darkAqua : .aqua)
    }

    var rgbValue: UInt32? {
        guard let color = usingColorSpace(.sRGB) else { return nil }
        func channel(_ component: CGFloat) -> UInt32 { UInt32((min(1, max(0, component)) * 255).rounded()) }
        return channel(color.redComponent) << 16 | channel(color.greenComponent) << 8 | channel(color.blueComponent)
    }
}
