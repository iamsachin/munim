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
        // The picture is the card's left side, edge to edge (owner's request): a video's still,
        // an article's first picture or its page's preview picture, asked of the owner's Munim
        // like any picture. Without one, its source's icon stands in the same place.
        let picture = cite.thumb.flatMap { thumb in session.server.flatMap { URL(string: thumb, relativeTo: $0) } }
        HStack(alignment: .center, spacing: 0) {
            Group {
                if let picture {
                    // A colour gives the picture its place; the picture is drawn over it, cut to it.
                    theme.line.overlay {
                        AsyncImage(url: picture) { phase in
                            if let image = phase.image { image.resizable().scaledToFill() } else { theme.line }
                        }
                    }
                    .clipped()
                } else {
                    // A page with no picture says where it is instead: its site's icon, large, and
                    // its name, so no card has an empty side.
                    theme.line.overlay {
                        VStack(spacing: 6) {
                            SourceTag(source: cite.source.rawValue, icon: cite.siteIcon ?? cite.icon, size: 28)
                            if let site = cite.site, !site.isEmpty {
                                Text(site).font(.meta(10.5)).foregroundStyle(theme.mute).lineLimit(1).truncationMode(.middle)
                            }
                        }
                        .padding(.horizontal, 6)
                    }
                }
            }
            .frame(width: 112)
            .frame(maxHeight: .infinity)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(cite.title).font(.sans(15.5, .semibold)).lineLimit(2).multilineTextAlignment(.leading)
                if let opening = cite.opening, !opening.isEmpty {
                    Text(opening)
                        .font(.sans(13.5, relativeTo: .footnote))
                        .foregroundStyle(theme.mute)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                HStack(spacing: 6) {
                    SourceTag(source: cite.source.rawValue, icon: cite.icon, size: 13)
                    Text(from).font(.meta(11.5)).foregroundStyle(theme.mute).lineLimit(1)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
        .background(theme.card)
        .clipShape(.rect(cornerRadius: 6))
        .contentShape(.rect)
    }
}
