import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// "Save to Munim" in another app's share sheet (owner's request, 2026-12-04): the link shared
/// is saved to Read later, as a page saved by its address is. It signs in with what the app
/// left for it (`Handoff`), says what came of it, and goes away once the page is kept.
final class ShareViewController: UIViewController {
    private let saving = Saving()

    override func viewDidLoad() {
        super.viewDidLoad()
        let close: @MainActor () -> Void = { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil)
        }
        let shown = UIHostingController(rootView: ShareView(saving: saving, close: close))
        addChild(shown)
        shown.view.frame = view.bounds
        shown.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(shown.view)
        shown.didMove(toParent: self)
        let parts = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        Task { await saving.save(await shared(in: parts), then: close) }
    }
}

/// The link that was shared: a web address, or the first one in a piece of text.
@MainActor private func shared(in parts: [NSItemProvider]) async -> URL? {
    for part in parts where part.canLoadObject(ofClass: URL.self) {
        if let url = await loaded(URL.self, from: part), linked(url) { return url }
    }
    for part in parts where part.canLoadObject(ofClass: String.self) {
        if let text = await loaded(String.self, from: part), let url = firstLink(in: text) { return url }
    }
    return nil
}

@MainActor private func loaded<T: _ObjectiveCBridgeable & Sendable>(_ kind: T.Type, from part: NSItemProvider) async -> T? where T._ObjectiveCType: NSItemProviderReading {
    await withCheckedContinuation { done in
        _ = part.loadObject(ofClass: kind) { got, _ in done.resume(returning: got) }
    }
}

/// The card: the address, and what is happening to it.
private struct ShareView: View {
    @Environment(\.colorScheme) private var scheme
    let saving: Saving
    let close: @MainActor () -> Void

    var body: some View {
        let theme = Theme(light: scheme == .light)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Save to Munim").font(.headline)
                Spacer()
                Button("Close", action: close).tint(theme.accent)
            }
            Text(saving.address)
                .font(.footnote.monospaced())
                .foregroundStyle(theme.mute)
                .lineLimit(2)
                .truncationMode(.middle)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                switch saving.stage {
                case .working:
                    ProgressView()
                    Text("Fetching the page…").foregroundStyle(theme.mute)
                case .kept:
                    Circle().fill(theme.ok).frame(width: 8, height: 8)
                    Text("Added to Read later")
                case .failed(let why):
                    Circle().fill(theme.a3).frame(width: 8, height: 8)
                    Text(why).foregroundStyle(theme.a3)
                }
            }
            .frame(minHeight: 44, alignment: .leading)
            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(theme.ink)
        .background(theme.panel)
    }
}
