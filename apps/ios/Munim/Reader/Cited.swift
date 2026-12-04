import SwiftUI

/// An item a digest names, as a card that says what it is (owner's request, 2026-12-04; the web
/// app's `Cited`): its title, the first words of its own text, where it is from and how many
/// replied, and its still if it has one. The words are the item's own, never a model's.
struct Cited: View {
    @Environment(\.theme) private var theme
    @Environment(Session.self) private var session
    let cite: Api.DigestCite

    private var from: String {
        let replies = (cite.replies ?? 0) > 0 ? "\(cite.replies ?? 0) \(cite.replies == 1 ? "reply" : "replies")" : nil
        return [cite.origin.isEmpty ? nil : cite.origin, replies].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            SourceTag(source: cite.source.rawValue, icon: cite.icon, size: 16).padding(.top, 3)
            VStack(alignment: .leading, spacing: 4) {
                Text(cite.title).font(.sans(15.5, .medium)).lineLimit(2).multilineTextAlignment(.leading)
                if let opening = cite.opening, !opening.isEmpty {
                    Text(opening)
                        .font(.sans(13.5, relativeTo: .footnote))
                        .foregroundStyle(theme.mute)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                if !from.isEmpty {
                    Text(from).font(.mono(11.5)).foregroundStyle(theme.mute).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if let thumb = cite.thumb, let server = session.server {
                // The still of a video or a picture post, asked of the owner's Munim like any picture.
                AsyncImage(url: URL(string: thumb, relativeTo: server)) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() } else { theme.bg }
                }
                .frame(width: 96, height: 54)
                .clipShape(.rect(cornerRadius: 5))
                .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(theme.card, in: .rect(cornerRadius: 6))
        .contentShape(.rect)
    }
}
