import AppKit

private func withSocketAddress<T>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) throws -> T {
    var address = sockaddr_un()
    let bytes = Array(path.utf8CString)
    guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { throw POSIXError(.ENAMETOOLONG) }
    address.sun_family = sa_family_t(AF_UNIX)
    address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes.map { UInt8(bitPattern: $0) }) }
    return withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
}

final class SSHSession {
    let profile: SSHProfile
    private let directory: URL
    var controlPath: String { directory.appendingPathComponent("c").path }
    private var askPath: String { directory.appendingPathComponent("a").path }
    private var listener: DispatchSourceRead?
    private var password: String?
    private var passphrase: String?
    private let jump: SSHSession?
    private var jumpProcess: Process?
    private var unlocker: Process?
    private var agentInput: FileHandle?
    private var agentPath: String { directory.appendingPathComponent("k").path }
    private var closed = false
    var masterPID: pid_t = 0

    init(profile: SSHProfile, password: String?, passphrase: String? = nil, via jump: SSHSession? = nil) throws {
        try profile.validate()
        self.profile = profile
        self.password = password
        self.passphrase = passphrase
        self.jump = jump
        // Short, private, per-tab socket paths; never reuse a different host's master.
        let temp = ProcessInfo.processInfo.environment["TMPDIR"].flatMap { path -> URL? in
            guard path.hasPrefix("/"), FileManager.default.isWritableFile(atPath: path) else { return nil }
            return URL(fileURLWithPath: path, isDirectory: true)
        } ?? FileManager.default.temporaryDirectory
        directory = temp.appendingPathComponent("yt-" + UUID().uuidString.prefix(12))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                               attributes: [.posixPermissions: 0o700])
        do {
            _ = try withSocketAddress(controlPath + ".XXXXXXXXX") { _, _ in true }
            if password != nil || passphrase != nil { try listenForAskpass() }
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    static func connection(to profile: SSHProfile, profiles: [SSHProfile],
                           password: String = "", passphrase: String = "") throws -> SSHSession {
        let route = try SSHProfiles.route(to: profile, in: profiles)
        var previous: SSHSession?
        for hop in route.dropLast() {
            previous = try SSHSession(profile: hop, password: SSHPasswords.read(hop),
                                      passphrase: SSHPasswords.read(hop, .passphrase), via: previous)
        }
        let secret = password.isEmpty ? try SSHPasswords.read(profile) : password
        let phrase = passphrase.isEmpty ? try SSHPasswords.read(profile, .passphrase) : passphrase
        return try SSHSession(profile: profile, password: secret, passphrase: phrase, via: previous)
    }

    var arguments: [String] {
        var args = ["-M", "-S", controlPath, "-o", "ControlPersist=no"]
        if let jump {
            // SSH expands %h/%p after resolving Host aliases. This client can only use the authenticated jump master.
            let socket = jump.controlPath.replacingOccurrences(of: "%", with: "%%")
                .replacingOccurrences(of: "'", with: "'\\''")
            args += ["-o", "ProxyCommand=/usr/bin/ssh -F /dev/null -S '\(socket)' -o BatchMode=yes -o ProxyCommand=/usr/bin/false -W '[%h]:%p' -- localhost"]
        }
        if agentInput != nil { args += ["-o", "IdentityAgent=" + agentPath] }
        return args + profile.options + ["--", profile.address]
    }

    func configure(_ environment: inout [String: String], forcePrompt: Bool = false) {
        guard listener != nil || forcePrompt, let executable = Bundle.main.executablePath else { return }
        environment["SSH_ASKPASS"] = executable
        environment["SSH_ASKPASS_REQUIRE"] = "force"
        environment["YAMI_ASKPASS_SOCKET"] = askPath
    }

    @MainActor
    func prepare() async throws {
        if let jump { try await jump.startJump() }
        if passphrase != nil { try await unlockKey() }
        try checkActive()
    }

    private func checkActive() throws {
        if closed || Task.isCancelled { throw CancellationError() }
    }

    @MainActor
    private func waitForSocket(_ path: String, process: Process, error: String) async throws {
        while !FileManager.default.fileExists(atPath: path) {
            try checkActive()
            guard process.isRunning else { throw SSHError(error + " · " + profile.title) }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    @MainActor
    private func startJump() async throws {
        try await prepare()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        process.arguments = ["-N", "-o", "ForkAfterAuthentication=no"] + arguments
        var env = ProcessInfo.processInfo.environment
        configure(&env, forcePrompt: true)
        process.environment = env
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        masterPID = process.processIdentifier
        jumpProcess = process
        try await waitForSocket(controlPath, process: process, error: String(localized: "Could not connect to the jump host."))
        authenticated()
    }

    @MainActor
    private func unlockKey() async throws {
        // ssh-agent exits when its command exits. Closing the pipe (also on app exit) ends that command.
        let lifetime = Pipe()
        let agent = Process()
        agent.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-agent")
        agent.arguments = ["-a", agentPath, "/bin/cat"]
        agent.standardInput = lifetime
        agent.standardOutput = FileHandle.nullDevice
        agent.standardError = FileHandle.nullDevice
        try agent.run()
        agentInput = lifetime.fileHandleForWriting
        let failure = String(localized: "Could not unlock the private key.")
        try await waitForSocket(agentPath, process: agent, error: failure)

        let add = Process()
        add.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-add")
        add.arguments = [(profile.identityFile as NSString).expandingTildeInPath]
        var env = ProcessInfo.processInfo.environment
        configure(&env, forcePrompt: true)
        env["SSH_AUTH_SOCK"] = agentPath
        env["YAMI_UNLOCK_KEY"] = "1"
        add.environment = env
        add.standardInput = FileHandle.nullDevice
        add.standardOutput = FileHandle.nullDevice
        add.standardError = FileHandle.nullDevice
        try add.run()
        unlocker = add
        defer { passphrase = nil; unlocker = nil }
        while add.isRunning {
            try checkActive()
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        guard add.terminationStatus == 0 else { throw SSHError(failure + " · " + profile.title) }
    }

    private func listenForAskpass() throws {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        var owned = true
        defer { if owned { Darwin.close(fd) } }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        guard try withSocketAddress(askPath, { Darwin.bind(fd, $0, $1) }) == 0,
              listen(fd, 4) == 0, fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw POSIXError(.EIO) }
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { [weak self] in
            let peer = accept(fd, nil, nil)
            guard peer >= 0 else { return }
            defer { Darwin.close(peer) }
            guard let self else { return }
            var pid: pid_t = 0
            var length = socklen_t(MemoryLayout.size(ofValue: pid))
            guard getsockopt(peer, SOL_LOCAL, LOCAL_PEERPID, &pid, &length) == 0 else { return }
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout.size(ofValue: info))
            var path = [CChar](repeating: 0, count: 4096)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
                  proc_pidpath(pid, &path, UInt32(path.count)) > 0,
                  URL(fileURLWithPath: String(cString: path)).resolvingSymlinksInPath() == Bundle.main.executableURL?.resolvingSymlinksInPath()
            else { return }
            let secret: String?
            if let add = self.unlocker, add.isRunning, info.pbi_ppid == UInt32(add.processIdentifier) {
                // A key passphrase is only released to the local ssh-add helper.
                secret = self.passphrase
                self.passphrase = nil
            } else if self.masterPID > 0, info.pbi_ppid == UInt32(self.masterPID) {
                secret = self.password
                self.password = nil
            } else { return }
            guard let secret else { return }
            var on: Int32 = 1
            setsockopt(peer, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout.size(ofValue: on)))
            let handle = FileHandle(fileDescriptor: peer, closeOnDealloc: false)
            try? handle.write(contentsOf: Data(secret.utf8))
        }
        source.setCancelHandler { Darwin.close(fd) }
        owned = false
        listener = source
        source.resume()
    }

    func authenticated() {
        password = nil
        passphrase = nil
        try? agentInput?.close()
        agentInput = nil
    }

    func close() {
        guard !closed else { return }
        closed = true
        if let add = unlocker, add.isRunning { add.terminate() }
        if let process = jumpProcess, process.isRunning { process.terminate() }
        jump?.close()
        authenticated()
        listener?.cancel()
        listener = nil
        try? FileManager.default.removeItem(at: directory)
    }
    deinit { close() }
}

/// OpenSSH invokes the app in this mode only to answer an authentication prompt.
enum SSHAskpass {
    static func runIfRequested() {
        let env = ProcessInfo.processInfo.environment
        guard CommandLine.arguments.count == 2, let path = env["YAMI_ASKPASS_SOCKET"],
              env["SSH_ASKPASS"] == Bundle.main.executablePath else { return }
        let prompt = CommandLine.arguments[1]
        if env["YAMI_UNLOCK_KEY"] == "1" {
            guard let secret = receive(path) else { exit(1) }
            FileHandle.standardOutput.write(secret)
            exit(0)
        }
        if prompt.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("'s password:"),
           let secret = receive(path) {
            FileHandle.standardOutput.write(secret)
            exit(0)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "OpenSSH"
        alert.informativeText = prompt
        let confirm = env["SSH_ASKPASS_PROMPT"] == "confirm" || prompt.contains("(yes/no")
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        if !confirm {
            alert.accessoryView = field
            alert.window.initialFirstResponder = field
        }
        alert.addButton(withTitle: String(localized: "Continue"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { exit(1) }
        FileHandle.standardOutput.write(Data((confirm ? "yes" : field.stringValue).utf8))
        exit(0)
    }

    private static func receive(_ path: String) -> Data? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }
        guard (try? withSocketAddress(path, { Darwin.connect(fd, $0, $1) })) == 0 else { return nil }
        let data = try? FileHandle(fileDescriptor: fd, closeOnDealloc: false).readToEnd()
        return data?.isEmpty == false ? data : nil
    }
}
