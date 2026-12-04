import SwiftUI

/// The accent square and wordmark.
struct Brand: View {
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 5).fill(theme.accent).frame(width: 22, height: 22)
            Text("Munim").font(.sans(22, .semibold, relativeTo: .title2))
        }
        .accessibilityElement(children: .combine)
    }
}

/// A source's short code, in its colour: the first thing in every row.
struct SourceCode: View {
    @Environment(\.theme) private var theme
    let source: String

    var body: some View {
        Text(source)
            .font(.mono(12, .medium))
            .foregroundStyle(source == "X" ? theme.ink : source == "YT" ? theme.a4 : theme.a2)
            .accessibilityLabel(Self.names[source] ?? source)
    }

    static let names = ["X": "X", "HN": "Hacker News", "YT": "YouTube", "RSS": "RSS", "WEB": "Web pages", "NL": "Newsletters"]
}

/// The upper-case mono label over a group.
struct SectionLabel: View {
    @Environment(\.theme) private var theme
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .font(.mono(11))
            .kerning(0.9)
            .foregroundStyle(theme.mute)
            .accessibilityAddTraits(.isHeader)
    }
}

/// One of a row of choices, of which the chosen one is filled with the accent.
struct Chip: View {
    @Environment(\.theme) private var theme
    let title: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.sans(14, .medium, relativeTo: .subheadline))
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .foregroundStyle(on ? theme.onAccent : theme.ink)
                .background(on ? theme.accent : .clear, in: .capsule)
                .overlay(Capsule().strokeBorder(on ? theme.accent : theme.line))
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The one button a screen asks for: filled with the accent. `quiet` is the outlined kind beside it.
struct MunimButton: ButtonStyle {
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var enabled
    var quiet = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.sans(16, .semibold))
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(quiet ? theme.ink : theme.onAccent)
            .background(quiet ? .clear : theme.accent, in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(quiet ? theme.line : .clear))
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
    }
}

/// A field to type in, as the design draws one: on the card colour, edged by the line.
struct MunimField: ViewModifier {
    @Environment(\.theme) private var theme
    var focused = false

    func body(content: Content) -> some View {
        content
            .font(.sans(17))
            .padding(.horizontal, 14)
            .frame(minHeight: 50)
            .background(theme.card, in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(focused ? theme.accent : theme.line))
    }
}

/// A line that says how something stands, led by a dot in the colour of well or not.
struct StatusLine: View {
    @Environment(\.theme) private var theme
    let text: String
    var bad = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle().fill(bad ? theme.a3 : theme.ok).frame(width: 8, height: 8)
            Text(text).font(.sans(14.5, relativeTo: .subheadline)).foregroundStyle(bad ? theme.a3 : theme.ink)
        }
        .accessibilityElement(children: .combine)
    }
}

/// What a screen shows when its own read failed: the reason, and a way to try again.
struct Problem: View {
    let reason: String
    let retry: () async -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Could not load", systemImage: "exclamationmark.triangle")
        } description: {
            Text(reason)
        } actions: {
            Button("Try again") { Task { await retry() } }
        }
    }
}
