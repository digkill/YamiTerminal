import Foundation

/// The in-memory values are used on the application thread. File access is serialized separately.
final class UserSettings {
    static let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".yami-terminal", isDirectory: true)
    static let shared = UserSettings(folder: folder, defaults: .standard)

    private let file: URL
    private let queue = DispatchQueue(label: "dev.yami.user-settings", qos: .utility)
    private let initialValues: [String: Any]
    private var values: [String: Any]

    init(folder: URL, defaults: UserDefaults) {
        file = folder.appendingPathComponent("settings.json")
        let domain = Bundle.main.bundleIdentifier.flatMap { defaults.persistentDomain(forName: $0) }
        let legacyLanguage = (domain?["AppleLanguages"] as? [String])?.first
        let legacyAppearance = defaults.data(forKey: "terminalAppearance.v1")
            .flatMap { try? JSONDecoder().decode(AppearancePreferences.self, from: $0) }
        var initial: [String: Any] = ["language": legacyLanguage ?? "system", "explorerVisible": false]
        initial["appearance"] = Self.jsonObject(legacyAppearance ?? AppearancePreferences())
        initialValues = initial
        let saved = try? Self.read(file)
        values = initial.merging(saved ?? [:]) { _, saved in saved }
        if saved == nil { write([:]) }
    }

    private static func jsonObject(_ appearance: AppearancePreferences) -> Any? {
        guard let data = try? JSONEncoder().encode(appearance) else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    var appearance: AppearancePreferences {
        get {
            guard let object = values["appearance"] as? [String: Any],
                  let data = try? JSONSerialization.data(withJSONObject: object),
                  let result = try? JSONDecoder().decode(AppearancePreferences.self, from: data) else { return AppearancePreferences() }
            return result
        }
        set { if let object = Self.jsonObject(newValue) { update(["appearance": object]) } }
    }

    var language: String? {
        get { (values["language"] as? String).flatMap { $0 == "system" ? nil : $0 } }
        set { update(["language": newValue ?? "system"]) }
    }

    var followRemoteDirectory: Bool {
        get { values["followRemoteDirectory"] as? Bool ?? true }
        set { update(["followRemoteDirectory": newValue]) }
    }

    var explorerVisible: Bool { values["explorerVisible"] as? Bool ?? false }
    var explorerWidth: CGFloat? {
        guard let width = values["explorerWidth"] as? Double, width.isFinite, width > 0 else { return nil }
        return CGFloat(width)
    }

    func rememberExplorer(visible: Bool, width: CGFloat?) {
        var changes: [String: Any] = ["explorerVisible": visible]
        if let width, width.isFinite, width > 0 { changes["explorerWidth"] = Double(width.rounded()) }
        update(changes)
    }

    private func update(_ changes: [String: Any]) {
        values.merge(changes) { _, new in new }
        write(changes)
    }

    private static func read(_ file: URL) throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: file))
        guard let settings = object as? [String: Any] else { throw CocoaError(.propertyListReadCorrupt) }
        return settings
    }

    private func write(_ changes: [String: Any]) {
        queue.async { [file, initialValues] in
            let fm = FileManager.default
            do {
                try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                       attributes: [.posixPermissions: 0o700])
                var coordinateError: NSError?
                NSFileCoordinator().coordinate(writingItemAt: file, options: .forMerging, error: &coordinateError) { url in
                    do {
                        var current: [String: Any]
                        do { current = try Self.read(url) }
                        catch let error as CocoaError where error.code == .fileReadNoSuchFile { current = initialValues }
                        catch let error as CocoaError where error.code == .propertyListReadCorrupt {
                            let backup = url.deletingLastPathComponent().appendingPathComponent("settings-invalid-\(UUID().uuidString).json")
                            try fm.copyItem(at: url, to: backup)
                            current = initialValues
                        }
                        current.merge(changes) { _, new in new }
                        let data = try JSONSerialization.data(withJSONObject: current, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
                        try data.write(to: url, options: .atomic)
                    } catch { NSLog("Could not save settings: %@", error.localizedDescription) }
                }
                if let coordinateError { throw coordinateError }
            } catch { NSLog("Settings unavailable: %@", error.localizedDescription) }
        }
    }

    func flush() { queue.sync {} }
}
