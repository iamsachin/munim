import Foundation

/// Questions put to the model the owner chose for Ask, and their answers.
extension Reader {
    typealias Scope = Api.AskIn.ScopePayload

    func loadAsks() async {
        await call { self.asks = try await $0.readerApiListAsks().ok.body.json.filter { !self.hiddenAsks.contains($0.id) } }
    }

    /// Sends a question. The server only stores it; its worker puts it to the model, and the
    /// answer is read by asking again. `item` is the open item, for a question about it;
    /// `follows` is the earlier question this one follows up, which it is then asked of.
    func ask(_ question: String, scope: Scope, item: Int? = nil, follows: Api.AskOut? = nil) async throws -> Api.AskOut? {
        let asked = follows.map { Api.AskIn(question: question, scope: Scope(rawValue: $0.scope.rawValue) ?? scope, follows: $0.id) }
            ?? Api.AskIn(question: question, scope: scope, itemId: scope == .item ? item : nil)
        let made = try await attempt { try await $0.readerApiAskQuestion(body: .json(asked)).created.body.json }
        if let made { asks = (asks ?? []) + [made] }
        return made
    }

    /// Removes the conversation a question is in, with the highlights made in its answers.
    func removeConversation(_ id: Int) async throws {
        _ = try await attempt { try await $0.readerApiRemoveConversation(path: .init(askId: id)).noContent }
        async let asks: Void = loadAsks()
        async let highlights: Void = loadHighlights()
        async let counts: Void = loadCounts()
        _ = await (asks, highlights, counts)
    }

    /// Takes a conversation off the list now, and removes it for real unless undone.
    func removeConversationLater(_ ids: [Int]) {
        guard let first = ids.first else { return }
        hiddenAsks.formUnion(ids)
        asks?.removeAll { ids.contains($0.id) }
        later("Conversation removed") { [weak self] in
            try await self?.removeConversation(first)
            self?.hiddenAsks.subtract(ids)
        } back: { [weak self] in
            self?.hiddenAsks.subtract(ids)
            await self?.loadAsks()
        }
    }

    /// Keeps some words of a finished answer as a highlight: its line, and the characters within it.
    func highlight(answer id: Int, unit: Int, start: Int, end: Int, quote: String) async {
        await call { api in
            let place = Api.HighlightIn(unit: unit, start: start, end: end, quote: quote)
            _ = try await api.readerApiAddAnswerHighlight(path: .init(askId: id), body: .json(place)).created
        }
        await loadHighlights()
        await loadCounts()
    }
}

extension Reader {
    /// Keeps some words of a digest as a highlight.
    func highlight(digest: MarkedOn, unit: Int, start: Int, end: Int, quote: String) async {
        do {
            _ = try await mark(Mark(on: digest, place: .init(id: 0, unit: unit, start: start, end: end, quote: quote)))
        } catch { say(reason(error)) }
        await loadCounts()
    }
}

extension Api.AskOut: Identifiable {}

/// The questions as conversations, the one last added to first. The questions about one item
/// are one conversation; any other question starts one, which its follow-ups join. Within a
/// conversation the questions are in the order asked. (The web app's `conversations`.)
func conversations(_ asks: [Api.AskOut]) -> [[Api.AskOut]] {
    // Each conversation's number, found by its item and by any of its questions.
    var groupOf: [String: Int] = [:]
    var groups: [[Api.AskOut]] = []
    // Where each conversation's last question is in the list, which is oldest first.
    var latest: [Int] = []
    for (n, asked) in asks.enumerated() {
        let item = asked.about.map { "item \($0.itemId.map(String.init) ?? "nil")" }
        let found = item.flatMap { groupOf[$0] } ?? asked.follows.flatMap { groupOf["ask \($0)"] }
        let group = found ?? groups.count
        if found == nil {
            groups.append([])
            latest.append(n)
        }
        groups[group].append(asked)
        latest[group] = n
        if let item { groupOf[item] = group }
        groupOf["ask \(asked.id)"] = group
    }
    return groups.indices.sorted { latest[$0] > latest[$1] }.map { groups[$0] }
}

/// An answer's lines with words, as the server counts them: each is a unit that can be
/// highlighted. Said plainly (in a conversation about one item, which is named once above it),
/// an answer keeps only the citation marks that have words to show: the rest would all point
/// at the one item.
func answerLines(_ asked: Api.AskOut, plain: Bool) -> [String] {
    asked.answer.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
        guard plain else { return String(line) }
        return String(line).replacing(/\x20?\[(\d+)\]/) { match in
            let n = Int(match.1) ?? 0
            return asked.cites.indices.contains(n - 1) && !(asked.cites[n - 1].quote ?? "").isEmpty ? String(match.0) : ""
        }
    }
    .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
}

/// What to mark in a line of an answer: a highlight where it was made if those are still its
/// words, or wherever its words now are.
func answerMarks(_ line: String, unit: Int, ask: Int, highlights: [Api.HighlightOut]) -> Marks {
    lineMarks(line, unit: unit, highlights.filter { $0.askId == ask }.map(\.place))
}

/// The same for any text of one line: an answer's, or a part of a digest.
func lineMarks(_ line: String, unit: Int, _ highlights: [Api.HighlightPlace]) -> Marks {
    let text = line as NSString
    var marks = Marks()
    for highlight in highlights where highlight.unit == unit {
        let length = (highlight.quote as NSString).length
        let there = highlight.start >= 0 && highlight.end <= text.length && highlight.start < highlight.end
            && text.substring(with: NSRange(location: highlight.start, length: highlight.end - highlight.start)) == highlight.quote
        let at = there ? highlight.start : text.range(of: highlight.quote).location
        if at != NSNotFound { marks.marked.append(Marked(highlight, at: at..<(at + length))) }
    }
    return marks
}


