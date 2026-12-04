import SwiftUI

/// An item a digest names, as a card that says what it is (owner's request, 2026-12-04; the web
/// app's `Cited`): its picture on the left if it has one, its title, the first words of its own
/// text, and where it is from with how many replied. The words are the item's own, never a model's.
struct Cited: View {
    @Environment(\.theme) private var theme
    @Environment(Session.self) private var session
    let cite: Api.DigestCite

    private var from: String {
        let replies = (cite.replies ?? 0) > 0 ? "\(cite.replies ?? 0) \(cite.replies == 1 ? "reply" : "replies")" : nil
        return [cite.origin.isEmpty ? nil : cite.origin, replies].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            // Its picture, a video's still or an article's first one, asked of the owner's Munim
            // like any picture. Without one, its source's icon stands in the same place.
            let picture = cite.thumb.flatMap { thumb in session.server.flatMap { URL(string: thumb, relativeTo: $0) } }
            Group {
                if let picture {
                    AsyncImage(url: picture) { phase in
                        if let image = phase.image { image.resizable().scaledToFill() } else { theme.bg }
                    }
                } else {
                    SourceTag(source: cite.source.rawValue, icon: cite.icon, size: 18)
                }
            }
            .frame(width: 88, height: 50)
            .background(theme.bg)
            .clipShape(.rect(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(theme.line))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(cite.title).font(.sans(15.5, .medium)).lineLimit(2).multilineTextAlignment(.leading)
                if let opening = cite.opening, !opening.isEmpty {
                    Text(opening)
                        .font(.sans(13.5, relativeTo: .footnote))
                        .foregroundStyle(theme.mute)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                HStack(spacing: 6) {
                    // Beside a picture, the source is said here.
                    if picture != nil { SourceTag(source: cite.source.rawValue, icon: cite.icon, size: 13) }
                    Text(from).font(.mono(11.5)).foregroundStyle(theme.mute).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(theme.card, in: .rect(cornerRadius: 6))
        .contentShape(.rect)
    }
}
