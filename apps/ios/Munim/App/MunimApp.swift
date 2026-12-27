import SwiftUI
import UserNotifications

@main
struct MunimApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var session: Session
    @State private var reader: Reader
    @State private var look = Look()
    @State private var player = AloudPlayer()

    init() {
        // The interface tests ask for nothing to move: a test waits out every transition, and
        // that was a third of a run (measured 2026-12-07). Only they pass this.
        if CommandLine.arguments.contains("-munim.still") { UIView.setAnimationsEnabled(false) }
        let session = Session()
        _session = State(initialValue: session)
        _reader = State(initialValue: Reader(session: session))

        // Titles are drawn by the system, which has to be told the typeface.
        func plex(_ size: CGFloat) -> UIFont {
            let face = UIFontDescriptor(fontAttributes: [
                .family: "IBM Plex Sans",
                .traits: [UIFontDescriptor.TraitKey.weight: UIFont.Weight.semibold],
            ])
            return UIFont(descriptor: face, size: size)
        }
        UINavigationBar.appearance().largeTitleTextAttributes = [.font: plex(30)]
        UINavigationBar.appearance().titleTextAttributes = [.font: plex(17)]
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(session)
                .environment(reader)
                .environment(look)
                .environment(player)
                .environment(\.theme, look.theme)
                .font(.sans(16))
                .tint(look.theme.accent)
                .preferredColorScheme(look.light ? .light : .dark)
        }
    }
}

/// Whichever screen the session calls for: naming a server, signing in, or the reader.
struct RootView: View {
    @Environment(Session.self) private var session
    @Environment(AloudPlayer.self) private var player
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    @Environment(\.scenePhase) private var phase
    @State private var away = false

    var body: some View {
        Group {
            switch session.place {
            case .starting: theme.bg.ignoresSafeArea()
            case .noServer, .unreachable: ConnectView()
            case .setup: SetupNotice()
            case .signedOut: SignInView()
            case .locked: UnlockView()
            case .open: MainView(offline: session.offline)
            }
        }
        .task { await session.ask() }
        .onChange(of: phase) {
            // Back from the background: the session may have ended or been locked meanwhile.
            // A glance at the notifications or the app switcher is not leaving.
            if phase == .background { away = true }
            if phase == .active, away {
                away = false
                Task { await session.cameBack() }
            }
        }
        .onChange(of: session.place) {
            // What was read belongs to an open session: none of it outlives one.
            if session.place != .open { reader.forget() }
            // Locked, what is read aloud goes on; signed out, nothing of the owner's does.
            if [.signedOut, .setup, .noServer].contains(session.place) { player.stop() }
        }
    }
}

/// The reader: five tabs, which is as many as an iPhone shows, with Search in the Stream's
/// header; on an iPad, the sidebar and what it leads to.
struct MainView: View {
    @Environment(AloudPlayer.self) private var player
    /// A book opened from the small player.
    @State private var heard: BookAt?
    @Environment(\.horizontalSizeClass) private var room
    @Environment(Session.self) private var session
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    @State private var tab: Screen
    @State private var screen: PadScreen
    @AppStorage("munim.library") private var shelf = LibraryView.Shelf.later

    private enum Screen { case today, stream, library, books, ask }

    /// Opened with no connection, the app starts at what this iPhone keeps (owner's request,
    /// approved 2026-12-25): Today is made of what only the server has.
    init(offline: Bool) {
        _tab = State(initialValue: offline ? .library : .today)
        _screen = State(initialValue: offline ? .at(.later) : .today)
    }

    /// A large iPhone on its side has the room too, and keeps its tabs.
    private var pad: Bool { UIDevice.current.userInterfaceIdiom == .pad && room == .regular }

