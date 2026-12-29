import SwiftUI

/// The voices are not here yet: what fetching them means, and how far it has come.
struct VoiceOffer: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let files: VoiceFiles
    @State private var left = VoiceFiles.left
    /// They are here now.
    let ready: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            BookPanelHead(title: "Reading aloud", done: "Close")
            // Scrolled, so that with large type or in a low panel all of it can be reached.
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("\(left < VoiceFiles.whole ? "Some of the voices are on this \(thisDevice) already. The rest" : "Three voices read books to you on this \(thisDevice). They") are downloaded once, \(Self.size(left)), from Hugging Face, a public site where their makers share them. It sees your internet address, and nothing you read.")
                        .font(.sans(16)).foregroundStyle(theme.ink).fixedSize(horizontal: false, vertical: true)
                    switch files.state {
                    case .missing, .ready:
                        Button("Download the voices") { files.fetch() }.buttonStyle(MunimButton())
                    case .fetching(let had):
                        ProgressView(value: Double(had), total: Double(VoiceFiles.whole)) {
                            HStack {
                                Text("Downloading the voices")
                                Spacer()
                                Text("\(Int(Double(had) / Double(VoiceFiles.whole) * 100))%").monospacedDigit()
                            }
                            .font(.sans(15, .semibold))
                        } currentValueLabel: {
                            Text("\(Self.size(had)) of \(Self.size(VoiceFiles.whole)). Keep Munim open.").font(.meta(13)).foregroundStyle(theme.mute).monospacedDigit()
                        }
                        Button("Cancel") { files.cancel() }.buttonStyle(MunimButton(quiet: true))
                    case .failed(let why):
                        Text("The voices were not downloaded. \(why)").font(.sans(15)).foregroundStyle(theme.ink)
                        Button("Try again") { files.fetch() }.buttonStyle(MunimButton())
                    }
                }
                .padding(.horizontal, 20)
            }
        }
        .onChange(of: files.state) { if files.state == .ready { dismiss(); ready() } }
        // Locked, the iPhone would stop the download.
        .onChange(of: fetching, initial: true) { UIApplication.shared.isIdleTimerDisabled = fetching }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private var fetching: Bool { if case .fetching = files.state { true } else { false } }
    private static func size(_ bytes: Int) -> String { "\(bytes / 1_000_000) MB" }
}

extension View {
    /// Asks, over the screen of what was to be read, whether to fetch the voices, and then reads it.
    func offersVoices(for home: Home, theme: Theme) -> some View { modifier(OffersVoices(home: home, theme: theme)) }
}

private struct OffersVoices: ViewModifier {
    @Environment(AloudPlayer.self) private var player
    @Environment(Reader.self) private var reader
    let home: Home
    let theme: Theme

    func body(content: Content) -> some View {
        content.sheet(item: Binding { player.offering.flatMap { $0.reading.home == home ? $0 : nil } } set: { player.offering = $0 }) { offer in
            VoiceOffer(files: player.voices) { player.read(offer.reading, at: offer.at) { reader.say($0) } }
                .environment(\.theme, theme)
                .tint(theme.accent)
                .environment(\.colorScheme, theme.light ? .light : .dark)
                .presentationDetents([.height(340), .large])
                .presentationBackground(theme.panel)
        }
    }
}

/// The controls in the margin under a page that is read aloud. They take no room from the words.
struct ListenFoot: View {
    @Environment(\.theme) private var theme
    let listening: Listening
    let more: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button { listening.toggle() } label: {
                // Large, for a thumb on a walk (owner's choice, 2026-12-29).
                Label(listening.state == .paused ? "Play" : "Pause", systemImage: listening.state == .paused ? "play.fill" : "pause.fill")
                    .labelStyle(.iconOnly).font(.system(size: 20)).foregroundStyle(theme.onAccent).frame(width: 46, height: 46).background(theme.accent, in: .circle)
                    .frame(width: 60, height: 56).contentShape(.rect)
            }
            Group {
                if listening.state == .readying {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Getting the voice ready") }.frame(maxWidth: .infinity, minHeight: 44)
                } else if listening.follows {
                    Button(action: more) { Text("\(listening.left) · \(listening.speed.times)").monospacedDigit().minimumScaleFactor(0.85).frame(maxWidth: .infinity, minHeight: 56).contentShape(.rect) }
                        .accessibilityLabel(listening.left)
                        .accessibilityValue("Speed, \(listening.speed.times)")
                        .accessibilityHint("Shows the player")
                } else {
                    // Another page is looked at: to where the voice is, or the voice to here.
                    HStack(spacing: 0) {
                        Button { listening.follow() } label: { Text("Back to the voice").frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect) }
                        Rectangle().fill(theme.line).frame(width: 1, height: 20)
                        Button { listening.start() } label: { Text("Read from here").frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect) }
                    }
                    .font(.sans(13.5, .semibold)).foregroundStyle(theme.accent).minimumScaleFactor(0.85)
                }
            }
            .lineLimit(1)
            // What a passing bus drowned out is said again.
            Button { listening.step(-1) } label: {
                Label("Back a sentence", systemImage: "backward.end.fill")
                    .labelStyle(.iconOnly).font(.system(size: 20)).foregroundStyle(theme.ink).frame(width: 60, height: 56).contentShape(.rect)
            }
        }
        .font(.meta(13))
        .foregroundStyle(theme.mute)
        .buttonStyle(.plain)
        .tint(theme.mute)
        .frame(maxWidth: 520)
    }
}

