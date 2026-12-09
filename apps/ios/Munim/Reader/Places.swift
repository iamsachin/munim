import SwiftUI

/// A screen that is reached from more than one tab.
enum Place: Hashable {
    case later, saved, highlights, feeds, watches, digest, search, activity, tags
    /// Everything under one tag.
    case tagged(String)
    /// One feed's articles.
    case feed(id: Int, title: String)
    /// Everything from one source, by its code.
    case source(String)
    /// A conversation with the model, by its first question; or the one about an item.
    case conversation(first: Int)
    case asking(item: Int)
}

extension View {
    /// Says how every shared screen and an open item are reached, for the stack this is in.
    func readerPlaces(_ path: Binding<NavigationPath>) -> some View {
        let open: (Opened) -> Void = { path.wrappedValue.append($0) }
        let go: (Place) -> Void = { path.wrappedValue.append($0) }
        return navigationDestination(for: Place.self) { place in
            switch place {
            case .later: ShelfView(later: true) { open(Opened(id: $0.id)) }
            case .saved: ShelfView(later: false) { open(Opened(id: $0.id)) }
            case .search: SearchView(open: open)
            case .highlights: HighlightsView(open: open, go: go)
            case .conversation(let first): ConversationView(talk: .conversation(first: first), open: open)
            case .asking(let item): ConversationView(talk: .about(item: item), open: open)
            case .feeds: FeedsView()
            case .watches: WatchesView(open: open)
            case .digest: DigestView(open: open)
            case .activity: ActivityView()
            case .tags: TagsView(go: go)
            case .tagged(let name): TaggedView(name: name, open: open)
            case .feed(let id, let title):
                ItemList(query: Reader.Query(feed: id), empty: Empty.articles, open: { open(Opened(id: $0.id)) }, marking: true, unreadChip: true) { EmptyView() }
                    .navigationTitle(title)
                    .navigationBarTitleDisplayMode(.inline)
            case .source(let code):
                ItemList(query: Reader.Query(source: code), empty: Empty.newItems, open: { open(Opened(id: $0.id)) }) { EmptyView() }
                    .navigationTitle(SourceTag.names[code] ?? code)
                    .navigationBarTitleDisplayMode(.inline)
            }
        }
        .navigationDestination(for: Opened.self) { ItemView(opened: $0) }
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
                NavigationLink(value: place) {
                    Text(more).font(.sans(14, .semibold, relativeTo: .subheadline)).frame(minHeight: 44).contentShape(.rect)
                }
                .tint(theme.accent)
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
