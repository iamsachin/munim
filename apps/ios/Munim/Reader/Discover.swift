import SwiftUI

// Discover (owner's request, mocked and approved 2026-12-28; the web's `Discover.tsx`): things to
// read, found on the internet by a model when the owner asks.

/// The parts of a reading path, in their order; what a later look brought stands first.
func path(of pieces: [Api.Piece]) -> [(name: String, pieces: [Api.Piece])] {
    var later: [(name: String, pieces: [Api.Piece])] = []
    for piece in pieces {
        let name = piece.group == .week ? "New this week" : piece.group == .more ? piece.asked ?? "" : ""
        if name.isEmpty { continue }
        if let at = later.firstIndex(where: { $0.name == name }) { later[at].pieces.append(piece) } else { later.append((name, [piece])) }
    }
    let parts: [(Api.Piece.GroupPayload, String)] = [(.start, "Start here"), (.deeper, "Go deeper"), (.other, "Another view")]
    return later + parts.map { group, name in (name, pieces.filter { $0.group == group }) }.filter { !$0.1.isEmpty }
}

struct DiscoverView: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    /// Whether it leads to the sites itself, as on an iPad.
    var switches = true
    let go: (Place) -> Void
    @State private var question = ""
    @State private var kinds: Set<Api.DiscoverIn.KindsPayloadPayload> = [.articles, .longReads]
    @State private var since = Api.DiscoverIn.SincePayload.any
    @State private var level = Api.DiscoverIn.LevelPayload.new
    @State private var size = Api.DiscoverIn.SizePayload.few
    @State private var all: Api.DiscoveriesOut?
    @State private var hidden: Set<Int> = []
    @State private var busy = false
    @State private var refused: String?
    @FocusState private var typing: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if switches {
                    HStack(spacing: 8) {
                        Chip(title: "Things to read", on: true) {}
                        Chip(title: "Sites to follow", on: false) { go(.sites) }
                    }
                }
                Field(label: "What do you want to read about?", hint: "A question, a subject, or a feeling for one.", wrong: refused) {
                    TextField("", text: $question, axis: .vertical)
                        .lineLimit(1...5)
                        .focused($typing)
                        // The keyboard covers the button, and in a field that grows its key is a new
                        // line: here it looks.
                        .submitLabel(.search)
                        .onChange(of: question) {
                            guard question.last == "\n" else { return }
                            question.removeLast()
                            start()
                        }
                        .modifier(MunimField(focused: typing))
                        .accessibilityLabel("What do you want to read about?")
                }
                VStack(alignment: .leading, spacing: 10) {
                    choice("Kind") {
                        ForEach([(Api.DiscoverIn.KindsPayloadPayload.articles, "Articles"), (.longReads, "Long reads"), (.papers, "Papers"), (.discussions, "Discussions")], id: \.0) { kind, name in
                            Chip(title: name, on: kinds.contains(kind)) { if kinds.remove(kind) == nil { kinds.insert(kind) } }
                        }
                    }
                    choice("From") {
                        ForEach([(Api.DiscoverIn.SincePayload.any, "Any time"), (.year, "This year"), (.month, "This month")], id: \.0) { each, name in Chip(title: name, on: since == each) { since = each } }
                    }
                    choice("I am") {
                        ForEach([(Api.DiscoverIn.LevelPayload.new, "New to it"), (.familiar, "Familiar"), (.deep, "Deep in it")], id: \.0) { each, name in Chip(title: name, on: level == each) { level = each } }
                    }
                    choice("Bring") {
                        ForEach([(Api.DiscoverIn.SizePayload.few, "A few"), (.shelf, "A full shelf")], id: \.0) { each, name in Chip(title: name, on: size == each) { size = each } }
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    AiButton("Discover", busy: busy, act: start)
                    Text("\(size == .few ? "About 6 pieces, from up to 8 searches." : "About 15 pieces, from up to 20 searches.") Your provider charges for each search and for what the model reads.")
                        .font(.meta(13)).foregroundStyle(theme.mute)
                }
                if let ideas = all?.ideas, !ideas.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        SectionLabel("Ideas from your own reading").padding(.bottom, 6)
                        ForEach(ideas, id: \.why) { idea in
                            row(idea.question, idea.why) {
                                question = idea.question
                                refused = nil
                                typing = true
                            }
                        }
                    }
                }
                let earlier = (all?.earlier ?? []).filter { !hidden.contains($0.id) }
                if !earlier.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        SectionLabel("Earlier").padding(.bottom, 6)
                        ForEach(earlier, id: \.id) { one in
                            row(one.question, [one.looking ? "Looking…" : "\(one.pieces) \(one.pieces == 1 ? "piece" : "pieces") · \(age(of: one.askedAt))", one.keep ? "Weekly" : ""].filter { !$0.isEmpty }.joined(separator: " · ")) { go(.found(one.id)) }
                                .contextMenu { Button("Remove search", systemImage: "trash", role: .destructive) { remove(one.id) } }
                        }
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .foregroundStyle(theme.ink)
        .background(theme.bg)
        .refreshable { await load() }
        .task { await load() }
        .onAppear { if all != nil { Task { await load() } } }
    }

    private func choice(_ name: String, @ViewBuilder chips: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(.meta(13)).foregroundStyle(theme.mute)
            ScrollView(.horizontal) { HStack(spacing: 8) { chips() } }.scrollIndicators(.hidden).scrollClipDisabled()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
    }

    private func row(_ title: String, _ note: String, act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.sans(16, .semibold)).lineLimit(2).multilineTextAlignment(.leading)
                Text(note).font(.meta(12.5)).foregroundStyle(theme.mute)
            }
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
    }

    private func load() async {
        await reader.call { all = try await $0.readerDiscoverApiListDiscoveries().ok.body.json }
    }

    private func start() {
        guard !busy else { return }
        guard !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return refused = "Say what you want to read about" }
        (busy, refused, typing) = (true, nil, false)
        Task {
            await reader.call(or: { refused = $0 }) { api in
                let made = try await api.readerDiscoverApiStartDiscovery(body: .json(.init(question: question, kinds: Array(kinds), since: since, level: level, size: size))).ok.body.json
                if made.status == .failed { return refused = made.problem }
                question = ""
                go(.found(made.id))
            }
            busy = false
        }
    }

    private func remove(_ id: Int) {
        hidden.insert(id)
        reader.later("Search removed") {
            _ = try await reader.attempt { try await $0.readerDiscoverApiRemoveDiscovery(path: .init(discoveryId: id)).noContent }
        } back: { hidden.remove(id) }
    }
}

