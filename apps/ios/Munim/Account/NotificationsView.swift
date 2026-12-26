import SwiftUI
import UserNotifications

typealias How = Api.NotifyGroupOut.HowPayload

extension Reader {
    func loadNotifications() async {
        await call { self.notifications = try await $0.readerApiGetNotifications().ok.body.json }
    }

    func changeNotifications(_ change: Api.NotificationsPatch) async {
        await call(or: { self.say("Not changed. \($0)") }) {
            self.notifications = try await $0.readerApiChangeNotifications(body: .json(change)).ok.body.json
        }
    }

    /// How to hear of a group, or of one of its own (`which`); nil has that one do as its group.
    func hear(_ group: String, which: String = "", _ how: How?) async {
        await call(or: { self.say("Not changed. \($0)") }) {
            let rule = Api.NotifyRuleIn(group: group, which: which, how: how.flatMap { .init(rawValue: $0.rawValue) })
            self.notifications = try await $0.readerApiSetNotifyRule(body: .json(rule)).ok.body.json
        }
    }

    /// Tells the server where Apple finds this iPhone. `on` is its switch; nil leaves that as it
    /// is, as when the app is only opened: Apple may have given it another address meanwhile.
    func tellPhone(on: Bool? = nil) async throws {
        let token = try await Push.shared.address()
        let phone = Api.PhoneIn(token: token, topic: Bundle.main.bundleIdentifier ?? "", timeZone: TimeZone.current.identifier, on: on)
        if let told = try await attempt({ try await $0.readerApiSetPhone(body: .json(phone)).ok.body.json }) { notifications = told }
    }
}

extension How {
    var name: String {
        switch self {
        case .off: "Off"
        case .summary: "Summary"
        case .now: "At once"
        }
    }
}

/// "1 item", "2 items".
func counted(_ n: Int, _ one: String) -> String { "\(n) \(n == 1 ? one : "\(one)s")" }

/// What this iPhone is told of, and how: the web's Notifications screen (owner's request, mocked
/// and approved 2026-12-25). The settings are on the server; the first switch is this iPhone's.
struct NotificationsView: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    @Environment(\.openURL) private var openURL
    /// Said under the switch when it could not be switched on.
    @State private var wrong: String?
    /// iOS was told not to let Munim notify: only its own settings can change that.
    @State private var barred = false
    @State private var asking = false

    var body: some View {
        List {
            if let told = reader.notifications {
                Section {
                    if told.configured {
                        Toggle("Send to this \(thisDevice)", isOn: Binding { told.here } set: { on in Task { await turn(on) } })
                            .tint(theme.accent)
                            .disabled(asking)
                        if told.here {
                            Button("Send a test") { Task { await test() } }.frame(minHeight: 44).tint(theme.accent)
                        }
                    } else {
                        Text("Nothing is sent yet: this Munim has no Apple key. README.md says how to set one.")
                            .foregroundStyle(theme.mute)
                    }
                    if let wrong { Text(wrong).foregroundStyle(theme.a3) }
                    if barred {
                        Button("Open iOS Settings") {
                            URL(string: UIApplication.openNotificationSettingsURLString).map { UIApplication.shared.open($0) }
                        }
                        .frame(minHeight: 44)
                        .tint(theme.accent)
                    }
                }
                .listRowBackground(theme.panel)
                .listRowSeparatorTint(Theme.rule)

                Section {
                    LastWeek(told: told)
                } header: {
                    SectionLabel("Last week, with these settings")
                }
                .listRowBackground(theme.panel)

                Section {
                    ForEach(told.groups, id: \.id) { group in
                        NavigationLink {
                            NotifyGroupView(id: group.id)
                        } label: {
                            GroupRow(group: group)
                        }
                    }
                } header: {
                    SectionLabel("Tell me about")
                }
                .listRowBackground(theme.panel)
                .listRowSeparatorTint(Theme.rule)

                limits(told)
            }
        }
        .font(.sans(16))
        .scrollContentBackground(.hidden)
        .background(theme.bg)
        .readable()
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await reader.loadNotifications() }
        .task { await reader.loadNotifications() }
    }

    @ViewBuilder private func limits(_ told: Api.NotificationsOut) -> some View {
        Section {
            Toggle(isOn: Binding { told.quiet } set: { quiet in Task { await reader.changeNotifications(.init(quiet: quiet)) } }) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Quiet from 22:00 to 7:00")
                    Text("What comes then waits, and arrives as one at 7:00").font(.sans(13, relativeTo: .footnote)).foregroundStyle(theme.mute)
                }
            }
            .tint(theme.accent)
            Picker("At most in a day", selection: Binding { told.atMost.rawValue } set: { most in
                Task { await reader.changeNotifications(.init(atMost: .init(rawValue: most))) }
            }) {
                ForEach([3, 5, 10, 0], id: \.self) { Text($0 == 0 ? "No limit" : "\($0)").tag($0) }
            }
            Picker("Daily summary", selection: Binding { told.summaryAt.rawValue } set: { hour in
                Task { await reader.changeNotifications(.init(summaryAt: .init(rawValue: hour))) }
            }) {
                ForEach([8, 13, 18], id: \.self) { Text("\($0):00").tag($0) }
            }
            Picker("What it says", selection: Binding { told.titles } set: { titles in
                Task { await reader.changeNotifications(.init(titles: titles)) }
            }) {
                Text("Title and source").tag(true)
                Text("Source only").tag(false)
            }
        } header: {
            SectionLabel("Limits")
        } footer: {
            Text("Any more in a day go into the summary. Notifications reach your \(thisDevice) through Apple.")
                .font(.sans(13, relativeTo: .footnote))
                .foregroundStyle(theme.mute)
        }
        .tint(theme.mute)
        .listRowBackground(theme.panel)
        .listRowSeparatorTint(Theme.rule)
    }

    /// Switching on asks iOS first, which asks the owner the first time and never again.
    private func turn(_ on: Bool) async {
        asking = true
        defer { asking = false }
        wrong = nil
        barred = false
        if on {
            let allowed = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            guard allowed == true else {
                wrong = "iOS does not let Munim send notifications."
                barred = true
                return
            }
        }
        do {
            try await reader.tellPhone(on: on)
        } catch {
            wrong = refusal(error)?.detail ?? "Not changed. \(error.localizedDescription)"
        }
    }

    private func test() async {
        wrong = nil
        do {
            _ = try await reader.attempt { try await $0.readerApiTestNotification().noContent }
        } catch {
            wrong = reason(error)
        }
    }
}

