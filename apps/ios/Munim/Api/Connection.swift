import UIKit
import HTTPTypes
import OpenAPIRuntime
import OpenAPIURLSession

/// The shapes the server sends and takes, generated from its OpenAPI document.
typealias Api = Components.Schemas

/// The server answered, and the answer was no. `waitSeconds` is set when it said to try later.
struct Refused: Error, Equatable {
    let status: Int
    let detail: String
    var waitSeconds: Int?
}

/// The refusal inside whatever a call threw, if that is what it was.
func refusal(_ error: any Error) -> Refused? {
    (error as? Refused) ?? ((error as? ClientError)?.underlyingError as? Refused)
}

/// Whether a call failed because the server could not be reached at all, as with no connection:
/// it answered nothing, where a refusal is an answer.
func unreached(_ error: any Error) -> Bool {
    refusal(error) == nil && !cancelled(error)
}

/// Whether a call was given up because what asked for it went away, as a screen that is left.
/// That says nothing of the connection (found 2026-12-27: it was taken for having none).
func cancelled(_ error: any Error) -> Bool {
    let own = (error as? ClientError)?.underlyingError ?? error
    return own is CancellationError || (own as? URLError)?.code == .cancelled
}

/// The interface tests' way of having no connection: every call fails as one would with none.
/// Only they pass this, when they start the app.
let pretendsNoConnection = CommandLine.arguments.contains("-munim.offline")

/// What to show for a failed call: the server's reason, or that it could not be reached.
func reason(_ error: any Error) -> String {
    refusal(error)?.detail ?? "Could not reach the server."
}

/// What a browser would add to a call, which Django asks for before it changes anything: where
/// the call comes from and the token it handed out. It also turns every refusal into `Refused`,
/// so no screen reads a status for itself.
struct Gate: ClientMiddleware {
    private struct Said: Decodable {
        let detail: String?
        let wait_seconds: Int?
    }

    func intercept(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID: String,
        next: @Sendable (HTTPRequest, HTTPBody?, URL) async throws -> (HTTPResponse, HTTPBody?)
    ) async throws -> (HTTPResponse, HTTPBody?) {
        if pretendsNoConnection { throw URLError(.notConnectedToInternet) }
        var (request, body) = (request, body)
        // A form with a file in it says no length, and Django takes what has none for empty: the
        // form is put together first, so that its length is known.
        if let form = body, case .unknown = form.length {
            let whole = try await Data(collecting: form, upTo: 300 * 1024 * 1024)
            body = HTTPBody(whole)
            request.headerFields[.contentLength] = "\(whole.count)"
        }
        request.headerFields[.origin] = origin(of: baseURL)
        request.headerFields[.userAgent] = await userAgent
        if let token = HTTPCookieStorage.shared.cookies(for: baseURL)?.first(where: { $0.name == "csrftoken" })?.value {
            request.headerFields[HTTPField.Name("X-CSRFToken")!] = token
        }

        let (response, answer) = try await next(request, body, baseURL)
        guard response.status.kind != .successful else { return (response, answer) }

        var said: Said?
        if let answer, let data = try? await Data(collecting: answer, upTo: 64 * 1024) {
            said = try? JSONDecoder().decode(Said.self, from: data)
        }
        throw Refused(
            status: response.status.code,
            detail: said?.detail ?? "The server answered \(response.status.code).",
            waitSeconds: said?.wait_seconds
        )
    }
}

/// The scheme, host and port of an address, as an Origin header states them.
func origin(of url: URL) -> String {
    let port = url.port.map { ":\($0)" } ?? ""
    return "\(url.scheme ?? "https")://\(url.host() ?? "")\(port)"
}

/// How this app names itself to the server, which lists it among the owner's devices by this.
@MainActor let userAgent = "Munim-iOS/\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0") (\(thisDevice))"

/// "iPhone" or "iPad", for wording that names the one in hand.
@MainActor let thisDevice = UIDevice.current.model

/// The server writes a time with or without a fraction of a second; the app needs neither.
struct Dates: DateTranscoder {
    func encode(_ date: Date) throws -> String {
        date.formatted(.iso8601)
    }

    func decode(_ string: String) throws -> Date {
        try Date.ISO8601FormatStyle().parse(string.replacing(/\.\d+/, with: ""))
    }
}

/// A client for the Munim at `base`. Sign-in is a cookie, kept where every call of this app finds it.
func client(for base: URL) -> Client {
    Client(
        serverURL: base,
        configuration: Configuration(dateTranscoder: Dates()),
        transport: URLSessionTransport(),
        middlewares: [Gate()]
    )
}

/// The address someone typed, as the server's own: https unless they said otherwise, and no path.
func serverAddress(from typed: String) -> URL? {
    let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty,
          var parts = URLComponents(string: text.contains("://") ? text : "https://\(text)"),
          let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
          let host = parts.host, !host.isEmpty
    else { return nil }
    parts.scheme = scheme
    parts.path = ""
    parts.query = nil
    parts.fragment = nil
    parts.user = nil
    parts.password = nil
    return parts.url
}
