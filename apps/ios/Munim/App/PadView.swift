import SwiftUI

/// What the iPad's window tells the screens in it. There is none on an iPhone, nor in an iPad
/// window as narrow as one: those have the tabs.
struct Pad {
    /// The item open beside the list, whose row is marked.
    var shown: Int?
    /// Brings the sidebar, where it is out of sight.
    var menu: (() -> Void)?
    /// Whether the open item has the whole window, and the way to change that. None where the
    /// window is upright: an item has all of it there.
    var filled = false
    var fill: (() -> Void)?
    /// For the item beside or over a list: puts it away, and whether it covers the list, which
    /// is when it needs a Back.
    var leave: (() -> Void)?
    var covers = false
    /// Whether a keyboard is up, for which a page makes room (`KeyboardRoom`).
    var keyboard = false
    /// Goes to a screen of the sidebar's, in place of the one shown.
    var go: (Place) -> Void = { _ in }
}

extension EnvironmentValues {
    @Entry var pad: Pad?
}

/// What the sidebar leads to.
enum PadScreen: Hashable {
    case today, stream, search, books, ask, settings
    case at(Place)

    /// A list with the open item beside it; the others have the room to themselves.
    var isList: Bool {
        switch self {
        case .stream, .search, .at(.begun), .at(.later), .at(.saved), .at(.source), .at(.feed), .at(.tagged), .at(.feeds): true
        default: false
        }
    }
}

/// The app on an iPad: the sidebar, a list, and the open item beside it. Upright, a list has the
/// window to itself, an item opens over it, and the sidebar slides in from its button.
struct PadView: View {
    @Environment(Session.self) private var session
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var still
    @Binding var screen: PadScreen
    /// The item open beside the list, and what was opened from it in turn.
    @State private var shown: Opened?
    @State private var beside = NavigationPath()
    @State private var path = NavigationPath()
    @State private var filled = false
    /// How the owner last chose to read, as the web app keeps it. It is for an item opened from a
    /// list: the app itself opens with its sidebar.
    @AppStorage("munim.filled") private var fillsItems = false
    @State private var menu = false
    @State private var typed = ""
    @FocusState private var typing: Bool
    @State private var keyboard = false
    /// Where the owner was when they began to search.
    @State private var before = PadScreen.today

    var body: some View {
        GeometryReader { window in
            // On its side an iPad is at least 1133 pt wide, and upright at most 1032.
            let wide = window.size.width >= 1100
            let fills = wide && filled && (shown != nil || !screen.isList)
            let list: CGFloat = window.size.width >= 1300 ? 372 : 330
            HStack(spacing: 0) {
                if wide, !fills {
                    sidebar.frame(width: 220)
                    line
                }
                if screen.isList {
                    lists(width: wide ? list : nil, covered: shown != nil && (fills || !wide), pad: pad(wide: wide, fills: fills))
                } else {
                    alone.environment(\.pad, pad(wide: wide, fills: fills)).id(screen)
                }
            }
            .overlay(alignment: .leading) {
                if !wide, menu { drawer }
            }
            .onChange(of: wide) { menu = false }
        }
        // Room is made for a keyboard only while there is one: after the iPad was turned, iOS goes
        // on keeping the place of one that is gone, and the page ended two thirds of the way down.
        .ignoresSafeArea(.keyboard, edges: keyboard ? [] : .bottom)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboard = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboard = false }
        .background(theme.bg)
        .onChange(of: screen) { old, new in
            if new == .search { before = old } else { typed = "" }
            shown = nil
            path = NavigationPath()
            beside = NavigationPath()
        }
        .onChange(of: typed) {
            if !typed.isEmpty { screen = .search } else if screen == .search { screen = before }
        }
        .task(id: session.returns) {
            async let counts: Void = reader.loadCounts()
            async let tags: Void = reader.loadTags()
            _ = await (counts, tags)
        }
    }

    private var line: some View { Rectangle().fill(theme.line).frame(width: 1).ignoresSafeArea() }

    private func pad(wide: Bool, fills: Bool) -> Pad {
        Pad(
            shown: wide ? shown?.id : nil,
            menu: wide ? (fills ? { filled = false } : nil) : { move { menu = true } },
            filled: fills,
            fill: wide ? { filled.toggle(); fillsItems = filled } : nil,
            keyboard: keyboard,
            go: { screen = .at($0) }
        )
    }

    private func move(_ change: () -> Void) { withAnimation(still ? nil : .snappy(duration: 0.22), change) }

    private func open(_ opened: Opened) {
        typing = false
        beside = NavigationPath()
        if shown == nil { filled = fillsItems }
        shown = opened
    }

    /// The list stays where it is under an item that covers it, and so keeps its place.
    private func lists(width: CGFloat?, covered: Bool, pad: Pad) -> some View {
        ZStack(alignment: .leading) {
            HStack(spacing: 0) {
                NavigationStack(path: $path) {
                    ListScreen(screen: screen, typed: typed, open: open) { path.append($0) }
                        .readerPlaces($path, open: open)
                }
                .id(screen)
                .frame(width: width)
                if width != nil { line }
            }
            .opacity(covered ? 0 : 1)
            .accessibilityHidden(covered)
            if width != nil || shown != nil {
                var here = pad
                let _ = { here.leave = { shown = nil }; here.covers = width == nil }()
                NavigationStack(path: $beside) {
                    Group {
                        if let shown {
                            ItemView(opened: shown, go: open).id(shown)
                        } else {
                            Text("Choose something to read.")
                                .font(.sans(15))
                                .foregroundStyle(theme.mute)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(theme.bg)
                                .toolbarVisibility(.hidden, for: .navigationBar)
                        }
                    }
                    .readerPlaces($beside)
                }
                .environment(\.pad, here)
                .padding(.leading, covered ? 0 : (width ?? 0) + 1)
            }
        }
        .environment(\.pad, pad)
    }

    /// A screen that is not a list, with what is opened from it pushed over it.
    @ViewBuilder private var alone: some View {
        switch screen {
        case .books: BooksView()
        case .ask: AskView()
        case .settings: SettingsView()
        case .at(let place):
            NavigationStack(path: $path) {
                PlaceScreen(place: place, open: { path.append($0) }, go: { path.append($0) })
                    .screenHeader(place.title)
                    .readerPlaces($path)
            }
        default: TodayView()
        }
    }

    private var sidebar: some View {
        PadSidebar(screen: $screen, typed: $typed, typing: $typing) { move { menu = false } }
    }

    /// The sidebar over an upright window: a touch beside it puts it away.
    private var drawer: some View {
        ZStack(alignment: .leading) {
            Button { move { menu = false } } label: { Color.black.opacity(0.35).ignoresSafeArea().contentShape(.rect) }
                .buttonStyle(.plain)
                .accessibilityLabel("Close the menu")
            HStack(spacing: 0) {
                sidebar.frame(width: 280)
                line
            }
            .transition(.move(edge: .leading))
        }
        .accessibilityAddTraits(.isModal)
    }
}

