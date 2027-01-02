import SwiftUI

/// The AI screen: the providers' keys, which model each feature runs on, what a model costs,
/// the monthly limit, and what has been used. Nothing here calls a model.
struct AiView: View {
    typealias Provider = Api.KeyOut.ProviderPayload

    @Environment(Session.self) private var session
    @Environment(\.theme) private var theme
    @State private var keys: [Api.KeyOut]?
    @State private var choices: [Api.ChoiceOut] = []
    @State private var prices: [Api.Price] = []
    @State private var limit: Api.LimitOut?
    @State private var usage: Api.UsageOut?
    @State private var lastMonth = false
    @State private var pasted: [String: String] = [:]
    @State private var typedLimit = ""
    @State private var typedPrices: [String: (input: String, output: String)] = [:]
    @State private var refused: String?
    @State private var removing: Provider?

    private static let providers: [(Provider, String)] = [(.openai, "OpenAI"), (.anthropic, "Anthropic")]
    private static let features = ["ask": "Ask", "digest": "Digest", "watch": "Watch matching", "worth": "Worth reading", "fact": "Fact check", "explain": "Explain", "discover": "Discover", "transcript": "Transcripts"]

    var body: some View {
        List {
            if let keys {
                if limit?.paused == true {
                    StatusLine(text: "AI is paused: this month's limit is reached. Raise the limit, or wait for next month.", bad: true)
                        .listRowBackground(theme.panel)
                }
                providers(keys)
                models(keys)
                pricing
                spending
                used
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 80).listRowBackground(theme.bg)
            }
        }
        .font(.sans(15.5))
        .scrollContentBackground(.hidden)
        .background(theme.bg)
        .readable()
        .navigationTitle("AI")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
        .task(id: lastMonth) {
            _ = try? await session.attempt { usage = try await $0.aiApiUsage(query: .init(period: lastMonth ? .last : .this)).ok.body.json }
        }
        .confirmationDialog("Remove the \(removing.map(name) ?? "") key?", isPresented: Binding { removing != nil } set: { if !$0 { removing = nil } }, titleVisibility: .visible, presenting: removing) { provider in
            Button("Remove key", role: .destructive) {
                change {
                    _ = try await $0.aiApiRemoveKey(path: .init(provider: .init(rawValue: provider.rawValue) ?? .openai)).noContent
                    await load()
                }
            }
        } message: { _ in
            Text("Features that run on its models are switched off until another model is chosen.")
        }
    }

    private func name(_ provider: Provider) -> String {
        Self.providers.first { $0.0 == provider }?.1 ?? provider.rawValue
    }

    private func load() async {
        _ = try? await session.attempt { api in
            async let keys = api.aiApiListKeys().ok.body.json
            async let choices = api.aiApiListFeatures().ok.body.json
            async let prices = api.aiApiListPrices().ok.body.json
            async let limit = api.aiApiGetLimit().ok.body.json
            (self.keys, self.choices, self.prices, self.limit) = try await (keys, choices, prices, limit)
            typedLimit = self.limit?.limit.map { String(format: "%.2f", $0) } ?? ""
        }
    }

    private func change(_ work: @escaping (Client) async throws -> Void) {
        Task {
            do {
                _ = try await session.attempt(work)
                refused = nil
            } catch {
                refused = reason(error)
            }
        }
    }

    private func providers(_ keys: [Api.KeyOut]) -> some View {
        Section {
            ForEach(Self.providers, id: \.0) { provider, name in
                let key = keys.first { $0.provider == provider }
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(name).font(.sans(16, .semibold))
                        Spacer()
                        Text(key?.tail.map { "key ····\($0) · \(key?.models.count ?? 0) models" } ?? "no key")
                            .font(.meta(12))
                            .foregroundStyle(key?.tail == nil ? theme.mute : key?.ok == true ? theme.ok : theme.a3)
                    }
                    if key?.tail != nil {
                        Button("Remove key") { removing = provider }.font(.sans(15, .semibold)).tint(theme.a3).buttonStyle(.borderless)
                    } else {
                        Field(label: "API key") {
                          HStack(spacing: 8) {
                            SecureField("", text: Binding { pasted[provider.rawValue] ?? "" } set: { pasted[provider.rawValue] = $0 })
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .modifier(MunimField())
                                .accessibilityLabel("\(name) key")
                            Button("Save key") {
                                let key = (pasted[provider.rawValue] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !key.isEmpty else {
                                    refused = "Paste the \(name) key"
                                    return
                                }
                                pasted[provider.rawValue] = ""
                                change {
                                    _ = try await $0.aiApiSetKey(path: .init(provider: .init(rawValue: provider.rawValue) ?? .openai), body: .json(.init(key: key))).ok
                                    await load()
                                }
                            }
                            .buttonStyle(MunimButton())
                            .frame(width: 104)
                          }
                        }
                    }
                }
            }
        } header: {
            SectionLabel("Providers")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if let refused { StatusLine(text: refused, bad: true) }
                Text("A key is sealed before it is stored. Only its last four characters come back to this screen.")
            }
        }
        .listRowBackground(theme.panel)
        .listRowSeparatorTint(Theme.rule)
    }

    /// Which models can be chosen are the ones each provider listed for the owner's key.
    private func models(_ keys: [Api.KeyOut]) -> some View {
        Section {
            ForEach(["ask", "digest", "watch", "worth", "fact", "explain", "discover", "transcript"], id: \.self) { feature in
                let chosen = choices.first { $0.feature.rawValue == feature }
                let now = chosen.flatMap { choice in choice.provider.flatMap { provider in choice.model.map { "\(provider.rawValue) \($0)" } } } ?? ""
                Picker(Self.features[feature] ?? feature, selection: Binding { now } set: { picked in
                    let parts = picked.split(separator: " ", maxSplits: 1).map(String.init)
                    guard parts.count == 2 else { return }
                    change {
                        _ = try await $0.aiApiChooseModel(
                            path: .init(feature: .init(rawValue: feature) ?? .ask),
                            body: .json(.init(provider: .init(rawValue: parts[0]) ?? .openai, model: parts[1]))
                        ).ok
                        await load()
                    }
                }) {
                    if now.isEmpty { Text("Off: no model chosen").tag("") }
                    ForEach(keys.filter(\.ok), id: \.provider) { key in
                        ForEach(key.models, id: \.self) { model in
                            Text(model).tag("\(key.provider.rawValue) \(model)")
                        }
                    }
                }
                .tint(theme.mute)
            }
        } header: {
            SectionLabel("Model for each feature")
        } footer: {
            Text("A feature without a model is off. Nothing is summarised automatically: Ask runs only when you send a question, and Worth reading, Fact check, Explain and Discover only when you press their buttons. Transcripts judges from a new video\u{2019}s title and description whether to fetch its transcript; with no model, every short video\u{2019}s is fetched.")
        }
        .listRowBackground(theme.panel)
        .listRowSeparatorTint(Theme.rule)
    }

    /// The models in use, each with the price of a million tokens in and out, as the owner enters it.
    @ViewBuilder private var pricing: some View {
        let used = Dictionary(choices.compactMap { choice in choice.provider.flatMap { provider in choice.model.map { ("\(provider.rawValue) \($0)", (provider.rawValue, $0)) } } }, uniquingKeysWith: { first, _ in first })
        Section {
            if used.isEmpty { Text("No model is in use yet. Choose one above.").foregroundStyle(theme.mute) }
            ForEach(used.keys.sorted(), id: \.self) { key in
                let (provider, model) = used[key] ?? ("", "")
                let known = prices.first { $0.provider.rawValue == provider && $0.model == model }
                let typed = typedPrices[key] ?? (known.map { String($0.input) } ?? "", known.map { String($0.output) } ?? "")
                VStack(alignment: .leading, spacing: 8) {
                    Text(model).font(.meta(13))
                    HStack(alignment: .bottom, spacing: 8) {
                        Field(label: "Input, $ a million") {
                            TextField("", text: Binding { typed.input } set: { typedPrices[key] = ($0, typed.output) })
                                .keyboardType(.decimalPad)
                                .modifier(MunimField())
                                .accessibilityLabel("Price of a million tokens in, for \(model)")
                        }
                        Field(label: "Output, $ a million") {
                            TextField("", text: Binding { typed.output } set: { typedPrices[key] = (typed.input, $0) })
                                .keyboardType(.decimalPad)
                                .modifier(MunimField())
                                .accessibilityLabel("Price of a million tokens out, for \(model)")
                        }
                        Button("Save price") {
                            guard let input = Double(typed.input), let output = Double(typed.output) else {
                                refused = "Type both prices of \(model), as numbers"
                                return
                            }
                            change {
                                _ = try await $0.aiApiSetPrice(body: .json(.init(provider: .init(rawValue: provider) ?? .openai, model: model, input: input, output: output))).ok
                                typedPrices[key] = nil
                                await load()
                            }
                        }
                        .buttonStyle(MunimButton(quiet: true))
                        .frame(width: 104)
                    }
                }
            }
        } header: {
            SectionLabel("Prices")
        } footer: {
            Text("Providers do not say what a model costs anywhere Munim can read it. Enter the price of a million tokens for each model in use, from its provider's pricing page. A model without a price still runs, but its cost is not counted and the limit cannot stop it. Your provider also charges for each web search of a Fact check, which Munim does not count.")
        }
        .listRowBackground(theme.panel)
        .listRowSeparatorTint(Theme.rule)
    }

    private var spending: some View {
        Section {
            if let limit {
                LabeledContent("Spent this month", value: String(format: "$%.2f", limit.spent))
                if let most = limit.limit, most > 0 {
                    ProgressView(value: min(limit.spent, most), total: most).tint(theme.ai).accessibilityHidden(true)
                }
            }
            HStack(spacing: 8) {
                TextField("", text: $typedLimit)
                    .keyboardType(.decimalPad)
                    .modifier(MunimField())
                    .accessibilityLabel("Monthly limit in dollars")
                Button("Save limit") {
                    guard typedLimit.isEmpty || Double(typedLimit) != nil else {
                        refused = "Type the limit as a number, or leave it empty for no limit"
                        return
                    }
                    let dollars = Double(typedLimit)
                    change { limit = try await $0.aiApiSetLimit(body: .json(.init(limit: dollars))).ok.body.json }
                }
                .buttonStyle(MunimButton(quiet: true))
                .frame(width: 104)
            }
        } header: {
            SectionLabel("Monthly limit in dollars")
        } footer: {
            Text(limit?.limit == nil ? "No limit. AI keeps running whatever it costs." : "AI pauses when this month's cost reaches the limit.")
        }
        .listRowBackground(theme.panel)
        .listRowSeparatorTint(Theme.rule)
    }

    private var used: some View {
        Section {
            Picker("Period", selection: $lastMonth) {
                Text("This month").tag(false)
                Text("Last month").tag(true)
            }
            .pickerStyle(.segmented)
            if let usage {
                if usage.rows.isEmpty { Text("No AI use in this period.").foregroundStyle(theme.mute) }
                ForEach(Array(usage.rows.enumerated()), id: \.offset) { _, row in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(Self.features[row.feature.rawValue] ?? row.feature.rawValue).font(.sans(16, .semibold))
                            Spacer()
                            // A model with no price has a cost that is not known, and says so.
                            Text(row.cost.map { String(format: "$%.2f", $0) } ?? "cost unknown").font(.meta(12.5)).foregroundStyle(row.cost == nil ? theme.a3 : theme.ink)
                        }
                        Text("\(row.model) · \(row.requests) \(row.requests == 1 ? "call" : "calls") · \(row.tokensIn) in · \(row.tokensOut) out")
                            .font(.meta(12))
                            .foregroundStyle(theme.mute)
                            .lineLimit(1)
                    }
                }
                if !usage.rows.isEmpty { LabeledContent("Total", value: String(format: "$%.2f", usage.cost)) }
            }
        } header: {
            SectionLabel("Usage")
        } footer: {
            Text("A call costs its tokens at the price entered for its model when the call was made.")
        }
        .listRowBackground(theme.panel)
        .listRowSeparatorTint(Theme.rule)
    }
}
