import SwiftUI

/// "1 API key, 1 source sign-in": what is sealed now, or that nothing is yet. (The web app's `sealedNow`.)
func sealedNow(keys: Int, signIns: Int) -> String {
    func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }
    let parts = [keys > 0 ? count(keys, "API key", "API keys") : nil, signIns > 0 ? count(signIns, "source sign-in", "source sign-ins") : nil]
    let said = parts.compactMap { $0 }.joined(separator: ", ")
    return said.isEmpty ? "Nothing yet" : said
}

/// How the way to the server stands, in the web app's words. A phone is never the machine Munim runs on.
func connection(to server: URL?) -> (says: String, plain: Bool) {
    server?.scheme == "https" ? ("Encrypted (https)", false) : ("Not encrypted (http): others on the network can read it", true)
}

/// What Munim encrypts and what it does not, how the owner signs in, and the two things that
/// can be done with all their data: take a copy, and delete it.
struct SecurityView: View {
    @Environment(Session.self) private var session
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    @State private var facts: Api.SecurityOut?
    @State private var lock: Api.LockSettings?
    @State private var refused: String?
    @State private var changing = false
    @State private var deleting = false
    @State private var exported: URL?
    @State private var exporting = false
    @State private var said: String?

    private static let masterKey = [
        "file": "A file in the data folder, master.key",
        "unmade": "Not made yet: a file in the data folder, once a key is stored",
        "environment": "Set by this install (MUNIM_MASTER_KEY)",
    ]

    private var byCode: Bool { session.signIn != .passphrase }

    var body: some View {
        List {
            encryption
            signIn
            data
        }
        .font(.sans(15.5))
        .scrollContentBackground(.hidden)
        .background(theme.bg)
        .readable()
        .navigationTitle("Security and data")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            _ = try? await session.attempt { api in
                facts = try await api.accountApiSecurity().ok.body.json
                if !byCode { lock = try await api.accountApiGetLockSettings().ok.body.json }
            }
        }
        .sheet(isPresented: $changing) { ChangePassphrase() }
        .sheet(isPresented: $deleting) {
            DeleteAll {
                reader.forget()
                said = "Everything was deleted."
            }
        }
    }

    /// Every line is something this install does. The wording is the web app's, which the owner
    /// approved, with "this app" where a browser says "the browser".
    private var encryption: some View {
        Section {
            HStack(spacing: 8) {
                Circle().fill(theme.ok).frame(width: 8, height: 8)
                Text("Secrets are sealed").font(.sans(16, .semibold))
            }
            Text("API keys and sign-ins to sources are encrypted with this install's master key before they are stored, and are never sent back to this app. What you read, save and highlight is kept as plain text in the database, so that search and Ask can work. Encrypting the disk it sits on is up to whoever runs this server.")
                .foregroundStyle(theme.mute)
            LabeledContent("Master key", value: facts.map { Self.masterKey[$0.masterKey.rawValue] ?? "" } ?? "Checking")
            LabeledContent("Sealed now", value: facts.map { sealedNow(keys: $0.sealed, signIns: $0.signIns) } ?? "Checking")
            if !byCode { LabeledContent("Passphrase", value: "Kept only as a hash, never as written") }
            LabeledContent("Connection") {
                Text(connection(to: session.server).says).foregroundStyle(connection(to: session.server).plain ? theme.a3 : theme.mute)
            }
        } header: {
            SectionLabel("Encryption")
        }
        .listRowBackground(theme.panel)
        .listRowSeparatorTint(Theme.rule)
    }

    @ViewBuilder private var signIn: some View {
        Section {
            if byCode {
                Text((session.signIn == .email
                        ? "You sign in with a code sent to the owner's email address, which is set where this install runs."
                        : "You sign in with a code that Munim writes to its own log on the server, where whoever runs this install can read it.")
                    + " There is no passphrase and no idle lock: a device stays signed in for 30 days, or until you sign it out.")
                    .foregroundStyle(theme.mute)
            } else {
                Picker("Lock when idle", selection: Binding { lock?.minutes?.rawValue ?? 0 } set: { minutes in
                    Task {
                        do {
                            lock = try await session.attempt { try await $0.accountApiPutLockSettings(body: .json(.init(minutes: .init(rawValue: minutes)))).ok.body.json } ?? lock
                            refused = nil
                        } catch {
                            refused = reason(error)
                        }
                    }
                }) {
                    Text("Never").tag(0)
                    Text("After 5 minutes").tag(5)
                    Text("After 15 minutes").tag(15)
                    Text("After 1 hour").tag(60)
                }
                .tint(theme.mute)
                .disabled(lock == nil)
                Button("Change passphrase") { changing = true }
                if let refused { StatusLine(text: refused, bad: true) }
            }
        } header: {
            SectionLabel("Signing in")
        } footer: {
            if !byCode { Text(lock?.minutes == nil ? "Munim stays open until you sign out." : "Time without activity, on every device.") }
        }
        .listRowBackground(theme.panel)
        .listRowSeparatorTint(Theme.rule)
    }

    private var data: some View {
        Section {
            if let exported {
                ShareLink("Save or share the archive", item: exported)
            } else {
                Button(exporting ? "Preparing the archive…" : "Export everything", action: export).disabled(exporting)
            }
            Button("Delete all data") { deleting = true }.tint(theme.a3)
            if let said { StatusLine(text: said) }
        } header: {
            SectionLabel("Your data")
        } footer: {
            Text("Export downloads everything Munim holds as an archive of JSON and text files, except the API keys you gave it. Deleting removes every feed, item, highlight, connection and API key, after you confirm with \(byCode ? "a code made for it" : "your passphrase"). Your \(byCode ? "devices stay" : "passphrase and devices stay").")
        }
        .listRowBackground(theme.panel)
        .listRowSeparatorTint(Theme.rule)
    }

    /// Asks the server for the archive, which arrives as a file, and offers it to the share sheet.
    private func export() {
        guard let server = session.server else { return }
        exporting = true
        Task {
            defer { exporting = false }
            do {
                let (file, response) = try await URLSession.shared.download(from: server.appending(path: "api/export"))
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Refused(status: 0, detail: "The archive could not be made.") }
                let named = FileManager.default.temporaryDirectory.appending(path: response.suggestedFilename ?? "munim-export.zip")
                try? FileManager.default.removeItem(at: named)
                try FileManager.default.moveItem(at: file, to: named)
                exported = named
                said = nil
            } catch {
                said = nil
                refused = reason(error)
            }
        }
    }
}

