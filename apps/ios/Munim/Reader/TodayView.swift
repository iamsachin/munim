import SwiftUI

/// Where a day starts: the morning's digest, what is new, the watches, the queue and the latest highlights.
struct TodayView: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    @State private var path = NavigationPath()

    private static let sources = ["X", "HN", "YT", "RSS", "WEB", "NL"]

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    digest
                    fresh
                    watches
                    later
                    highlights
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .foregroundStyle(theme.ink)
            .background(theme.bg)
            .screenHeader("Today") {
                Text(Date.now.formatted(Date.FormatStyle(locale: Locale(identifier: "en_GB")).weekday(.wide).day().month(.wide)))
                    .font(.mono(12))
                    .foregroundStyle(theme.mute)
            }
            .refreshable { await load() }
            .task { await load() }
            .readerPlaces($path)
        }
    }

    private func load() async {
        async let items: Void = reader.load(Reader.Query())
        async let queue: Void = reader.load(Reader.Query(show: .later))
        async let digests: Void = reader.loadDigests()
        async let watches: Void = reader.loadWatches()
        async let highlights: Void = reader.loadHighlights()
        async let counts: Void = reader.loadCounts()
        _ = await (items, queue, digests, watches, highlights, counts)
    }

    /// The morning's digest: what a model wrote, so it is marked and tinted as that.
    private var digest: some View {
        NavigationLink(value: Place.digest) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    AIBadge()
                    // Said as this morning's only if it is today's.
                    Text(reader.digests?.daily.map { $0.day == dayWritten() } == false ? "The last digest" : "This morning's digest")
                        .font(.sans(16, .semibold))
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.dim)
                }
                if let digests = reader.digests {
                    Text(digests.daily.map { $0.lead.isEmpty ? $0.problem : $0.lead } ?? (digests.on ? Empty.digest : "Digest is off. Switch it on under Digest."))
                        .font(.sans(15, relativeTo: .subheadline))
                        .lineSpacing(4)
                        .multilineTextAlignment(.leading)
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(theme.aiFill, in: .rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(theme.aiLine))
        }
        .buttonStyle(.plain)
    }

    /// What was published in the last day, grouped by where it came from.
    private var fresh: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHead(title: "New since yesterday")
            if let items = reader.lists[Reader.Query()] {
                let recent = items.filter { $0.publishedAt > Date.now.addingTimeInterval(-86400) }
                let groups = Self.sources.compactMap { code -> (String, [Api.ItemOut])? in
                    let rows = recent.filter { $0.source.rawValue == code }
                    return rows.isEmpty ? nil : (code, rows)
                }
                if groups.isEmpty {
                    // A new install has nothing at all yet, and says where things come from.
                    Quiet(reader.counts?.stream == 0 ? "Nothing here yet. Switch on a source or add a feed, in your Munim in a browser." : Empty.newItems)
                }
                ForEach(groups, id: \.0) { code, rows in
                    NavigationLink(value: Place.source(code)) {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            // Feeds each have their own icon; the rest have one for the whole source.
                            SourceTag(source: code, icon: code == "RSS" ? nil : rows[0].icon, size: 16)
                                .frame(width: 22, alignment: .leading)
                                .alignmentGuide(.firstTextBaseline) { $0[.top] + 13 }
                            Text(SourceTag.names[code] ?? code).font(.sans(16, .medium))
                            Text("\(rows.count)").font(.mono(12.5)).foregroundStyle(theme.mute)
                            Text(rows[0].title).font(.sans(15)).foregroundStyle(theme.mute).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: 44)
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

    /// The watches that matched something this week.
    private var watches: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHead(title: "Watches", more: "All watches", place: .watches)
            if let all = reader.watches?.watches {
                let matched = all.filter { $0.on && $0.week > 0 }.prefix(4)
                if matched.isEmpty { Quiet(Empty.matches) }
                ForEach(Array(matched)) { watch in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(watch.name).font(.sans(16, .medium))
                        Text("\(watch.week) new").font(.mono(12.5)).foregroundStyle(theme.accent)
                        Spacer()
                        if let last = watch.last {
                            Text("\(age(of: last)) ago").font(.mono(12.5)).foregroundStyle(theme.mute)
                        }
                    }
                    .frame(minHeight: 44)
                    .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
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
                            SourceTag(source: item.source.rawValue, icon: item.icon, size: 16)
                                .frame(width: 22, alignment: .leading)
                                .alignmentGuide(.firstTextBaseline) { $0[.top] + 13 }
                            Text(item.title).font(.sans(16)).lineLimit(1)
                            Spacer(minLength: 0)
                            Text("\(item.minutes) min").font(.mono(12.5)).foregroundStyle(theme.mute)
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
            SectionHead(title: "Recent highlights", more: "All highlights", place: .highlights)
            if let all = reader.highlights {
                if all.isEmpty { Quiet(Empty.highlights) }
                ForEach(all.prefix(2)) { highlight in
                    let said = VStack(alignment: .leading, spacing: 6) {
                        Text(highlight.quote)
                            .font(.sans(15.5))
                            .padding(.horizontal, 3)
                            .background(theme.mark, in: .rect(cornerRadius: 2))
                            .multilineTextAlignment(.leading)
                        HStack(spacing: 6) {
                            if highlight.source == nil { AIBadge() }
                            Text("\(highlight.title) · \(highlight.origin)").font(.mono(12)).foregroundStyle(theme.mute).lineLimit(1)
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
            } else {
                ProgressView().padding(.vertical, 10)
            }
        }
    }
}
