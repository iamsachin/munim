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

/// Where something came from, as the web app shows it (owner's decision, 2026-11-15): its site's
/// own icon, or else the source's mark in the source's colour. The marks are the web app's
/// (apps/web/src/ui/sourceIcons.ts), kept as vector pictures named `Source<code>`.
struct SourceTag: View {
    @Environment(\.theme) private var theme
    @Environment(Session.self) private var session
    let source: String
    /// Where the site's own icon is, at the owner's Munim. Without one, or if it cannot be had,
    /// the source's mark is drawn.
    var icon: String?
    // Large enough to be told apart at a glance (owner's request, 2026-12-06: 18 was too small).
    var size: CGFloat = 22
    @State private var own: UIImage?

    var body: some View {
        Group {
            if let own {
                VStack(alignment: .leading, spacing: 2) {
                    Image(uiImage: own).resizable().scaledToFit().frame(width: size, height: size).clipShape(.rect(cornerRadius: 3))
                    // A feed's own icon does not say it is a feed, so it is labelled.
                    if source == "RSS" { Text("rss").font(.meta(9)).foregroundStyle(theme.a2) }
                }
            } else {
                mark
            }
        }
        .task(id: [icon ?? "", "\(theme.light)"]) {
            guard let icon, let url = URL(string: icon, relativeTo: session.server) else { return own = nil }
            own = await SiteIcons.icon(at: url.absoluteURL, side: size, light: theme.light)
        }
        .accessibilityElement()
        .accessibilityLabel(Self.names[source] ?? source)
    }

    private var mark: some View {
        Image("Source\(source)")
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .foregroundStyle(source == "X" ? theme.ink : source == "YT" ? theme.a4 : theme.a2)
    }

    static let names = ["X": "X", "HN": "Hacker News", "YT": "YouTube", "RSS": "RSS", "WEB": "Web pages", "NL": "Newsletters"]
}

/// What a model wrote, on AI's own ground, joined to what it rests on: `under` is not a model's
/// words, so it stands on the page's ground.
struct AISheet<Wrote: View, Under: View>: View {
    @Environment(\.theme) private var theme
    @ViewBuilder var wrote: Wrote
    @ViewBuilder var under: Under

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) { wrote }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.aiFill)
            VStack(alignment: .leading, spacing: 0) { under }
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(theme.bg)
        .clipShape(.rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(theme.line))
    }
}

/// Munim's own words where a model's would stand: no badge and no ground.
struct PlainCard: ViewModifier {
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.panel, in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(theme.line))
    }
}

/// Marks words a model wrote or a match it judged, never a feature or a control.
struct AIBadge: View {
    @Environment(\.theme) private var theme

    var body: some View {
        Text("AI")
            .font(.meta(10.5, .semibold))
            .foregroundStyle(theme.onAccent)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(theme.ai, in: .rect(cornerRadius: 4))
            .accessibilityLabel("Written by AI")
    }
}

/// The upper-case mono label over a group.
struct SectionLabel: View {
    @Environment(\.theme) private var theme
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        // Sentence case, whole words: capitals all have one shape and are read letter by letter.
        Text(text)
            .font(.meta(13, .semibold))
            .foregroundStyle(theme.mute)
            .accessibilityAddTraits(.isHeader)
    }
}

/// One of a row of choices, of which the chosen one is filled with the accent.
struct Chip: View {
    @Environment(\.theme) private var theme
    let title: String
    let on: Bool
    /// As every chip is written, unless a choice is drawn as what it gives (a font in that font).
    var font = Font.sans(14, .semibold, relativeTo: .subheadline)
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(font)
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .foregroundStyle(on ? theme.onAccent : theme.ink)
                .background(on ? theme.accent : .clear, in: .capsule)
                .overlay(Capsule().strokeBorder(on ? theme.accent : theme.line))
                // The chip is as small as it looks; what takes the touch is 44 pt tall.
                .frame(minHeight: 44)
                .contentShape(.rect)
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
    var corner: CGFloat = 8

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.sans(16, .semibold))
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(quiet ? theme.ink : theme.onAccent)
            .background(quiet ? .clear : theme.accent, in: .rect(cornerRadius: corner))
            .overlay(RoundedRectangle(cornerRadius: corner).strokeBorder(quiet ? theme.line : .clear))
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
            // The edge of what is typed in can be seen: 3.8 : 1 against the page, where the divider
            // colour it had was 1.35 : 1.
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(focused ? theme.accent : theme.dim))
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

