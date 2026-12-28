import SwiftUI

/// An open book: its parts as they are fetched and laid out, which page is shown, and what is
/// told to the server of it. A book is drawn a part at a time, with the parts on either side
/// ready, and is never laid out whole.
@MainActor @Observable final class BookReading: Sayable {
    /// What is on screen at once: a page, or two side by side, by the first column of a part.
    struct Leaf: Hashable {
        var part: Int
        var first: Int
    }

    private(set) var book: Api.BookDetail
    private(set) var leaf = Leaf(part: 0, first: 0)
    /// The letters of the book on screen: before it, and before what follows it.
    private(set) var seen = 0..<0
    private(set) var problem: String?
    /// Whether the page wanted is not there yet.
    private(set) var waiting = true
    /// Raised to have the shown page put in place anew: by a jump, another size, or a part that
    /// has come. `turning` is which way to slide to it, if it is a turn.
    private(set) var version = 0
    @ObservationIgnored private(set) var turning = 0
    /// Where the owner was before they went elsewhere, in letters.
    var back: Int?
    /// A highlight whose note is to be shown, and words to ask about.
    var noting: Int?
    var asking: Passage?
    /// Words to be said simply, beside which that is shown.
    var explaining: BookWords?
    /// Where in the book the owner asked to have it read from.
    var aloud: Int?
    /// A link that leads out of the book, to be asked about.
    var leaving: URL?
    /// How far today's sitting goes in it, in letters, and whether the owner chose to go on.
    let until: Int?
    var goesOn = false
    /// Words a search led to, in letters of the book.
    private(set) var found: Range<Int>?

    /// While it is read aloud, its pages are heard and not read: they are not counted as read.
    @ObservationIgnored var heard = false { didSet { if heard != oldValue { hears(heard) } } }
    /// Whether its pages are up. It is read on without them.
    @ObservationIgnored var onScreen = true
    /// Called when the owner goes to another page by themselves.
    @ObservationIgnored var looked: (() -> Void)?
    /// What the voice is saying: the sentence and the word in it.
    @ObservationIgnored private var saying: (part: Int, sentence: NSRange, word: NSRange?)?
    @ObservationIgnored private var lines: [Int: [Spoken]] = [:]

    @ObservationIgnored private let reader: Reader
    @ObservationIgnored private var texts: [Int: (blocks: [BookBlock], pictures: [String: UIImage])] = [:]
    @ObservationIgnored private var laid: [Int: BookPart] = [:]
    @ObservationIgnored private var look = BookLook()
    @ObservationIgnored private var theme = Theme()
    @ObservationIgnored private(set) var page = CGSize.zero
    @ObservationIgnored private(set) var across = 1
    /// The place wanted, in letters: the same words are found again when the page changes size.
    @ObservationIgnored private(set) var target: Int
    @ObservationIgnored private var going: Task<Void, Never>?
    @ObservationIgnored private var placing: Task<Void, Never>?
    @ObservationIgnored private var place: (unit: Int, char: Int)?
    /// The page in view, how long it has been, and since when it is again.
    @ObservationIgnored private var view: (seen: Range<Int>, spent: TimeInterval, since: Date?)?

    init(_ book: Api.BookDetail, reader: Reader, at: Int? = nil, until: Int? = nil) {
        self.until = until
        self.book = book
        self.reader = reader
        target = at ?? book.at
        if let at, book.at > 0, at != book.at { back = book.at }
    }

    var pages: Bool { look.layout == .pages }
    var cover: URL? { URL(string: book.cover ?? "", relativeTo: reader.session.server)?.absoluteURL }
    /// Whether the sitting ends on the page shown.
    var ended: Bool { until.map { seen.lowerBound < $0 && seen.upperBound >= $0 } ?? false }
    /// The highlights in it, in the order of its pages.
    var highlights: [Api.HighlightOut] {
        (reader.highlights ?? []).filter { $0.bookId == book.id }.sorted { ($0.unit, $0.start) < ($1.unit, $1.start) }
    }

    // MARK: Parts

    /// The part that so many letters are in. One of pictures alone begins where the next does, so
    /// the last that begins there is meant.
    func part(at letters: Int) -> Int { max(0, book.parts.lastIndex { $0.start <= letters } ?? 0) }

    private func end(of part: Int) -> Int { part + 1 < book.parts.count ? book.parts[part + 1].start : book.letters }

    /// Where the chapter that is shown ends, and its name.
    var chapter: (title: String, end: Int) {
        let next = book.parts.dropFirst(leaf.part + 1).first { $0.begins }
        return (book.parts.indices.contains(leaf.part) ? book.parts[leaf.part].title : "", next?.start ?? book.letters)
    }

