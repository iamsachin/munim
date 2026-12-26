import SwiftUI

/// The frame every screen before the reader shares: the wordmark, a question, and what answers it.
private struct EntryPage<Content: View>: View {
    @Environment(\.theme) private var theme
    @Environment(\.horizontalSizeClass) private var room
    let title: String
    let lead: String
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Brand()
                VStack(alignment: .leading, spacing: 8) {
                    Text(title).font(.sans(28, .semibold, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader)
                    Text(lead).font(.sans(16)).foregroundStyle(theme.mute)
                }
                content
            }
            // A column of its own, or an iPad draws the field and its button from edge to edge.
            .frame(maxWidth: 400, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.top, room == .regular ? 120 : 56)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(theme.bg)
        .foregroundStyle(theme.ink)
    }
}

/// A small line of explanation under a control.
private struct Note: View {
    @Environment(\.theme) private var theme
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.sans(13.5, relativeTo: .footnote)).foregroundStyle(theme.mute)
    }
}

/// What a refused attempt says, and how long the server said to wait.
private struct Refusal: View {
    let refused: Refused?

    var body: some View {
        if let refused {
            StatusLine(text: refused.waitSeconds.map { "\(refused.detail) Try again in \($0) seconds." } ?? refused.detail, bad: true)
        }
    }
}

/// First run of the app, or after "Use another server": which Munim to read from.
struct ConnectView: View {
    @Environment(Session.self) private var session
    @State private var address = ""
    @State private var busy = false
    @State private var refused: Refused?
    @FocusState private var typing: Bool

    var body: some View {
        EntryPage(
            title: "Where is your Munim?",
            lead: "This app reads from the Munim you or someone you trust runs. Enter its address to connect."
        ) {
            VStack(alignment: .leading, spacing: 6) {
                SectionLabel("Server address")
                TextField("munim.example.com", text: $address)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .focused($typing)
                    .onSubmit(connect)
                    .modifier(MunimField(focused: typing))
                    .accessibilityLabel("Server address")
            }
            if case .unreachable(let why) = session.place, refused == nil {
                StatusLine(text: why, bad: true)
            }
            Refusal(refused: refused)
            Button(busy ? "Looking for it…" : "Continue", action: connect)
                .buttonStyle(MunimButton())
                .disabled(busy)
            Note("An address without https:// is tried over https.")
        }
        .onAppear {
            address = session.server?.absoluteString ?? ""
            typing = session.server == nil
        }
    }

    private func connect() {
        guard !busy else { return }
        guard !address.trimmingCharacters(in: .whitespaces).isEmpty else {
            refused = Refused(status: 0, detail: "Type the address of your Munim")
            return
        }
        busy = true
        refused = nil
        Task {
            do { try await session.connect(to: address) } catch { refused = refusal(error) }
            busy = false
        }
    }
}

/// Signing in, the way this install does it: by its passphrase, or by a code it sends its owner.
struct SignInView: View {
    @Environment(Session.self) private var session
    @Environment(\.theme) private var theme
    @State private var secret = ""
    @State private var sent = false
    @State private var busy = false
    @State private var refused: Refused?
    @FocusState private var typing: Bool

    private var byCode: Bool { session.signIn != .passphrase }
    private var host: String { session.server?.host() ?? "the server" }

    var body: some View {
        EntryPage(
            title: byCode && sent ? "Enter the code" : "Sign in",
            lead: lead
        ) {
            if byCode && !sent {
                Button(busy ? "Sending…" : "Send me a code", action: send).buttonStyle(MunimButton()).disabled(busy)
            } else {
                if byCode {
                    CodeField(code: $secret, focused: $typing)
                } else {
                    Field(label: "Passphrase") {
                        SecureField("", text: $secret)
                            .textContentType(.password)
                            .submitLabel(.go)
                            .focused($typing)
                            .onSubmit(enter)
                            .modifier(MunimField(focused: typing))
                            .accessibilityLabel("Passphrase")
                    }
                }
                Button(busy ? "Signing in…" : "Sign in", action: enter)
                    .buttonStyle(MunimButton())
                    .disabled(busy)
                if byCode {
                    Button("Send another code", action: send).font(.sans(15, .semibold)).tint(theme.accent).disabled(busy)
                }
            }
            Refusal(refused: refused)
            Button("Use another server", action: session.forget).frame(minHeight: 44).contentShape(.rect)
                .font(.sans(15, .semibold))
                .tint(theme.mute)
                .padding(.top, 8)
        }
        .onChange(of: secret) {
            // A whole code is sent as soon as it is typed or pasted from the message.
            if byCode, secret.count == CodeField.digits { enter() }
        }
    }