    var body: some View {
        // With no connection, a line above every tab says so. It stands over the tabs, not in
        // them: a tab's own header is set against the top of what it is given.
        VStack(spacing: 0) {
            if session.offline {
                HStack(spacing: 6) {
                    Image(systemName: "wifi.slash")
                    Text("No connection. Showing what is kept on this \(thisDevice).")
                }
                .font(.sans(13, .semibold, relativeTo: .footnote))
                .foregroundStyle(theme.ink)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(theme.card.ignoresSafeArea(edges: .top))
                .accessibilityElement(children: .combine)
            }
            tabs
        }
        // What this iPhone keeps is brought up to date when the app opens, and again when a
        // connection comes back, which is also when what was read meanwhile is sent.
        .task(id: session.returns) { await reader.keepUp() }
        // Apple may have given this app another address since it was last open.
        .task {
            let allowed = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .authorized
            if allowed { try? await reader.tellPhone() }
        }
        // A notification that was tapped: one item and the digest open over Today.
        .onChange(of: Push.shared.leads, initial: true) {
            guard let leads = Push.shared.leads else { return }
            tab = leads == .several ? .stream : .today
            screen = leads == .several ? .stream : .today
            if leads == .several { Push.shared.leads = nil }
        }
        .onAppear { if session.offline, shelf != .saved { shelf = .later } }
        .onChange(of: session.offline) {
            if !session.offline { Task { await reader.keepUp() } }
        }
    }

    private var tabs: some View {
        Group {
            if pad {
                PadView(screen: $screen)
            } else {
                TabView(selection: $tab) {
                    Tab("Today", systemImage: "sun.max", value: .today) { TodayView() }
                    Tab("Stream", systemImage: "list.bullet", value: .stream) { StreamView() }
                    Tab("Library", systemImage: "bookmark", value: .library) { LibraryView() }
                    Tab("Books", systemImage: "book", value: .books) { BooksView() }
                    Tab("Ask", systemImage: "sparkles", value: .ask) { AskView() }
                }
                .tabViewBottomAccessory(isEnabled: player.away != nil) { small }
            }
        }
        .overlay(alignment: .bottom) {
            if pad, player.away != nil {
                small.frame(maxWidth: 420, minHeight: 56).background(theme.panel.opacity(0.9), in: .capsule).glassEffect(.regular, in: .capsule).padding(.bottom, 16)
            }
        }
        .modifier(Everywhere(above: (pad ? 16 : 70) + (player.away == nil ? 0 : 68)))
        .fullScreenCover(item: $heard) { BookScreen(id: $0.id, title: $0.title) }
    }

    @ViewBuilder private var small: some View {
        if let away = player.away {
            MiniPlayer(listening: away) {
                switch away.reading.home {
                case .book(let id): heard = BookAt(id: id, title: away.reading.title)
                case .item(let id): Push.shared.leads = .item(id)
                }
            }
        }
    }
}

/// What every screen that has the window to itself must have: the way a link is asked about, and
/// what was just removed. A sheet or an open book covers the screen under it, and with it that
/// screen's own.
struct Everywhere: ViewModifier {
    @Environment(Session.self) private var session
    /// The room under the banner.
    var above: CGFloat = 16
    @State private var pressed: Pressed?

    func body(content: Content) -> some View {
        content
            // Under the lines below, so that a link in a previewed page asks as well.
            .sheet(item: $pressed) { LinkSheet(url: $0.url) }
            // Every link that leaves Munim asks what to do with it (owner's request, 2026-12-04), as
            // in the web app. It is asked here, once, so a link added later asks too.
            .environment(\.openURL, OpenURLAction { url in
                guard leaves(url, from: session.server) else { return .systemAction }
                pressed = Pressed(url: url)
                return .handled
            })
            .overlay(alignment: .bottom) { UndoBanner(above: above) }
    }
}

/// Says what was just removed, with the way to take it back, above the tab bar.
private struct UndoBanner: View {
    let above: CGFloat
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme

    var body: some View {
        if let removed = reader.removed {
            HStack(spacing: 12) {
                Text(removed.says).font(.sans(15)).foregroundStyle(theme.ink)
                Spacer(minLength: 0)
                if let undo = removed.undo {
                    Button("Undo", action: undo)
                        .font(.sans(15, .semibold))
                        .foregroundStyle(theme.onAccent)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .background(theme.accent, in: .rect(cornerRadius: 10))
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, 6)
            .frame(minHeight: 56)
            .background(theme.card, in: .rect(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(theme.line))
            .frame(maxWidth: 480)
            .padding(.horizontal, 16)
            .padding(.bottom, above)
        }
    }
}