/// A passphrase install's own: the current passphrase, then the new one twice.
private struct ChangePassphrase: View {
    @Environment(Session.self) private var session
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var current = ""
    @State private var new = ""
    @State private var again = ""
    @State private var refused: Refused?
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Field(label: "Current passphrase") {
                        SecureField("", text: $current).textContentType(.password).accessibilityLabel("Current passphrase")
                    }
                    Field(label: "New passphrase", hint: "At least 12 characters. A few unrelated words work well") {
                        SecureField("", text: $new).textContentType(.newPassword).accessibilityLabel("New passphrase")
                    }
                    Field(label: "Repeat new passphrase") {
                        SecureField("", text: $again).textContentType(.newPassword).accessibilityLabel("Repeat new passphrase")
                    }
                } header: {
                    // What went wrong is said above the fields, where the keyboard does not cover it.
                    if let refused {
                        StatusLine(text: refused.waitSeconds.map { "\(refused.detail) Try again in \($0) seconds." } ?? refused.detail, bad: true).textCase(nil)
                    } else if !again.isEmpty, again != new {
                        StatusLine(text: "The two do not match.", bad: true).textCase(nil)
                    }
                }
                .listRowBackground(theme.panel)
            }
            .scrollContentBackground(.hidden)
            .background(theme.bg)
            .navigationTitle("Change passphrase")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Change") {
                        // Always live: pressed with something missing, it says what.
                        guard !current.isEmpty, !new.isEmpty else {
                            refused = Refused(status: 0, detail: "Type your current passphrase, and the new one twice")
                            return
                        }
                        guard new == again else {
                            refused = Refused(status: 0, detail: "The two do not match.")
                            return
                        }
                        busy = true
                        Task {
                            do {
                                let changed = try await session.attempt { try await $0.accountApiChangePassphrase(body: .json(.init(current: current, new: new))).noContent }
                                if changed != nil { FaceUnlock.keep(new) }
                                dismiss()
                            } catch {
                                refused = refusal(error) ?? Refused(status: 0, detail: reason(error))
                                current = ""
                            }
                            busy = false
                        }
                    }
                    .disabled(busy)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Deleting everything is confirmed with the passphrase, or where sign-in is by a code, with a
/// code made for this. It cannot be undone, and says so before anything is typed.
private struct DeleteAll: View {
    @Environment(Session.self) private var session
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let done: () -> Void
    @State private var secret = ""
    @State private var refused: String?
    @State private var busy = false

    private var byCode: Bool { session.signIn != .passphrase }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Field(label: byCode ? "Code" : "Passphrase") {
                        if byCode {
                            TextField("", text: $secret).keyboardType(.numberPad).textContentType(.oneTimeCode).font(.meta(20, .semibold)).accessibilityLabel("Code")
                        } else {
                            SecureField("", text: $secret).textContentType(.password).accessibilityLabel("Passphrase")
                        }
                    }
                    Button("Delete everything", role: .destructive, action: delete).disabled(busy || secret.isEmpty)
                } header: {
                    Text(byCode
                        ? "This cannot be undone. A code was \(session.signIn == .email ? "sent to your email" : "written to the server's log"): enter it to confirm."
                        : "This cannot be undone. Enter your passphrase to confirm.")
                        .font(.sans(15))
                        .foregroundStyle(theme.ink)
                        .textCase(nil)
                } footer: {
                    if let refused { StatusLine(text: refused, bad: true) }
                }
                .listRowBackground(theme.panel)
            }
            .scrollContentBackground(.hidden)
            .background(theme.bg)
            .navigationTitle("Delete all data")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task {
                // Where sign-in is by a code there is no passphrase: a code made for this confirms it.
                guard byCode else { return }
                do {
                    _ = try await session.attempt { try await $0.accountApiSendConfirmCode().noContent }
                } catch {
                    // Sent a moment ago: that code is still the one to enter.
                    if refusal(error)?.status != 429 { refused = reason(error) }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func delete() {
        busy = true
        Task {
            do {
                let confirm = byCode ? Api.ConfirmIn(code: secret) : Api.ConfirmIn(passphrase: secret)
                _ = try await session.attempt { try await $0.accountApiDeleteAll(body: .json(confirm)).noContent }
                done()
                dismiss()
            } catch {
                let said = refusal(error)
                refused = said?.status == 403
                    ? (byCode ? "That code is not right, or is no longer good." : "That passphrase is not right.")
                    : said?.waitSeconds.map { "\(said?.detail ?? "") Try again in \($0) seconds." } ?? reason(error)
                secret = ""
            }
            busy = false
        }
    }
}
