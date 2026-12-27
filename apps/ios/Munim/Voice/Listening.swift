import AVFoundation
import MediaPlayer
import SwiftUI

/// A book being read aloud: what is said now, what is made ready after it, and the controls of
/// the lock screen and of headphones.
@MainActor @Observable final class Listening {
    enum State { case off, readying, playing, paused }

    private(set) var state = State.off
    private(set) var problem: String?
    /// Whether the pages go along. They stop when the owner turns one, until they ask for it.
    private(set) var follows = true
    /// The letters of the book before what is said now.
    private(set) var at = 0
    var speed: Double { didSet { if speed != oldValue { keepSpeed(); again() } } }
    var name: Voice.Name {
        didSet {
            guard name != oldValue else { return }
            UserDefaults.standard.set(name.rawValue, forKey: "munim.aloud.voice")
            again()
        }
    }

    static let speeds = 0.7...2.5
    /// The letters it says in a minute at normal speed, its pauses included (measured on Emma).
    static let minute = 950.0

    /// A sentence in the player's hands: when it is heard, in the player's seconds.
    private struct Due {
        let part: Int
        let n: Int
        let spoken: Spoken
        let from: Double
        let to: Double
        let words: [Double]
    }

    @ObservationIgnored private let reading: BookReading
    @ObservationIgnored private var voice: Voice?
    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private let player = AVAudioPlayerNode()
    @ObservationIgnored private let format = AVAudioFormat(standardFormatWithSampleRate: Voice.rate, channels: 1)!
    @ObservationIgnored private var due: [Due] = []
    @ObservationIgnored private var now: (part: Int, n: Int) = (0, 0)
    @ObservationIgnored private var making: Task<Void, Never>?
    @ObservationIgnored private var ticking: Task<Void, Never>?
    @ObservationIgnored private var watching: [Task<Void, Never>] = []
    /// How far sound was given to the player, and whether that is the end of the book.
    @ObservationIgnored private var given = 0.0
    @ObservationIgnored private var last = false
    @ObservationIgnored private var told: (part: Int, n: Int, word: Int)?
    @ObservationIgnored private var picture: MPMediaItemArtwork?
    /// Paused by a call, to go on after it.
    @ObservationIgnored private var cutOff = false

    init(_ reading: BookReading) {
        self.reading = reading
        let kept = UserDefaults.standard
        let own = kept.double(forKey: "munim.aloud.speed.\(reading.book.id)"), usual = kept.double(forKey: "munim.aloud.speed")
        speed = Self.speeds.contains(own) ? own : Self.speeds.contains(usual) ? usual : 1
        name = Voice.Name(rawValue: kept.string(forKey: "munim.aloud.voice") ?? "") ?? .emma
    }

    private func keepSpeed() {
        UserDefaults.standard.set(speed, forKey: "munim.aloud.speed")
        UserDefaults.standard.set(speed, forKey: "munim.aloud.speed.\(reading.book.id)")
    }

    var on: Bool { state != .off }
    /// The voices speak English alone.
    static func can(_ language: String) -> Bool { language.isEmpty || language.lowercased().hasPrefix("en") }

    /// "12 min left in chapter", at the speed it is read at.
    var left: String { "\(BookMeasure.time(minutes: Double(max(0, reading.chapterEnd(at: at) - at)) / Self.minute / speed)) left in chapter" }

    // MARK: Starting and stopping

    /// Begins at a place in the book, or where the page begins.
    func start(at letters: Int? = nil) {
        problem = nil
        follows = true
        state = .readying
        reading.heard = true
        reading.looked = { [weak self] in self?.follows = false }
        let from = letters ?? reading.seen.lowerBound
        at = from
        cease()
        making = Task {
            do {
                if voice == nil {
                    voice = try await Task.detached { try Voice() }.value
                    try connect()
                }
                listenToControls()
                try AVAudioSession.sharedInstance().setActive(true)
                let part = reading.part(at: from)
                let lines = try await reading.spoken(part)
                try Task.checkCancellation()
                now = (part, lines.lastIndex { $0.letters <= from } ?? 0)
                await make()
            } catch { fail(error) }
        }
    }

    private func fail(_ error: any Error) {
        guard !(error is CancellationError), !Task.isCancelled else { return }
        problem = error is Voice.Failed || error is Sounds.Silent ? "The voice could not be started." : reason(error)
        stop()
    }

    func toggle() {
        switch state {
        case .off: start()
        case .playing, .readying: pause()
        case .paused: go()
        }
    }

