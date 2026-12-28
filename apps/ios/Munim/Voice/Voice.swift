import CoreML
import Foundation

/// One sentence to be said, and the quiet after it at normal speed.
struct Utterance: Equatable, Sendable {
    var text: String
    var pause: Double
    /// A heading is said by itself, so that its tone does not run into what follows.
    var alone = false
}

/// A sentence as sound, with the second each of its words begins at.
struct Sound: Sendable {
    var samples: [Float]
    var words: [Double]
    var seconds: Double { Double(samples.count) / Voice.rate }
}

/// Makes speech on this device. It is an actor because the parts it is made of can do only one
/// thing at a time.
actor Voice {
    enum Name: String, CaseIterable, Identifiable, Sendable {
        case emma = "bf_emma", isabella = "bf_isabella", george = "bm_george", heart = "af_heart", alpha = "hf_alpha"
        var id: Self { self }
        var name: String { rawValue.dropFirst(3).capitalized }
        var says: String { self == .heart ? "American" : self == .alpha ? "Indian" : "British" }
        var accent: Sounds.Accent { self == .heart ? .american : .british }
    }

    static let rate = 24000.0
    /// What the voice takes in one go: so many sounds, the two at its ends included, and seconds.
    private static let slots = 249
    private static let longest = 360_000
    /// Tests make no speech: silence as long as it would be.
    static let hums = CommandLine.arguments.contains("-munim.hum")

    private let model: MLModel?
    private let sounds: Sounds
    private var styles: [Name: [[Float]]] = [:]

    struct Failed: Error {}

    init(_ folder: URL = VoiceFiles.folder, data: URL? = Bundle.main.url(forResource: "Voice", withExtension: nil)) throws {
        guard let data else { throw Failed() }
        sounds = try Sounds(data: data)
        let how = MLModelConfiguration()
        // Never the graphics processor, which iOS forbids to an app behind a locked screen; on the
        // neural one this model takes an hour to be made ready and is slower (its makers).
        how.computeUnits = .cpuOnly
        model = Self.hums ? nil : try MLModel(contentsOf: folder.appending(path: VoiceFiles.model), configuration: how)
    }

    /// Says the first of these lines, and with it as many of the next as fit in one go: each go
    /// costs the same however little is said in it, and short ones one by one make a phone hot.
    func say(_ lines: [Utterance], as name: Name, speed: Double) throws -> [Sound] {
        guard let first = lines.first else { return [] }
        if Self.hums { return [hum(first, speed)] }
        var together = [first], room = min(Double(Self.slots - 4), 200 * speed) - Double(count(first, name))
        for line in lines.dropFirst() where !first.alone {
            room -= Double(count(line, name) + 1)
            guard room >= 0, !line.alone else { break }
            together.append(line)
        }
        while true {
            if let made = try pass(together, name, speed) { return made }
            // It came out longer than there is room for.
            guard together.count > 1 else { return [try halves(first, name, speed)] }
            together.removeLast((together.count + 1) / 2)
        }
    }

    private func count(_ line: Utterance, _ name: Name) -> Int { sounds.said(line.text, name.accent).ids.count }

    /// A sentence too long for one go is said in two, parted near its middle where it pauses.
    private func halves(_ line: Utterance, _ name: Name, _ speed: Double, deep: Int = 0) throws -> Sound {
        let words = line.text.split(separator: " ").map(String.init)
        guard words.count > 1, deep < 6 else { throw Failed() }
        let middle = words.count / 2
        let pauses = words.indices.dropLast().filter { ",;:—)".contains(words[$0].last ?? " ") && abs($0 + 1 - middle) <= words.count / 3 }
        let at = (pauses.min { abs($0 + 1 - middle) < abs($1 + 1 - middle) } ?? middle - 1) + 1
        let parts = try [Utterance(text: words[..<at].joined(separator: " "), pause: 0.12), Utterance(text: words[at...].joined(separator: " "), pause: line.pause)].map {
            try pass([$0], name, speed)?.first ?? halves($0, name, speed, deep: deep + 1)
        }
        return Sound(samples: parts[0].samples + parts[1].samples, words: parts[0].words + parts[1].words.map { $0 + parts[0].seconds })
    }

    /// One go of the voice. Nil if the lines did not fit in it.
    private func pass(_ lines: [Utterance], _ name: Name, _ speed: Double) throws -> [Sound]? {
        guard let model else { throw Failed() }
        var ids: [Int32] = [], starts: [Int] = [], words: [[Int]] = []
        for line in lines {
            let said = sounds.said(line.text, name.accent)
            // A space between two sentences, as between two words (16 in its vocabulary).
            if !ids.isEmpty { ids.append(16) }
            starts.append(ids.count)
            words.append(said.words.map { $0 + ids.count })
            ids += said.ids
        }
        // Nothing in it can be said (a row of stars): only the quiet is left.
        guard !ids.isEmpty else { return lines.map { silence($0, speed) } }
        guard ids.count <= Self.slots - 2 else { return nil }
        let blank = Self.slots - ids.count - 1
        let out = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: [
            "input_ids": MLFeatureValue(shapedArray: MLShapedArray<Int32>(scalars: [0] + ids + Array(repeating: 0, count: blank), shape: [1, Self.slots])),
            "attention_mask": MLFeatureValue(shapedArray: MLShapedArray<Int32>(scalars: (0..<Self.slots).map { $0 < ids.count + 2 ? 1 : 0 }, shape: [1, Self.slots])),
            "ref_s": MLFeatureValue(shapedArray: MLShapedArray<Float>(scalars: try style(name, ids.count), shape: [1, 256])),
            "random_phases": MLFeatureValue(shapedArray: MLShapedArray<Float>(scalars: (0..<9).map { _ in .random(in: 0..<1) }, shape: [1, 9])),
            "speed": MLFeatureValue(shapedArray: MLShapedArray<Float>(scalars: [Float(speed)], shape: [1])),
        ]))
        guard let audio = out.featureValue(for: "audio")?.multiArrayValue, let lasts = out.featureValue(for: "pred_dur")?.multiArrayValue else { throw Failed() }
        // Where each sound begins, in samples: the voice counts in fortieths of a second.
        var at = [0]
        for frames in MLShapedArray<Int32>(lasts).scalars.prefix(ids.count + 2) { at.append(at[at.count - 1] + Int(frames) * 600) }
        guard at[at.count - 1] <= Self.longest else { return nil }
        let whole = MLShapedArray<Float16>(audio).scalars.prefix(at[at.count - 1]).map(Float.init)
        var cuts = [0]
        for start in starts.dropFirst() { cuts.append(quietest(near: at[start + 1], in: whole, after: cuts[cuts.count - 1])) }
        cuts.append(whole.count)
        return lines.indices.map { n in
            let piece = whole[cuts[n]..<cuts[n + 1]]
            // The quiet the voice puts at both ends is taken off: the pauses are the book's.
            guard let loud = piece.firstIndex(where: { abs($0) > 0.006 }), let last = piece.lastIndex(where: { abs($0) > 0.006 }) else { return silence(lines[n], speed) }
            let (from, to) = (max(piece.startIndex, loud - 600), min(piece.endIndex, last + 1400))
            var samples = Array(whole[from..<to])
            for k in 0..<min(120, samples.count / 2) {
                samples[k] *= Float(k) / 120
                samples[samples.count - 1 - k] *= Float(k) / 120
            }
            samples += Array(repeating: 0, count: Int(lines[n].pause / speed * Self.rate))
            return Sound(samples: samples, words: words[n].map { Double(max(0, at[$0 + 1] - from)) / Self.rate })
        }
    }

    /// The quietest hundredth of a second near where one sentence ends and the next begins.
    private func quietest(near at: Int, in whole: [Float], after: Int) -> Int {
        let wide = 240
        let places = stride(from: max(after + wide, at - 4800), to: min(whole.count - wide, at + 2400), by: wide / 2)
        return places.min { a, b in loudness(whole, a, wide) < loudness(whole, b, wide) } ?? min(max(at, after), whole.count)
    }

    private func loudness(_ whole: [Float], _ from: Int, _ wide: Int) -> Float { whole[from..<from + wide].reduce(0) { $0 + $1 * $1 } }

    private func silence(_ line: Utterance, _ speed: Double) -> Sound {
        Sound(samples: Array(repeating: 0, count: Int(max(0.1, line.pause / speed) * Self.rate)), words: line.text.split(separator: " ").map { _ in 0 })
    }

    private func hum(_ line: Utterance, _ speed: Double) -> Sound {
        let words = line.text.split(separator: " ").count, long = Double(line.text.count) / 16 / speed
        return Sound(samples: Array(repeating: 0, count: Int((long + line.pause / speed) * Self.rate)), words: (0..<words).map { Double($0) * long / Double(max(1, words)) })
    }

    /// The voice's manner for so many sounds: a short reply is not said as a long sentence is.
    private func style(_ name: Name, _ sounds: Int) throws -> [Float] {
        if styles[name] == nil {
            let all = try JSONDecoder().decode([String: [Float]].self, from: Data(contentsOf: VoiceFiles.folder.appending(path: "voices/\(name.rawValue).json")))
            styles[name] = try (1..<Self.slots).map { n in
                guard let row = all["\(n)"], row.count == 256 else { throw Failed() }
                return row
            }
        }
        return styles[name]![sounds - 1]
    }
}
