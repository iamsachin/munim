import AVFAudio
import Observation
import PencilKit
import Speech

/// Handwriting read into words, on the iPad itself.
enum Handwriting {
    static func words(_ lines: [[Double]]) async -> String? {
        let strokes = lines.map { line in
            let points = Shapes.points(line).enumerated().map { n, point in
                PKStrokePoint(location: point, timeOffset: Double(n) * 0.01, size: CGSize(width: 2, height: 2), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
            }
            return PKStroke(ink: PKInk(.pen), path: PKStrokePath(controlPoints: points, creationDate: .now))
        }
        let reader = PKStrokeRecognizer()
        await reader.updateDrawing(PKDrawing(strokes: strokes))
        return await reader.recognizedText()?.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// Speech written down as it is said, on the iPad itself. The sound is never kept: each piece
/// goes to the recogniser and is let go.
@MainActor @Observable final class Listener {
    enum Problem: LocalizedError {
        case refused, language

        var errorDescription: String? {
            switch self {
            case .refused: "Munim may not use the microphone. Allow it in the iPad's Settings, under Munim."
            case .language: "This iPad cannot write down speech in your language."
            }
        }
    }

    private(set) var heard = ""
    /// The words that will not change any more.
    @ObservationIgnored private var sure = ""
    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var analyzer: SpeechAnalyzer?
    @ObservationIgnored private var input: AsyncStream<AnalyzerInput>.Continuation?
    @ObservationIgnored private var results: Task<Void, Never>?
    /// Which start this is: one stopped before it was ready must not begin to listen.
    @ObservationIgnored private var turn = 0

    func start() async throws {
        drop()
        let mine = turn
        guard await AVAudioApplication.requestRecordPermission() else { throw Problem.refused }
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: .current) else { throw Problem.language }
        let writer = DictationTranscriber(locale: locale, preset: .progressiveLongDictation)
        // The first time, iOS may have to fetch the language.
        if let fetch = try await AssetInventory.assetInstallationRequest(supporting: [writer]) { try await fetch.downloadAndInstall() }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [writer]) else { throw Problem.language }
        guard mine == turn else { return }

        let (stream, input) = AsyncStream<AnalyzerInput>.makeStream()
        let analyzer = SpeechAnalyzer(modules: [writer])
        results = Task { [weak self] in
            do {
                for try await result in writer.results {
                    guard let self, mine == turn else { return }
                    let said = String(result.text.characters)
                    if result.isFinal { sure += said }
                    heard = result.isFinal ? sure : sure + said
                }
            } catch {}
        }
        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.record, mode: .spokenAudio, options: .duckOthers)
            try audio.setActive(true)
            let engine = AVAudioEngine()
            try Listener.tap(engine, as: format, into: input)
            engine.prepare()
            try engine.start()
            (self.engine, self.analyzer, self.input) = (engine, analyzer, input)
            try await analyzer.start(inputSequence: stream)
        } catch {
            drop()
            throw error
        }
    }

    /// The microphone's sound comes on a thread of its own, so this is no part of the main actor.
    private nonisolated static func tap(_ engine: AVAudioEngine, as format: AVAudioFormat, into input: AsyncStream<AnalyzerInput>.Continuation) throws {
        let own = engine.inputNode.outputFormat(forBus: 0)
        guard own.sampleRate > 0, let converter = AVAudioConverter(from: own, to: format) else { throw Problem.refused }
        try engine.inputNode.installAudioTap(onBus: 0, bufferSize: 4096, format: own) { heard, _ in
            nonisolated(unsafe) let sound = AVAudioPCMBuffer(copying: heard)
            let room = AVAudioFrameCount((Double(sound.frameLength) * format.sampleRate / own.sampleRate).rounded(.up)) + 16
            guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: room) else { return }
            nonisolated(unsafe) var given = false
            converter.convert(to: out, error: nil) { _, status in
                status.pointee = given ? .noDataNow : .haveData
                defer { given = true }
                return given ? nil : sound
            }
            if out.frameLength > 0 { input.yield(AnalyzerInput(buffer: out)) }
        }
    }

    /// Stops, waits for the last words, and gives all that was said.
    func stop() async -> String {
        silence()
        try? await analyzer?.finalizeAndFinishThroughEndOfInput()
        await results?.value
        let all = heard.trimmingCharacters(in: .whitespacesAndNewlines)
        drop()
        return all
    }

    /// Stops and forgets what was said.
    func drop() {
        turn += 1
        silence()
        results?.cancel()
        if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
        (analyzer, results, heard, sure) = (nil, nil, "", "")
    }

    private func silence() {
        guard let engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        input?.finish()
        self.engine = nil
        input = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