/// The lists the sidebar leads to, each under its own header.
private struct ListScreen: View {
    let screen: PadScreen
    let typed: String
    let open: (Opened) -> Void
    let go: (Place) -> Void

    var body: some View {
        switch screen {
        case .search: Found(typed: typed, open: open).screenHeader("Search")
        case .at(.source("NL")):
            ItemList(query: Reader.Query(source: "NL"), empty: Empty.newsletters, open: open, marking: true, unreadChip: true) { EmptyView() }
                .screenHeader("Newsletters")
        case .at(let place): PlaceScreen(place: place, open: open, go: go).screenHeader(place.title)
        default: StreamList(open: open)
        }
    }
}

/// The web app's sidebar, row for row: Sources and Tags unfold, and stay as they were left.
private struct PadSidebar: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    @Binding var screen: PadScreen
    @Binding var typed: String
    var typing: FocusState<Bool>.Binding
    /// Called once a screen was chosen.
    let chosen: () -> Void
    @AppStorage("munim.sources") private var sources = false
    @AppStorage("munim.tags") private var tags = false

    var body: some View {
        let counts = reader.counts
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 8) {
                    Image("Mark").resizable().frame(width: 24, height: 24).clipShape(.rect(cornerRadius: 6)).accessibilityHidden(true)
                    Text("Munim").font(.sans(18, .semibold, relativeTo: .title3)).foregroundStyle(theme.ink)
                }
                .padding(.horizontal, 8)
                .padding(.top, 8)
                TextField("Search", text: $typed, prompt: Text("Search").foregroundStyle(theme.mute))
                    .font(.sans(16))
                    .foregroundStyle(theme.ink)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    .focused(typing)
                    .onSubmit(chosen)
                    .padding(.leading, 12)
                    .padding(.trailing, typed.isEmpty ? 12 : 44)
                    .frame(minHeight: 44)
                    .background(theme.card, in: .rect(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(typing.wrappedValue ? theme.accent : theme.dim))
                    .overlay(alignment: .trailing) {
                        if !typed.isEmpty {
                            Button("Clear", systemImage: "xmark.circle.fill") {
                                typed = ""
                                typing.wrappedValue = false
                            }
                                .labelStyle(.iconOnly)
                                .foregroundStyle(theme.mute)
                                .frame(width: 44, height: 44)
                                .contentShape(.rect)
                                .buttonStyle(.plain)
                        }
                    }
                group("Read") {
                    row("Today", .today)
                    row("Stream", .stream, counts?.stream)
                    row("Continue reading", .at(.begun), counts?.begun)
                    row("Read later", .at(.later), counts?.later)
                    row("Saved", .at(.saved), counts?.saved)
                    // Once an email has arrived, as on the web.
                    if let letters = counts?.sources.additionalProperties["NL"], letters > 0 {
                        row("Newsletters", .at(.source("NL")), letters)
                    }
                    row("Books", .books, counts?.books)
                    row("Highlights", .at(.highlights), counts.map { $0.highlights + ($0.bookHighlights ?? 0) })
                }
                group("Made for you") {
                    row("Discover", .at(.discover))
                    row("Digest", .at(.digest))
                    row("Watches", .at(.watches), counts?.watches)
                    row("Ask", .ask)
                }
                VStack(spacing: 0) {
                    fold("Sources", $sources)
                    if sources {
                        ForEach(["X", "HN", "YT", "WEB"], id: \.self) { code in
                            row(SourceTag.names[code] ?? code, .at(.source(code)), counts?.sources.additionalProperties[code], under: true)
                        }
                        row("RSS feeds", .at(.feeds), under: true)
                    }
                    // There is no row until there is a tag.
                    if let all = reader.tags, !all.isEmpty {
                        fold("Tags", $tags)
                        if tags {
                            ForEach(all) { row($0.name, .at(.tagged($0.name)), $0.items + $0.highlights, under: true) }
                        }
                    }
                    row("Settings", .settings)
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 16)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .background(theme.panel.ignoresSafeArea())
    }

    private func group(_ name: String, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionLabel(name).padding(.horizontal, 8).padding(.bottom, 4)
            rows()
        }
    }

    private func row(_ name: String, _ leads: PadScreen, _ count: Int? = nil, under: Bool = false) -> some View {
        let here = screen == leads
        return Button {
            typing.wrappedValue = false
            screen = leads
            chosen()
        } label: {
            HStack(spacing: 8) {
                Text(name).font(.sans(16)).lineLimit(1)
                Spacer(minLength: 0)
                if let count { Text("\(count)").font(.meta(13)) }
            }
            .foregroundStyle(here ? theme.ink : theme.mute)
            .padding(.leading, under ? 28 : 16)
            .padding(.trailing, 10)
            .frame(minHeight: 44)
            .background(here ? theme.card : .clear, in: .rect(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(here ? .isSelected : [])
    }

    private func fold(_ name: String, _ open: Binding<Bool>) -> some View {
        Button { open.wrappedValue.toggle() } label: {
            HStack {
                Text(name).font(.sans(16))
                Spacer(minLength: 0)
                Image(systemName: open.wrappedValue ? "chevron.down" : "chevron.right").font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(theme.mute)
            .padding(.leading, 16)
            .padding(.trailing, 10)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityValue(open.wrappedValue ? "Open" : "Closed")
    }
}

/// Leads to a place: over this screen on an iPhone, and as the sidebar does on an iPad.
struct PlaceLink<Label: View>: View {
    @Environment(\.pad) private var pad
    let place: Place
    @ViewBuilder var label: Label

    var body: some View {
        if let pad {
            Button { pad.go(place) } label: { label }
        } else {
            NavigationLink(value: place) { label }
        }
    }
}

/// Room for a keyboard only while there is one. SwiftUI goes on keeping the place of one that is
/// gone, though iOS tells every view the right room, and each stack's pages have to be told
/// themselves: what is said around the stack does not reach into it (measured 2026-12-27).
struct KeyboardRoom: ViewModifier {
    @Environment(\.pad) private var pad

    func body(content: Content) -> some View {
        content.ignoresSafeArea(.keyboard, edges: pad == nil || pad?.keyboard == true ? [] : .bottom)
    }
}

extension View {
    /// Keeps a form or a page of text to a width that is read easily, where a window has more.
    func readable() -> some View { modifier(Readable()) }

    /// One of a screen's groups, boxed where they stand side by side.
    func boxed() -> some View { modifier(Boxed()) }
}

private struct Readable: ViewModifier {
    @Environment(\.pad) private var pad
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        if pad == nil {
            content
        } else {
            content.frame(maxWidth: 760).frame(maxWidth: .infinity).background(theme.bg)
        }
    }
}

private struct Boxed: ViewModifier {
    @Environment(\.pad) private var pad
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        if pad == nil {
            content
        } else {
            content
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.panel, in: .rect(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(theme.line))
        }
    }
}
