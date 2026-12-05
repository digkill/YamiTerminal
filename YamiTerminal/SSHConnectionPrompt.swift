import AppKit
import SwiftUI

final class SSHConnectionPrompt {
    func present(in parent: NSWindow?, connect: @escaping (SSHSession) -> Void) {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 500, height: 460),
                            styleMask: [.titled], backing: .buffered, defer: false)
        panel.title = String(localized: "New SSH Tab…")
        panel.isReleasedWhenClosed = false
        let form = SSHProfileForm { session in
            if let parent { parent.endSheet(panel) } else { NSApp.stopModal() }
            panel.orderOut(nil)
            panel.contentView = nil
            if let session { DispatchQueue.main.async { connect(session) } }
        }
        let host = NSHostingView(rootView: form)
        panel.contentView = host
        panel.setContentSize(host.fittingSize)
        if let parent { parent.beginSheet(panel) } else { panel.center(); NSApp.runModal(for: panel) }
    }
}

private struct SSHProfileForm: View {
    private enum JumpChoice: Hashable {
        case direct, manual, profile(UUID)
    }
    let finish: (SSHSession?) -> Void
    @State private var profiles: [SSHProfile] = []
    @State private var selected: UUID?
    @State private var draft = SSHProfile()
    @State private var port = ""
    @State private var password = ""
    @State private var remember = false
    @State private var passphrase = ""
    @State private var rememberPassphrase = false
    @State private var jumpChoice = JumpChoice.direct
    @State private var error = ""
    @State private var confirmingDelete = false
    private var groups: [SSHProfileGroup] { SSHProfileGroup.groups(in: profiles) }
    private var original: SSHProfile? { profiles.first { $0.id == selected } }
    private var hasSavedPassword: Bool { original?.passwordID != nil && original?.sameLogin(as: normalized) == true }
    private var normalized: SSHProfile {
        var result = draft
        result.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let category = (draft.category ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        result.category = category.isEmpty ? nil : category
        result.address = draft.address.trimmingCharacters(in: .whitespacesAndNewlines)
        result.jump = jumpChoice == .manual ? draft.jump.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        if case .profile(let id) = jumpChoice { result.jumpProfileID = id } else { result.jumpProfileID = nil }
        result.port = Int(port)
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Form {
                Picker(String(localized: "SSH profile"), selection: Binding(get: { selected }, set: select)) {
                    Text(String(localized: "New connection")).tag(nil as UUID?)
                    ForEach(groups) { group in
                        Section(header: Text(verbatim: group.title)) {
                            ForEach(group.profiles) { profile in Text(verbatim: profile.title).tag(Optional(profile.id)) }
                        }
                    }
                }
                Divider()
                TextField(String(localized: "Profile name"), text: $draft.name, prompt: Text(String(localized: "Optional")))
                LabeledContent(String(localized: "Category")) {
                    HStack {
                        TextField(String(localized: "Category"), text: Binding(get: { draft.category ?? "" },
                                                                               set: { draft.category = $0 }),
                                  prompt: Text(String(localized: "Uncategorized")))
                            .labelsHidden()
                        Menu {
                            Button(String(localized: "Uncategorized")) { draft.category = nil }
                            ForEach(groups.filter { !$0.id.isEmpty }) { group in
                                Button { draft.category = group.id } label: { Text(verbatim: group.title) }
                            }
                        } label: { Image(systemName: "folder") }
                        .fixedSize()
                        .accessibilityLabel(String(localized: "Choose category"))
                        .help(String(localized: "Choose category"))
                    }
                }
                TextField(String(localized: "SSH Destination"), text: $draft.address, prompt: Text(verbatim: "user@host"))
                TextField(String(localized: "Port"), text: $port, prompt: Text(verbatim: "22"))
                HStack {
                    TextField(String(localized: "Private key"), text: Binding(get: { draft.identityFile }, set: setKey))
                    Button(String(localized: "Choose…"), action: chooseKey)
                }
                SecureField(String(localized: "Key passphrase"), text: $passphrase,
                            prompt: Text(rememberPassphrase && original?.passphraseID != nil && original?.identityFile == draft.identityFile
                                         ? String(localized: "Saved in Keychain") : String(localized: "Optional")))
                    .disabled(draft.identityFile.isEmpty)
                Toggle(String(localized: "Save passphrase in Keychain"), isOn: $rememberPassphrase)
                    .disabled(normalized.name.isEmpty || draft.identityFile.isEmpty)
                LabeledContent(String(localized: "Jump host")) {
                    HStack {
                        Picker(String(localized: "Jump host"), selection: $jumpChoice) {
                            Text(String(localized: "Direct connection")).tag(JumpChoice.direct)
                            ForEach(profiles.filter { $0.id != draft.id }) { hop in
                                Text(verbatim: hop.name).tag(JumpChoice.profile(hop.id))
                                    .disabled((try? SSHProfiles.route(to: hop, in: profiles))?.contains { $0.id == draft.id } != false)
                            }
                            Divider()
                            Text(String(localized: "Enter address…")).tag(JumpChoice.manual)
                        }
                        .labelsHidden()
                        if jumpChoice == .manual {
                            TextField(String(localized: "Jump host"), text: $draft.jump, prompt: Text(verbatim: "user@bastion:22"))
                                .labelsHidden()
                        }
                    }
                }
                SecureField(String(localized: "Password"), text: $password,
                            prompt: Text(hasSavedPassword && remember ? String(localized: "Saved in Keychain") : String(localized: "Optional")))
                Toggle(String(localized: "Save password in Keychain"), isOn: $remember)
                    .disabled(normalized.name.isEmpty)
            }
            if !error.isEmpty { Text(verbatim: error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                if selected != nil {
                    Button(String(localized: "Delete profile"), role: .destructive) { confirmingDelete = true }
                }
                Button(String(localized: "Save")) { submit(connect: false) }
                    .disabled(normalized.name.isEmpty || draft.address.isEmpty)
                Spacer()
                Button(String(localized: "Cancel")) { finish(nil) }.keyboardShortcut(.cancelAction)
                Button(normalized.name.isEmpty ? String(localized: "Connect") : String(localized: "Save and Connect")) { submit(connect: true) }
                    .disabled(draft.address.isEmpty).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 560)
        .onAppear { reload() }
        .alert(String(localized: "Delete SSH profile?"), isPresented: $confirmingDelete) {
            Button(String(localized: "Cancel"), role: .cancel) {}
            Button(String(localized: "Delete profile"), role: .destructive) {
                guard let selected else { return }
                do { try SSHProfiles.shared.delete(selected); reload(); select(nil) }
                catch { self.error = error.localizedDescription }
            }
        }
    }

    private func reload() {
        do { profiles = try SSHProfiles.shared.all().sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
        catch { self.error = error.localizedDescription }
    }

    private func select(_ id: UUID?) {
        selected = id
        draft = profiles.first { $0.id == id } ?? SSHProfile()
        port = draft.port.map(String.init) ?? ""
        password = ""
        remember = draft.passwordID != nil
        passphrase = ""
        rememberPassphrase = draft.passphraseID != nil
        jumpChoice = draft.jumpProfileID.map(JumpChoice.profile) ?? (draft.jump.isEmpty ? .direct : .manual)
        error = ""
    }

    private func setKey(_ path: String) {
        guard path != draft.identityFile else { return }
        draft.identityFile = path
        passphrase = ""
        rememberPassphrase = original?.identityFile == path && original?.passphraseID != nil
    }

    private func chooseKey() {
        let picker = NSOpenPanel()
        picker.showsHiddenFiles = true
        picker.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")
        if picker.runModal() == .OK, let url = picker.url { setKey(url.path) }
    }

    private func submit(connect: Bool) {
        do {
            var profile = normalized
            if !port.isEmpty && profile.port == nil { throw SSHError(String(localized: "Check the SSH address and port.")) }
            if jumpChoice == .manual && profile.jump.isEmpty { throw SSHError(String(localized: "Invalid jump host.")) }
            try profile.validate()
            if !profile.name.isEmpty {
                profile = try SSHProfiles.shared.save(profile, password: password, remember: remember,
                                                      passphrase: passphrase, rememberPassphrase: rememberPassphrase)
            } else {
                // A one-off connection edited from a saved profile has its own identity.
                profile.id = UUID()
                profile.passwordID = nil
                profile.passphraseID = nil
            }
            if connect {
                finish(try SSHSession.connection(to: profile, profiles: SSHProfiles.shared.all(),
                                                 password: password, passphrase: passphrase))
            } else {
                reload()
                select(profile.id)
            }
        } catch { self.error = error.localizedDescription }
    }
}
