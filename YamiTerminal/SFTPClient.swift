import Foundation

// Length-prefixed SFTP v3 fields (network byte order); file names are never shell commands.
private extension Data {
    mutating func put(_ value: UInt32) {
        var big = value.bigEndian
        Swift.withUnsafeBytes(of: &big) { append(contentsOf: $0) }
    }
    mutating func putOffset(_ value: UInt64) {
        put(UInt32(truncatingIfNeeded: value >> 32)); put(UInt32(truncatingIfNeeded: value))
    }
    mutating func putString(_ bytes: Data) { put(UInt32(bytes.count)); append(bytes) }
    mutating func putPath(_ path: String) { putString(Data(path.utf8)) }
}

private struct Packet {
    let data: Data
    var index = 0

    mutating func take(_ size: Int) throws -> Data {
        guard size >= 0, size <= data.count - index else { throw SFTPClient.invalid }
        defer { index += size }
        return data.subdata(in: index..<(index + size))
    }
    mutating func number() throws -> UInt32 {
        try take(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    }
    mutating func string() throws -> Data {
        let size = try number()
        return try take(Int(size))
    }
    mutating func permissions() throws -> UInt32 {
        let flags = try number()
        if flags & 1 != 0 { _ = try take(8) }
        if flags & 2 != 0 { _ = try take(8) }
        let mode = flags & 4 == 0 ? 0 : try number()
        if flags & 8 != 0 { _ = try take(8) }
        if flags & 0x80000000 != 0 {
            let count = try number()
            for _ in 0..<count { _ = try string(); _ = try string() }
        }
        return mode
    }
}

struct RemoteEntry {
    let name: String
    let folder: Bool
    let downloadable: Bool
}

private enum SFTPStatus: Error { case eof }

final class SFTPClient {
    fileprivate static var invalid: SSHError { SSHError(String(localized: "Invalid SFTP response.")) }
    private let output: FileHandle
    private let input: FileHandle
    private var sequence: UInt32 = 0

    init(input: FileHandle, output: FileHandle) throws {
        self.input = input; self.output = output
        _ = fcntl(input.fileDescriptor, F_SETNOSIGPIPE, 1)
        var hello = Data([1]); hello.put(3)
        try send(hello)
        var version = Packet(data: try receive())
        guard try version.take(1).first == 2, try version.number() == 3 else { throw Self.invalid }
    }

    private func send(_ packet: Data) throws {
        var framed = Data(); framed.putString(packet)
        try input.write(contentsOf: framed)
    }

    private func read(_ count: Int) throws -> Data {
        var bytes = Data()
        while bytes.count < count {
            guard let next = try output.read(upToCount: count - bytes.count), !next.isEmpty else {
                throw SSHError(String(localized: "SFTP is unavailable. Check the SSH connection and subsystem."))
            }
            bytes.append(next)
        }
        return bytes
    }

    private func receive() throws -> Data {
        var prefix = Packet(data: try read(4))
        let count = try prefix.number()
        guard count > 0, count <= 4 * 1024 * 1024 else { throw Self.invalid }
        return try read(Int(count))
    }

    private func request(_ type: UInt8, expecting expected: UInt8, fields: (inout Data) -> Void) throws -> Packet {
        sequence &+= 1
        var packet = Data([type]); packet.put(sequence); fields(&packet)
        try send(packet)
        var response = Packet(data: try receive())
        let kind = try response.take(1).first
        guard try response.number() == sequence else { throw Self.invalid }
        if kind == 101 {
            let status = try response.number()
            if status == 1 { throw SFTPStatus.eof }
            if status != 0 {
                let message = try response.string()
                throw SSHError("SFTP (\(status)) · " + String(decoding: message, as: UTF8.self))
            }
        }
        guard kind == expected else { throw Self.invalid }
        return response
    }

    private func handle(_ type: UInt8, fields: (inout Data) -> Void) throws -> Data {
        var packet = try request(type, expecting: 102, fields: fields)
        return try packet.string()
    }

    private func close(_ handle: Data) throws {
        _ = try request(4, expecting: 101) { $0.putString(handle) }
    }

    func list(_ path: String) throws -> [RemoteEntry] {
        let dir = try handle(11) { $0.putPath(path) }
        defer { try? close(dir) }
        var entries: [RemoteEntry] = []
        while true {
            do {
                var result = try request(12, expecting: 104) { $0.putString(dir) }
                let count = try result.number()
                guard count > 0, count <= 100_000 else { throw Self.invalid }
                for _ in 0..<count {
                    let bytes = try result.string()
                    _ = try result.string()  // Presentation-only longname.
                    let type = try result.permissions() & 0o170000
                    guard let name = String(data: bytes, encoding: .utf8), !name.isEmpty,
                          name != ".", name != "..", !name.contains("/"), !bytes.contains(0) else { continue }
                    entries.append(RemoteEntry(name: name, folder: type == 0o040000, downloadable: type == 0o100000 || type == 0))
                }
            } catch SFTPStatus.eof { return entries }
        }
    }

