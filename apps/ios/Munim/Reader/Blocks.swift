import SwiftUI

/// A piece of an item's text, whichever of the server's two lists (an item's, a reply's) it came in.
enum Block: Hashable {
    case paragraph([Api.Span])
    case heading(level: Int, [Api.Span])
    case quote([Api.Span])
    case list(ordered: Bool, [[Api.Span]])
    /// Rows of cells, each as wide as the first. `head` says the first row is the columns' headings.
    case table(head: Bool, rows: [[[Api.Span]]])
    /// Its language by name and its parts with what each is, as the server told them from the
    /// code (`reader/code.py`); neither if the language could not be told.
    case code(String, lang: String = "", parts: [Api.CodePart] = [])
    case image(src: String, alt: String)
    /// `video` is what the source calls the video, for its own player.
    case video(src: String, alt: String, video: String)
}

extension Api.ItemDetail.BlocksPayloadPayload {
    var block: Block {
        switch self {
        case .paragraph(let it): .paragraph(it.spans)
        case .heading(let it): .heading(level: it.level.rawValue, it.spans)
        case .quote(let it): .quote(it.spans)
        case .list(let it): .list(ordered: it.ordered, it.items)
        case .table(let it): .table(head: it.head, rows: it.rows)
        case .code(let it): .code(it.text, lang: it.lang ?? "", parts: it.parts ?? [])
        case .image(let it): .image(src: it.src, alt: it.alt)
        case .video(let it): .video(src: it.src, alt: it.alt, video: it.video)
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
        case .table(let it): .table(head: it.head, rows: it.rows)
        case .code(let it): .code(it.text, lang: it.lang ?? "", parts: it.parts ?? [])
        case .image(let it): .image(src: it.src, alt: it.alt)
        case .video(let it): .video(src: it.src, alt: it.alt, video: it.video)
        }
    }
}

extension Api.PageOut.BlocksPayloadPayload {
    var block: Block {
        switch self {
        case .paragraph(let it): .paragraph(it.spans)
        case .heading(let it): .heading(level: it.level.rawValue, it.spans)
        case .quote(let it): .quote(it.spans)
        case .list(let it): .list(ordered: it.ordered, it.items)
        case .table(let it): .table(head: it.head, rows: it.rows)
        case .code(let it): .code(it.text, lang: it.lang ?? "", parts: it.parts ?? [])
        case .image(let it): .image(src: it.src, alt: it.alt)
        case .video(let it): .video(src: it.src, alt: it.alt, video: it.video)
        }
    }
}

