import SwiftUI

@main
struct MunimApp: App {
    @State private var session: Session
    @State private var reader: Reader
    @State private var look = Look()

    init() {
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
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            switch session.place {
            case .starting: theme.bg.ignoresSafeArea()
            case .noServer, .unreachable: ConnectView()
            case .setup: SetupNotice()
            case .signedOut: SignInView()
            case .locked: UnlockView()
            case .open: MainView()
            }
        }
        .task { await session.ask() }
        .onChange(of: phase) {
            // Back from the background: the session may have ended or been locked meanwhile.
            if phase == .active { Task { await session.ask() } }
        }
        .onChange(of: session.place) {
            // What was read belongs to an open session: none of it outlives one.
            if session.place != .open { reader.forget() }
        }
    }
}

/// The reader's five tabs, which is as many as an iPhone shows. Search is in the Stream's header.
struct MainView: View {
    var body: some View {
        TabView {
            Tab("Today", systemImage: "sun.max") { TodayView() }
            Tab("Stream", systemImage: "list.bullet") { StreamView() }
            Tab("Library", systemImage: "bookmark") { LibraryView() }
            Tab("Ask", systemImage: "sparkles") { AskView() }
            Tab("Settings", systemImage: "slider.horizontal.3") { SettingsView() }
        }
    }
}