    func directoryContents(at input: String, relativeTo current: String) throws -> (path: String, entries: [RemoteEntry]) {
        guard !input.isEmpty, !input.utf8.contains(0) else { throw CocoaError(.fileReadInvalidFileName) }
        let path: String
        if input == "~" { path = "." }
        else if input.hasPrefix("~/") { path = "./" + String(input.dropFirst(2)) }
        else if input.hasPrefix("/") { path = input }
        else { path = (current == "/" ? "/" : current + "/") + input }
        let canonical = try realPath(path)
        return (canonical, try list(canonical))
    }

    private func realPath(_ path: String) throws -> String {
        var reply = try request(16, expecting: 104) { $0.putPath(path) }
        guard try reply.number() == 1, let name = String(data: try reply.string(), encoding: .utf8),
              name.hasPrefix("/"), !name.utf8.contains(0) else { throw Self.invalid }
        return name
    }

    func remove(_ path: String, recursively: Bool) throws {
        let parts = path.components(separatedBy: "/")
        guard parts.count > 1, parts.first == "", !path.utf8.contains(0),
              parts.dropFirst().allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { throw Self.invalid }
        let parent = parts.dropLast().joined(separator: "/")
        let canonical = try realPath(parent.isEmpty ? "/" : parent)
        let selected = (canonical == "/" ? "" : canonical) + "/" + parts.last!
        // Postorder traversal keeps directory handles closed between requests, even for deep trees.
        var work = [(path: selected, mayDescend: recursively, visited: false)]
        while let node = work.popLast() {
            let parent = (node.path as NSString).deletingLastPathComponent
            guard try realPath(parent) == parent else { throw Self.invalid }
            if node.visited {
                _ = try request(15, expecting: 101) { $0.putPath(node.path) } // RMDIR
                continue
            }
            var attrs = try request(7, expecting: 105) { $0.putPath(node.path) } // LSTAT
            if try attrs.permissions() & 0o170000 == 0o040000 {
                guard node.mayDescend, try realPath(node.path) == node.path else { throw Self.invalid }
                work.append((node.path, true, true))
                for child in try list(node.path) {
                    work.append((node.path + "/" + child.name, child.folder, false))
                }
            } else {
                _ = try request(13, expecting: 101) { $0.putPath(node.path) } // REMOVE, including the link itself
            }
        }
    }

    typealias ProgressHandler = (_ transferred: UInt64, _ total: UInt64?) -> Void

