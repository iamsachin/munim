import SwiftUI

/// What stands for an item on Today: its picture, or its source's icon on the source's colour.
struct StandIn: View {
    @Environment(\.theme) private var theme
    @Environment(Session.self) private var session
    let picture: String?
    let source: String
    let icon: String?
    var size: CGFloat = 26
    /// Where its icon stands, to leave room for what lies over it.
    var at: Alignment = .center

    private var ground: Color { (source == "YT" ? theme.a4 : source == "X" ? theme.ink : theme.a2).opacity(0.2) }

    var body: some View {
        // A colour gives the picture its place; the picture is drawn over it, cut to it.
        theme.card
            .overlay {
                if let url = picture.flatMap({ path in session.server.flatMap { URL(string: path, relativeTo: $0) } }) {
                    AsyncImage(url: url) { phase in
                        if let image = phase.image { image.resizable().scaledToFill() } else if phase.error != nil { mark }
                    }
                } else {
                    mark
                }
            }
            .clipped()
            .accessibilityHidden(true)
    }

    private var mark: some View {
        ground.overlay(alignment: at) { SourceTag(source: source, icon: icon, size: size).padding(at == .center ? 0 : 14).padding(.top, at == .top ? 30 : 0) }
    }
}

/// One thing in the strip: an item, or the part of the book, whose number is below nought.
struct StretchPart: Identifiable {
    let id: Int
    let title: String
    let takes: Int
    let why: String
    let done: Bool
    /// How far it is read, if it is begun.
    var progress: Double?
    /// Whether its minutes are those that are left of it.
    var left = false
    let picture: (Alignment) -> AnyView
}

/// How long the owner has, and what fits in it: a strip of pictures, each as long as the minutes
/// it takes, pulled longer or shorter by its handle (owner's choice of several, 2026-12-27). It
/// runs across on an iPad, and down on an iPhone, where a thumb pulls it and titles have the
/// width of the screen.
struct StretchView: View {
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still
    let sitting: Sitting
    /// What is in it, as it is now.
    let items: [StretchPart]
    /// Whether there is anything to put in it that is not there already.
    let more: Bool
    let across: Bool
    let last: (Int) -> Void
    /// False if nothing else fits in its place.
    let swap: (Int) -> Bool
    let shuffle: () -> Void
    let open: (Int) -> Void

    /// The minutes under the finger while the handle is held, between the steps it is kept in.
    @State private var held: Double?
    /// Where they were when it was taken.
    @State private var from: Int?
    /// The thin one that was pressed: it opens up first, and is opened when pressed again.
    @State private var wide: Int?
    @State private var stuck = false
    @State private var room: CGFloat = 0

    private static let gap: CGFloat = 4, handle: CGFloat = 72
    private var minutes: Double { held ?? Double(sitting.minutes) }
    /// The points a minute takes. Across, the longest leaves room for the handle.
    private var point: CGFloat { across ? max(1, room - Self.handle) / CGFloat(Sitting.most) : 10 }
    private var length: CGFloat { max(CGFloat(minutes) * point, CGFloat(items.count) * (least + Self.gap)) }
    private var least: CGFloat { across ? 46 : 56 }
    private var corner: CGFloat { across ? 20 : 16 }
    private var total: Int { items.reduce(0) { $0 + $1.takes } }
    private var spare: Int { max(0, sitting.minutes - total) }
    private var next: StretchPart? { items.first { !$0.done } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("How long have you got?").font(.sans(22, .semibold, relativeTo: .title2)).accessibilityAddTraits(.isHeader)
            strip
            foot
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
        .sensoryFeedback(.selection, trigger: sitting.minutes)
        .onChange(of: sitting) { wide = nil }
    }

