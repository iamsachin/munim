import SwiftUI
import WebKit

/// YouTube's own player, in a web view. It is loaded as a frame inside a page that says it is
/// the owner's Munim: YouTube will not play for a page that says nothing of where it is embedded.
struct Embedded: UIViewRepresentable {
    let video: String
    let origin: URL

    func makeUIView(context: Context) -> WKWebView {
        let settings = WKWebViewConfiguration()
        settings.allowsInlineMediaPlayback = true
        settings.mediaTypesRequiringUserActionForPlayback = []
        // Nothing of this app's sign-in goes to the player: it has a store of its own, kept nowhere.
        settings.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: settings)
        view.isOpaque = false
        view.backgroundColor = .black
        view.scrollView.isScrollEnabled = false
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        guard view.url == nil else { return }
        let page = """
        <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
        <meta name="referrer" content="strict-origin-when-cross-origin">
        <style>html,body{margin:0;height:100%;background:#000}iframe{border:0;width:100%;height:100%}</style>
        <iframe src="https://www.youtube-nocookie.com/embed/\(video)?autoplay=1&rel=0&playsinline=1"
          allow="autoplay; encrypted-media; picture-in-picture; fullscreen" allowfullscreen></iframe>
        """
        view.loadHTMLString(page, baseURL: origin)
    }
}
