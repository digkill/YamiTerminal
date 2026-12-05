import Foundation
import SwiftTerm

enum SessionTarget {
    case local
    case ssh(SSHSession)
    case editor(URL)

    var isLocal: Bool {
        if case .local = self { return true }
        return false
    }
}

/// One OpenSSH destination, either a Host alias or [user@]hostname.
struct SSHDestination {
    let address: String

    init?(_ input: String) {
        let address = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = address.split(separator: "@", omittingEmptySubsequences: false)
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-:[]%")
        guard (1...2).contains(parts.count),
              parts.allSatisfy({ !$0.isEmpty && $0.first != "-" && $0.unicodeScalars.allSatisfy(allowed.contains) }) else { return nil }
        self.address = address
    }
}

enum ShellSession {
    static var nanoExecutable: String {
        // Prefer GNU nano when installed. macOS also provides /usr/bin/nano.
        ["/opt/homebrew/bin/nano", "/usr/local/bin/nano", "/opt/local/bin/nano"].first {
            FileManager.default.isExecutableFile(atPath: $0)
        } ?? "/usr/bin/nano"
    }

    static var executable: String {
        if let accountShell = getpwuid(getuid())?.pointee.pw_shell {
            let path = String(cString: accountShell)
            if FileManager.default.isExecutableFile(atPath: path) { return path }
        }
        return "/bin/zsh"
    }

    static func start(in view: LocalProcessTerminalView, shell: String, directory: URL, target: SessionTarget) {
        var environment = ProcessInfo.processInfo.environment
        environment["SHELL"] = shell
        environment["TERM"] = "xterm-256color"
        environment["COLORTERM"] = "truecolor"
        environment["TERM_PROGRAM"] = "YamiTerminal"
        // Codex uses the Kitty window identifier to discover inline graphics support.
        environment["KITTY_WINDOW_ID"] = view.window.map { String($0.windowNumber) }
        environment["TERM_PROGRAM_VERSION"] = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        environment["TERM_SESSION_ID"] = UUID().uuidString
        environment["PWD"] = directory.path
        if environment["LANG"] == nil {
            environment["LANG"] = "en_US.UTF-8"
        }
        if case .ssh(let session) = target { session.configure(&environment) }
        let variables = environment.map { "\($0.key)=\($0.value)" }
        switch target {
        case .editor(let file):
            view.startProcess(executable: nanoExecutable, args: [file.path], environment: variables, currentDirectory: directory.path)
        case .ssh(let session):
            view.startProcess(executable: "/usr/bin/ssh", args: session.arguments,
                              environment: variables, currentDirectory: directory.path)
            session.masterPID = view.process.shellPid
        case .local:
            let name = URL(fileURLWithPath: shell).lastPathComponent
            view.startProcess(executable: shell, environment: variables,
                              execName: "-" + name, currentDirectory: directory.path)
        }
    }

    // Read the shell's actual cwd so a new tab also follows a plain "cd" without shell integration.
    static func directory(of process: LocalProcess) -> URL? {
        guard process.running else { return nil }
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard proc_pidinfo(process.shellPid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else {
            return nil
        }
        return withUnsafeBytes(of: &info.pvi_cdir.vip_path) { bytes in
            let path = String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
            return path.isEmpty ? nil : URL(fileURLWithPath: path, isDirectory: true)
        }
    }

    static func changeDirectoryCommand(path: String, shell: String) -> String? {
        guard path.hasPrefix("/") else { return nil }
        if supportsANSIQuoting(shell) { return "\\cd -- " + ansiQuotedPath(path) }
        return backslashQuotedPath(path).map { "\\cd " + $0 }
    }

    private static func supportsANSIQuoting(_ shell: String) -> Bool {
        let name = URL(fileURLWithPath: shell).resolvingSymlinksInPath().lastPathComponent
        return ["zsh", "bash", "sh", "ksh"].contains(name)
    }

    private static func ansiQuotedPath(_ path: String) -> String {
        var literal = ""
        for scalar in path.unicodeScalars {
            switch scalar.value {
            case 39: literal += "\\'"
            case 92: literal += "\\\\"
            default:
                if CharacterSet.controlCharacters.contains(scalar) {
                    for byte in String(scalar).utf8 { literal += String(format: "\\%03o", byte) }
                } else {
                    literal.unicodeScalars.append(scalar)
                }
            }
        }
        return "$'\(literal)'"
    }

    static func droppedPathArgument(_ path: String, shell: String?) -> String? {
        guard path.hasPrefix("/"), !path.utf8.contains(0) else { return nil }
        if let argument = backslashQuotedPath(path) { return argument }
        guard let shell, supportsANSIQuoting(shell) else { return nil }
        return ansiQuotedPath(path)
    }

    private static func backslashQuotedPath(_ path: String) -> String? {
        // Backslash quoting works for ordinary absolute paths in fish and csh too.
        guard path.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        let plain = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "/._-"))
        var literal = ""
        for scalar in path.unicodeScalars {
            if !plain.contains(scalar) { literal += "\\" }
            literal.unicodeScalars.append(scalar)
        }
        return literal
    }


    static func processName(_ pid: pid_t) -> String? {
        var name = [CChar](repeating: 0, count: 256)
        let size = UInt32(name.count)
        guard proc_name(pid, &name, size) > 0 else { return nil }
        return String(cString: name)
    }

    static func foregroundJob(in process: LocalProcess) -> pid_t? {
        guard process.running, process.childfd >= 0 else { return nil }
        let group = tcgetpgrp(process.childfd)
        return group > 0 && group != process.shellPid ? group : nil
    }

    static func hangUp(_ process: LocalProcess) {
        guard process.running, process.shellPid > 0 else { return }
        if let group = foregroundJob(in: process) { kill(-group, SIGHUP) }
        kill(process.shellPid, SIGHUP)
    }
}
