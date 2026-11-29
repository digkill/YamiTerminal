import Foundation

/// A tab keeps its full sequence (including revisits), independently of the recent-folders menu.
struct DirectoryTrail {
    private var entries: [URL]
    private(set) var index = 0

    init(_ directory: URL) { entries = [directory] }

    func destination(offset: Int) -> URL? {
        let target = index + offset
        return entries.indices.contains(target) ? entries[target] : nil
    }

    mutating func visit(_ url: URL, restoring target: Int?) {
        if let target, entries.indices.contains(target) {
            entries[target] = url
            index = target
        } else if entries[index].path != url.path {
            entries.removeSubrange((index + 1)..<entries.count)
            entries.append(url)
            index += 1
        }
    }
}

final class DirectoryHistory {
    static let shared = DirectoryHistory(folder: UserSettings.folder)

    private let folder: URL
    private let queue = DispatchQueue(label: "dev.yami.directory-history", qos: .utility)
    private var cached: [String] = []
    private var file: URL { folder.appendingPathComponent("navigation-history.json") }

    init(folder: URL) { self.folder = folder }

    private func read(_ url: URL) throws -> [String] {
        do {
            return try JSONDecoder().decode([String].self, from: Data(contentsOf: url))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        }
    }

    func record(_ directory: URL) {
        let path = directory.path
        queue.async { [self] in
            // Keep a working in-memory menu even if the home volume becomes read-only.
            cached = [path] + cached.filter { $0 != path }.prefix(99)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                var coordinationError: NSError?
                NSFileCoordinator().coordinate(writingItemAt: file, options: .forMerging, error: &coordinationError) { url in
                    do {
                        let previous = try read(url)
                        cached = [path] + previous.filter { $0 != path }.prefix(99)
                        guard previous != cached else { return }
                        let encoder = JSONEncoder()
                        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
                        try encoder.encode(cached).write(to: url, options: .atomic)
                    } catch { NSLog("Directory history write failed (%ld)", (error as NSError).code) }
                }
                if let coordinationError { NSLog("Directory history unavailable (%ld)", coordinationError.code) }
            } catch { NSLog("Directory history folder unavailable (%ld)", (error as NSError).code) }
        }
    }

    func flush() { queue.sync {} }

    func recent() -> [URL] {
        queue.sync {
            let saved = (try? read(file)) ?? []
            let paths = saved + cached.filter { !saved.contains($0) }
            return paths.prefix(100).filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: $0, isDirectory: true) }
        }
    }
}
