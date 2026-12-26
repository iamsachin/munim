import SwiftUI

/// The activity log: what Munim fetched in the last thirty days, newest first. Each run of a
/// source is one line however many feeds it checked; a search of X, a page saved and a call to
/// a model are lines of their own. Nothing here can be changed: it is a record.
struct ActivityView: View {
    typealias Show = Operations.ReaderApiListActivity.Input.Query.ShowPayload

    @Environment(Session.self) private var session
    @Environment(\.theme) private var theme
    @State private var show = Show.all
    @State private var lines: [Api.ActivityOut]?
    @State private var refused: String?

    private static let shows: [(Show, String)] = [(.all, "All"), (.problems, "Problems"), (.x, "X"), (.ai, "AI")]

    var body: some View {
        List {
            Section {
                if let refused {
                    Problem(reason: refused) { await load() }.listRowBackground(theme.bg)
                } else if let lines {
                    if lines.isEmpty {
                        Quiet(show == .all ? Empty.activity : Empty.filter).listRowBackground(theme.bg)
                    }
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        row(line).listRowBackground(theme.bg)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 80).listRowBackground(theme.bg)
                }
            } header: {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(Self.shows, id: \.1) { each, name in
                            Chip(title: name, on: show == each) { show = each }
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .textCase(nil)
                .listRowInsets(.init(top: 8, leading: 0, bottom: 8, trailing: 0))
            } footer: {
                Text("What Munim fetched in the last 30 days: one line for each run. A search of X says how many posts X returned, which is what it charges for. Pictures and link titles are not listed.")
                    .font(.sans(13, relativeTo: .footnote))
                    .foregroundStyle(theme.mute)
            }
        }
        .font(.sans(15.5))
        .scrollContentBackground(.hidden)
        .background(theme.bg)
        .readable()
        .navigationTitle("Activity")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task(id: show) { await load() }
    }

    private func row(_ line: Api.ActivityOut) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Group {
                if line.source == .ai { AIBadge() } else { SourceTag(source: line.source.rawValue, size: 16) }
            }
            .frame(width: 26, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(line.what).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 8)
                    // A log is read for when a thing happened, so it says the time, not how long ago.
                    Text(line.at.formatted(.dateTime.day().month(.abbreviated).hour().minute()))
                        .font(.meta(12))
                        .foregroundStyle(theme.mute)
                }
                StatusLine(text: outcomeOf(source: line.source.rawValue, found: line.found, tokensIn: line.tokensIn, tokensOut: line.tokensOut, cost: line.cost), bad: !line.problem.isEmpty)
                if !line.problem.isEmpty {
                    Text(line.problem).font(.sans(14, relativeTo: .subheadline)).foregroundStyle(theme.a3)
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private func load() async {
        do {
            if let read = try await session.attempt({ try await $0.readerApiListActivity(query: .init(show: show)).ok.body.json }) {
                lines = read
                refused = nil
            }
        } catch {
            refused = reason(error)
        }
    }
}