    var home: Home { .book(book.id) }
    var title: String { book.title }
    var language: String { book.language }
    var speedKey: String { "\(book.id)" }
    var stretch: String { "chapter" }
    var begins: Int { seen.lowerBound }
    var parts: Int { book.parts.count }

    func chapter(at letters: Int) -> (name: String, start: Int, end: Int) {
        let n = part(at: letters)
        guard book.parts.indices.contains(n) else { return ("", 0, book.letters) }
        let first = book.parts[...n].lastIndex { $0.begins } ?? 0
        return (book.parts[n].title, book.parts[first].start, book.parts.dropFirst(n + 1).first { $0.begins }?.start ?? book.letters)
    }

    private func fetch(_ n: Int) async throws {
        guard texts[n] == nil, book.parts.indices.contains(n) else { return }
        guard let text = try await reader.attempt({ try await $0.readerBookApiGetPart(path: .init(bookId: self.book.id, n: n)).ok.body.json }) else { return }
        let blocks = text.drawn
        var pictures: [String: UIImage] = [:]
        // A page's shape depends on its pictures, so they are had before it is laid out.
        for case .block(.image(let src, _)) in blocks where pictures[src] == nil {
            guard let url = URL(string: src, relativeTo: reader.session.server), let (data, _) = try? await URLSession.shared.data(from: url.absoluteURL) else { continue }
            pictures[src] = await UIImage(data: data)?.byPreparingThumbnail(ofSize: CGSize(width: 1400, height: 1400).holding(UIImage(data: data)?.size))
        }
        texts[n] = (blocks, pictures)
    }

    /// A part as pages of the size there is. Nil until its text is here.
    func laidOut(_ n: Int) -> BookPart? {
        if let part = laid[n] { return part }
        guard let (blocks, pictures) = texts[n], page.width > 40, page.height > 40 else { return nil }
        let height = pages ? page.height : 10_000_000
        let text = bookText(blocks, look: look, theme: theme, language: book.language, width: page.width, height: page.height, pictures: pictures)
        let part = BookPart(text, page: CGSize(width: page.width, height: height))
        laid[n] = part
        paint(n)
        return part
    }

    /// Sets the pages for the room there is and the owner's way of setting them.
    func fit(_ page: CGSize, across: Int, look: BookLook, theme: Theme, ground: String) {
        let same = page == self.page && across == self.across && look == self.look && ground == grounded
        guard !same else { return }
        (self.page, self.across, self.look, self.theme, grounded) = (page, across, look, theme, ground)
        laid = [:]
        show(target, keep: false)
    }

    /// What the colours were last taken from.
    @ObservationIgnored private var grounded = ""

    // MARK: Going somewhere

    /// Shows the page that has a place. It is noted as where the owner is only if they moved.
    private func show(_ letters: Int, keep: Bool) {
        target = min(max(0, letters), book.letters)
        going?.cancel()
        let n = part(at: target)
        if laidOut(n) != nil { return land(n, keep: keep) }
        waiting = true
        going = Task {
            do {
                try await fetch(n)
                guard !Task.isCancelled, laidOut(n) != nil else { return }
                land(n, keep: keep)
            } catch {
                if !Task.isCancelled { problem = reason(error); waiting = false }
            }
        }
    }

    func retry() {
        problem = nil
        show(target, keep: false)
    }

    private func land(_ n: Int, keep: Bool) {
        guard let part = laidOut(n) else { return }
        let index = part.text.index(letters: target - book.parts[n].start)
        waiting = false
        problem = nil
        turning = 0
        if pages {
            settle(Leaf(part: n, first: part.column(of: index) / across * across), keep: keep)
        } else {
            // Scrolled, a part is one long page: where in it is told by the place alone.
            leaf = Leaf(part: n, first: 0)
            saw(target..<min(book.letters + 1, target + 900), at: index, in: n, keep: keep)
            ready(around: leaf)
        }
        version += 1
    }

    /// Notes what is on screen, once it has been moved to.
    func settle(_ leaf: Leaf, keep: Bool) {
        guard let part = laidOut(leaf.part), part.ranges.indices.contains(leaf.first) else { return }
        self.leaf = leaf
        let start = book.parts[leaf.part].start
        let from = start + part.text.letters(at: part.ranges[leaf.first].location)
        let after = leaf.first + across
        let to = part.ranges.indices.contains(after) ? start + part.text.letters(at: part.ranges[after].location) : end(of: leaf.part)
        saw(from..<max(from + 1, to), at: part.ranges[leaf.first].location, in: leaf.part, keep: keep)
        ready(around: leaf)
    }

