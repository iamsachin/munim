import SwiftUI

/// The server this app reads from, how it looks, and the way out: the last tab.
struct SettingsView: View {
    @Environment(Session.self) private var session
    @Environment(Look.self) private var look
    @Environment(\.theme) private var theme
    /// Where the owner is signed in: this app, and every browser. Nil until the server has said.
    @State private var devices: [Api.DeviceOut]?
    @State private var path = NavigationPath()
    /// The device a tap on Revoke named, until the owner has said yes or no.
    @State private var revoking: Api.DeviceOut?
    @State private var revokingOthers = false

    private var others: [Api.DeviceOut] { (devices ?? []).filter { !$0.current } }

    var body: some View {
        @Bindable var look = look
        NavigationStack(path: $path) {
            List {
                Section {
                    LabeledContent("Address", value: session.server?.host() ?? "")
                    // Said plainly either way, in the web app's words.
                    StatusLine(text: connection(to: session.server).says, bad: connection(to: session.server).plain)
                } header: {
                    SectionLabel("Your Munim")
                }
                .listRowBackground(theme.panel)
                .listRowSeparatorTint(Theme.rule)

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
                    Text("Kept on this iPhone only. Text follows the size you set in iOS.")
                }
                .listRowBackground(theme.panel)
                .listRowSeparatorTint(Theme.rule)

                Section {
                    ForEach(devices ?? [], id: \.id) { device in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(device.name)
                                Text(device.current ? "this iPhone" : "last seen \(age(of: device.lastSeen)) ago")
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
                                Text("This iPhone stays signed in. Every other device has to sign in again.")
                            }
                    }
                } header: {
                    SectionLabel("Signed in on")
                }
                .listRowBackground(theme.panel)
                .listRowSeparatorTint(Theme.rule)

                Section {
                    Button("Sign out") { Task { await session.signOut() } }
                    Button("Use another server", action: session.forget).tint(theme.a3)
                }
                .listRowBackground(theme.panel)
                .listRowSeparatorTint(Theme.rule)
            }
            .font(.sans(16))
            .scrollContentBackground(.hidden)
            .background(theme.bg)
            .navigationTitle("Settings")
            .screenHeader("Settings")
            .task { await loadDevices() }
            .readerPlaces($path)
        }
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