/// How wide each column of a table is drawn, from its longest cell: no narrower than a short
/// word and no wider than a comfortable line, at about half the text's size for each letter.
func columnWidths(_ rows: [[[Api.Span]]], size: CGFloat) -> [CGFloat] {
    (0..<(rows.first?.count ?? 0)).map { column in
        let longest = rows.map { $0.indices.contains(column) ? $0[column].map(\.text).joined().count : 0 }.max() ?? 0
        return min(max(CGFloat(longest) * size * 0.5, size * 3.5), size * 11)
    }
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

/// Whether a paragraph is nothing but a link to one of these addresses. Such a line is not
/// drawn where the page itself is shown under the text (owner's request, 2026-12-07): the
/// page's card names it and leads to it. A link inside a sentence stays. The web's rule, with
/// its cases (`onlyLinksTo` in reader/links.ts).
func onlyLinks(_ spans: [Api.Span], to hrefs: Set<String>) -> Bool {
    let said = spans.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    guard said.count == 1, let href = said[0].href else { return false }
    return hrefs.contains(href)
}

/// What a card is called until its page's title is known, or if it has none: its site and path.
func nameOf(_ href: String) -> String {
    let name = plain(href).replacing(/[?#].*$/, with: "").replacing(/\/$/, with: "")
    return name.count > 48 ? "\(name.prefix(48))…" : name
}

/// The icons of the sites that links go to, each asked of the owner's Munim once and kept while
/// the app is open. A site with none is remembered as having none.
@MainActor enum SiteIcons {
    private static var kept: [URL: UIImage?] = [:]

    /// The icon at `url`, drawn `side` points square.
    static func icon(at url: URL, side: CGFloat, light: Bool) async -> UIImage? {
        if kept[url] == nil {
            // Not reached is not the same as having none: it is asked again.
            guard let (data, response) = try? await URLSession.shared.data(from: url) else { return nil }
            kept[url] = .some((response as? HTTPURLResponse)?.statusCode == 200 ? UIImage(data: data) : nil)
        }
        return (kept[url] ?? nil).map { drawn($0, side: side, light: light) }
    }

    /// An icon too dark to see on the dark theme stands on a light square (owner's request,
    /// 2026-12-26).
    static func drawn(_ image: UIImage, side: CGFloat, light: Bool) -> UIImage {
        let square = CGRect(x: 0, y: 0, width: side, height: side)
        let plate = !light && lostInTheDark(image)
        return UIGraphicsImageRenderer(size: square.size).image { _ in
            if plate {
                UIColor(Theme().ink).setFill()
                UIBezierPath(roundedRect: square, cornerRadius: side / 8).fill()
            }
            image.draw(in: plate ? square.insetBy(dx: 1, dy: 1) : square)
        }
    }

    /// Whether what is drawn in it is dark and the page shows round it: the web's rule
    /// (`lostInTheDark` in ui/darkIcons.ts).
    private static func lostInTheDark(_ image: UIImage) -> Bool {
        let side = 16
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let context = CGContext(
            data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let picture = image.cgImage else { return false }
        context.draw(picture, in: CGRect(x: 0, y: 0, width: side, height: side))
        var (drawn, lit) = (0.0, 0.0)
        // Each colour is already multiplied by its opacity.
        for i in stride(from: 0, to: pixels.count, by: 4) {
            drawn += Double(pixels[i + 3]) / 255
            // Its strongest colour: a plain red can be seen well enough, though it is not light.
            lit += Double(max(pixels[i], pixels[i + 1], pixels[i + 2]))
        }
        return drawn > 0 && drawn / Double(side * side) < 0.9 && lit / drawn < 90
    }
}

/// An item's or a reply's text. Nothing a source sends is drawn as HTML: only these blocks.
struct Blocks: View {
    @Environment(\.theme) private var theme
    @Environment(Session.self) private var session
    let blocks: [Block]
    @Environment(\.textLook) private var look
    /// The space the text is in, whose edge the lines beside it are drawn at.
    static let edge = "munim.text"
    /// The size of body text as designed: larger for an article than for a reply.
    var size: CGFloat = 17
    /// That size as the owner reads it, which every measure here is counted from.
    private var em: CGFloat { size * look.size.scale }
    /// The number of these blocks' first unit, when they are drawn apart from the ones before
    /// them in the same text.
    var firstUnit = 0
    /// What the server knows of the pages this text links to, by address: each link is shown
    /// with its site's icon, and a bare address by the page's title.
    var links: [String: Api.LinkOut] = [:]
    /// Where the item's video plays, for a video block's Play.
    var watch: URL?
    /// The addresses of pages shown under this text: a line that is only a link to one of them
    /// is not drawn. Its unit is still counted.
    var without: Set<String> = []
    /// Which reply this text is (nil for the item's own), and what to mark in each of its units.
    var reply: Int?
    var marks: [Marks] = []
    var actions: TextActions?
    @State private var zoomed: Zoomed?
    @Environment(\.paper) private var paper
    @Environment(\.markedOn) private var on
    @Environment(\.drawings) private var drawings

    var body: some View {
        // The number of each block's first unit: a highlight is stored by its unit's number.
        let first = blocks.reduce(into: [firstUnit]) { at, block in at.append((at.last ?? 0) + unitsOf([block]).count) }
        // A whole line's height between paragraphs, so that each stands apart from the next
        // (owner's request, 2026-12-06: the text read as one crowded block).
        VStack(alignment: .leading, spacing: em * 1.05) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { n, block in
                view(of: block, unit: first[n])
            }
        }
        .coordinateSpace(.named(Blocks.edge))
        .choosing(reply: reply, actions)
        .tint(theme.accent)
        .fullScreenCover(item: $zoomed) { PictureView(url: $0.url) }
    }

    @ViewBuilder private func view(of block: Block, unit: Int) -> some View {
        switch block {
        case .paragraph(let spans):
            if !onlyLinks(spans, to: without) { text(spans, unit) }
        case .heading(let level, let spans):
            // Clearly larger than the text, and nearer to what it heads than to what came before.
            text(spans, unit, size: level <= 2 ? em * 1.35 : em * 1.15, heading: true)
                // Where it is on the screen, said as the text moves, for the item's own text.
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { top in
                    if reply == nil { actions?.heading(unit, top) }
                }
                .padding(.top, em * 1.1)
                .padding(.bottom, -em * 0.35)
                .accessibilityAddTraits(.isHeader)
        case .quote(let spans):
            text(spans, unit, quiet: true)
                .padding(.leading, 14)
                .overlay(alignment: .leading) { Rectangle().fill(theme.line).frame(width: 2) }
        case .list(let ordered, let items):
            VStack(alignment: .leading, spacing: em * 0.8) {
                ForEach(Array(items.enumerated()), id: \.offset) { at, spans in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        // In a column of its own, wide enough for the list's last number, so
                        // that every item's text begins on one line.
                        Text(ordered ? "\(at + 1)." : "•").font(.sans(em)).foregroundStyle(theme.mute)
                            .monospacedDigit()
                            .frame(minWidth: em * (ordered && items.count > 9 ? 1.9 : 1.3), alignment: .trailing)
                        text(spans, unit + at)
                    }
                }
            }
            // Set in from the text round it.
            .padding(.leading, em * 0.35)
        case .table(let head, let rows):
            // Each column is as wide as its words need, within limits, and a table wider than
            // the screen moves sideways: squeezed to fit, six columns are a word a line.
            let small = em * 0.9
            let widths = columnWidths(rows, size: small)
            let whole = widths.reduce(0, +) + CGFloat(widths.count) * 20
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { r, cells in
                        HStack(alignment: .top, spacing: 0) {
                            ForEach(Array(cells.enumerated()), id: \.offset) { c, spans in
                                // Every cell is a unit, row by row, so words in it can be highlighted.
                                text(spans, unit + r * widths.count + c, size: small, heading: head && r == 0)
                                    // Beside the cell itself: past the table's edge it is cut off.
                                    .coordinateSpace(.named(Blocks.edge))
                                    .frame(width: widths.indices.contains(c) ? widths[c] : nil, alignment: .leading)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                            }
                        }
                        .frame(width: whole, alignment: .leading)
                        .background(head && r == 0 ? theme.card : .clear)
                        if r < rows.count - 1 { Rectangle().fill(theme.line).frame(width: whole, height: 1) }
                    }
                }
            }
            .clipShape(.rect(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(theme.line))
        case .code(let code, let lang, let parts):
            ScrollView(.horizontal) {
                // In the typeface for code, so that what is indented lines up, as code in a line is.
                Text(coloured(code, parts)).font(.mono(em * 0.78)).textSelection(.enabled).padding(12)
            }
            .background(theme.card, in: .rect(cornerRadius: 6))
            // The language the server took it for, said so that a wrong guess is plain.
            .overlay(alignment: .topTrailing) {
                if !lang.isEmpty {
                    Text(lang).font(.meta(11)).foregroundStyle(theme.mute).padding(.horizontal, 8).padding(.vertical, 5)
                        .accessibilityLabel("Language: \(lang)")
                }
            }
        case .image(let src, let alt):
            // A tap opens the picture large, to look at closely. What was drawn on it lies over it.
            let n = reply == nil ? Int(src.split(separator: "/").last ?? "") : nil
            let own = drawings.filter { $0.unit == n }
            let zoom = { if let url = address(src) { zoomed = Zoomed(url: url) } }
            if let paper, let on, let n {
                picture(src, alt: alt)
                    .overlay { Drawing(strokes: own.flatMap { $0.strokes ?? [] }) }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Paper.space)) } action: { paper.placed(picture: Spot(on: on, unit: n), at: $0) }
                    .contentShape(.rect)
                    // A tap on a line of a drawing is for its note.
                    .onTapGesture(coordinateSpace: .named(Paper.space)) { place in
                        if let id = paper.drawing(at: place) { paper.open(id) } else if paper.active != nil { paper.open(nil) } else { zoom() }
                    }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction(.default, zoom)
                    .id(UnitPlace(picture: n))
            } else {
                Button(action: zoom) { picture(src, alt: alt).overlay { Drawing(strokes: own.flatMap { $0.strokes ?? [] }) } }
                    .buttonStyle(.plain)
                    .overlay(alignment: .topTrailing) {
                        HStack(spacing: 0) {
                            ForEach(own) { drawing in
                                Button("Open the drawing's note", systemImage: drawing.noted ? drawing.made.picture : "scribble") { actions?.open(drawing.id) }
                                    .labelStyle(.iconOnly)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(theme.accent)
                                    .frame(width: 32, height: 32)
                                    .background(theme.bg.opacity(0.9), in: .rect(cornerRadius: 6))
                                    .frame(width: 44, height: 44)
                                    .contentShape(.rect)
                            }
                        }
                    }
                    .id(UnitPlace(picture: n ?? 0))
            }
        case .video(let src, let alt, let video):
            // Only the still is shown, which came through the owner's Munim, until Play is
            // pressed: that is the owner's own choice to load the source's player.
            Player(video: video, alt: alt, watch: watch) { picture(src, alt: alt) }
        }
    }

    /// Code with each part in its colour (owner's request, 2026-12-07; the web's colours, in
    /// `Blocks.tsx`): keywords, strings, comments, numbers and names. Without parts, as it is.
    private func coloured(_ code: String, _ parts: [Api.CodePart]) -> AttributedString {
        guard !parts.isEmpty else { return AttributedString(code) }
        return parts.reduce(into: AttributedString()) { whole, part in
            var piece = AttributedString(part.text)
            switch part.kind {
            case .keyword: piece.foregroundColor = theme.a4
            case .string: piece.foregroundColor = theme.ok
            case .comment: piece.foregroundColor = theme.mute
            case .number: piece.foregroundColor = theme.accent
            case .name: piece.foregroundColor = theme.a2
            default: break
            }
            whole.append(piece)
        }
    }

    private func text(_ spans: [Api.Span], _ unit: Int, size: CGFloat? = nil, quiet: Bool = false, heading: Bool = false) -> some View {
        UnitText(
            spans: spans,
            size: size ?? em,
            quiet: quiet,
            heading: heading,
            links: links,
            marks: marks.indices.contains(unit) ? marks[unit] : Marks(),
            place: (reply, unit),
            actions: actions
        )
        // Named, so that the screen can be brought to a highlight or to what a search found.
        .id(UnitPlace(reply: reply, unit: unit))
    }

    private func address(_ src: String) -> URL? {
        session.server.flatMap { URL(string: src, relativeTo: $0) }?.absoluteURL
    }

    /// A picture, fetched from the owner's Munim and never from its publisher.
    private func picture(_ src: String, alt: String) -> some View {
        AsyncImage(url: address(src)) { phase in
            if let image = phase.image {
                image.resizable().scaledToFit()
            } else {
                Rectangle().fill(theme.card).aspectRatio(16 / 9, contentMode: .fit)
                    .overlay { if phase.error != nil { Text("Picture not available").font(.meta(12)).foregroundStyle(theme.mute) } }
            }
        }
        .clipShape(.rect(cornerRadius: 6))
        .accessibilityLabel(alt.isEmpty ? "Picture" : alt)
    }
}

