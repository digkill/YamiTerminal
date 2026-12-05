import AppKit
import SwiftUI

final class AppearanceWindowController: NSWindowController {
    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 656),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        super.init(window: window)
        window.title = String(localized: "Settings")
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: AppearanceSettingsView(store: .shared))
        window.contentMinSize = NSSize(width: 450, height: 440)
        window.center()
    }

    required init?(coder: NSCoder) { fatalError("Use init()") }
}

private struct FontFace {
    let name: String
    let style: String
}

private enum MonospacedFonts {
    static let families: [String: [FontFace]] = {
        let manager = NSFontManager.shared
        var result: [String: [FontFace]] = [:]
        for family in manager.availableFontFamilies {
            let faces = (manager.availableMembers(ofFontFamily: family) ?? []).compactMap { member -> FontFace? in
                guard let name = member.first as? String, let style = member[1] as? String,
                      let font = NSFont(name: name, size: 13),
                      font.isFixedPitch || font.fontDescriptor.symbolicTraits.contains(.monoSpace) else { return nil }
                return FontFace(name: name, style: style)
            }
            if !faces.isEmpty { result[family] = faces }
        }
        return result
    }()
}

private struct AppearanceSettingsView: View {
    @ObservedObject var store: AppearanceStore
    @Environment(\.colorScheme) private var scheme

    private var profile: ThemeSettings { store.preferences.profile }
    private var family: String { store.preferences.font().familyName ?? "Menlo" }
    private var colors: (background: NSColor, foreground: NSColor, highlight: NSColor) {
        store.preferences.colors(dark: scheme == .dark)
    }

    private func colorBinding(_ key: WritableKeyPath<ThemeSettings, UInt32?>, resolved: NSColor) -> Binding<Color> {
        Binding(get: { Color(nsColor: resolved) }, set: { value in
            if let rgb = NSColor(value).rgbValue { store.preferences.profile[keyPath: key] = rgb }
        })
    }

    private var fontFamily: Binding<String> {
        Binding(get: { family }, set: { selected in
            guard let faces = MonospacedFonts.families[selected] else { return }
            let oldStyle = MonospacedFonts.families[family]?.first { $0.name == profile.fontName }?.style
            if let face = faces.first(where: { $0.style == oldStyle }) ?? faces.first(where: { $0.style == "Regular" }) ?? faces.first {
                store.preferences.profile.fontName = face.name
            }
        })
    }

    var body: some View {
        VStack(spacing: 0) {
            TerminalPreview(preferences: store.preferences)
                .padding(12)
                .background(Color(nsColor: colors.background))
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.quaternary))
                .allowsHitTesting(false)
                .accessibilityLabel(Text("Preview"))
                .frame(height: 110)
                .padding([.top, .horizontal], 20)
            Form {
                Section {
                    Picker("Theme", selection: $store.preferences.theme) {
                        ForEach(TerminalTheme.allCases, id: \.self) { Text(verbatim: $0.title).tag($0) }
                    }
                    ColorPicker("Background", selection: colorBinding(\.background, resolved: colors.background), supportsOpacity: false)
                    ColorPicker("Text Color", selection: colorBinding(\.foreground, resolved: colors.foreground), supportsOpacity: false)
                }
                Section("Font") {
                    Picker("Font Family", selection: fontFamily) {
                        ForEach(MonospacedFonts.families.keys.sorted(), id: \.self) { Text(verbatim: $0).tag($0) }
                    }
                    Picker("Typeface", selection: $store.preferences.profile.fontName) {
                        ForEach(MonospacedFonts.families[family] ?? [], id: \.name) { Text(verbatim: $0.style).tag($0.name) }
                    }
                    Stepper(value: $store.preferences.profile.fontSize, in: 8...40) {
                        LabeledContent("Size") { Text(verbatim: "\(profile.fontSize) pt").monospacedDigit() }
                    }
                }
                Section {
                    Toggle(isOn: $store.preferences.profile.highlightEnabled) {
                        if store.preferences.theme == .mocha { Text("Colorize Syntax") } else { Text("Highlight Keywords") }
                    }
                    ColorPicker("Highlight Color", selection: colorBinding(\.highlight, resolved: colors.highlight), supportsOpacity: false)
                        .disabled(!profile.highlightEnabled)
                    TextField("Keywords", text: $store.preferences.profile.keywords, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(2...4)
                        .disabled(!profile.highlightEnabled)
                } footer: {
                    Text("Separate words with spaces or commas. Matching is case-sensitive.")
                }
                Section("Experimental") {
                    Toggle("Highlight standard folder names", isOn: $store.preferences.highlightFolders)
                    Toggle("Show file icons by extension", isOn: $store.preferences.showFileIcons)
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                Button("Reset This Theme") { store.preferences.profile = store.preferences.theme.defaultProfile }
                    .disabled(profile == store.preferences.theme.defaultProfile)
            }
            .padding(.horizontal, 20).padding(.vertical, 10)
        }
    }
}

private struct TerminalPreview: NSViewRepresentable {
    let preferences: AppearancePreferences

    func makeNSView(context: Context) -> ShellViewport {
        let view = ShellView(frame: NSRect(x: 0, y: 0, width: 480, height: 65))
        view.paintsWindowBackground = false
        view.apply(preferences)
        view.feed(text: "\u{1b}[?25l% if test -d \"$HOME\"; then\r\n    echo \"ready\"  # project status\r\n  fi\r\nDocuments   main.swift   WARN 2   ERROR 1")
        return ShellViewport(frame: view.frame, shell: view, inset: 0)
    }

    func updateNSView(_ view: ShellViewport, context: Context) { view.shell.apply(preferences) }
}
