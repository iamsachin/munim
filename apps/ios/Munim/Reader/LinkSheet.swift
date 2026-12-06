import SwiftUI

/// Whether an address leaves Munim: a web page somewhere other than the owner's own server.
/// Such a link asks what to do with it; any other is opened as the system opens it.
func leaves(_ url: URL, from server: URL?) -> Bool {
    guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return false }
    return url.host()?.lowercased() != server?.host()?.lowercased()
}

/// A link that was pressed, for the sheet that asks about it.
struct Pressed: Identifiable {
    let url: URL
    var id: URL { url }
}

/// What can be done with a link (owner's request, 2026-12-04; the web app's link menu): open it,
/// or have Munim fetch its page and keep it, among the saved or for later. The owner stays where
/// they are: the sheet says what came of it, and goes away by itself once the page is kept.
struct LinkSheet: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let url: URL
    @State private var working = false
    @State private var came: (says: String, bad: Bool)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(url.absoluteString)
                .font(.meta(12.5))
                .foregroundStyle(theme.mute)
                .lineLimit(2)
                .truncationMode(.middle)
                .padding(.bottom, 4)
            if working {
                // The page is fetched before the server answers, which can take a few seconds.
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Fetching the page…").foregroundStyle(theme.mute)
                }
                .frame(minHeight: 48)
            } else if let came {
                StatusLine(text: came.says, bad: came.bad).frame(minHeight: 48)
            } else {
                Button("Open", systemImage: "safari") {
                    UIApplication.shared.open(url)
                    dismiss()
                }
                // Named apart from the Save and Read later of the item behind the sheet.
                Button("Save", systemImage: "bookmark") { keep(saved: true) }.accessibilityIdentifier("link-save")
                Button("Read later", systemImage: "clock") { keep(saved: false) }.accessibilityIdentifier("link-later")
            }
            Spacer(minLength: 0)
        }
        .buttonStyle(MunimButton(quiet: true))
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .presentationDetents([.height(236)])
        .presentationBackground(theme.panel)
    }

    private func keep(saved: Bool) {
        working = true
        Task {
            do {
                try await reader.savePage(url.absoluteString, saved: saved)
                working = false
                came = (saved ? "Saved" : "Added to Read later", false)
                try? await Task.sleep(for: .seconds(1.2))
                dismiss()
            } catch {
                working = false
                came = (reason(error), true)
            }
        }
    }
}
