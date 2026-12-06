import SwiftUI

/// The pages a Hacker News post links to, each with its article folded under the post as a
/// video's long description is (owner's request, 2026-12-06, as on the web): the page's name
/// leads to it, and the line under its first words unfolds the rest. The server fetched and
/// cleaned each when the post was opened. The words are the page's, not the post's, so
/// nothing in them can be highlighted.
struct LinkedPages: View {
    @Environment(\.theme) private var theme
    @Environment(\.openURL) private var openURL
    let pages: [Api.PageOut]

    var body: some View {
        ForEach(pages, id: \.href) { page in
            let name = page.title.isEmpty ? page.site : page.title
            VStack(alignment: .leading, spacing: 8) {
                // Pressed, it asks what to do with the page, as any link that leaves Munim does.
                Button {
                    if let url = URL(string: page.href) { openURL(url) }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).font(.sans(16, .semibold)).foregroundStyle(theme.accent).multilineTextAlignment(.leading)
                        Text(page.site).font(.meta(12)).foregroundStyle(theme.mute)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Linked page: \(name), \(page.site)")
                Described {
                    Blocks(blocks: page.blocks.map(\.block))
                }
            }
            .padding(14)
            .background(theme.card, in: .rect(cornerRadius: 8))
        }
    }
}
