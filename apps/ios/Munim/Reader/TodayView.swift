import SwiftUI

/// Where a day starts: the morning's digest and what it drew on, what is new to open, the new
/// videos, the watches with their matches, the queue and the latest highlights.
struct TodayView: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    @Environment(\.pad) private var pad
    @Environment(Session.self) private var session
    @State private var path = NavigationPath()

    private static let sources = ["X", "HN", "YT", "RSS", "WEB", "NL"]

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    checked
                    if pad != nil {
                        HStack(alignment: .top, spacing: 16) {
                            VStack(spacing: 16) {
                                digest
                                videos
                                watches.boxed()
                                begun
                            }
                            .frame(maxWidth: .infinity)
                            VStack(spacing: 16) {
                                fresh.boxed()
                                later.boxed()
                                highlights.boxed()
                            }
                            .frame(maxWidth: .infinity)
                        }
                    } else {
                        digest
                        fresh
                        videos
                        watches
                        later
                        highlights
                        begun
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .foregroundStyle(theme.ink)
            .background(theme.bg)
            .screenHeader("Today") {
                Text(Date.now.formatted(Date.FormatStyle(locale: Locale(identifier: "en_GB")).weekday(.wide).day().month(.wide)))
                    .font(.meta(12))
                    .foregroundStyle(theme.mute)
            }
            .refreshable { await load() }
            // Read again when the app is come back to: the day has moved on meanwhile.
            .task(id: session.returns) { await load() }
            .readerPlaces($path)
            .onChange(of: Push.shared.leads, initial: true) { follow() }
        }
    }

    /// Goes where a notification that was tapped leads.
    private func follow() {
        switch Push.shared.leads {
        case .item(let id): path = NavigationPath([Opened(id: id)])
        case .digest: path = NavigationPath([Place.digest])
        case .several, nil: return
        }
        Push.shared.leads = nil
    }

    private func load() async {
        async let items: Void = reader.load(Reader.Query())
        async let queue: Void = reader.load(Reader.Query(show: .later))
        async let begun: Void = reader.load(TodayView.unfinished)
        async let digests: Void = reader.loadDigests()
        async let watches: Void = reader.loadWatches()
        async let highlights: Void = reader.loadTodaysHighlights()
        async let counts: Void = reader.loadCounts()
        async let checked: Void = reader.loadChecked()
        _ = await (items, queue, digests, watches, highlights, counts, checked, begun)
    }

    private static let unfinished = Reader.Query(show: .started, limit: 4)

    /// What is begun and not finished, the nearest to its end first, at the foot of the day
    /// (owner's requests, 2026-12-06 and 2026-12-08: at the top it stood before the day's own
    /// news). Nothing begun, nothing shown.
    @ViewBuilder private var begun: some View {
        if let begun = reader.lists[TodayView.unfinished], !begun.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel("Continue reading")
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(begun) { item in
                            NavigationLink(value: Opened(id: item.id)) {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(item.title).font(.sans(15, .semibold)).lineLimit(2).multilineTextAlignment(.leading)
                                    Spacer(minLength: 0)
                                    Capsule().fill(theme.line).frame(height: 3)
                                        .overlay(alignment: .leading) {
                                            GeometryReader { bar in Capsule().fill(theme.accent).frame(width: bar.size.width * item.progress) }
                                        }
                                        .accessibilityHidden(true)
                                    Text("\(minutesLeft(minutes: item.minutes, progress: item.progress)) min left · \(item.origin)")
                                        .font(.meta(12))
                                        .foregroundStyle(theme.mute)
                                        .lineLimit(1)
                                }
                                .padding(12)
                                .frame(width: 220, height: 112, alignment: .topLeading)
                                .background(theme.panel, in: .rect(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.line))
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
            .boxed()
        }
    }

    /// What was published in the last day.
    private var recent: [Api.ItemOut]? {
        reader.lists[Reader.Query()]?.filter { $0.publishedAt > Date.now.addingTimeInterval(-86400) }
    }

    /// When a source was last checked, and whether the last look at any went wrong: the way to
    /// the activity log.
    @ViewBuilder private var checked: some View {
        if let checked = reader.checked {
            PlaceLink(place: .activity) {
                HStack(spacing: 8) {
                    Circle().fill(checked.problems > 0 ? theme.a3 : theme.ok).frame(width: 7, height: 7)
                    Text("Last checked \(age(of: checked.at)) ago" + (checked.problems == 0 ? "" : " · \(checked.problems) \(checked.problems == 1 ? "source has" : "sources have") a problem"))
                        .font(.meta(12))
                        .foregroundStyle(theme.mute)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }

    /// The morning's digest: what a model wrote, so it is marked and tinted as that. Under it, the
    /// items it says it drew on, each once, to open from here.
    @ViewBuilder private var digest: some View {
        let picks = picked(reader.digests?.daily?.sections.flatMap(\.cites) ?? [])
        if let lead = reader.digests?.daily?.lead, !lead.isEmpty {
            AISheet { opening(lead, ai: true) } under: {
                if !picks.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionLabel("Drawn from")
                        ForEach(picks, id: \.id) { pick in
                            NavigationLink(value: Opened(id: pick.id)) {
                                Cited(cite: pick.cite)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 14)
                }
            }
        } else {
            opening(reader.digests.map { $0.daily?.problem ?? ($0.on ? Empty.digest : "Digest is off. Switch it on under Digest.") }, ai: false)
                .modifier(PlainCard())
        }
    }

    private func opening(_ words: String?, ai: Bool) -> some View {
        PlaceLink(place: .digest) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    if ai { AIBadge() }
                    // Said as this morning's only if it is today's.
                    Text(reader.digests?.daily.map { $0.day == dayWritten() } == false ? "The last digest" : "This morning's digest")
                        .font(.sans(16, .semibold))
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.dim)
                }
                if let words {
                    Text(words)
                        .font(.sans(15, relativeTo: .subheadline))
                        .lineSpacing(4)
                        .multilineTextAlignment(.leading)
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    /// The items a digest cites, each once, the first four.
    private func picked(_ cites: [Api.DigestCite]) -> [(id: Int, cite: Api.DigestCite)] {
        var seen = Set<Int>()
        return Array(cites.compactMap { cite in cite.itemId.flatMap { seen.insert($0).inserted ? ($0, cite) : nil } }.prefix(4))
    }

    /// What was published in the last day: how much from each source, each a way into that
    /// source, then the items to open first, the most discussed at the top.
    private var fresh: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHead(title: "New since yesterday")
            if let recent {
                let groups = Self.sources.compactMap { code -> (String, Int)? in
                    // The server's count of the whole day: the list holds only the newest.
                    let count = reader.counts?.fresh.additionalProperties[code] ?? 0
                    return count == 0 ? nil : (code, count)
                }
                if groups.isEmpty {
                    // A new install has nothing at all yet, and says where things come from.
                    Quiet(reader.counts?.stream == 0 ? "Nothing here yet. Switch on a source or add a feed, in your Munim in a browser." : Empty.newItems)
                } else {
                    ScrollView(.horizontal) {
                        HStack(spacing: 14) {
                            ForEach(groups, id: \.0) { code, count in
                                PlaceLink(place: .source(code)) {
                                    Text("\(SourceTag.names[code] ?? code) \(count)").font(.meta(12.5)).foregroundStyle(theme.mute)
                                        .frame(minHeight: 44)
                                        .contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .frame(minHeight: 32)
                    }
                    .scrollIndicators(.hidden)
                }
                ForEach(topOf(recent)) { item in
                    NavigationLink(value: Opened(id: item.id)) {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            SourceTag(source: item.source.rawValue, icon: item.icon, size: 20)
                                .frame(width: 22, alignment: .leading)
                                .alignmentGuide(.firstTextBaseline) { $0[.top] + 13 }
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title).font(.sans(16)).lineLimit(2).multilineTextAlignment(.leading)
                                Text((item.replies > 0 ? "\(item.replies) \(item.replies == 1 ? "reply" : "replies") · " : "") + age(of: item.publishedAt))
                                    .font(.meta(12))
                                    .foregroundStyle(theme.mute)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 9)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
                }
            } else if let problem = reader.problems[Reader.Query()] {
                Quiet(problem, bad: true)
            } else {
                ProgressView().padding(.vertical, 10)
            }
        }
    }

    /// The new videos by their stills, each asked of the owner's Munim like any picture.
    @ViewBuilder private var videos: some View {
        let new = (recent ?? []).filter { $0.media == .video }.prefix(6)
        if !new.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                SectionHead(title: "New videos", more: "Open YouTube", place: .source("YT"))
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(Array(new)) { item in
                            NavigationLink(value: Opened(id: item.id)) {
                                VStack(alignment: .leading, spacing: 5) {
                                    AsyncImage(url: item.thumb.flatMap { thumb in session.server.flatMap { URL(string: thumb, relativeTo: $0) } }) { phase in
                                        if let image = phase.image { image.resizable().scaledToFill() } else { theme.card }
                                    }
                                    .frame(width: 168, height: 94.5)
                                    .clipShape(.rect(cornerRadius: 6))
                                    .accessibilityHidden(true)
                                    Text(item.title).font(.sans(14, relativeTo: .subheadline)).lineLimit(2).multilineTextAlignment(.leading)
                                    Text(item.origin).font(.meta(11.5)).foregroundStyle(theme.mute).lineLimit(1)
                                }
                                .frame(width: 168, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
            .boxed()
        }
    }

    /// The watches that matched something this week.
    private var watches: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHead(title: "Watches", more: "All watches", place: .watches)
            if let all = reader.watches?.watches {
                let matched = all.filter { $0.on && $0.week > 0 }.prefix(4)
                if matched.isEmpty { Quiet(Empty.matches) }
                ForEach(Array(matched)) { watch in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(watch.name).font(.sans(16, .semibold))
                        Text("\(watch.week) new").font(.meta(12.5)).foregroundStyle(theme.accent)
                        Spacer()
                        if let last = watch.last {
                            Text("\(age(of: last)) ago").font(.meta(12.5)).foregroundStyle(theme.mute)
                        }
                    }
                    .frame(minHeight: 44)
                    .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
                    // Its newest matches, to open from here. Only one a model judged is marked as its work.
                    ForEach(Array((reader.watches?.matches ?? []).filter { $0.watch == watch.name }.prefix(2).enumerated()), id: \.offset) { _, match in
                        NavigationLink(value: Opened(id: match.itemId)) {
                            HStack(spacing: 10) {
                                SourceTag(source: match.source.rawValue, icon: match.icon, size: 20).frame(width: 26, alignment: .leading)
                                Text(match.title).font(.sans(15)).foregroundStyle(theme.mute).lineLimit(1)
                                Spacer(minLength: 0)
                                if match.judged { AIBadge() }
                            }
                            .frame(minHeight: 40)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                ProgressView().padding(.vertical, 10)
            }
        }
    }

    private var later: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHead(title: "Read later", more: "Open queue", place: .later)
            if let queue = reader.lists[Reader.Query(show: .later)] {
                if queue.isEmpty { Quiet(Empty.later) }
                ForEach(queue.prefix(3)) { item in
                    NavigationLink(value: Opened(id: item.id)) {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            SourceTag(source: item.source.rawValue, icon: item.icon, size: 20)
                                .frame(width: 22, alignment: .leading)
                                .alignmentGuide(.firstTextBaseline) { $0[.top] + 13 }
                            Text(item.title).font(.sans(16)).lineLimit(1)
                            Spacer(minLength: 0)
                            Text(started(minutes: item.minutes, video: item.media == .video, progress: item.progress) ? "\(minutesLeft(minutes: item.minutes, progress: item.progress)) min left" : "\(item.minutes) min")
                                .font(.meta(12.5))
                                .foregroundStyle(theme.mute)
                        }
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
                }
            } else {
                ProgressView().padding(.vertical, 10)
            }
        }
    }

    private var highlights: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHead(title: "From your highlights", more: "All highlights", place: .highlights)
            if let all = reader.todaysHighlights {
                if all.isEmpty { Quiet(Empty.highlights) }
                ForEach(all) { highlight in
                    let said = VStack(alignment: .leading, spacing: 6) {
                        Text(highlight.quote)
                            .font(.sans(15.5))
                            .padding(.horizontal, 3)
                            .background(theme.mark, in: .rect(cornerRadius: 2))
                            .multilineTextAlignment(.leading)
                        HStack(spacing: 6) {
                            if highlight.source == nil { AIBadge() }
                            Text("\(highlight.title) · \(highlight.origin)").font(.meta(12)).foregroundStyle(theme.mute).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 10)
                    .contentShape(.rect)
                    // An item's highlight opens the item at it; an answer's has no such place yet.
                    Group {
                        if let item = highlight.itemId {
                            NavigationLink(value: Opened(id: item, highlight: highlight.id)) { said }.buttonStyle(.plain)
                        } else {
                            said
                        }
                    }
                    .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
                }
                if !all.isEmpty {
                    Text("Three a day, the same three all day, those you have not seen for longest first.")
                        .font(.meta(12)).foregroundStyle(theme.mute).padding(.top, 4)
                }
            } else {
                ProgressView().padding(.vertical, 10)
            }
        }
    }
}
