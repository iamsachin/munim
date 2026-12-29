import SwiftUI

/// The server this app reads from, how it looks, and the way out: a sheet from the top of Today, and on an iPad its two columns.
struct SettingsView: View {
    @Environment(Session.self) private var session
    @Environment(Look.self) private var look
    @Environment(\.theme) private var theme
    @Environment(\.pad) private var pad
    @Environment(\.dismiss) private var dismiss
    @State private var page = Page.connections
    /// Where the owner is signed in: this app, and every browser. Nil until the server has said.
    @State private var devices: [Api.DeviceOut]?
    @State private var path = NavigationPath()
    /// The device a tap on Revoke named, until the owner has said yes or no.
    @State private var revoking: Api.DeviceOut?
    @State private var revokingOthers = false
    @Environment(AloudPlayer.self) private var player
    @State private var removing = false
    @State private var moving = false

    private var others: [Api.DeviceOut] { (devices ?? []).filter { !$0.current } }

    /// The pages of Settings, which an iPad lists beside the one that is open.
    private enum Page: String, CaseIterable {
        case connections = "Connections", ai = "AI", activity = "Activity", muted = "Muted", notifications = "Notifications"
        case security = "Security and data", pencil = "Pencil and notes", offline = "Offline reading", appearance = "Appearance", devices = "Signed in on"
    }

    var body: some View {
        Group {
            if pad == nil { phone } else { columns }
        }
        .task { await loadDevices() }
    }

    private var phone: some View {
        NavigationStack(path: $path) {
            styled(List {
                server
                links
                appearance
                signedIn
                leaving
            })
            .navigationTitle("Settings")
            .screenHeader("Settings") {
                Button("Done") { dismiss() }.font(.sans(17, .semibold)).foregroundStyle(theme.accent).frame(minHeight: 44)
            }
            .readerPlaces($path)
        }
    }

