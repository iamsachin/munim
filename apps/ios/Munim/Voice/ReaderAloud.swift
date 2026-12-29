import SwiftUI

/// The one voice of the app. What it reads goes on while the owner is elsewhere in Munim, and
/// starting another thing stops it.
@MainActor @Observable final class AloudPlayer {
    let voices = VoiceFiles()
    private(set) var now: Listening?
    /// What was asked for while the voices are not here yet.
    var offering: Offer?
    /// The things whose own screens are up, where their controls are.
    private(set) var up: [Home] = []

    struct Offer: Identifiable {
        let id = UUID()
        let reading: any Sayable
        let at: Int?
    }

    /// What is being read, if it is this.
    func listening(to home: Home) -> Listening? { now.flatMap { $0.on && $0.reading.home == home ? $0 : nil } }

    /// Whether something is read whose own screen is not up.
    var away: Listening? { now.flatMap { $0.on && !up.contains($0.reading.home) ? $0 : nil } }

    /// Reads something from a place, or from where its screen is. Says why if it cannot.
    func read(_ reading: any Sayable, at: Int? = nil, say: (String) -> Void) {
        if let now, now.on, now.reading === reading { return now.start(at: at) }
        guard Listening.can(reading.language) else { return say("The voices read English only.") }
        guard voices.state == .ready || Voice.hums else { return offering = Offer(reading: reading, at: at) }
        now?.stop()
        let next = Listening(reading)
        now = next
        next.start(at: at)
    }

    func shown(_ home: Home) { up.append(home) }
    func left(_ home: Home) { if let n = up.lastIndex(of: home) { up.remove(at: n) } }
    func stop() { now?.stop(); now = nil }

    /// Takes the voices off this device. They can be downloaded again.
    func removeVoices() {
        stop()
        voices.remove()
    }
}

/// What is read aloud while the owner is elsewhere: its name, how much is left, and the ways to
/// pause it, end it and go back to it.
struct MiniPlayer: View {
    @Environment(\.theme) private var theme
    let listening: Listening
    let open: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button(action: open) {
                HStack(spacing: 10) {
                    Image(systemName: "headphones").font(.system(size: 17, weight: .medium)).foregroundStyle(theme.accent)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(listening.reading.title).font(.sans(14.5, .semibold)).foregroundStyle(theme.ink)
                        Text(listening.state == .readying ? "Getting the voice ready" : listening.left).font(.meta(12)).foregroundStyle(theme.mute)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(.rect)
            }
            .accessibilityLabel("Read aloud: \(listening.reading.title), \(listening.left)")
            .accessibilityHint("Opens it where the voice is")
            // Only while it is paused, and never where Pause was: a tap that missed Pause ended it.
            if listening.state == .paused {
                Button { listening.stop() } label: {
                    Label("Stop reading aloud", systemImage: "xmark").labelStyle(.iconOnly).font(.system(size: 14, weight: .semibold)).foregroundStyle(theme.mute).frame(width: 44, height: 44).contentShape(.rect)
                }
            }
            Button { listening.toggle() } label: {
                Label(listening.state == .paused ? "Play" : "Pause", systemImage: listening.state == .paused ? "play.fill" : "pause.fill")
                    .labelStyle(.iconOnly).font(.system(size: 17)).foregroundStyle(theme.onAccent).frame(width: 38, height: 38).background(theme.accent, in: .circle)
                    .frame(width: 52, height: 44).contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
        .padding(.leading, 16)
        .padding(.trailing, 4)
    }
}
