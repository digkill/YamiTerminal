import AppKit

struct ReleaseVersion: Comparable {
    let text: String
    private let components: [Int]

    init?(_ text: String) {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        var values: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.utf8.allSatisfy({ (48...57).contains($0) }), let value = Int(part) else { return nil }
            values.append(value)
        }
        self.text = text
        components = values + Array(repeating: 0, count: 3 - values.count)
    }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.components.lexicographicallyPrecedes(rhs.components) }
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.components == rhs.components }

    var diskImage: URL {
        URL(string: "https://yamiterm.com/releases/Yami-Terminal-\(text)-arm64.dmg")!
    }

    var source: URL {
        URL(string: "https://github.com/digkill/YamiTerminal/tree/v\(text)")!
    }
}

enum UpdateError: LocalizedError {
    case installedVersion, noRelease, server(Int)

    var errorDescription: String? {
        switch self {
        case .installedVersion: return String(localized: "Could not read the installed version.")
        case .noRelease: return String(localized: "No published disk image was found.")
        case .server(let code): return String(localized: "The update server returned HTTP \(code).")
        }
    }
}

enum ReleaseCatalog {
    private struct Tag: Decodable { let name: String }

    static func latest(using session: URLSession) async throws -> ReleaseVersion {
        var versions: [ReleaseVersion] = []
        var page = 1
        while true {
            let url = URL(string: "https://api.github.com/repos/digkill/YamiTerminal/tags?per_page=100&page=\(page)")!
            var request = URLRequest(url: url)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            guard http.statusCode == 200 else { throw UpdateError.server(http.statusCode) }
            for tag in try JSONDecoder().decode([Tag].self, from: data) where tag.name.hasPrefix("v") {
                if let version = ReleaseVersion(String(tag.name.dropFirst())) { versions.append(version) }
            }
            guard http.value(forHTTPHeaderField: "Link")?.contains("rel=\"next\"") == true else { break }
            page += 1
        }

        for version in versions.sorted(by: >) {
            var request = URLRequest(url: version.diskImage)
            request.httpMethod = "HEAD"
            let (_, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            if http.statusCode == 404 || http.statusCode == 410 { continue }
            guard http.statusCode == 200 else { throw UpdateError.server(http.statusCode) }
            guard http.url == version.diskImage, let type = http.mimeType,
                  ["application/octet-stream", "application/x-apple-diskimage", "application/x-apple-disk-image"].contains(type) else {
                throw URLError(.badServerResponse)
            }
            return version
        }
        throw UpdateError.noRelease
    }
}

@MainActor
final class UpdateChecker: NSObject, NSMenuItemValidation {
    private var checking = false

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.title = checking ? String(localized: "Checking for Updates…") : String(localized: "Check for Updates…")
        return !checking
    }

    @objc func checkForUpdates(_ sender: Any?) {
        guard !checking else { return }
        checking = true
        let window = NSApp.keyWindow
        Task { [weak window] in
            let alert = NSAlert()
            var destination: URL?
            do {
                guard let text = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                      let installed = ReleaseVersion(text) else { throw UpdateError.installedVersion }
                let configuration = URLSessionConfiguration.ephemeral
                configuration.timeoutIntervalForRequest = 12
                configuration.timeoutIntervalForResource = 25
                let session = URLSession(configuration: configuration)
                defer { session.finishTasksAndInvalidate() }
                let latest = try await ReleaseCatalog.latest(using: session)
                alert.informativeText = String(localized: "Installed version \(installed.text) · Latest release \(latest.text)")
                if installed < latest {
                    alert.messageText = String(localized: "A new version of Yami Terminal is available")
                    if Self.supportsArm64 {
                        alert.addButton(withTitle: String(localized: "Download for Apple Silicon"))
                        destination = latest.diskImage
                    } else {
                        alert.addButton(withTitle: String(localized: "View Source on GitHub"))
                        destination = latest.source
                    }
                    alert.addButton(withTitle: String(localized: "Cancel"))
                } else {
                    alert.messageText = String(localized: "Yami Terminal is up to date")
                }
            } catch {
                alert.alertStyle = .warning
                alert.messageText = String(localized: "Could not check for updates")
                alert.informativeText = error.localizedDescription
            }

            let response: NSApplication.ModalResponse
            if let window, window.isVisible {
                response = await alert.beginSheetModal(for: window)
            } else {
                response = alert.runModal()
            }
            checking = false
            if response == .alertFirstButtonReturn, let destination, !NSWorkspace.shared.open(destination) {
                NSApp.presentError(URLError(.cannotOpenFile, userInfo: [NSURLErrorKey: destination]))
            }
        }
    }

    private static var supportsArm64: Bool {
        var supported: Int32 = 0
        var size = MemoryLayout.size(ofValue: supported)
        return sysctlbyname("hw.optional.arm64", &supported, &size, nil, 0) == 0 && supported != 0
    }
}