    private var lead: String {
        switch session.signIn {
        case .passphrase: "Enter the passphrase of the Munim at \(host)."
        case .email where sent: "Eight digits, sent to the owner's email address. It works once, for ten minutes, and only in this app."
        case .email: "The Munim at \(host) sends a code to its owner's email address. It cannot be sent anywhere else."
        case .log where sent: "Eight digits, written to the server's log. It works once, for ten minutes, and only in this app."
        case .log: "The Munim at \(host) has no mail, so it writes a code to its own log on the server, where whoever runs it can read it."
        }
    }

    private func send() {
        attempt {
            do {
                _ = try await $0.accountApiSendSignInCode().noContent
            } catch {
                // Told to wait: one was sent a moment ago, so there is a code to enter.
                guard refusal(error)?.status == 429 else { throw error }
                refused = refusal(error)
            }
            sent = true
            typing = true
        }
    }

    private func enter() {
        // The button is always live: pressed too soon, it says what is missing.
        guard byCode ? secret.count == CodeField.digits : !secret.isEmpty else {
            refused = Refused(status: 0, detail: byCode ? "Type all \(CodeField.digits) digits of the code" : "Type your passphrase")
            return
        }
        attempt {
            let session = byCode
                ? try await $0.accountApiSignInWithCode(body: .json(.init(code: secret))).ok.body.json
                : try await $0.accountApiSignIn(body: .json(.init(passphrase: secret))).ok.body.json
            // Kept before the session is taken, which puts this screen away.
            if !byCode { FaceUnlock.keep(secret) }
            self.session.took(session)
        }
    }

    private func attempt(_ work: @escaping (Client) async throws -> Void) {
        guard !busy, let api = session.api else { return }
        busy = true
        refused = nil
        Task {
            do {
                try await work(api)
            } catch {
                refused = refusal(error) ?? Refused(status: 0, detail: reason(error))
                // By the other way in: the install has changed how it signs in since it was asked.
                if refused?.status == 409 { await session.ask() }
                secret = ""
            }
            busy = false
        }
    }
}

/// The eight digits of a code, drawn as eight cells over one field, so that the keyboard offers
/// the code from the message and a paste fills them all.
struct CodeField: View {
    static let digits = 8
    @Environment(\.theme) private var theme
    @Binding var code: String
    var focused: FocusState<Bool>.Binding

    var body: some View {
        let typed = Array(code)
        HStack(spacing: 6) {
            ForEach(0..<Self.digits, id: \.self) { at in
                Text(at < typed.count ? String(typed[at]) : " ")
                    .font(.mono(22, .semibold))
                    .frame(maxWidth: 40, minHeight: 52)
                    .background(theme.card, in: .rect(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(at == typed.count && focused.wrappedValue ? theme.accent : theme.line))
                    .padding(.leading, at == 4 ? 8 : 0)
            }
        }
        .accessibilityHidden(true)
        .overlay {
            // No placeholder: it would show through the first cell. The cells are what is seen.
            TextField("", text: $code)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .focused(focused)
                .foregroundStyle(.clear)
                .tint(.clear)
                .accessibilityLabel("Code")
        }
        .onChange(of: code) {
            let digits = String(code.filter(\.isNumber).prefix(Self.digits))
            if digits != code { code = digits }
        }
    }
}

/// A passphrase install locks a session left idle. The passphrase opens it again.
struct UnlockView: View {
    @Environment(Session.self) private var session
    @Environment(\.theme) private var theme
    @State private var passphrase = ""
    @State private var busy = false
    @State private var refused: Refused?
    @FocusState private var typing: Bool
    /// "Face ID", while this iPhone can unlock with it and the owner has not chosen to type.
    @State private var face = FaceUnlock.kept ? FaceUnlock.name : nil

    var body: some View {
        if let face {
            EntryPage(title: "Munim is locked", lead: "This session was left idle.") {
                Button(busy ? "Unlocking…" : "Unlock with \(face)", action: recognise).buttonStyle(MunimButton()).disabled(busy)
                Refusal(refused: refused)
                Button("Use the passphrase") {
                    self.face = nil
                    refused = nil
                }
                .buttonStyle(MunimButton(quiet: true))
                Button("Sign out") { Task { await session.signOut() } }.font(.sans(15, .semibold)).tint(theme.mute)
            }
        } else {
            form
        }
    }

