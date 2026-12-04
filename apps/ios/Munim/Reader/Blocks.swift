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
            // Underlined as well as coloured, so a link does not depend on colour alone.
            run.underlineStyle = .single
        }
        whole += run
    }
    return whole
}

private func plain(_ address: String) -> String {
    address.replacing(/^https?:\/\//, with: "").replacing(/^www\./, with: "")
}

/// Whether a link's own text is nothing but its address, as when someone pastes one. Such a link
/// says nothing by itself, so it is shown as a card with the page's title; a link with words of
/// its own keeps them. The same rule as the web app's `isBare` (reader/links.ts).
func isBare(_ text: String, href: String) -> Bool {
    // Sources cut a long address short, with an ellipsis.
    let shown = text.trimmingCharacters(in: .whitespaces).replacing(/(…|\.\.\.)$/, with: "")
    if shown.isEmpty || shown.contains(/\s/) { return false }
    if shown.contains(/^https?:\/\//) { return true }
    return shown.contains(".") && plain(href).hasPrefix(plain(shown))
}

/// What a card is called until its page's title is known, or if it has none: its site and path.
func nameOf(_ href: String) -> String {
    let name = plain(href).replacing(/[?#].*$/, with: "").replacing(/\/$/, with: "")
    return name.count > 48 ? "\(name.prefix(48))…" : name
}

/// A stretch of a paragraph: words, or a bare address that is drawn as a card on a line of its own.
enum Piece: Equatable {
    case words([Api.Span])
    case card(href: String)
}

/// A paragraph's runs as the pieces it is drawn in. A phone has no room for a card inside a
/// line, as the web has, so a bare address breaks the paragraph and the words go on after it.
func pieces(_ spans: [Api.Span]) -> [Piece] {
    var all: [Piece] = []
    var words: [Api.Span] = []
    func close() {
        if words.contains(where: { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) { all.append(.words(words)) }
        words = []
    }
    for span in spans {
        if let href = span.href, isBare(span.text, href: href) {
            close()
            all.append(.card(href: href))
        } else if words.isEmpty, case .card = all.last {
            // The words go on at the start of a new line: the space that stood before them is gone.
            var first = span
            first.text = String(span.text.drop(while: \.isWhitespace))
            words.append(first)
        } else {
            words.append(span)
        }
    }
    close()
    return all
}

/// The icons of the sites that links go to, each asked of the owner's Munim once and kept while
/// the app is open. A site with none is remembered as having none.
@MainActor enum SiteIcons {
    private static var kept: [URL: UIImage?] = [:]

    /// The icon at `url`, drawn `side` points square for a line of text.
    static func icon(at url: URL, side: CGFloat) async -> UIImage? {
        if let known = kept[url] { return known }
        var found: UIImage?
        if let (data, response) = try? await URLSession.shared.data(from: url),
           (response as? HTTPURLResponse)?.statusCode == 200, let image = UIImage(data: data)
        {
            let size = CGSize(width: side, height: side)
            found = UIGraphicsImageRenderer(size: size).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        }
        kept[url] = .some(found)
        return found
    }
}

/// An item's or a reply's text. Nothing a source sends is drawn as HTML: only these blocks.
struct Blocks: View {
    @Environment(\.theme) private var theme
    @Environment(Session.self) private var session
    let blocks: [Block]
    /// The size of body text: larger for an article than for a reply.
    var size: CGFloat = 17
    /// What the server knows of the pages this text links to, by address: each link is shown
    /// with its site's icon, and a bare address as a card with the page's title.
    var links: [String: Api.LinkOut] = [:]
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
            text(spans)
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

    /// A paragraph's words, with each bare address in it as a card on its own line.
    private func text(_ spans: [Api.Span]) -> some View {
        VStack(alignment: .leading, spacing: size * 0.45) {
            ForEach(Array(pieces(spans).enumerated()), id: \.offset) { _, piece in
                switch piece {
                case .words(let spans):
                    Words(spans: spans, size: size, links: links)
                case .card(let href):
                    if let url = URL(string: href) {
                        LinkCard(url: url, name: links[href].flatMap { $0.title.isEmpty ? nil : $0.title } ?? nameOf(href), icon: links[href]?.icon)
                    }
                }
            }
        }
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

/// Words with their marks and links. A link has its site's icon before it, as on the web: the
/// icons are asked for when the words come on screen, and the text is drawn again as they arrive.
struct Words: View {
    @Environment(\.theme) private var theme
    @Environment(Session.self) private var session
    let spans: [Api.Span]
    let size: CGFloat
    let links: [String: Api.LinkOut]
    @State private var icons: [String: Image] = [:]

    var body: some View {
        spans.reduce(Text("")) { whole, span in
            let run = Text(styled([span], size: size, theme: theme))
            if let href = span.href, let icon = icons[href] {
                return Text("\(whole)\(Text(icon).baselineOffset(-size * 0.12))\u{2009}\(run)")
            }
            return Text("\(whole)\(run)")
        }
        .lineSpacing(size * 0.35)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: wanted) {
            for (href, path) in wanted {
                guard let server = session.server, let url = URL(string: path, relativeTo: server) else { continue }
                if let icon = await SiteIcons.icon(at: url.absoluteURL, side: size * 0.8) { icons[href] = Image(uiImage: icon) }
            }
        }
    }

    /// The links in these words whose site's icon the server can be asked for: address and where.
    private var wanted: [String: String] {
        Dictionary(spans.compactMap { span in span.href.flatMap { href in links[href].map { (href, $0.icon) } } }, uniquingKeysWith: { first, _ in first })
    }
}

/// A bare address, one line tall: its site's icon and the page's title, or its site and path
/// until the title is known.
struct LinkCard: View {
    @Environment(\.theme) private var theme
    @Environment(Session.self) private var session
    let url: URL
    let name: String
    /// Where the site's icon is, at the owner's Munim.
    var icon: String?

    var body: some View {
        Link(destination: url) {
            HStack(spacing: 8) {
                if let icon, let server = session.server {
                    AsyncImage(url: URL(string: icon, relativeTo: server)) { $0.resizable().scaledToFit() } placeholder: { Color.clear }
                        .frame(width: 16, height: 16)
                        .clipShape(.rect(cornerRadius: 3))
                }
                Text(name).font(.sans(15)).foregroundStyle(theme.accent).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(theme.card, in: .rect(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(theme.line))
        }
        .accessibilityLabel(name)
    }
}
