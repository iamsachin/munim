import SwiftUI

/// The server this app reads from, how it looks, and the way out: the last tab.
struct SettingsView: View {
    @Environment(Session.self) private var session
    @Environment(Look.self) private var look
    @Environment(\.theme) private var theme
    /// Where the owner is signed in: this app, and every browser. Nil until the server has said.
    @State private var devices: [Api.DeviceOut]?

    var body: some View {
        @Bindable var look = look
        NavigationStack {
            List {
                Section {
                    LabeledContent("Address", value: session.server?.host() ?? "")
                    // Said plainly either way: over plain http anyone on the way can read along.
                    if session.server?.scheme == "https" {
                        StatusLine(text: "Reached over HTTPS")
                    } else {
                        StatusLine(text: "Reached over plain HTTP: not encrypted on the way", bad: true)
                    }
                } header: {
                    SectionLabel("Your Munim")
                }
                .listRowBackground(theme.panel)
                .listRowSeparatorTint(theme.line)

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
                                    Text(accent.name).font(.sans(12.5, .medium, relativeTo: .caption))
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
                .listRowSeparatorTint(theme.line)

                Section {
                    ForEach(devices ?? [], id: \.id) { device in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(device.name)
                                Text(device.current ? "this iPhone" : "last seen \(age(of: device.lastSeen)) ago")
                                    .font(.mono(12))
                                    .foregroundStyle(theme.mute)
                            }
                            Spacer()
                            if !device.current {
                                Button("Revoke") { Task { await revoke(device) } }.tint(theme.a3).buttonStyle(.borderless)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                } header: {
                    SectionLabel("Signed in on")
                }
                .listRowBackground(theme.panel)
                .listRowSeparatorTint(theme.line)

                Section {
                    Button("Sign out") { Task { await session.signOut() } }
                    Button("Use another server", action: session.forget).tint(theme.a3)
                }
                .listRowBackground(theme.panel)
                .listRowSeparatorTint(theme.line)
            }
            .font(.sans(16))
            .scrollContentBackground(.hidden)
            .background(theme.bg)
            .navigationTitle("Settings")
            .screenHeader("Settings")
            .task { await loadDevices() }
        }
    }

    private func loadDevices() async {
        do {
            devices = try await session.api?.accountApiListDevices().ok.body.json
        } catch {
            session.refused(error)
        }
    }

    /// Signs another device out. The server ends its session; the list is read again to show it.
    private func revoke(_ device: Api.DeviceOut) async {
        do {
            _ = try await session.api?.accountApiRevokeDevice(path: .init(deviceId: device.id))
        } catch {
            session.refused(error)
        }
        await loadDevices()
    }
}