    func pause() {
        guard state == .playing || state == .readying else { return }
        state = .paused
        player.pause()
        engine.pause()
        ticking?.cancel()
        reading.rest()
        tell()
    }

    private func go() {
        cutOff = false
        // Not made yet: what is being made begins to play by itself.
        guard voice != nil, making != nil else {
            state = .readying
            if voice != nil { making = Task { await make() } }
            return
        }
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            if !engine.isRunning { try engine.start() }
            try player.playAudio()
        } catch { return fail(error) }
        state = due.isEmpty ? .readying : .playing
        tick()
        tell()
    }

    func stop() {
        guard on else { return }
        cease()
        engine.stop()
        state = .off
        told = nil
        reading.looked = nil
        reading.mark(nil)
        reading.heard = false
        reading.rest()
        for one in watching { one.cancel() }
        watching = []
        // Other sound that was stopped for this one may go on.
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        let its = MPRemoteCommandCenter.shared()
        for command in [its.playCommand, its.pauseCommand, its.togglePlayPauseCommand, its.nextTrackCommand, its.previousTrackCommand] { command.removeTarget(nil) }
    }

    /// Lets go of what was made ready.
    private func cease() {
        making?.cancel()
        making = nil
        ticking?.cancel()
        if voice != nil { player.stop() }
        due = []
        heardTo = 0
        given = 0
        last = false
    }

    /// The same sentence once more: in another voice, or at another speed.
    private func again() {
        guard on, voice != nil else { return }
        let paused = state == .paused
        cease()
        if paused { return }
        state = .readying
        making = Task { await make() }
    }

    /// One sentence on or back.
    func step(_ by: Int) {
        guard on else { return }
        let was = making
        making = Task {
            was?.cancel()
            guard let to = try? await reading.beside(now, by: by), !Task.isCancelled else { return }
            now = to
            follows = true
            told = nil
            let paused = state == .paused
            cease()
            await show()
            if paused { return }
            state = .readying
            making = Task { await make() }
        }
    }

    func follow() {
        follows = true
        told = nil
        Task { await show() }
    }

    // MARK: Making speech

    /// Keeps up to half a minute ready, and rests in between.
    private func make() async {
        var next = now
        do {
            if state == .readying { 
                if !engine.isRunning { try engine.start() }
                try player.playAudio()
                tick()
            }
            while !Task.isCancelled {
                if given - clock > 25 {
                    try await Task.sleep(for: .milliseconds(500))
                    continue
                }
                let lines = try await reading.spoken(next.part)
                guard next.n < lines.count else {
                    guard reading.book.parts.indices.contains(next.part + 1) else { last = true; return }
                    next = (next.part + 1, 0)
                    continue
                }
                let some = lines[next.n..<min(lines.count, next.n + 8)]
                guard let made = try await voice?.say(some.map(\.line), as: name, speed: speed) else { return }
                try Task.checkCancellation()
                for (sound, spoken) in zip(made, some) {
                    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(max(1, sound.samples.count))) else { continue }
                    buffer.frameLength = AVAudioFrameCount(sound.samples.count)
                    sound.samples.withUnsafeBufferPointer { from in from.baseAddress.map { buffer.floatChannelData![0].update(from: $0, count: from.count) } }
                    // Had the player run out, this is heard from now on.
                    given = max(given, clock)
                    due.append(Due(part: next.part, n: next.n, spoken: spoken, from: given, to: given + sound.seconds, words: sound.words))
                    given += sound.seconds
                    player.scheduleBuffer(buffer, completionHandler: nil)
                    next.n += 1
                }
                if state == .readying { state = .playing; tell() }
            }
        } catch { fail(error) }
    }

    /// The player's own seconds, which stand still while it is paused.
    private var clock: Double {
        guard player.isPlaying, let node = player.lastRenderTime, let its = player.playerTime(forNodeTime: node) else { return heardTo }
        heardTo = max(0, Double(its.sampleTime) / its.sampleRate)
        return heardTo
    }

    @ObservationIgnored private var heardTo = 0.0

    private func tick() {
        ticking?.cancel()
        ticking = Task {
            while !Task.isCancelled {
                let time = clock
                due.removeAll { $0.to <= time }
                if let one = due.first, one.from <= time {
                    now = (one.part, one.n)
                    await say(one, word: one.words.lastIndex { $0 <= time - one.from + 0.04 } ?? 0)
                } else if due.isEmpty, last, state == .playing {
                    stop()
                    return
                }
                // Behind a locked screen nobody follows the words.
                try? await Task.sleep(for: .milliseconds(seen ? 50 : 400))
            }
        }
    }

    private var seen: Bool { UIApplication.shared.applicationState == .active }

    /// Marks what is said now, and brings its page if the pages go along.
    private func say(_ one: Due, word: Int) async {
        guard told == nil || told! != (one.part, one.n, word) else { return }
        let another = told.map { ($0.part, $0.n) != (one.part, one.n) } ?? true
        told = (one.part, one.n, word)
        reading.hear(one.part, one.spoken, word: word, show: seen, turn: follows)
        if another {
            at = one.spoken.letters
            tell()
        }
    }

    /// The sentence it is at, shown while nothing is playing.
    private func show() async {
        guard let lines = try? await reading.spoken(now.part), lines.indices.contains(now.n) else { return }
        at = lines[now.n].letters
        reading.hear(now.part, lines[now.n], word: nil, show: seen, turn: follows)
        tell()
    }

    /// The app is on screen again: what was said meanwhile is caught up with.
    func back() {
        guard on else { return }
        told = nil
        if state == .paused { Task { await show() } }
    }

    // MARK: The lock screen, headphones and calls

    private func connect() throws {
        try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        engine.attach(player)
        try engine.connectNode(player, to: engine.mainMixerNode, format: format)
        Task { await drawPicture() }
    }

    private func listenToControls() {
        guard watching.isEmpty else { return }
        let its = MPRemoteCommandCenter.shared()
        func press(_ command: MPRemoteCommand, _ does: @escaping @MainActor (Listening) -> Void) {
            command.addTarget { [weak self] _ in
                Task { @MainActor in self.map(does) }
                return .success
            }
        }
        press(its.playCommand) { if $0.state == .paused { $0.go() } }
        press(its.pauseCommand) { $0.pause() }
        press(its.togglePlayPauseCommand) { $0.toggle() }
        press(its.nextTrackCommand) { $0.step(1) }
        press(its.previousTrackCommand) { $0.step(-1) }
        let center = NotificationCenter.default
        watching = [
            Task { [weak self] in
                // A call, or another app that plays.
                for await _ in center.notifications(named: AVAudioSession.didBecomeInactiveNotification).map({ _ in true }) {
                    guard let self, state == .playing || state == .readying else { continue }
                    pause()
                    cutOff = true
                }
            },
            Task { [weak self] in
                for await resume in center.notifications(named: AVAudioSession.resumptionRecommendationNotification).map({ ($0.userInfo?[AVAudioSession.resumptionContextKey] as? AVAudioSession.ResumptionContext)?.recommendation == .shouldResume }) {
                    guard let self, cutOff, state == .paused else { continue }
                    cutOff = false
                    if resume { go() }
                }
            },
            Task { [weak self] in
                // Headphones taken out: the room is not to hear it.
                for await why in center.notifications(named: AVAudioSession.routeChangeNotification).map({ $0.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt }) where why == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                    self?.pause()
                }
            },
            Task { [weak self] in
                // Another way out for the sound stops the engine, which is then begun anew.
                for await _ in center.notifications(named: .AVAudioEngineConfigurationChange).map({ _ in true }) {
                    self?.again()
                }
            },
        ]
    }

    private func drawPicture() async {
        guard let url = reading.cover, let (data, _) = try? await URLSession.shared.data(from: url), let image = UIImage(data: data) else { return }
        // Asked for by the system on a thread of its own.
        picture = MPMediaItemArtwork(boundsSize: image.size) { @Sendable _ in image }
        tell()
    }

    /// What the lock screen says: the chapter as a stretch of time, at the speed it is read at.
    private func tell() {
        guard on else { return }
        let from = reading.chapterStart(at: at), end = reading.chapterEnd(at: at)
        func seconds(_ letters: Int) -> Double { Double(max(0, letters)) / Self.minute / speed * 60 }
        var says: [String: Any] = [
            MPMediaItemPropertyTitle: reading.book.title,
            MPMediaItemPropertyArtist: [reading.chapterName(at: at), name.name].filter { !$0.isEmpty }.joined(separator: " · "),
            MPMediaItemPropertyPlaybackDuration: seconds(end - from),
            MPNowPlayingInfoPropertyElapsedPlaybackTime: seconds(at - from),
            MPNowPlayingInfoPropertyPlaybackRate: state == .playing ? 1.0 : 0.0,
        ]
        if let picture { says[MPMediaItemPropertyArtwork] = picture }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = says
    }
}
