import SwiftUI

/// A screen that is reached from more than one tab.
enum Place: Hashable {
    case discover, sites, begun, later, saved, highlights, feeds, watches, digest, search, activity, tags
    /// Everything under one tag.
    case tagged(String)
    /// One feed's articles.
    case feed(id: Int, title: String)
    /// Everything from one source, by its code.
    case source(String)
    /// What was found for something the owner wanted to read about.
    case found(Int)
    /// A conversation with the model, by its first question; or the one about an item.
    case conversation(first: Int)
    case asking(item: Int)
    /// The digest of one day, by its kind.
    case digestOf(kind: String, day: String)
}

extension Place {
    /// What its screen is called.
    @MainActor var title: String {
        switch self {
        case .discover, .found: "Discover"
        case .sites: "Sites to follow"
        case .begun: "Continue reading"
        case .later: "Read later"
        case .saved: "Saved"
        case .highlights: "Highlights"
        case .feeds: "RSS feeds"
        case .watches: "Watches"
        case .digest, .digestOf: "Digest"
        case .search: "Search"
        case .activity: "Activity"
        case .tags: "Tags"
        case .tagged(let name): name
        case .feed(_, let title): title
        case .source(let code): SourceTag.names[code] ?? code
        case .conversation, .asking: "Ask"
        }
    }
}

/// The screen a place is.
struct PlaceScreen: View {
    let place: Place
    let open: (Opened) -> Void
    let go: (Place) -> Void

    var body: some View {
        switch place {
        case .discover: DiscoverView(go: go)
        case .sites: SitesView().navigationTitle(place.title).navigationBarTitleDisplayMode(.inline)
        case .found(let id): FoundView(id: id, open: open).navigationTitle(place.title).navigationBarTitleDisplayMode(.inline)
        case .begun: GoingView(open: open).navigationTitle(place.title).navigationBarTitleDisplayMode(.inline)
        case .later: ShelfView(later: true, open: open)
        case .saved: ShelfView(later: false, open: open)
        case .search: SearchView(open: open)
        case .highlights: HighlightsView(open: open, go: go)
        case .conversation(let first): ConversationView(talk: .conversation(first: first), open: open)
        case .asking(let item): ConversationView(talk: .about(item: item), open: open)
        case .feeds: FeedsView()
        case .watches: WatchesView(open: open)
        case .digest: DigestView(open: open)
        case .digestOf(let kind, let day): DigestView(open: open, past: (.init(rawValue: kind) ?? .daily, day))
        case .activity: ActivityView()
        case .tags: TagsView(go: go)
        case .tagged(let name): TaggedView(name: name, open: open)
        case .feed(let id, _):
            ItemList(query: Reader.Query(feed: id), empty: Empty.articles, open: open, marking: true, unreadChip: true) { EmptyView() }
                .navigationTitle(place.title)
                .navigationBarTitleDisplayMode(.inline)
        case .source(let code):
            ItemList(query: Reader.Query(source: code), empty: Empty.newItems, open: open) { EmptyView() }
                .navigationTitle(place.title)
                .navigationBarTitleDisplayMode(.inline)
        }
    }
}

extension View {
    /// Says how every shared screen and an open item are reached, for the stack this is in.
    /// `open` is where items go instead, for a list that has the open item beside it.
    func readerPlaces(_ path: Binding<NavigationPath>, open: ((Opened) -> Void)? = nil) -> some View {
        navigationDestination(for: Place.self) { place in
            PlaceScreen(place: place, open: open ?? { path.wrappedValue.append($0) }, go: { path.wrappedValue.append($0) })
                .modifier(KeyboardRoom())
        }
        .navigationDestination(for: Opened.self) { ItemPager(opened: $0).modifier(KeyboardRoom()) }
        .modifier(KeyboardRoom())
    }
}

/// A heading over part of a screen, with a way to all of what it shows a little of.
struct SectionHead: View {
    @Environment(\.theme) private var theme
    let title: String
    var more: String?
    var place: Place?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            SectionLabel(title)
            Spacer()
            if let more, let place {
                PlaceLink(place: place) {
                    Text(more).font(.sans(14, .semibold, relativeTo: .subheadline)).foregroundStyle(theme.accent).frame(minHeight: 44).contentShape(.rect)
                }
            }
        }
        .frame(minHeight: 44)
    }
}

/// A line that says there is nothing, or that something went wrong, inside part of a screen.
struct Quiet: View {
    @Environment(\.theme) private var theme
    let text: String
    var bad = false

    init(_ text: String, bad: Bool = false) {
        self.text = text
        self.bad = bad
    }

    var body: some View {
        Text(text)
            .font(.sans(14.5, relativeTo: .subheadline))
            .foregroundStyle(bad ? theme.a3 : theme.mute)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 10)
    }
}
