import CryptoKit
import Foundation

/// The voices themselves: about 250 MB that are too big to come with the app. They are fetched
/// once, when the owner says so, from where their makers share them, and are then on this device.
@MainActor @Observable final class VoiceFiles {
    enum State: Equatable { case missing, fetching(Int), ready, failed(String) }

    private(set) var state: State

    struct File { let path: String, size: Int, sum: String }

    /// Kokoro (Apache 2.0), made ready for the iPhone. One fixed version, and nothing is used that
    /// is not byte for byte the same.
    nonisolated static let from = URL(string: "https://huggingface.co/milestonemade/Kokoro-82M-CoreML-Masked/resolve/3edb3263fa034ed05e8428930adeb30c9dae9999/")!
    nonisolated static let model = "kokoro_masked_15s_fp16.mlmodelc"
    nonisolated static let files = [
        File(path: "\(model)/metadata.json", size: 4546, sum: "15c690dd3020818c1baaff60399aea72365eaecc24743840dfae9e438e6090b6"),
        File(path: "\(model)/model.mil", size: 778_693, sum: "1f57def4d5594be96bb36af7dfeb5329842dc9bb806ad2bfca98e66a3a8bda9a"),
        File(path: "\(model)/coremldata.bin", size: 477, sum: "19d5f85dd6b30e4f47507b9edeaf0d4782f35be10c7a96c322260428df5e3ce4"),
        File(path: "\(model)/analytics/coremldata.bin", size: 243, sum: "43864a778684677a32f10f8b607fabb5e08a8e253b7d67b063e416c0d6f57d80"),
        File(path: "voices/bf_emma.json", size: 2_810_993, sum: "3b9573a2148594c9b2cfc41fe90135d9de99cfa811315ea7caffbbcd695e942f"),
        File(path: "voices/bf_isabella.json", size: 2_806_731, sum: "c49e70d5c3f24bb656cb56c45b6f79313f7eb0517e08369ea71621f702becb53"),
        File(path: "voices/bm_george.json", size: 2_800_634, sum: "f5aaafabcc63edd3d7ce16c59a494da187198246bb2c4de16ce1898d50a4f8c2"),
        File(path: "voices/af_heart.json", size: 2_813_032, sum: "73e35f2a88e454474a76bddd16c680470818c378b14312f0a2720105b95d4833"),
        File(path: "voices/hf_alpha.json", size: 2_806_630, sum: "0bbb43d7502b58bfd2ab2e85c6addf63d9492151653016ec13be2fbfd3b3131e"),
        File(path: "\(model)/weights/weight.bin", size: 235_551_916, sum: "9ed9a999a3c135bc909b041629cd30e97d4d0de8b87d14b7eb73f3d4c32cf6a9"),
    ]
    nonisolated static let whole = files.reduce(0) { $0 + $1.size }
    /// What is still to come: little, where an earlier Munim fetched all but the newest voices.
    nonisolated static var left: Int { files.filter { !here($0) }.reduce(0) { $0 + $1.size } }
    nonisolated static let folder = URL.applicationSupportDirectory.appending(path: "Voice")

    @ObservationIgnored private var work: Task<Void, Never>?
    /// What was had of the large file when the connection was lost.
    @ObservationIgnored private var rest: Data?

    init() {
        state = Self.files.allSatisfy(Self.here) && !CommandLine.arguments.contains("-munim.novoice") ? .ready : .missing
    }

    /// Whether a file is here whole. Its sum was checked before it was put there.
    private nonisolated static func here(_ file: File) -> Bool {
        (try? folder.appending(path: file.path).resourceValues(forKeys: [.fileSizeKey]).fileSize) == file.size
    }

    func fetch() {
        guard work == nil, state != .ready else { return }
        work = Task {
            do {
                try await fetchAll()
                state = .ready
            } catch is CancellationError {
                state = .missing
            } catch {
                state = Task.isCancelled ? .missing : .failed(error is Wrong ? "What came was not the voices as their makers left them. Try again later." : reason(error))
            }
            work = nil
        }
    }

    func cancel() { work?.cancel() }

    func remove() {
        work?.cancel()
        try? FileManager.default.removeItem(at: Self.folder)
        rest = nil
        state = .missing
    }

    private struct Wrong: Error {}

    private func fetchAll() async throws {
        // Its own session: nothing of the owner's sign-in or history goes along.
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        var had = 0
        state = .fetching(0)
        for file in Self.files {
            if !Self.here(file) {
                let before = had
                let watch = Watch()
                let telling = Task {
                    while !Task.isCancelled {
                        state = .fetching(before + watch.received)
                        try? await Task.sleep(for: .milliseconds(200))
                    }
                }
                defer { telling.cancel() }
                let came: (URL, URLResponse)
                do {
                    if let rest, file.size > 10_000_000 { came = try await session.download(resumeFrom: rest, delegate: watch) } else { came = try await session.download(from: Self.from.appending(path: file.path), delegate: watch) }
                    if file.size > 10_000_000 { rest = nil }
                } catch {
                    if file.size > 10_000_000 { rest = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data }
                    throw error
                }
                try await Self.keep(came.0, came.1, as: file)
            }
            try Task.checkCancellation()
            had += file.size
            state = .fetching(had)
        }
    }

    @concurrent private nonisolated static func keep(_ came: URL, _ response: URLResponse, as file: File) async throws {
        defer { try? FileManager.default.removeItem(at: came) }
        guard (response as? HTTPURLResponse).map({ 200..<300 ~= $0.statusCode }) == true else { throw URLError(.badServerResponse) }
        let sum = SHA256.hash(data: try Data(contentsOf: came, options: .mappedIfSafe)).map { String(format: "%02x", $0) }.joined()
        guard sum == file.sum else { throw Wrong() }
        var to = folder.appending(path: file.path)
        try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: to)
        try FileManager.default.moveItem(at: came, to: to)
        // It can be fetched again, so it takes no room in a backup.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try to.setResourceValues(values)
    }

    /// Says how much of a file has come.
    private final class Watch: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private var task: URLSessionTask?
        func urlSession(_: URLSession, didCreateTask task: URLSessionTask) { lock.withLock { self.task = task } }
        var received: Int { lock.withLock { Int(task?.countOfBytesReceived ?? 0) } }
    }
}
