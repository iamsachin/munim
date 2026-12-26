import Foundation
import Observation

// What "Save to Munim" does with a link, apart from drawing it. It is here, with the API client,
// so that the app's tests can run it against a real server: the share sheet itself is drawn by
// iOS where no test can press it.

/// Whether an address is a web address, which is all that can be saved.
func linked(_ url: URL) -> Bool { ["http", "https"].contains(url.scheme?.lowercased() ?? "") }

/// The first web address in a piece of text, as an app shares one beside a title.
func firstLink(in text: String) -> URL? {
    let finder = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    let found = finder?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? []
    return found.compactMap(\.url).first(where: linked)
}

/// What became of the link, for the card to say.
@MainActor @Observable final class Saving {
    enum Stage: Equatable {
        case working
        case kept
        case failed(String)
    }

    var stage = Stage.working
    var address = ""

    func save(_ url: URL?, then close: @MainActor () -> Void) async {
        guard let url else {
            stage = .failed("There is no web address in what was shared.")
            return
        }
        address = url.absoluteString
        guard let server = Handoff.take() else {
            stage = .failed("Open Munim and sign in first.")
            return
        }
        do {
            _ = try await client(for: server).readerApiSavePage(body: .json(.init(url: url.absoluteString, to: .later))).created
            stage = .kept
            try? await Task.sleep(for: .seconds(1.1))
            close()
        } catch {
            let why = switch refusal(error)?.status {
            case 401: "Munim has signed this \(thisDevice) out. Open the app and sign in."
            case 423: "Munim is locked. Open the app to unlock it."
            default: reason(error)
            }
            stage = .failed(why)
        }
    }
}
