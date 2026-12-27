import Foundation
import Observation

/// Which Munim this app reads from, and where its sign-in stands there.
@MainActor @Observable final class Session {
    enum Place: Equatable {
        /// Not asked yet.
        case starting
        /// No server has been named.
        case noServer
        /// The server named did not answer.
        case unreachable(String)
        /// It has no owner yet: that is done in a browser.
        case setup
        case signedOut
        case locked
        case open
    }

    private(set) var place = Place.starting {
        // The share extension saves as the owner only while this app is signed in.
        didSet { handOver() }
    }
    /// The server cannot be reached, and what is on screen is what this iPhone keeps (owner's
    /// request, 2026-12-10). Whether the session is still open there cannot be asked: it was
    /// when last heard of, which is what lets the kept items be read.
    private(set) var offline = false
    /// How often the app has been come back to since it was opened: what is on screen then is
    /// asked for again.
    private(set) var returns = 0
    private(set) var server: URL?
    private(set) var api: Client?
    /// How this install signs its owner in: by passphrase, by a mailed code, or by a code in its log.
    private(set) var signIn = Api.SessionOut.SignInPayload.passphrase

    private let kept: UserDefaults
    private static let key = "munim.server"

    init(_ kept: UserDefaults = .standard) {
        self.kept = kept
        // Kept as text, so that a test can name the server on the command line.
        if let server = kept.string(forKey: Self.key).flatMap(URL.init(string:)) {
            self.server = server
            // Before the first call: a sign-in that iOS had not yet written to disk when the
            // app was last closed is taken back from the keychain.
            Handoff.restore(for: server)
            api = client(for: server)
        }
    }

    /// Asks the server where the session stands. Called at launch and whenever the app comes back.
    func ask() async {
        guard let api else {
            place = .noServer
            return
        }
        do {
            var session = try await api.accountApiSession().ok.body.json
            // At launch only: iOS can hold an older sign-in than the one in the keychain.
            if place == .starting, session.state == .signedOut, let server, Handoff.replace(for: server) {
                session = try await api.accountApiSession().ok.body.json
            }
            took(session)
            offline = false
        } catch {
            if cancelled(error) { return }
            // A session that was open stays on screen: what is already loaded can still be read.
            // One that was open when the app was last used is taken to be still, with no server
            // to ask, so that what this iPhone keeps can be read.
            if place == .open || (unreached(error) && Kept.on && Kept.standard.about.open) {
                offline = unreached(error)
                place = .open
            } else {
                place = .unreachable(reason(error))
            }
        }
    }

    /// The app is on screen again after others were.
    func cameBack() async {
        await ask()
        returns += 1
    }

    /// A call could not reach the server, or one has again: said by whatever made the call.
    func reached(_ did: Bool) {
        if place == .open, offline == did { offline = !did }
    }

    /// Finds the Munim at the address typed, and remembers it if one answers.
    func connect(to typed: String) async throws {
        guard let address = serverAddress(from: typed) else {
            throw Refused(status: 0, detail: "That is not an address Munim can be reached at.")
        }
        let found = client(for: address)
        do {
            _ = try await found.munimApiHealth().ok
            let session = try await found.accountApiSession().ok.body.json
            server = address
            api = found
            kept.set(address.absoluteString, forKey: Self.key)
            took(session)
        } catch {
            throw Refused(status: 0, detail: refusal(error)?.detail ?? "No Munim answered at \(address.host() ?? typed).")
        }
    }

    /// What the server said the session is, after a sign-in, an unlock or a question.
    func took(_ session: Api.SessionOut) {
        signIn = session.signIn
        place = switch session.state {
        case .setup: .setup
        case .signedOut: .signedOut
        case .locked: .locked
        case .open: .open
        }
    }

    /// A call was refused. True if that was because the session is locked or over, in which case
    /// the app shows that as a whole and the screen that made the call has nothing to add.
    @discardableResult func refused(_ error: any Error) -> Bool {
        switch refusal(error)?.status {
        case 401: place = .signedOut
        case 423: place = .locked
        default: return false
        }
        return true
    }

    /// Runs a call whose refusal the screen wants to show: it throws the server's reason, unless
    /// the session is locked or over, which is the app's to show.
    func attempt<T>(_ work: (Client) async throws -> T) async throws -> T? {
        guard let api else { return nil }
        do {
            return try await work(api)
        } catch {
            if refused(error) { return nil }
            throw error
        }
    }

    func signOut() async {
        _ = try? await api?.accountApiSignOut()
        place = .signedOut
    }

    /// Leaves the sign-in where "Save to Munim" finds it, or takes it away once there is none.
    private func handOver() {
        switch place {
        case .open, .locked:
            // What is kept can be read with no connection only after a session that was open.
            Kept.standard.about.open = place == .open
            guard let server else { return }
            let cookies = HTTPCookieStorage.shared.cookies(for: server) ?? []
            Handoff.keep(.init(server: server, cookies: Dictionary(cookies.map { ($0.name, $0.value) }) { $1 }))
        case .signedOut, .setup, .noServer:
            Handoff.clear()
            FaceUnlock.clear()
            // Nothing of the owner's reading outlives their sign-in on this iPhone.
            Kept.standard.clear()
            offline = false
        case .starting, .unreachable:
            // Not known: what was left stays as it was.
            break
        }
    }

    /// Forgets the server, to name another. Its sign-in cookie goes with it.
    func forget() {
        if let server {
            HTTPCookieStorage.shared.cookies(for: server)?.forEach(HTTPCookieStorage.shared.deleteCookie)
        }
        kept.removeObject(forKey: Self.key)
        server = nil
        api = nil
        place = .noServer
    }
}