/// What sends something to a model.
struct AiButton: View {
    @Environment(\.theme) private var theme
    let title: String
    var busy = false
    let act: () -> Void

    init(_ title: String, busy: Bool = false, act: @escaping () -> Void) { (self.title, self.busy, self.act) = (title, busy, act) }

    var body: some View {
        Button(action: act) {
            Text(title).font(.sans(16, .semibold)).foregroundStyle(theme.ai)
                .padding(.horizontal, 18).frame(minHeight: 46)
                .background(theme.aiChip, in: .rect(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.aiLine))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .opacity(busy ? 0.5 : 1)
    }
}

/// One thing looked for: what is being done, then what was found, to be read, kept or gone on from.
struct FoundView: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let id: Int
    let open: (Opened) -> Void
    @State private var found: Api.DiscoveryOut?
    @State private var problem: String?
    @State private var refused: String?
    @State private var looking = 0
    @State private var reading: Pressed?
    @State private var left = false
    @State private var wants = ""
    @State private var adding: Set<String> = []
    @State private var followed: Set<String> = []
    @AppStorage("munim.discover.list") private var asList = false
    @FocusState private var typing: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let found { shown(found) } else if let problem { Problem(reason: problem) { await load() } } else { ProgressView().frame(maxWidth: .infinity, minHeight: 120) }
            }
            .padding(16)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .foregroundStyle(theme.ink)
        .background(theme.bg)
        .task(id: looking) { await load() }
        .sheet(item: $reading, onDismiss: { looking += 1 }) { LinkSheet(url: $0.url, looking: true) }
    }

    @ViewBuilder private func shown(_ found: Api.DiscoveryOut) -> some View {
        Text(found.question).font(.sans(24, .semibold, relativeTo: .title2)).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
        switch found.status {
        case .asked: working(found)
        case .failed:
            VStack(alignment: .leading, spacing: 10) {
                Text(found.needs == .model ? "No model is chosen for this" : found.needs == .limit ? "AI is paused" : "The search did not finish").font(.sans(17, .semibold))
                Text(found.problem).foregroundStyle(theme.mute)
                if found.needs != .model, found.needs != .limit { Button("Try again") { again(found.pieces.isEmpty ? "" : "More") }.buttonStyle(MunimButton(quiet: true)) }
            }
        case .done:
            if found.pieces.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Nothing worth your time").font(.sans(18, .semibold))
                    Text(found.looked == 0 ? "The search returned no page to open. Try other words, or a wider question." : "\(found.looked) \(found.looked == 1 ? "page was" : "pages were") looked at, and none was good enough to bring. Try other words, or a wider question.")
                        .foregroundStyle(theme.mute)
                }
            }
        }
        if !found.lead.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) { Text("What was found").font(.sans(17, .semibold)); AIBadge() }
                Text(found.lead).font(.sans(16.5)).lineSpacing(3)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.aiFill, in: .rect(cornerRadius: 8))
        }
        if !found.pieces.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("\(found.pieces.count) \(found.pieces.count == 1 ? "piece" : "pieces") · \(found.pieces.reduce(0) { $0 + $1.minutes }) min · \(found.looked) pages looked at").font(.meta(13)).foregroundStyle(theme.mute)
                HStack(spacing: 8) {
                    Chip(title: "Reading path", on: !asList) { asList = false }
                    Chip(title: "List", on: asList) { asList = true }
                    Spacer(minLength: 0)
                    let waiting = found.pieces.filter { $0.itemId == nil }
                    if !waiting.isEmpty {
                        Button(adding.isEmpty ? "All to Read later" : "Adding…") { allLater(waiting) }
                            .font(.sans(15, .semibold)).foregroundStyle(theme.accent).frame(minHeight: 44).buttonStyle(.plain).disabled(!adding.isEmpty)
                    }
                }
            }
            if asList {
                VStack(spacing: 0) { ForEach(found.pieces, id: \.url) { piece($0) } }
            } else {
                ForEach(path(of: found.pieces), id: \.name) { part in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(part.name).font(.sans(18, .semibold)).padding(.bottom, 8).accessibilityAddTraits(.isHeader)
                        ForEach(part.pieces, id: \.url) { piece($0) }
                    }
                }
            }
        }
        if found.status != .asked {
            if !found.left.isEmpty { leftOut(found.left) }
            if !found.pieces.isEmpty { more(found) }
        }
        if let refused { StatusLine(text: refused, bad: true) }
    }

    private func working(_ found: Api.DiscoveryOut) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ProgressView().tint(theme.ai)
                Text(found.steps.last?.did == .choosing ? "Choosing the best…" : "Looking and reading…").font(.sans(16, .semibold))
                Spacer()
                Button("Stop", action: stop).buttonStyle(MunimButton(quiet: true)).frame(width: 80)
            }
            ForEach(Array(found.steps.filter { $0.did != .choosing }.enumerated()), id: \.offset) { _, step in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(step.did == .searched ? "Searched" : step.did == .opened ? "Opened" : "Not opened").foregroundStyle(theme.mute).frame(width: 90, alignment: .leading)
                    Text(step.what).lineLimit(1)
                }
                .font(.sans(14.5))
            }
            Text("You can go on reading. It will be here, under Earlier.").font(.meta(13)).foregroundStyle(theme.mute)
        }
        .padding(16)
        .background(theme.panel, in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.line))
    }

    private func piece(_ piece: Api.Piece) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                if let item = piece.itemId { open(Opened(id: item)) } else { reading = URL(string: piece.url).map(Pressed.init) }
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(piece.title).font(.sans(17, .semibold)).multilineTextAlignment(.leading)
                        Text([piece.site, "\(piece.minutes) min", day(piece.date), piece.itemId == nil ? "" : "In Munim"].filter { !$0.isEmpty }.joined(separator: " · ")).font(.meta(12.5)).foregroundStyle(theme.mute).multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                    if let picture = piece.picture, let url = URL(string: picture, relativeTo: reader.session.server) {
                        AsyncImage(url: url.absoluteURL) { if let image = $0.image { image.resizable().scaledToFill() } else { theme.card } }
                            .frame(width: 92, height: 62).clipShape(.rect(cornerRadius: 10)).accessibilityHidden(true)
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                AIBadge()
                Text(piece.why).font(.sans(15.5)).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 18) {
                if piece.itemId == nil {
                    link(adding.contains(piece.url) ? "Adding…" : "Read later", of: piece.title) { later(piece) }.disabled(adding.contains(piece.url))
                }
                if !piece.feed.isEmpty {
                    link(followed.contains(piece.feed) ? "Following" : "Follow site", of: piece.site) { follow(piece) }.disabled(followed.contains(piece.feed))
                }
                link("Not for me", of: piece.title, quiet: true) { gone(piece) }
            }
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
    }

    private func link(_ name: String, of what: String, quiet: Bool = false, act: @escaping () -> Void) -> some View {
        Button(name, action: act).font(.sans(15, .semibold)).foregroundStyle(quiet ? theme.mute : theme.accent).frame(minHeight: 44).buttonStyle(.plain).accessibilityLabel("\(name): \(what)")
    }

    private func leftOut(_ all: [Api.LeftOut]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(left ? "Hide what was left out" : "Show what was left out, and why") { left.toggle() }
                .font(.sans(15)).foregroundStyle(theme.mute).frame(minHeight: 44).buttonStyle(.plain)
            if left {
                ForEach(all, id: \.url) { one in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(one.title).font(.sans(15.5))
                        Text(one.why.isEmpty ? "Not chosen." : one.why).font(.meta(13)).foregroundStyle(theme.mute)
                    }
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .top) { Rectangle().fill(theme.line).frame(height: 1) }
                }
            }
        }
    }

    private func more(_ found: Api.DiscoveryOut) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Rectangle().fill(theme.line).frame(height: 1)
            Text("Not quite it?").font(.sans(18, .semibold)).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal) {
                HStack(spacing: 8) { ForEach(["Newer", "Shorter", "More technical", "More like the first"], id: \.self) { what in AiButton(what) { again(what) } } }
            }
            .scrollIndicators(.hidden).scrollClipDisabled()
            Field(label: "Or say what to look for instead") {
                TextField("", text: $wants, axis: .vertical).lineLimit(1...4).focused($typing).modifier(MunimField(focused: typing)).accessibilityLabel("Say what to look for instead")
            }
            AiButton("Look again") { if !wants.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { again(wants) } }
            Toggle(isOn: Binding { found.keep } set: { keep in change(.init(keep: keep)) }) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Keep looking").font(.sans(16, .semibold))
                    Text("Looks again every Monday and adds only what is new. Your provider charges for each look.").font(.meta(13)).foregroundStyle(theme.mute)
                }
            }
            .tint(theme.accent)
        }
    }

    private func day(_ written: String) -> String {
        (try? Date(written, strategy: .iso8601.year().month().day())).map { $0.formatted(.dateTime.day().month(.abbreviated).year()) } ?? ""
    }

    private func load() async {
        repeat {
            await reader.call(or: { if found == nil { problem = $0 } }) { found = try await $0.readerDiscoverApiGetDiscovery(path: .init(discoveryId: id)).ok.body.json }
            if found?.status == .asked { try? await Task.sleep(for: .seconds(1)) }
        } while found?.status == .asked && !Task.isCancelled
    }

    private func again(_ what: String) {
        refused = nil
        typing = false
        Task {
            await reader.call(or: { refused = $0 }) { api in
                found = try await api.readerDiscoverApiLookAgain(path: .init(discoveryId: id), body: .json(.init(wants: what))).ok.body.json
                wants = ""
            }
            if found?.status == .asked { looking += 1 }
        }
    }

    private func change(_ patch: Api.DiscoverPatch) {
        Task { await reader.call(or: { refused = $0 }) { found = try await $0.readerDiscoverApiChangeDiscovery(path: .init(discoveryId: id), body: .json(patch)).ok.body.json } }
    }

    private func gone(_ piece: Api.Piece) {
        change(.init(gone: piece.url))
        reader.say("Not shown again here. The next look avoids pieces like it.") { change(.init(back: piece.url)) }
    }

    private func stop() {
        Task {
            await reader.call(or: { refused = $0 }) { api in
                switch try await api.readerDiscoverApiStopDiscovery(path: .init(discoveryId: id)) {
                case .ok(let kept): found = try kept.body.json
                default: dismiss()
                }
            }
        }
    }

    private func later(_ piece: Api.Piece) {
        adding.insert(piece.url)
        Task {
            await reader.call(or: { refused = $0 }) { _ = try await $0.readerApiSavePage(body: .json(.init(url: piece.url, to: .later))).created }
            await reader.loadCounts()
            await load()
            adding.remove(piece.url)
        }
    }

    /// One after another: each may ask its site for the page again.
    private func allLater(_ pieces: [Api.Piece]) {
        adding = Set(pieces.map(\.url))
        Task {
            for piece in pieces {
                await reader.call(or: { refused = $0 }) { _ = try await $0.readerApiSavePage(body: .json(.init(url: piece.url, to: .later))).created }
            }
            await reader.loadCounts()
            await load()
            adding = []
        }
    }

    private func follow(_ piece: Api.Piece) {
        Task {
            do {
                try await reader.addFeed(piece.feed)
                followed.insert(piece.feed)
                reader.say("Following \(piece.site).")
            } catch { refused = reason(error) }
        }
    }
}