    @ViewBuilder private var strip: some View {
        if across {
            parts
                .frame(width: length, height: 340)
                .clipShape(.rect(cornerRadius: corner))
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.panel, in: .rect(cornerRadius: corner))
                .overlay(alignment: .trailing) {
                    if minutes <= 40 { Text("Pull the handle for more time").font(.meta(13)).foregroundStyle(theme.mute).padding(.trailing, 20) }
                }
                .overlay(alignment: .leading) { grip.offset(x: length - 8) }
                .animation(moving, value: sitting)
        } else {
            VStack(spacing: 6) {
                parts
                    .frame(maxWidth: .infinity)
                    .frame(height: length)
                    .clipShape(.rect(cornerRadius: corner))
                    .overlay(alignment: .bottom) { grip.offset(y: Self.handle - 8) }
                    .padding(.bottom, Self.handle - 8)
                    .zIndex(1)
                Text("Pull down for more time").font(.meta(13)).foregroundStyle(theme.mute).frame(maxWidth: .infinity)
            }
            .animation(moving, value: sitting)
        }
    }

    /// It follows the finger exactly while it is held, and springs to its length when let go.
    private var moving: Animation? { still ? nil : held == nil ? .spring(duration: 0.45, bounce: 0.3) : .easeOut(duration: 0.2) }

    private var parts: some View {
        // The time nothing fills is a part as well, the last one.
        let takes = items.map(\.takes)
        let gaps = Self.gap * CGFloat(items.count)
        // Each by its minutes; what the thinnest need beyond theirs comes from the time to spare
        // first, and only then from the longer ones.
        let opened = across ? items.firstIndex { $0.id == wide } : nil
        let widened = min(280, Double(length - gaps) * 0.7)
        let wanted = takes.enumerated().reduce(0.0) { $0 + ($1.offset == opened ? widened : max(Double(least), Double($1.element) * Double(point))) }
        let filled = min(Double(length - gaps), wanted)
        let drawn = lengths(takes, in: filled, least: Double(least), open: opened, wide: widened)
        let empty = Double(length - gaps) - drawn.reduce(0, +)
        let layout = across ? AnyLayout(HStackLayout(spacing: Self.gap)) : AnyLayout(VStackLayout(spacing: Self.gap))
        return layout {
            ForEach(Array(zip(items, drawn)), id: \.0.id) { item, long in
                slab(item, long: CGFloat(long))
                    .frame(width: across ? CGFloat(long) : nil, height: across ? nil : CGFloat(long))
                    .clipShape(.rect(cornerRadius: corner))
                    .transition(.opacity)
            }
            // Its ground is its own: behind the others it would show between their corners. A sliver has none.
            RoundedRectangle(cornerRadius: corner).fill(empty > 2 * corner ? theme.spare : .clear).overlay {
                if spare > Sitting.step, empty > (across ? 90 : 36) { Text("\(spare) min to spare").font(.meta(13)).foregroundStyle(theme.ink).lineLimit(1).minimumScaleFactor(0.6) }
            }
        }
    }

    private func slab(_ item: StretchPart, long: CGFloat) -> some View {
        let thin = long < (across ? 144 : 104)
        let takes = item.takes
        return ZStack {
            Button {
                if across, thin, wide != item.id {
                    withAnimation(moving) { wide = item.id }
                } else {
                    open(item.id)
                }
            } label: {
                Group {
                    if across { upright(item, thin: thin, takes: takes) } else { level(item, thin: thin, takes: takes) }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(item.title), \(takes) min\(item.left ? " left" : ""), \(item.why)")
            .accessibilityAddTraits(.isButton)
            if !across || !thin {
                Button { stuck = !swap(item.id) } label: {
                    Image(systemName: "arrow.left.arrow.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(theme.ink)
                        .frame(width: 44, height: 44)
                        .background { if across { Circle().fill(theme.scrim).padding(4) } }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Swap: \(item.title)")
                .padding(across ? 4 : 6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: across ? .topTrailing : .bottomTrailing)
            }
        }
        .contextMenu {
            Button("Open", systemImage: "book") { open(item.id) }
            Button("Swap", systemImage: "arrow.left.arrow.right") { stuck = !swap(item.id) }
        }
    }

    private func picture(_ item: StretchPart, _ at: Alignment) -> some View {
        item.picture(at).opacity(item.done ? 0.45 : 1)
    }

    /// Across: its minutes at the top and its title at the foot. One too narrow for that has its
    /// title upright, as on the spine of a book.
    private func upright(_ item: StretchPart, thin: Bool, takes: Int) -> some View {
        picture(item, .top)
            .overlay(alignment: thin ? .top : .topLeading) {
                Text("\(takes) min").font(.meta(thin ? 11.5 : 13, .semibold)).lineLimit(1).fixedSize()
                    .padding(.horizontal, thin ? 4 : 9).padding(.vertical, 3).background(theme.scrim, in: .capsule).padding(thin ? 6 : 10)
            }
            .overlay(alignment: .bottom) {
                if thin {
                    Text(item.title).font(.sans(14, .semibold)).lineLimit(1).frame(width: 236).padding(.vertical, 6)
                        .background(theme.scrim, in: .rect(cornerRadius: 14))
                        .rotationEffect(.degrees(90)).frame(width: 32, height: 236).padding(.bottom, 12)
                        .overlay(alignment: .bottom) { through(item).frame(width: 22).padding(.bottom, 5) }
                } else {
                    caption(item, takes: nil).padding(8)
                }
            }
    }

    /// Down: its title across the foot, or beside its picture where it is short.
    private func level(_ item: StretchPart, thin: Bool, takes: Int) -> some View {
        Group {
            if thin {
                HStack(spacing: 0) {
                    picture(item, .center).frame(width: 92)
                    caption(item, takes: takes, filling: true)
                }
            } else {
                picture(item, .topLeading).overlay(alignment: .bottom) { caption(item, takes: takes).padding(4) }
            }
        }
    }

    private func caption(_ item: StretchPart, takes: Int?, filling: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.title).font(.sans(15, .semibold)).lineLimit(across ? 2 : 1)
            Text([takes.map { "\($0) min" + (item.left ? " left" : "") }, item.why].compactMap { $0 }.joined(separator: " · "))
                .font(.meta(12.5)).foregroundStyle(theme.mute).lineLimit(1)
            through(item).padding(.top, 3)
        }
        .multilineTextAlignment(.leading)
        .padding(.leading, 14)
        .padding(.trailing, across ? 14 : 50)
        .padding(.vertical, filling ? 0 : 7)
        .frame(maxWidth: .infinity, maxHeight: filling ? .infinity : nil, alignment: .leading)
        .background(filling ? AnyShapeStyle(theme.card) : AnyShapeStyle(theme.scrim), in: .rect(cornerRadius: filling ? 0 : 14))
    }

    /// How far it is read. It lies inside, clear of the corners, which would cut its ends off.
    @ViewBuilder private func through(_ item: StretchPart) -> some View {
        if let progress = item.progress {
            Capsule().fill(theme.ink.opacity(0.18)).frame(height: 3)
                .overlay(alignment: .leading) {
                    GeometryReader { bar in Capsule().fill(theme.accent).frame(width: max(3, bar.size.width * progress)) }
                }
        }
    }

    /// Held, it stays round and has a soft ring: the owner found a squeeze ugly.
    private var grip: some View {
        VStack(spacing: 0) {
            Text("\(sitting.minutes)").font(.sans(22, .semibold)).monospacedDigit()
            Text("min").font(.meta(12))
        }
        .foregroundStyle(theme.onAccent)
        .frame(width: Self.handle - 12, height: Self.handle - 12)
        .background(theme.accent, in: .circle)
        .padding(6)
        .background(theme.bg, in: .circle)
        .background { if held != nil { Circle().fill(theme.accent.opacity(0.28)).padding(-8) } }
        .scaleEffect(held == nil || still ? 1 : 1.08)
        .animation(.easeOut(duration: 0.15), value: held == nil)
        .contentShape(.circle)
        // It lies in what scrolls, so a pull begins at once and is the handle's alone.
        .highPriorityGesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { pull in
                    let start = from ?? sitting.minutes
                    from = start
                    let moved = (across ? pull.translation.width : pull.translation.height) / point
                    let now = min(max(Double(start) + moved, Double(Sitting.least)), Double(Sitting.most))
                    held = now
                    change(Int((now / Double(Sitting.step)).rounded()) * Sitting.step)
                }
                .onEnded { _ in
                    withAnimation(moving ?? .linear(duration: 0)) { held = nil }
                    from = nil
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Minutes you have")
        .accessibilityValue("\(sitting.minutes) minutes")
        .accessibilityAdjustableAction { way in
            change(min(max(sitting.minutes + (way == .increment ? Sitting.step : -Sitting.step), Sitting.least), Sitting.most))
        }
    }

    private func change(_ to: Int) {
        stuck = false
        if to != sitting.minutes { last(to) }
    }

    private var says: String {
        if stuck { return "Nothing else fits in its place." }
        if next == nil, !items.isEmpty { return "That was your sitting." }
        return "\(items.count) \(items.count == 1 ? "item" : "items"), \(total) of \(sitting.minutes) minutes" + (more ? "" : ". That is everything you have.")
    }

    @ViewBuilder private var foot: some View {
        let line = Text(says).font(.meta(14)).foregroundStyle(theme.mute)
        let buttons = HStack(spacing: 8) {
            if more { Button("Shuffle") { stuck = false; shuffle() }.buttonStyle(MunimButton(quiet: true, corner: 24)).frame(width: 110) }
            if let next {
                Button(items.contains(where: \.done) ? "Open the next one" : "Start reading") { open(next.id) }
                    .buttonStyle(MunimButton(corner: 24)).frame(maxWidth: across ? 200 : .infinity)
            }
        }
        if across {
            HStack { line; Spacer(); buttons }
        } else {
            VStack(spacing: 10) { line.frame(maxWidth: .infinity); buttons }
        }
    }
}