    /// The same for a part that is scrolled: the characters at the top and the foot of what shows.
    func scrolled(from top: Int, to foot: Int, in n: Int, keep: Bool) {
        guard let part = laid[n], n == leaf.part else { return }
        let start = book.parts[n].start
        let from = start + part.text.letters(at: top)
        saw(from..<max(from + 1, start + part.text.letters(at: foot)), at: top, in: n, keep: keep)
    }

    private func saw(_ now: Range<Int>, at index: Int, in n: Int, keep: Bool) {
        count(now, moved: keep)
        seen = now
        guard keep else { return }
        target = now.lowerBound
        let (unit, char) = laid[n]?.text.place(at: index) ?? (0, 0)
        place = (book.parts[n].first + unit, char)
        placing?.cancel()
        placing = Task {
            try? await Task.sleep(for: .milliseconds(800))
            if !Task.isCancelled { await sendPlace() }
        }
    }

    private func sendPlace() async {
        guard let (unit, char) = place else { return }
        place = nil
        await reader.call { _ = try await $0.readerBookApiSetPlace(path: .init(bookId: self.book.id), body: .json(.init(unit: unit, char: char))).ok }
    }

    /// Has the parts on either side ready, so that turning into them waits for nothing.
    private func ready(around leaf: Leaf) {
        let sides = [leaf.part + 1, leaf.part - 1].filter { book.parts.indices.contains($0) && laid[$0] == nil }
        guard !sides.isEmpty else { return }
        Task {
            for n in sides {
                try? await fetch(n)
                guard laidOut(n) != nil else { continue }
            }
            // The page view asked for its neighbours before they were there, and asks again.
            if self.leaf == leaf { turning = 0; version += 1 }
        }
    }

    func after(_ leaf: Leaf) -> Leaf? {
        guard let part = laid[leaf.part] else { return nil }
        if leaf.first + across < part.columns.count { return Leaf(part: leaf.part, first: leaf.first + across) }
        return laid[leaf.part + 1] == nil ? nil : Leaf(part: leaf.part + 1, first: 0)
    }

    func before(_ leaf: Leaf) -> Leaf? {
        if leaf.first >= across { return Leaf(part: leaf.part, first: leaf.first - across) }
        guard let part = laid[leaf.part - 1] else { return nil }
        return Leaf(part: leaf.part - 1, first: (part.columns.count - 1) / across * across)
    }

    func turn(_ by: Int) {
        guard let next = by > 0 ? after(leaf) : before(leaf) else { return }
        clearFound()
        looked?()
        turning = by
        settle(next, keep: true)
        version += 1
    }

    /// Goes to a part's beginning, as the buttons at the foot of a scrolled one do.
    func go(part n: Int) {
        guard book.parts.indices.contains(n) else { return }
        clearFound()
        looked?()
        show(book.parts[n].start, keep: true)
    }

    /// Goes elsewhere, with a way back to here.
    func jump(to letters: Int, found: Range<Int>? = nil) {
        if back == nil { back = seen.lowerBound }
        clearFound()
        looked?()
        self.found = found
        let n = part(at: letters)
        if laid[n] != nil { paint(n) }
        show(letters, keep: true)
    }

    func goBack() {
        guard let back else { return }
        self.back = nil
        clearFound()
        looked?()
        show(back, keep: true)
    }

    /// A link in the text to another place in the book, by its unit.
    func jump(unit: Int) {
        let n = max(0, book.parts.lastIndex { $0.first <= unit } ?? 0)
        Task {
            try? await fetch(n)
            guard let part = laidOut(n), !part.text.before.isEmpty else { return }
            jump(to: book.parts[n].start + part.text.before[min(max(0, unit - book.parts[n].first), part.text.before.count - 1)])
        }
    }

    // MARK: Marks on the page

    private func clearFound() {
        guard let was = found else { return }
        found = nil
        paint(part(at: was.lowerBound))
    }

    private func paint(_ n: Int) {
        guard let part = laid[n] else { return }
        let start = book.parts[n].start
        var marks = part.highlighted(highlights, first: book.parts[n].first).map { ($0.range, UIColor($0.highlight.place.tint.mark(theme))) }
        if let found, found.lowerBound >= start, found.lowerBound < max(start + 1, end(of: n)) {
            let from = part.text.index(letters: found.lowerBound - start)
            marks.append((NSRange(location: from, length: found.count), UIColor(theme.found)))
        }
        part.paint(marks)
        sayMarks(n)
    }

