import SwiftUI

/// What the owner has asked Munim to look out for: a keyword, a person or a topic, and what matched.
struct WatchesView: View {
    typealias Kind = Api.WatchIn.KindPayload

    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    let open: (Opened) -> Void
    @State private var name = ""
    @State private var kind = Kind.keyword
    @State private var busy = false
    @State private var refused: String?
    @State private var removing: Api.WatchOut?
    @FocusState private var typing: Bool

    /// How each kind is matched, in the web app's words.
    private static let how: [String: String] = [
        "keyword": "Matched by its words",
        "person": "Matched by who published or replied",
        "topic": "Matched by its words, and judged by the Watch model hourly",
    ]

    var body: some View {
        List {
            VStack(alignment: .leading, spacing: 10) {
                Picker("Kind of watch", selection: $kind) {
                    Text("Keyword").tag(Kind.keyword)
                    Text("Person").tag(Kind.person)
                    Text("Topic").tag(Kind.topic)
                }
                .pickerStyle(.segmented)
                HStack(spacing: 8) {
                    TextField("Keyword, person or topic", text: $name)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .focused($typing)
                        .onSubmit(add)
                        .modifier(MunimField(focused: typing))
                        .accessibilityLabel("Keyword, person or topic")
                    Button(busy ? "Adding…" : "Add watch", action: add)
                        .buttonStyle(MunimButton())
                        .frame(width: 118)
                        .disabled(busy || name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if let refused {
                    StatusLine(text: refused, bad: true)
                } else {
                    HStack(spacing: 6) {
                        // A topic's matches are a model's judgement.
                        if kind == .topic { AIBadge() }
                        Text(Self.how[kind.rawValue] ?? "").font(.sans(13.5, relativeTo: .footnote)).foregroundStyle(theme.mute)
                    }
                }
            }
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
            .listRowBackground(theme.bg)

            if let watching = reader.watches {
                if watching.watches.isEmpty {
                    Quiet(Empty.watches).listRowSeparator(.hidden).listRowBackground(theme.bg)
                }
                ForEach(watching.watches) { watch in
                    row(watch)
                }
                // Said once, not under every watch.
                if reader.x?.connected != true, watching.watches.contains(where: { $0.kind != .topic }) {
                    Text("To look for a keyword or a person on X too, set up X under Connections.")
                        .font(.sans(13.5, relativeTo: .footnote))
                        .foregroundStyle(theme.mute)
                        .listRowSeparator(.hidden)
                        .listRowBackground(theme.bg)
                }
                Section {
                    if watching.matches.isEmpty {
                        Quiet(Empty.matches).listRowSeparator(.hidden).listRowBackground(theme.bg)
                    }
                    ForEach(Array(watching.matches.enumerated()), id: \.offset) { _, match in
                        Button {
                            open(Opened(id: match.itemId))
                        } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                SourceTag(source: match.source.rawValue, icon: match.icon)
                                    .frame(width: 24, alignment: .leading)
                                    .alignmentGuide(.firstTextBaseline) { $0[.top] + 15 }
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(match.title).font(.sans(16)).foregroundStyle(theme.ink).lineLimit(2).multilineTextAlignment(.leading)
                                    HStack(spacing: 6) {
                                        // Only a match a model judged is marked as its work.
                                        if match.judged { AIBadge() }
                                        Text("\(match.watch) · \(age(of: match.publishedAt))").font(.mono(12)).foregroundStyle(theme.mute)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(.rect)
                        }
                        .listRowBackground(theme.bg)
                        .listRowSeparatorTint(theme.line)
                    }
                } header: {
                    SectionLabel("Latest matches")
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 80).listRowSeparator(.hidden).listRowBackground(theme.bg)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(theme.bg)
        .navigationTitle("Watches")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
        .confirmationDialog("Remove the watch \(removing?.name ?? "")?", isPresented: asking, titleVisibility: .visible, presenting: removing) { watch in
            Button("Remove watch", role: .destructive) { Task { await reader.removeWatch(watch.id) } }
        } message: { _ in
            Text("Its matches are forgotten. The items themselves stay.")
        }
    }

    private var asking: Binding<Bool> {
        Binding { removing != nil } set: { if !$0 { removing = nil } }
    }

    private func load() async {
        async let watches: Void = reader.loadWatches()
        async let x: Void = reader.loadX()
        _ = await (watches, x)
    }

    private func row(_ watch: Api.WatchOut) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Toggle(isOn: Binding { watch.on } set: { on in change(watch, on: on) }) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            // An off watch is muted, not faded: its name stays readable.
                            Text(watch.name).font(.sans(16, .semibold)).foregroundStyle(watch.on ? theme.ink : theme.mute)
                            if watch.week > 0 { Text("\(watch.week) new").font(.mono(12.5)).foregroundStyle(theme.accent) }
                        }
                        HStack(spacing: 6) {
                            if watch.kind == .topic { AIBadge() }
                            Text("\(watch.kind.rawValue.capitalized) · \(watch.last.map { "last match \(age(of: $0)) ago" } ?? "no matches")")
                                .font(.mono(12))
                                .foregroundStyle(theme.mute)
                        }
                    }
                }
                .tint(theme.accent)
                .accessibilityLabel("Watch \(watch.name)")
                more(watch)
            }
            // A topic is not looked for on X: only words and accounts can be asked of it.
            if watch.kind != .topic {
                // One switch is the watch. Looking on X is a lesser choice beside it, and looks
                // different: a chip, filled when it is on (owner's request, 2026-12-06).
                if reader.x?.connected == true {
                    Chip(title: "Also on X, once a day", on: watch.onX) { change(watch, onX: !watch.onX) }
                        .accessibilityLabel("Look on X for \(watch.name)")
                }
            }
            if !watch.problem.isEmpty {
                Text(watch.problem).font(.sans(13, relativeTo: .footnote)).foregroundStyle(theme.a3)
            }
        }
        .listRowBackground(theme.bg)
        .listRowSeparatorTint(theme.line)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Remove", systemImage: "trash") { removing = watch }.tint(theme.a3)
        }
        .contextMenu {
            Button("Remove watch", systemImage: "trash", role: .destructive) { removing = watch }
        }
    }

    /// What else can be done with a watch, where it can be seen: a swipe is not.
    private func more(_ watch: Api.WatchOut) -> some View {
        Menu {
            Button("Remove watch", systemImage: "trash", role: .destructive) { removing = watch }
        } label: {
            Image(systemName: "ellipsis").foregroundStyle(theme.mute).frame(width: 36, height: 44).contentShape(.rect)
        }
        .accessibilityLabel("More for \(watch.name)")
    }

    private func change(_ watch: Api.WatchOut, on: Bool? = nil, onX: Bool? = nil) {
        Task {
            do {
                try await reader.switchWatch(watch.id, on: on, onX: onX)
                refused = nil
            } catch {
                refused = reason(error)
            }
        }
    }

    private func add() {
        guard !busy, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        busy = true
        refused = nil
        Task {
            do {
                try await reader.addWatch(name.trimmingCharacters(in: .whitespaces), kind: kind)
                name = ""
                typing = false
            } catch {
                refused = reason(error)
            }
            busy = false
        }
    }
}