extension Double {
    /// "1.25×".
    var times: String { formatted(.number.precision(.fractionLength(0...2))) + "×" }
}

/// The player: a sentence back or on, the speed and the voice.
struct ListenPanel: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let listening: Listening
    /// Where the slider is while it is held: each change makes the sentence again.
    @State private var held: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            BookPanelHead(title: "Reading aloud")
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text([listening.reading.title, listening.left].joined(separator: " · ")).font(.meta(14)).foregroundStyle(theme.mute)
                    HStack(spacing: 28) {
                        button("Back a sentence", "backward.end.fill", 22) { listening.step(-1) }
                        Button { listening.toggle() } label: {
                            Label(listening.state == .paused ? "Play" : "Pause", systemImage: listening.state == .paused ? "play.fill" : "pause.fill")
                                .labelStyle(.iconOnly).font(.system(size: 26)).foregroundStyle(theme.onAccent).frame(width: 64, height: 64).background(theme.accent, in: .circle)
                        }
                        button("On a sentence", "forward.end.fill", 22) { listening.step(1) }
                    }
                    .frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Text("Speed").foregroundStyle(theme.mute)
                            Spacer()
                            Text((held ?? listening.speed).times).fontWeight(.semibold).foregroundStyle(theme.ink).monospacedDigit()
                        }
                        .font(.meta(14))
                        Slider(value: Binding(get: { held ?? listening.speed }, set: { held = $0 }), in: Listening.speeds, step: 0.05) { holding in
                            guard !holding, let to = held else { return }
                            held = nil
                            listening.speed = (to * 20).rounded() / 20
                        }
                        .accessibilityLabel("Speed")
                        .accessibilityValue((held ?? listening.speed).times)
                        HStack(spacing: 8) { ForEach([1, 1.2, 1.5, 2], id: \.self) { speed in Chip(title: speed.times, on: listening.speed == speed) { listening.speed = speed } } }
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Text("Voice").foregroundStyle(theme.mute)
                            Spacer()
                            Text(listening.name.says).fontWeight(.semibold).foregroundStyle(theme.ink)
                        }
                        .font(.meta(14))
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) { ForEach(Voice.Name.allCases) { name in Chip(title: name.name, on: listening.name == name) { listening.name = name }.accessibilityHint(name.says) } }
                        }
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Text("Stop after").foregroundStyle(theme.mute)
                            Spacer()
                            if listening.sleep.left > 0 { Text("\(max(1, Int((listening.sleep.left / 60).rounded(.up)))) min left").fontWeight(.semibold).foregroundStyle(theme.ink).monospacedDigit() }
                        }
                        .font(.meta(14))
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach([(SleepTimer.Choice.off, "Off"), (.minutes(15), "15 min"), (.minutes(30), "30 min"), (.minutes(45), "45 min"), (.chapter, "End of \(listening.reading.stretch)")], id: \.0) { choice, name in
                                    Chip(title: name, on: listening.sleep.choice == choice) { listening.sleep(choice) }
                                }
                            }
                        }
                    }
                    Button("Stop reading aloud") { dismiss(); listening.stop() }.buttonStyle(MunimButton(quiet: true))
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
        }
        .onChange(of: listening.on) { if !listening.on { dismiss() } }
    }

    private func button(_ name: String, _ picture: String, _ size: CGFloat, _ does: @escaping () -> Void) -> some View {
        Button(action: does) { Label(name, systemImage: picture).labelStyle(.iconOnly).font(.system(size: size)).foregroundStyle(theme.ink).frame(width: 56, height: 56).contentShape(.rect) }.buttonStyle(.plain)
    }
}
