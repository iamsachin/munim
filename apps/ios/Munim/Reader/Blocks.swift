import SwiftUI

/// A piece of an item's text, whichever of the server's two lists (an item's, a reply's) it came in.
enum Block: Hashable {
    case paragraph([Api.Span])
    case heading(level: Int, [Api.Span])
    case quote([Api.Span])
    case list(ordered: Bool, [[Api.Span]])
    case code(String)
    case image(src: String, alt: String)
    case video(src: String, alt: String)
}

extension Api.ItemDetail.BlocksPayloadPayload {
    var block: Block {
        switch self {
        case .paragraph(let it): .paragraph(it.spans)
        case .heading(let it): .heading(level: it.level.rawValue, it.spans)
        case .quote(let it): .quote(it.spans)
        case .list(let it): .list(ordered: it.ordered, it.items)
        case .code(let it): .code(it.text)
        case .image(let it): .image(src: it.src, alt: it.alt)
        case .video(let it): .video(src: it.src, alt: it.alt)
        }
    }
}

extension Api.Comment.BlocksPayloadPayload {
    var block: Block {
        switch self {
        case .paragraph(let it): .paragraph(it.spans)
        case .heading(let it): .heading(level: it.level.rawValue, it.spans)
        case .quote(let it): .quote(it.spans)
        case .list(let it): .list(ordered: it.ordered, it.items)
        case .code(let it): .code(it.text)
        case .image(let it): .image(src: it.src, alt: it.alt)
        case .video(let it): .video(src: it.src, alt: it.alt)
        }
    }
}

/// Runs of text with their bold, italic, code and links, as one piece of styled text.
func styled(_ spans: [Api.Span], size: CGFloat, theme: Theme) -> AttributedString {
    var whole = AttributedString()
    for span in spans {
        var run = AttributedString(span.text)
        let marks = span.marks ?? []
        if marks.contains(.code) {
            run.font = .mono(size * 0.9)
            run.backgroundColor = theme.card
        } else {
            let font = Font.sans(size, marks.contains(.bold) ? .semibold : .regular)
            run.font = marks.contains(.italic) ? font.italic() : font
        }
        if let href = span.href, let url = URL(string: href), ["http", "https"].contains(url.scheme) {
            run.link = url
            run.foregroundColor = theme.accent
        }
        whole += run
    }
    return whole
}

/// A link whose text is only its address, which the design draws as a card with the page's title.
func bareLink(_ spans: [Api.Span]) -> String? {
    guard spans.count == 1, let href = spans[0].href else { return nil }
    let text = spans[0].text.trimmingCharacters(in: .whitespaces)
    let short = href.replacing(/^https?:\/\/(www\.)?/, with: "").replacing(/\/$/, with: "")
    return text == href || text.replacing(/^https?:\/\/(www\.)?/, with: "").replacing(/\/$/, with: "") == short ? href : nil
}

/// An item's or a reply's text. Nothing a source sends is drawn as HTML: only these blocks.
struct Blocks: View {
    @Environment(\.theme) private var theme
    @Environment(Session.self) private var session
    let blocks: [Block]
    /// The size of body text: larger for an article than for a reply.
    var size: CGFloat = 17
    /// The titles the server found for the links in this text, by address.
    var titles: [String: String] = [:]
    /// Where the item's video plays, for a video block's Play.
    var watch: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: size * 0.7) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                view(of: block)
            }
        }
        .tint(theme.accent)
    }

    @ViewBuilder private func view(of block: Block) -> some View {
        switch block {
        case .paragraph(let spans):
            if let href = bareLink(spans), let url = URL(string: href) {
                LinkCard(url: url, title: titles[href])
            } else {
                text(spans)
            }
        case .heading(let level, let spans):
            Text(styled(spans, size: level == 2 ? size + 3 : size + 1, theme: theme))
                .fontWeight(.semibold)
                .padding(.top, 4)
                .accessibilityAddTraits(.isHeader)
        case .quote(let spans):
            text(spans)
                .foregroundStyle(theme.mute)
                .padding(.leading, 14)
                .overlay(alignment: .leading) { Rectangle().fill(theme.line).frame(width: 2) }
        case .list(let ordered, let items):
            VStack(alignment: .leading, spacing: size * 0.35) {
                ForEach(Array(items.enumerated()), id: \.offset) { at, spans in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(ordered ? "\(at + 1)." : "•").font(.mono(size * 0.8)).foregroundStyle(theme.mute)
                        text(spans)
                    }
                }
            }
        case .code(let code):
            ScrollView(.horizontal) {
                Text(code).font(.mono(size * 0.8)).textSelection(.enabled).padding(12)
            }
            .background(theme.card, in: .rect(cornerRadius: 6))
        case .image(let src, let alt):
            picture(src, alt: alt)
        case .video(let src, let alt):
            // Only the still is shown, which came through the owner's Munim. Play is their own
            // tap, and opens the video where its source plays it.
            picture(src, alt: alt)
                .overlay {
                    if let watch {
                        Link(destination: watch) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 24))
                                .foregroundStyle(theme.onAccent)
                                .frame(width: 64, height: 64)
                                .background(theme.accent, in: .circle)
                        }
                        .accessibilityLabel("Play at its source")
                    }
                }
        }
    }

    private func text(_ spans: [Api.Span]) -> some View {
        Text(styled(spans, size: size, theme: theme))
            .lineSpacing(size * 0.35)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A picture, fetched from the owner's Munim and never from its publisher.
    private func picture(_ src: String, alt: String) -> some View {
        AsyncImage(url: session.server.flatMap { URL(string: src, relativeTo: $0) }) { phase in
            if let image = phase.image {
                image.resizable().scaledToFit()
            } else {
                Rectangle().fill(theme.card).aspectRatio(16 / 9, contentMode: .fit)
                    .overlay { if phase.error != nil { Text("Picture not available").font(.mono(12)).foregroundStyle(theme.mute) } }
            }
        }
        .clipShape(.rect(cornerRadius: 6))
        .accessibilityLabel(alt.isEmpty ? "Picture" : alt)
    }
}

/// A bare address, one line tall: the page's title if the server has found it, and its site.
struct LinkCard: View {
    @Environment(\.theme) private var theme
    let url: URL
    let title: String?

    var body: some View {
        Link(destination: url) {
            HStack(spacing: 10) {
                Text(title ?? url.absoluteString.replacing(/^https?:\/\/(www\.)?/, with: ""))
                    .font(.sans(15))
                    .foregroundStyle(theme.accent)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if title != nil {
                    Text((url.host() ?? "").replacing(/^www\./, with: "")).font(.mono(11.5)).foregroundStyle(theme.mute).lineLimit(1)
                }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(theme.line))
        }
    }
}