/// What the past week would have sent, in the web's words.
private struct LastWeek: View {
    @Environment(\.theme) private var theme
    let told: Api.NotificationsOut

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if told.configured, told.phones > 0, !told.on {
                Text("None").font(.sans(20, .semibold, relativeTo: .title3))
                Text("Notifications are off.").foregroundStyle(theme.mute)
            } else {
                Text(told.week.now > 0 ? "Up to \(counted(told.week.now, "notification"))" : "Nothing at once")
                    .font(.sans(20, .semibold, relativeTo: .title3))
                Text(told.week.summary > 0 ? "and one summary a day" : "and no summary").foregroundStyle(theme.mute)
                Text(parts.joined(separator: " · ")).font(.meta(13)).foregroundStyle(theme.mute)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var parts: [String] {
        told.week.by
            + (told.week.summary > 0 ? ["\(counted(told.week.summary, "item")) in the summaries"] : [])
            + ["\(counted(told.week.quiet, "item")) kept quiet"]
    }
}

private struct GroupRow: View {
    @Environment(\.theme) private var theme
    let group: Api.NotifyGroupOut

    var body: some View {
        HStack(spacing: 10) {
            Group {
                switch group.id {
                case "W": Image(systemName: "eye")
                case "D": Image(systemName: "doc.text")
                case "P": Image(systemName: "exclamationmark.triangle")
                default: SourceTag(source: group.id, icon: nil, size: 24)
                }
            }
            .foregroundStyle(theme.mute)
            .frame(width: 28)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(group.name)
                let apart = group.children.count { $0.apart }
                if apart > 0 { Text("\(apart) set apart").font(.meta(12)).foregroundStyle(theme.mute) }
            }
            Spacer()
            Text(group.how.name).foregroundStyle(theme.mute)
        }
        .frame(minHeight: 36)
    }
}

/// One group: how to hear of all of it, and any of its own set apart.
private struct NotifyGroupView: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    let id: String

    var body: some View {
        if let group = reader.notifications?.groups.first(where: { $0.id == id }) {
            List {
                Section {
                    chips(group.name, group.how, of: group) { how in await reader.hear(id, how) }
                } header: {
                    SectionLabel("All of \(group.name)")
                } footer: {
                    if !group.children.isEmpty {
                        Text("Each one below does the same unless you set it apart.")
                            .font(.sans(13, relativeTo: .footnote))
                            .foregroundStyle(theme.mute)
                    }
                }
                .listRowBackground(theme.panel)
                Section {
                    ForEach(group.children, id: \.which) { child in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(child.name).font(.sans(16, .semibold))
                            Text("\(child.week) last week\(child.apart ? "" : ", same as the group")")
                                .font(.meta(13))
                                .foregroundStyle(theme.mute)
                            chips(child.name, How(rawValue: child.how.rawValue)!, of: group) { how in
                                await reader.hear(id, which: child.which, how)
                            }
                            if child.apart {
                                Button("Same as the group") { Task { await reader.hear(id, which: child.which, nil) } }
                                    .accessibilityLabel("Same as the group: \(child.name)")
                                    .font(.sans(15, .semibold))
                                    .frame(minHeight: 44)
                                    .contentShape(.rect)
                                    .tint(theme.accent)
                                    .buttonStyle(.borderless)
                            }
                        }
                        .accessibilityElement(children: .contain)
                    }
                }
                .listRowBackground(theme.panel)
                .listRowSeparatorTint(Theme.rule)
            }
            .font(.sans(16))
            .scrollContentBackground(.hidden)
            .background(theme.bg)
            .readable()
            .navigationTitle(group.name)
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func chips(_ name: String, _ now: How, of group: Api.NotifyGroupOut, pick: @escaping (How) async -> Void) -> some View {
        HStack(spacing: 8) {
            ForEach(How.allCases.filter { group.summary || $0 != .summary }, id: \.self) { how in
                Chip(title: how.name, on: how == now) { Task { await pick(how) } }
                    .accessibilityLabel("\(name): \(how.name)")
            }
        }
    }
}
