import Foundation
import libespeak_ng

/// Turns English words into the sounds the voice is made of, with espeak-ng.
struct Sounds {
    /// What one stretch of text is in the voice's own numbers, and the sound each written word
    /// begins with, words being what lies between spaces.
    struct Said: Equatable {
        var ids: [Int32]
        var words: [Int]
    }

    enum Accent: String { case british = "gmw/en", american = "gmw/en-US" }

    struct Silent: Error {}

    /// espeak-ng has one state for the whole program, and two at work in it at once crash the app:
    /// a voice may still be finishing a sentence when the next one starts.
    private static let alone = NSLock()
    /// It is started once. Started again it frees its table of sounds and goes on using it: what
    /// was read then sounded like another language until the app was closed (2026-12-29).
    private nonisolated(unsafe) static var started = false

    /// `data` is the folder that holds `espeak-ng-data`.
    init(data: URL) throws {
        try Self.alone.withLock {
            guard !Self.started else { return }
            guard espeak_Initialize(AUDIO_OUTPUT_SYNCHRONOUS, 0, data.path, 0) > 0 else { throw Silent() }
            Self.started = true
        }
    }

    func said(_ text: String, _ accent: Accent) -> Said { Self.alone.withLock { sounded(text, accent) } }

    private func sounded(_ text: String, _ accent: Accent) -> Said {
        // Without a voice it would crash, not fail.
        guard espeak_SetVoiceByName(accent.rawValue) == EE_OK else { return Said(ids: [], words: []) }
        let sounds = Array(spelled(text).unicodeScalars).filter { Self.ids[$0] != nil }
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        return Said(ids: sounds.compactMap { Self.ids[$0] }, words: begin(words, in: sounds))
    }

    /// The sounds of a text with its punctuation left where it was: the voice pauses by it.
    private func spelled(_ text: String) -> String {
        let whole = text as NSString
        var out = "", from = 0
        for mark in Self.marks.matches(in: text, range: NSRange(location: 0, length: whole.length)) {
            out += pronounced(whole.substring(with: NSRange(location: from, length: mark.range.location - from))) + whole.substring(with: mark.range)
            from = NSMaxRange(mark.range)
        }
        return (out + pronounced(whole.substring(from: from))).trimmingCharacters(in: .whitespaces)
    }

    private func pronounced(_ words: String) -> String {
        guard words.contains(where: { !$0.isWhitespace }) else { return "" }
        var out: [String] = []
        words.withCString { text in
            var at: UnsafeRawPointer? = UnsafeRawPointer(text)
            while at != nil {
                // Text as UTF-8 (1), sounds as IPA (2).
                if let made = espeak_TextToPhonemes(&at, 1, 2) { out.append(String(cString: made)) }
            }
        }
        // What it says of a change of language stands in brackets, and is not a sound.
        return out.joined(separator: " ").replacing(/\([a-z-]+\)/, with: "").trimmingCharacters(in: .whitespacesAndNewlines).replacing(/\s+/, with: " ")
    }

    /// Where each word begins. espeak-ng runs small words together ("of the"), so there can be
    /// fewer groups of sounds than words: a word is then put by its share of the whole.
    private func begin(_ words: [String], in sounds: [Unicode.Scalar]) -> [Int] {
        guard !words.isEmpty, !sounds.isEmpty else { return words.map { _ in 0 } }
        let gaps = [0] + sounds.indices.filter { sounds[$0] == " " }.map { $0 + 1 }
        if gaps.count == words.count { return gaps }
        let lengths = words.map { word in max(1, spelled(word).unicodeScalars.count { Self.ids[$0] != nil }) }
        let whole = Double(lengths.reduce(0, +) + words.count - 1)
        var begun: [Int] = [], before = 0
        for length in lengths {
            let share = Double(before * sounds.count) / whole
            var at = gaps.min { abs(Double($0) - share) < abs(Double($1) - share) } ?? 0
            if abs(Double(at) - share) > 2.5 || at <= begun.last ?? -1 { at = Int(share) }
            begun.append(min(sounds.count - 1, max(at, (begun.last ?? -1) + 1)))
            before += length + 1
        }
        return begun
    }

    /// Punctuation with the spaces around it, but for a point or a comma inside a number.
    private static let marks = try! NSRegularExpression(pattern: #"(?:\s*(?:[;:!?¡¿—…"«»“”(){}\[\]]|(?<![0-9])[,.]|[,.](?![0-9]))+\s*)+"#)

    /// The voice's number for each sound it knows (Kokoro's vocabulary).
    private static let ids: [Unicode.Scalar: Int32] = [
        ";": 1, ":": 2, ",": 3, ".": 4, "!": 5, "?": 6, "—": 9, "…": 10, "\"": 11, "(": 12, ")": 13, "“": 14,
        "”": 15, " ": 16, "\u{303}": 17, "ʣ": 18, "ʥ": 19, "ʦ": 20, "ʨ": 21, "ᵝ": 22, "ꭧ": 23, "A": 24, "I": 25, "O": 31,
        "Q": 33, "S": 35, "T": 36, "W": 39, "Y": 41, "ᵊ": 42, "a": 43, "b": 44, "c": 45, "d": 46, "e": 47, "f": 48,
        "h": 50, "i": 51, "j": 52, "k": 53, "l": 54, "m": 55, "n": 56, "o": 57, "p": 58, "q": 59, "r": 60, "s": 61,
        "t": 62, "u": 63, "v": 64, "w": 65, "x": 66, "y": 67, "z": 68, "ɑ": 69, "ɐ": 70, "ɒ": 71, "æ": 72, "β": 75,
        "ɔ": 76, "ɕ": 77, "ç": 78, "ɖ": 80, "ð": 81, "ʤ": 82, "ə": 83, "ɚ": 85, "ɛ": 86, "ɜ": 87, "ɟ": 90, "ɡ": 92,
        "ɥ": 99, "ɨ": 101, "ɪ": 102, "ʝ": 103, "ɯ": 110, "ɰ": 111, "ŋ": 112, "ɳ": 113, "ɲ": 114, "ɴ": 115, "ø": 116, "ɸ": 118,
        "θ": 119, "œ": 120, "ɹ": 123, "ɾ": 125, "ɻ": 126, "ʁ": 128, "ɽ": 129, "ʂ": 130, "ʃ": 131, "ʈ": 132, "ʧ": 133, "ʊ": 135,
        "ʋ": 136, "ʌ": 138, "ɣ": 139, "ɤ": 140, "χ": 142, "ʎ": 143, "ʒ": 147, "ʔ": 148, "ˈ": 156, "ˌ": 157, "ː": 158, "ʰ": 162,
        "ʲ": 164, "↓": 169, "→": 171, "↗": 172, "↘": 173, "ᵻ": 177,
    ]
}