    // Size is optional in SFTP v3, and some servers don't implement FSTAT.
    private func size(of handle: Data) throws -> UInt64? {
        var attrs = try request(8, expecting: 105) { $0.putString(handle) }
        guard try attrs.number() & 1 != 0 else { return nil }
        return try attrs.take(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
    }

    func download(_ path: String, to local: URL, replacing: Bool, progress: ProgressHandler = { _, _ in }) throws {
        let remote = try handle(3) { $0.putPath(path); $0.put(1); $0.put(0) }
        defer { try? close(remote) }
        let total = try? size(of: remote)
        progress(0, total)
        let staging = local.deletingLastPathComponent().appendingPathComponent(".yami-\(UUID()).part")
        let fd = Darwin.open(staging.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        let fm = FileManager.default
        defer { try? fm.removeItem(at: staging) }
        try readChunks(from: remote) { bytes, offset in
            try file.write(contentsOf: bytes)
            progress(offset + UInt64(bytes.count), total)
        }
        try file.close()
        if replacing && fm.fileExists(atPath: local.path) { _ = try fm.replaceItemAt(local, withItemAt: staging) }
        else { try fm.moveItem(at: staging, to: local) }
    }

    private func readChunks(from remote: Data, consume: (Data, UInt64) throws -> Void) throws {
        var offset: UInt64 = 0
        while true {
            var reply: Packet
            do {
                reply = try request(5, expecting: 103) {
                    $0.putString(remote); $0.putOffset(offset); $0.put(32768)
                }
            } catch SFTPStatus.eof { break }
            let bytes = try reply.string()
            guard !bytes.isEmpty, bytes.count <= 32768 else { throw Self.invalid }
            try consume(bytes, offset)
            offset += UInt64(bytes.count)
        }
    }

    private func write(_ bytes: Data, to handle: Data, at offset: UInt64) throws {
        _ = try request(6, expecting: 101) {
            $0.putString(handle); $0.putOffset(offset); $0.putString(bytes)
        }
    }

    func rename(_ source: String, to destination: String) throws {
        // Standard SFTP v3 RENAME rejects an existing destination.
        _ = try request(18, expecting: 101) { $0.putPath(source); $0.putPath(destination) }
    }

    func copyFile(_ source: String, to destination: String) throws {
        var attrs = try request(7, expecting: 105) { $0.putPath(source) }
        let mode = try attrs.permissions()
        guard mode & 0o170000 == 0o100000 else { throw SSHError(String(localized: "Choose a regular file to copy.")) }
        let input = try handle(3) { $0.putPath(source); $0.put(1); $0.put(0) }
        defer { try? close(input) }
        try publishFile(at: destination, permissions: mode & 0o777) { output in
            try readChunks(from: input) { bytes, offset in try write(bytes, to: output, at: offset) }
        }
    }

    func upload(_ local: URL, into directory: String, progress: ProgressHandler = { _, _ in }) throws {
        let file = try FileHandle(forReadingFrom: local)
        defer { try? file.close() }
        var info = stat()
        let total: UInt64? = fstat(file.fileDescriptor, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG
            ? UInt64(exactly: info.st_size) : nil
        progress(0, total)
        let prefix = directory.hasSuffix("/") ? directory : directory + "/"
        try publishFile(at: prefix + local.lastPathComponent, permissions: 0o600) { remote in
            var offset: UInt64 = 0
            while let bytes = try file.read(upToCount: 32768), !bytes.isEmpty {
                try write(bytes, to: remote, at: offset)
                offset += UInt64(bytes.count)
                progress(offset, total)
            }
        }
    }

    private func publishFile(at destination: String, permissions: UInt32, writeContents: (Data) throws -> Void) throws {
        let directory = (destination as NSString).deletingLastPathComponent
        let staging = (directory as NSString).appendingPathComponent(".yami-\(UUID()).part")
        let remote = try handle(3) { $0.putPath(staging); $0.put(0x2a); $0.put(4); $0.put(permissions) }
        var open = true
        do {
            try writeContents(remote)
            try close(remote)
            open = false
            try rename(staging, to: destination)
        } catch {
            if open { try? close(remote) }
            _ = try? request(13, expecting: 101) { $0.putPath(staging) }
            throw error
        }
    }
}

/// Each operation owns one subsystem channel on the tab's authenticated master.
final class SFTPService {
    let session: SSHSession
    private let lock = NSLock()
    private var closed = false
    private var observedControlSocket = false
    private var processes: [Process] = []
    init(_ session: SSHSession) { self.session = session }

    var hasSeenControlSocket: Bool {
        lock.withLock {
            if !observedControlSocket { _ = observeControlSocket() }
            return observedControlSocket
        }
    }

    // Called with the lock held. Socket history belongs to this tab's current master.
    private func observeControlSocket() -> Bool {
        let present = FileManager.default.fileExists(atPath: session.controlPath)
        if present { observedControlSocket = true }
        return present
    }

    private func checkChannelAvailability() throws {
        guard !closed else { throw SSHError(String(localized: "SSH session ended.")) }
        guard observeControlSocket() else {
            if observedControlSocket {
                throw SSHError(String(localized: "Cannot open a new SFTP channel. Reconnect the SSH tab to browse files again."))
            }
            throw SSHError(String(localized: "Waiting for SSH authentication…"))
        }
    }

    func run<T>(_ operation: (SFTPClient) throws -> T) throws -> T {
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        process.arguments = ["-F", "/dev/null", "-S", session.controlPath, "-o", "ControlMaster=no",
                             "-o", "ProxyCommand=/usr/bin/false", "-o", "BatchMode=yes", "-T", "-s", "--", session.profile.address, "sftp"]
        process.standardInput = input; process.standardOutput = output; process.standardError = FileHandle.nullDevice
        try lock.withLock {
            try checkChannelAvailability()
            try process.run()
            processes.append(process)
        }
        defer {
            try? input.fileHandleForWriting.close()
            try? output.fileHandleForReading.close()
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
            lock.withLock { processes.removeAll { $0 === process } }
        }
        let client: SFTPClient
        do {
            client = try SFTPClient(input: input.fileHandleForWriting, output: output.fileHandleForReading)
        } catch {
            // The socket may disappear between the preflight check and channel setup.
            try lock.withLock { try checkChannelAvailability() }
            throw error
        }
        return try operation(client)
    }

    func stop() {
        lock.withLock {
            closed = true
            for process in processes where process.isRunning { process.terminate() }
        }
    }
}