    /// Draws the highlights anew, once one was made, changed or removed.
    func repaint() {
        for n in laid.keys { paint(n) }
    }

    /// The highlight that has a character of a part.
    func highlight(at index: Int, in part: BookPart) -> Int? {
        guard let n = laid.first(where: { $0.value === part })?.key else { return nil }
        return part.highlighted(highlights, first: book.parts[n].first).first { NSLocationInRange(index, $0.range) }?.highlight.id
    }

    func letters(at index: Int, in part: BookPart) -> Int? {
        laid.first { $0.value === part }.map { book.parts[$0.key].start + part.text.letters(at: index) }
    }

    /// What is chosen in a part, as the server counts it. Nil if it has no words.
    func passage(_ range: NSRange, in part: BookPart) -> Passage? {
        guard let n = laid.first(where: { $0.value === part })?.key else { return nil }
        let words = part.text.text.string as NSString
        let pieces = part.text.units.enumerated().compactMap { unit, own -> (unit: Int, start: Int, words: String)? in
            let both = NSIntersectionRange(own, range)
            return both.length == 0 ? nil : (book.parts[n].first + unit, both.location - own.location, words.substring(with: both))
        }
        return Passage(reply: nil, pieces)
    }

    /// Keeps some words as a highlight, and shows its note to be written if that is wanted.
    func highlight(_ passage: Passage, note: Bool = false) {
        Task {
            await reader.call(or: { self.reader.say("Not highlighted. \($0)") }) { api in
                let made = try await api.readerApiAddBookHighlight(path: .init(bookId: self.book.id), body: .json(.init(passage))).created.body.json
                self.reader.took(made)
                self.repaint()
                if note { self.noting = made.id }
            }
            await reader.loadCounts()
        }
    }

    /// The unit of the book the page begins with.
    var unitShown: Int {
        guard let part = laid[leaf.part] else { return 0 }
        return book.parts[leaf.part].first + part.text.place(at: part.text.index(letters: seen.lowerBound - book.parts[leaf.part].start)).unit
    }

    var bookmark: Api.BookmarkOut? { book.bookmarks.first { seen.contains($0.at) } }

    func toggleBookmark() async {
        let here = bookmark
        guard let part = laid[leaf.part] else { return }
        let index = part.text.index(letters: seen.lowerBound - book.parts[leaf.part].start)
        let (unit, char) = part.text.place(at: index)
        await reader.call(or: { self.reader.say("The bookmark was not changed. \($0)") }) { api in
            if let here {
                self.book.bookmarks = try await api.readerBookApiRemoveBookmark(path: .init(bookId: self.book.id, bookmarkId: here.id)).ok.body.json
            } else {
                self.book.bookmarks = try await api.readerBookApiAddBookmark(path: .init(bookId: self.book.id), body: .json(.init(unit: self.book.parts[self.leaf.part].first + unit, char: char))).ok.body.json
            }
        }
    }

    // MARK: Read aloud

    /// A part's sentences. It is fetched if it is not here yet.
    func spoken(_ n: Int) async throws -> [Spoken] {
        if let made = lines[n] { return made }
        guard book.parts.indices.contains(n) else { return [] }
        try await fetch(n)
        guard let part = laidOut(n) else { return [] }
        let made = part.text.spoken(start: book.parts[n].start)
        lines[n] = made
        return made
    }

    func hush() { mark(nil) }

    func mark(_ saying: (part: Int, sentence: NSRange, word: NSRange?)?) {
        let was = self.saying?.part
        self.saying = saying
        if let was, was != saying?.part { sayMarks(was) }
        if let saying { sayMarks(saying.part) }
    }

    private func sayMarks(_ n: Int) {
        let its = saying?.part == n ? saying : nil
        laid[n]?.say(its?.sentence, word: its?.word, in: UIColor(theme.accent))
    }

