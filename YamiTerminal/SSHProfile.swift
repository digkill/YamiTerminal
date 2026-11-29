import Foundation
import Security

struct SSHProfile: Codable, Identifiable, Equatable {
    var id = UUID()
    var name = ""
    var category: String?
    var address = ""
    var port: Int?
    var identityFile = ""
    var jump = ""
    var passwordID: UUID?
    var jumpProfileID: UUID?
    var passphraseID: UUID?

    var title: String { name.isEmpty ? address : name }

    func validate() throws {
        guard SSHDestination(address) != nil, address == address.trimmingCharacters(in: .whitespacesAndNewlines),
              port.map({ (1...65535).contains($0) }) ?? true else {
            throw SSHError(String(localized: "Check the SSH address and port."))
        }
        if jumpProfileID == nil, !jump.isEmpty {
            // OpenSSH accepts a comma-separated chain of [user@]host[:port] hops.
            let hop = #"^(?:[A-Za-z0-9_][A-Za-z0-9_.-]*@)?(?:[A-Za-z0-9_][A-Za-z0-9_.-]*|\[[A-Fa-f0-9:]+\])(?::([0-9]{1,5}))?$"#
            let regex = try NSRegularExpression(pattern: hop)
            for part in jump.components(separatedBy: ",") {
                let ns = part as NSString
                guard let match = regex.firstMatch(in: part, range: NSRange(location: 0, length: ns.length)),
                      match.range.length == ns.length,
                      match.range(at: 1).location == NSNotFound || (1...65535).contains(Int(ns.substring(with: match.range(at: 1))) ?? 0) else {
                    throw SSHError(String(localized: "Invalid jump host."))
                }
            }
        }
        if !identityFile.isEmpty {
            let path = (identityFile as NSString).expandingTildeInPath
            guard path.hasPrefix("/"), FileManager.default.isReadableFile(atPath: path),
                  (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                throw SSHError(String(localized: "Choose a readable private key file."))
            }
        }
    }

    func sameLogin(as other: SSHProfile) -> Bool {
        address == other.address && port == other.port && jump == other.jump && jumpProfileID == other.jumpProfileID
    }

    var options: [String] {
        var args: [String] = []
        if let port { args += ["-p", String(port)] }
        if !identityFile.isEmpty { args += ["-o", "IdentitiesOnly=yes", "-i", (identityFile as NSString).expandingTildeInPath] }
        if jumpProfileID == nil, !jump.isEmpty { args += ["-J", jump] }
        return args
    }
}

struct SSHProfileGroup: Identifiable {
    let id: String
    let profiles: [SSHProfile]
    var title: String { id.isEmpty ? String(localized: "Uncategorized") : id }

    static func groups(in profiles: [SSHProfile]) -> [Self] {
        let grouped = Dictionary(grouping: profiles) { $0.category?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        return grouped.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { category in
            let sorted = grouped[category, default: []].sorted {
                let order = $0.title.localizedStandardCompare($1.title)
                return order == .orderedSame ? $0.address.localizedStandardCompare($1.address) == .orderedAscending : order == .orderedAscending
            }
            return Self(id: category, profiles: sorted)
        }
    }
}

struct SSHError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum SSHPasswords {
    // Profiles created before the bundle identifier change use this Keychain service.
    private static let service = "dev.yami.YamiTerminal.ssh"

    enum Kind: CaseIterable { case password, passphrase }

    private static func query(_ profile: SSHProfile, _ kind: Kind) -> [String: Any]? {
        let account: String
        switch kind {
        case .password:
            guard let id = profile.passwordID else { return nil }
            // Keep account names compatible with credentials saved before profile-based jumps.
            var parts = [id.uuidString, profile.address, profile.port.map(String.init) ?? "", profile.jump]
            if let hop = profile.jumpProfileID { parts.append(hop.uuidString) }
            account = parts.joined(separator: "|")
        case .passphrase:
            guard let id = profile.passphraseID else { return nil }
            account = ["key", id.uuidString, profile.identityFile].joined(separator: "|")
        }
        return [kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account]
    }