    /// An iPad's: the pages at the left, and the one chosen beside them.
    private var columns: some View {
        HStack(spacing: 0) {
            styled(List {
                server
                Section {
                    ForEach(Page.allCases, id: \.self) { each in
                        Button {
                            path = NavigationPath()
                            page = each
                        } label: {
                            Text(each.rawValue)
                                .foregroundStyle(theme.ink)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(page == each ? .isSelected : [])
                        .listRowBackground(page == each ? theme.card : theme.panel)
                    }
                }
                .listRowSeparatorTint(Theme.rule)
                leaving
            })
            .screenHeader("Settings")
            .frame(width: 340)
            Rectangle().fill(theme.line).frame(width: 1).ignoresSafeArea()
            NavigationStack(path: $path) { opened.readerPlaces($path) }.id(page)
        }
    }

    @ViewBuilder private var opened: some View {
        switch page {
        case .connections: ConnectionsView()
        case .ai: AiView()
        case .activity: ActivityView()
        case .muted: MutedView()
        case .notifications: NotificationsView()
        case .security: SecurityView()
        case .offline: OfflineView()
        case .pencil: styled(List { pencil }).readable().navigationTitle(page.rawValue).navigationBarTitleDisplayMode(.inline)
        case .appearance: styled(List { appearance }).readable().navigationTitle(page.rawValue).navigationBarTitleDisplayMode(.inline)
        case .devices: styled(List { signedIn }).readable().navigationTitle(page.rawValue).navigationBarTitleDisplayMode(.inline)
        }
    }

    private func styled(_ list: some View) -> some View {
        list.font(.sans(16)).scrollContentBackground(.hidden).background(theme.bg)
    }

    private var server: some View {
        Section {
            LabeledContent("Address", value: session.server?.host() ?? "")
            // Said plainly either way, in the web app's words.
            StatusLine(text: connection(to: session.server).says, bad: connection(to: session.server).plain)
        } header: {
            SectionLabel("Your Munim")
        }
        .listRowBackground(theme.panel)
        .listRowSeparatorTint(Theme.rule)
    }

    private var links: some View {
        Section {
            NavigationLink("Connections") { ConnectionsView() }
            NavigationLink("AI") { AiView() }
            NavigationLink("Activity") { ActivityView() }
            NavigationLink("Muted") { MutedView() }
            NavigationLink("Notifications") { NotificationsView() }
            NavigationLink("Security and data") { SecurityView() }
            NavigationLink("Offline reading") { OfflineView() }
        } header: {
            SectionLabel("Sources, AI and security")
        }
        .listRowBackground(theme.panel)
        .listRowSeparatorTint(Theme.rule)
    }

    @ViewBuilder private var appearance: some View {
        @Bindable var look = look
        Section {
            Picker("Theme", selection: $look.light) {
                Text("Dark").tag(false)
                Text("Light").tag(true)
            }
            .pickerStyle(.segmented)
            HStack(spacing: 8) {
                ForEach(Accent.allCases) { accent in
                    Button {
                        look.accent = accent
                    } label: {
                        VStack(spacing: 6) {
                            Circle().fill(accent.tone(light: look.light).color).frame(width: 26, height: 26)
                            Text(accent.name).font(.sans(12.5, .semibold, relativeTo: .caption))
                        }
                        .frame(maxWidth: .infinity, minHeight: 64)
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(look.accent == accent ? theme.accent : theme.line))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(look.accent == accent ? .isSelected : [])
                }
            }
            Picker("Density", selection: $look.density) {
                ForEach(Density.allCases) { Text($0.name).tag($0) }
            }
            .pickerStyle(.segmented)
        } header: {
            SectionLabel("Appearance")
        } footer: {
            Text("Kept on this \(thisDevice) only. Text follows the size you set in iOS.")
        }
        .listRowBackground(theme.panel)
        .listRowSeparatorTint(Theme.rule)
        if player.voices.state == .ready {
            Section {
                LabeledContent("Voices on this \(thisDevice)", value: "\(VoiceFiles.whole / 1_000_000) MB")
                Button("Remove the voices") { removing = true }
                    .tint(theme.a3)
                    .confirmationDialog("Remove the voices?", isPresented: $removing, titleVisibility: .visible) {
                        Button("Remove them", role: .destructive) { player.removeVoices() }
                    } message: {
                        Text("Reading aloud then asks to download them again.")
                    }
            } header: {
                SectionLabel("Reading aloud")
            }
            .listRowBackground(theme.panel)
            .listRowSeparatorTint(Theme.rule)
        }
    }

    /// How the Pencil works, and how what it made looks (an iPad's alone).
    @ViewBuilder private var pencil: some View {
        @Bindable var look = look
        Group {
            Section {
                Picker("Tidy your marks", selection: $look.pencil.marks) {
                    ForEach(Tidying.marks, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
            } header: { SectionLabel("Tidy your marks") } footer: { Text("Off shows circles and lines as you drew them. Drawings on pictures always stay that way.") }
            Section {
                Picker("Handwritten notes", selection: $look.pencil.writing) {
                    Text("Show my writing").tag(true)
                    Text("Show the words").tag(false)
                }
                .pickerStyle(.segmented)
            } header: { SectionLabel("Handwritten notes") } footer: { Text("Your writing is always read into words, so that search finds it.") }
            if look.pencil.writing {
                Section {
                    Picker("Tidy your writing", selection: $look.pencil.hand) {
                        ForEach(Tidying.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                } header: { SectionLabel("Tidy your writing") } footer: {
                    Text("For notes you write from now on. Tidy, in an open note, changes that note alone. What you wrote is kept as it is. Neat hand writes out the words read from it, so a word that was misread shows wrong.")
                }
            }
            Section {
                Text("Kept as words. The recording is not kept.")
            } header: { SectionLabel("Spoken notes") }
            Section {
                Toggle("Draw with a finger", isOn: $look.pencil.finger).tint(theme.accent)
            } footer: { Text("Off: a finger scrolls and only the Pencil marks. On: one finger draws and two scroll.") }
            Section {
                Text("Double-tap goes between the pen and the eraser. Squeeze brings the tools to the tip. Both follow what you chose in the iPad's own settings.")
            } header: { SectionLabel("Double-tap and squeeze") }
        }
        .listRowBackground(theme.panel)
        .listRowSeparatorTint(Theme.rule)
    }

    private var signedIn: some View {
        Section {
            ForEach(devices ?? [], id: \.id) { device in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(device.name)
                        Text(device.current ? "this \(thisDevice)" : "last seen \(age(of: device.lastSeen)) ago")
                            .font(.meta(12))
                            .foregroundStyle(theme.mute)
                    }
                    Spacer()
                    if !device.current {
                        Button("Sign out") { revoking = device }
                            .accessibilityLabel("Sign out \(device.name)")
                            .frame(minHeight: 44)
                            .contentShape(.rect)
                            .tint(theme.a3)
                            .buttonStyle(.borderless)
                            // Revoking signs a device out at once, so it asks first (owner's
                            // request, 2026-12-04). The question opens from the button tapped.
                            .confirmationDialog("Sign out \(device.name)?", isPresented: asking(device), titleVisibility: .visible) {
                                Button("Sign it out", role: .destructive) { Task { await revoke([device]) } }
                            } message: {
                                Text("It is signed out at once and has to sign in again.")
                            }
                    }
                }
                .accessibilityElement(children: .contain)
            }
            if !others.isEmpty {
                Button("Sign out all other devices") { revokingOthers = true }
                    .tint(theme.a3)
                    .confirmationDialog(
                        others.count == 1 ? "Sign out the other device?" : "Sign out the other \(others.count) devices?",
                        isPresented: $revokingOthers,
                        titleVisibility: .visible
                    ) {
                        Button("Sign them out", role: .destructive) { Task { await revoke(others) } }
                    } message: {
                        Text("This \(thisDevice) stays signed in. Every other device has to sign in again.")
                    }
            }
        } header: {
            SectionLabel("Signed in on")
        }
        .listRowBackground(theme.panel)
        .listRowSeparatorTint(Theme.rule)
    }

    private var leaving: some View {
        Section {
            SignOutButton()
            Button("Use another server") { moving = true }.tint(theme.a3)
                .confirmationDialog("Use another server?", isPresented: $moving, titleVisibility: .visible) {
                    Button("Leave this server", role: .destructive, action: session.forget)
                } message: {
                    Text(SignOutButton.costs)
                }
        }
        .listRowBackground(theme.panel)
        .listRowSeparatorTint(Theme.rule)
    }

    private func loadDevices() async {
        do {
            devices = try await session.api?.accountApiListDevices().ok.body.json
        } catch {
            session.refused(error)
        }
    }

    private func asking(_ device: Api.DeviceOut) -> Binding<Bool> {
        Binding { revoking?.id == device.id } set: { if !$0 { revoking = nil } }
    }

    /// Signs other devices out. The server ends each one's session; the list is read again to
    /// show what is left. This device is never among them: it has Sign out.
    private func revoke(_ devices: [Api.DeviceOut]) async {
        for device in devices where !device.current {
            do {
                _ = try await session.api?.accountApiRevokeDevice(path: .init(deviceId: device.id))
            } catch {
                if session.refused(error) { return }
            }
        }
        await loadDevices()
    }
}

/// Signs this device out, once the owner has said so: one tap beside others is easily missed.
struct SignOutButton: View {
    @Environment(Session.self) private var session
    @State private var asking = false

    static var costs: String { "This \(thisDevice) then needs signing in again. What it keeps for reading offline goes too." }

    var body: some View {
        Button("Sign out") { asking = true }
            .confirmationDialog("Sign out of this \(thisDevice)?", isPresented: $asking, titleVisibility: .visible) {
                Button("Sign out", role: .destructive) { Task { await session.signOut() } }
            } message: {
                Text(Self.costs)
            }
    }
}