    /// The voice has come to a word: it is marked, its page is brought if that is wanted, and the
    /// place is kept. With the screen off only the last is done.
    func hear(_ n: Int, _ spoken: Spoken, word: Int?, show: Bool, turn: Bool) {
        let index = word.flatMap { spoken.words.indices.contains($0) ? spoken.words[$0] : nil } ?? spoken.range.location
        if show, onScreen, let part = laidOut(n) {
            let whole = part.text.text.string as NSString
            let end = whole.rangeOfCharacter(from: .whitespacesAndNewlines, range: NSRange(location: index, length: max(0, NSMaxRange(spoken.range) - index))).location
            mark((n, spoken.range, word == nil ? nil : NSRange(location: index, length: (end == NSNotFound ? NSMaxRange(spoken.range) : end) - index)))
            if turn { bring(n, index, in: part) }
        }
        guard let text = laidOut(n)?.text else { return }
        let (unit, char) = text.place(at: index)
        place = (book.parts[n].first + unit, char)
        if turn { target = book.parts[n].start + text.letters(at: index) }
        // Told now and then, and at once when it stops.
        if placing == nil || placing!.isCancelled || !telling {
            telling = true
            placing = Task {
                try? await Task.sleep(for: .seconds(10))
                if !Task.isCancelled { await sendPlace() }
                telling = false
            }
        }
    }

    @ObservationIgnored private var telling = false

    private func bring(_ n: Int, _ index: Int, in part: BookPart) {
        if pages {
            let to = Leaf(part: n, first: part.column(of: index) / across * across)
            guard to != leaf else { return }
            turning = (to.part, to.first) > (leaf.part, leaf.first) ? 1 : -1
            settle(to, keep: true)
        } else {
            let letters = book.parts[n].start + part.text.letters(at: index)
            guard n != leaf.part || !seen.contains(letters) else { return }
            target = letters
            return land(n, keep: true)
        }
        version += 1
    }

    /// The voice rests: where it is is told at once.
    func rest() {
        placing?.cancel()
        telling = false
        Task { await sendPlace() }
    }

    /// Reading ends where listening begins, and begins again after it.
    private func hears(_ yes: Bool) {
        if yes {
            leave(nil)
            view = nil
        } else {
            view = onScreen ? (seen, 0, .now) : nil
        }
    }

    /// What was heard, told to the server. With no connection it is told with the next.
    func count(_ heard: Heard) async {
        unsent.append(heard)
        guard !counting else { return }
        counting = true
        defer { counting = false }
        while let one = unsent.first, let letters = one.letters {
            var told = false
            await reader.call { api in
                _ = try await api.readerBookApiListened(path: .init(bookId: self.book.id), body: .json(.init(seconds: max(1, Int(one.seconds.rounded())), start: letters.lowerBound, end: letters.upperBound, speed: one.speed))).noContent
                told = true
            }
            guard told, !unsent.isEmpty else { return }
            unsent.removeFirst()
        }
    }

    @ObservationIgnored private var unsent: [Heard] = []
    @ObservationIgnored private var counting = false

    // MARK: Time

    /// Tells the server of the page on screen as it is left for another, or as the book is closed
    /// (the web's `countPage`). The last page of all is read once it is closed.
    private func count(_ now: Range<Int>?, moved: Bool = true) { if !heard { leave(now, moved: moved) } }

    private func leave(_ now: Range<Int>?, moved: Bool = true) {
        if let view, let now, !moved || view.seen.lowerBound == now.lowerBound {
            self.view?.seen = view.seen.lowerBound..<max(view.seen.lowerBound + 1, now.upperBound)
            return
        }
        if let view {
            let read = if let now { BookMeasure.read(on: view.seen, now: now, pages: pages) } else {
                view.seen.lowerBound..<(view.seen.upperBound >= book.letters ? view.seen.upperBound : view.seen.lowerBound)
            }
            let seconds = Int((view.spent + (view.since.map { Date.now.timeIntervalSince($0) } ?? 0)).rounded())
            if seconds > 0 {
                let (id, reader) = (book.id, reader)
                Task { await reader.call { _ = try await $0.readerBookApiReadPage(path: .init(bookId: id), body: .json(.init(seconds: seconds, start: read.lowerBound, end: read.upperBound))).noContent } }
            }
        }
        view = (now ?? view?.seen).map { ($0, 0, .now) }
    }

    /// Behind another app, or with the screen dark, the page is not being read.
    func inView(_ yes: Bool) {
        guard let view else { return }
        self.view?.spent += view.since.map { Date.now.timeIntervalSince($0) } ?? 0
        self.view?.since = yes ? .now : nil
    }

    func close() async {
        count(nil)
        view = nil
        placing?.cancel()
        await sendPlace()
    }
}

private extension CGSize {
    /// The size of a picture that is held within this one, and is never made larger.
    func holding(_ size: CGSize?) -> CGSize {
        guard let size, size.width > 0, size.height > 0 else { return self }
        let fit = min(1, width / size.width, height / size.height)
        return CGSize(width: size.width * fit, height: size.height * fit)
    }
}