/// A video's description, four lines of it until the owner asks for the rest (owner's request,
/// 2026-12-06): a long one stood between the video and its transcript. The server says which
/// descriptions are long enough to fold. `open` is how it starts.
struct Described<Content: View>: View {
    @Environment(\.theme) private var theme
    @State var open = false
    @Environment(\.textLook) private var look
    var size: CGFloat = 17
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if open {
                content
            } else {
                // Laid out whole and cut at four lines, the last fading out rather than cut through.
                content
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(height: size * look.size.scale * 6.4, alignment: .top)
                    .clipped()
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0.45), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
            }
            // A line across with a caret in its middle, not a button with words (owner's
            // request, 2026-12-06): it folds and unfolds, and says which to VoiceOver.
            Button {
                open.toggle()
            } label: {
                HStack(spacing: 12) {
                    Rectangle().fill(theme.line).frame(height: 1)
                    Image(systemName: open ? "chevron.up" : "chevron.down")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.mute)
                    Rectangle().fill(theme.line).frame(height: 1)
                }
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(open ? "Show less" : "Show more")
        }
    }
}

/// Where a unit of text is in an item: in which reply (nil for the item's own text), and which unit.
struct UnitPlace: Hashable {
    var reply: Int?
    var unit: Int
}

extension UnitPlace {
    /// A picture's place, by its number among the item's pictures: below the units, whose
    /// numbers begin at nought.
    init(picture: Int) { self.init(reply: nil, unit: -1 - picture) }
}