/// The head of a tab: its large title at the top left, and a control beside it if it has one.
/// It is the app's own and stays put while the screen scrolls beneath it (owner's requests,
/// 2026-12-04): the system's large title scrolls away, and leaves an empty bar above itself.
struct ScreenHeader<Trailing: View, Below: View>: View {
    @Environment(\.theme) private var theme
    @Environment(\.pad) private var pad
    let title: String
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var below: Below

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                // The sidebar's own button, where an iPad's window has no room for it.
                if let menu = pad?.menu {
                    Button("Menu", systemImage: "sidebar.left", action: menu)
                        .labelStyle(.iconOnly)
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(theme.ink)
                        .frame(width: 44, height: 44, alignment: .leading)
                        .contentShape(.rect)
                        .buttonStyle(.plain)
                }
                Text(title)
                    .font(pad == nil ? .sans(30, .semibold, relativeTo: .largeTitle) : .sans(24, .semibold, relativeTo: .title))
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                trailing
            }
            .frame(minHeight: 44)
            .padding(.horizontal, 16)
            below
        }
        .padding(.top, 4)
        .padding(.bottom, 10)
        .background(theme.bg)
        .overlay(alignment: .bottom) {
            if pad != nil { Rectangle().fill(theme.line).frame(height: 1) }
        }
    }
}

extension View {
    /// Puts a tab's own header over it, in place of the system's bar.
    func screenHeader(_ title: String, @ViewBuilder trailing: () -> some View = { EmptyView() }, @ViewBuilder below: () -> some View = { EmptyView() }) -> some View {
        safeAreaInset(edge: .top, spacing: 0) { ScreenHeader(title: title, trailing: trailing, below: below) }
            // The system's bar would put a second, small title over the app's own.
            .toolbarVisibility(.hidden, for: .navigationBar)
    }
}

/// An icon with its word under it, for a bar of actions: a picture alone is a guess until tried
/// (owner's decision, 2026-12-06).
struct Stacked: LabelStyle {
    /// Gives every picture the same height, so that the words of a row stand level.
    var even = false

    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 2) {
            configuration.icon.frame(height: even ? 22 : nil)
            configuration.title.font(.meta(10.5, .semibold)).lineLimit(1).fixedSize()
        }
    }
}

/// A press for a bar that floats over what is being read: a tap and nothing else. The system's
/// own style also takes a flick that begins on the button and ends up to about 100 pt away, so
/// a thumb that scrolled from the foot of the screen put what was being read on Read later
/// (found by the owner, 2026-12-26).
struct TapOnly: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.onTapGesture(perform: configuration.trigger)
    }
}

/// A field with its label above it, always in view (owner's decision, 2026-12-06: placeholder
/// text is not a label, since it goes at the first key). A hint, and what went wrong, sit
/// between the label and the field, where the keyboard does not cover them.
struct Field<Content: View>: View {
    @Environment(\.theme) private var theme
    let label: String
    var hint: String?
    var wrong: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.sans(14.5, .semibold, relativeTo: .subheadline)).foregroundStyle(theme.ink)
            if let hint {
                Text(hint).font(.sans(13.5, relativeTo: .footnote)).foregroundStyle(theme.mute)
            }
            if let wrong { StatusLine(text: wrong, bad: true) }
            content
        }
    }
}