    private var form: some View {
        EntryPage(title: "Locked", lead: "Munim locked this session after it was left idle. Enter the passphrase to carry on.") {
            Field(label: "Passphrase") {
                SecureField("", text: $passphrase)
                    .textContentType(.password)
                    .submitLabel(.go)
                    .focused($typing)
                    .onSubmit(unlock)
                    .modifier(MunimField(focused: typing))
                    .accessibilityLabel("Passphrase")
            }
            Button(busy ? "Unlocking…" : "Unlock", action: unlock).buttonStyle(MunimButton()).disabled(busy)
            Refusal(refused: refused)
            Button("Sign out") { Task { await session.signOut() } }.font(.sans(15, .semibold)).tint(theme.mute)
        }
    }

    private func recognise() {
        guard !busy else { return }
        busy = true
        Task {
            let kept = await FaceUnlock.read()
            busy = false
            // Not recognised, or cancelled: iOS has said so, and both ways in are still here.
            guard let kept else { return }
            passphrase = kept
            unlock()
        }
    }

    private func unlock() {
        guard !busy, let api = session.api else { return }
        guard !passphrase.isEmpty else {
            refused = Refused(status: 0, detail: "Type your passphrase")
            return
        }
        busy = true
        refused = nil
        Task {
            do {
                let opened = try await api.accountApiUnlock(body: .json(.init(passphrase: passphrase))).ok.body.json
                if face == nil { FaceUnlock.keep(passphrase) }
                session.took(opened)
            } catch {
                refused = refusal(error) ?? Refused(status: 0, detail: reason(error))
                // What was kept is the passphrase no more: it was changed elsewhere.
                if refused?.status == 403, face != nil {
                    FaceUnlock.clear()
                    face = nil
                    refused = Refused(status: 0, detail: "The passphrase has changed. Type the new one.")
                }
                if refused?.status == 401 { session.refused(error) }
                passphrase = ""
            }
            busy = false
        }
    }
}

/// A Munim nobody has set up yet. On an install that signs in by passphrase, the first person
/// to open it chooses the passphrase; one that signs in by a code has nothing to choose.
struct SetupNotice: View {
    @Environment(Session.self) private var session
    @Environment(\.theme) private var theme
    @State private var passphrase = ""
    @State private var again = ""
    @State private var busy = false
    @State private var refused: Refused?

    private var host: String { session.server?.host() ?? "that address" }

    var body: some View {
        EntryPage(
            title: "Set up Munim",
            lead: "The Munim at \(host) has no owner yet. Choose the passphrase that signs you in to it."
        ) {
            Field(label: "Passphrase", hint: "At least 12 characters. A few unrelated words work well") {
                SecureField("", text: $passphrase).textContentType(.newPassword).modifier(MunimField()).accessibilityLabel("Passphrase")
            }
            Field(label: "Repeat passphrase", wrong: !again.isEmpty && again != passphrase ? "The two do not match." : nil) {
                SecureField("", text: $again).textContentType(.newPassword).submitLabel(.go).onSubmit(setUp).modifier(MunimField()).accessibilityLabel("Repeat passphrase")
            }
            Refusal(refused: refused)
            Button(busy ? "Setting up…" : "Set up Munim", action: setUp)
                .buttonStyle(MunimButton())
                .disabled(busy)
            Button("Use another server", action: session.forget).frame(minHeight: 44).contentShape(.rect).font(.sans(15, .semibold)).tint(theme.mute)
        }
    }

    private func setUp() {
        guard !busy, let api = session.api else { return }
        guard !passphrase.isEmpty, passphrase == again else {
            refused = Refused(status: 0, detail: passphrase.isEmpty ? "Type a passphrase, twice" : "The two do not match.")
            return
        }
        busy = true
        refused = nil
        Task {
            do {
                session.took(try await api.accountApiSetup(body: .json(.init(passphrase: passphrase))).ok.body.json)
            } catch {
                refused = refusal(error) ?? Refused(status: 0, detail: reason(error))
                // Someone else set it up meanwhile, or it signs in another way: ask where it stands.
                if refused?.status == 409 { await session.ask() }
            }
            busy = false
        }
    }
}