private struct Zoomed: Identifiable {
    let url: URL
    var id: URL { url }
}

/// A picture on the whole screen, to pinch larger and move about in.
private struct PictureView: View {
    @Environment(\.dismiss) private var dismiss
    let url: URL
    @State private var scale = 1.0
    @State private var settled = 1.0

    var body: some View {
        GeometryReader { room in
            ScrollView([.horizontal, .vertical]) {
                AsyncImage(url: url) { $0.resizable().scaledToFit() } placeholder: { ProgressView().tint(.white) }
                    .frame(width: room.size.width * scale, height: room.size.height * scale)
            }
            .scrollBounceBehavior(.basedOnSize)
            .gesture(
                MagnifyGesture()
                    .onChanged { scale = min(5, max(1, settled * $0.magnification)) }
                    .onEnded { _ in settled = scale }
            )
            .onTapGesture(count: 2) {
                withAnimation { scale = scale > 1 ? 1 : 2.5 }
                settled = scale
            }
        }
        .background(.black)
        .overlay(alignment: .topTrailing) {
            Button("Close", systemImage: "xmark") { dismiss() }
                .labelStyle(.iconOnly)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(.black.opacity(0.5), in: .circle)
                .padding(16)
        }
    }
}

/// A video: its still until Play is pressed, then YouTube's own player in its place, from the
/// address that sets no cookies until something plays. Video is never downloaded or kept.
private struct Player<Still: View>: View {
    @Environment(\.theme) private var theme
    @Environment(Session.self) private var session
    let video: String
    let alt: String
    /// Where the video is on its source, for when it has no player here.
    let watch: URL?
    @ViewBuilder var still: Still
    @State private var playing = false

    /// What YouTube calls a video is letters, digits, dashes and underscores: nothing else is put in an address.
    private var known: Bool { video.wholeMatch(of: /[A-Za-z0-9_-]{6,20}/) != nil }

    var body: some View {
        if playing, let server = session.server {
            Embedded(video: video, origin: server).aspectRatio(16 / 9, contentMode: .fit).clipShape(.rect(cornerRadius: 6))
        } else {
            still.overlay {
                Group {
                    if known {
                        Button { playing = true } label: { mark }
                    } else if let watch {
                        Link(destination: watch) { mark }
                    }
                }
                .accessibilityLabel(known ? "Play \(alt.isEmpty ? "video" : alt)" : "Play at its source")
            }
        }
    }

    private var mark: some View {
        Image(systemName: "play.fill")
            .font(.system(size: 24))
            .foregroundStyle(theme.onAccent)
            .frame(width: 64, height: 64)
            .background(theme.accent, in: .circle)
    }
}