    static func read(_ profile: SSHProfile, _ kind: Kind = .password) throws -> String? {
        guard var query = query(profile, kind) else { return nil }
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        try check(status)
        return (result as? Data).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func add(_ password: String, for profile: SSHProfile, _ kind: Kind) throws {
        guard var item = query(profile, kind) else { throw CocoaError(.coderInvalidValue) }
        item[kSecAttrLabel as String] = "Yami Terminal · " + profile.title
        item[kSecValueData as String] = Data(password.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        try check(SecItemAdd(item as CFDictionary, nil))
    }

    static func remove(_ profile: SSHProfile, _ kind: Kind) throws {
        guard let item = query(profile, kind) else { return }
        let status = SecItemDelete(item as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }

    private static func check(_ status: OSStatus) throws {
        if status != errSecSuccess { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}

final class SSHProfiles {
    static let shared = SSHProfiles(folder: UserSettings.folder)
    private let file: URL
    init(folder: URL) { file = folder.appendingPathComponent("ssh-profiles.json") }

    func all() throws -> [SSHProfile] {
        do { return try JSONDecoder().decode([SSHProfile].self, from: Data(contentsOf: file)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [] }
    }

    // Resolve by stable IDs so renaming a jump profile preserves every route using it.
    static func route(to destination: SSHProfile, in profiles: [SSHProfile]) throws -> [SSHProfile] {
        var route = [destination]
        var seen: Set<UUID> = [destination.id]
        while let id = route.last?.jumpProfileID {
            guard seen.insert(id).inserted else { throw SSHError(String(localized: "The jump profiles form a loop.")) }
            guard let hop = profiles.first(where: { $0.id == id }) else {
                throw SSHError(String(localized: "The jump profile is missing. Choose another profile."))
            }
            route.append(hop)
        }
        return route.reversed()
    }

    func save(_ draft: SSHProfile, password: String, remember: Bool,
              passphrase: String, rememberPassphrase: Bool) throws -> SSHProfile {
        try draft.validate()
        var profile = draft
        var obsolete: [(SSHProfile, SSHPasswords.Kind)] = []
        var added: [SSHPasswords.Kind] = []
        do {
            try modify { profiles in
                _ = try Self.route(to: draft, in: profiles)
                let old = profiles.first { $0.id == draft.id }
                profile.passwordID = remember && old?.sameLogin(as: draft) == true ? old?.passwordID : nil
                profile.passphraseID = rememberPassphrase && old?.identityFile == draft.identityFile ? old?.passphraseID : nil
                if remember, !password.isEmpty {
                    profile.passwordID = UUID()
                    try SSHPasswords.add(password, for: profile, .password)
                    added.append(.password)
                }
                if rememberPassphrase, !draft.identityFile.isEmpty, !passphrase.isEmpty {
                    profile.passphraseID = UUID()
                    try SSHPasswords.add(passphrase, for: profile, .passphrase)
                    added.append(.passphrase)
                }
                if let old {
                    if old.passwordID != profile.passwordID { obsolete.append((old, .password)) }
                    if old.passphraseID != profile.passphraseID { obsolete.append((old, .passphrase)) }
                }
                if let index = profiles.firstIndex(where: { $0.id == profile.id }) { profiles[index] = profile }
                else { profiles.append(profile) }
            }
        } catch {
            for kind in added { try? SSHPasswords.remove(profile, kind) }
            throw error
        }
        for (old, kind) in obsolete { try SSHPasswords.remove(old, kind) }
        return profile
    }

    func delete(_ id: UUID) throws {
        var old: SSHProfile?
        try modify { profiles in
            guard !profiles.contains(where: { $0.jumpProfileID == id }) else {
                throw SSHError(String(localized: "Change the profiles that use this jump host before deleting it."))
            }
            if let index = profiles.firstIndex(where: { $0.id == id }) { old = profiles.remove(at: index) }
        }
        if let old { for kind in SSHPasswords.Kind.allCases { try SSHPasswords.remove(old, kind) } }
    }

    private func modify(_ change: (inout [SSHProfile]) throws -> Void) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                              attributes: [.posixPermissions: 0o700])
        var failure: Error?
        var coordination: NSError?
        NSFileCoordinator().coordinate(writingItemAt: file, options: .forMerging, error: &coordination) { url in
            do {
                var profiles = try all()
                try change(&profiles)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                try encoder.encode(profiles).write(to: url, options: .atomic)
            } catch { failure = error }
        }
        if let error = failure ?? coordination { throw error }
    }
}
