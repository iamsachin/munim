import SwiftUI

// One story, shown once (owner's request, mocked and approved 2026-12-25): what is said, in a
// list and in an open item, of the other places the same story is in. The web's words
// (`reader/Story.tsx`).

func alsoIn(_ count: Int) -> String { "Also in \(count) other \(count == 1 ? "place" : "places")" }

extension Api.AlsoOut: Identifiable {
    /// A newsletter holds many stories: it only mentions this one.
    var mentions: Bool { source == .nl }
    /// What the place is called: Hacker News tells its points where the others tell their name.
    var place: String { source == .hn ? SourceTag.names["HN"] ?? "HN" : origin }
}

/// One other place of a story, which opens there.
private struct PlaceLine: View {
    @Environment(\.theme) private var theme
    let place: Api.AlsoOut
    let name: String
    /// What stands at the end of the line.
    let fact: String

    var body: some View {
        HStack(spacing: 10) {
            SourceTag(source: place.source.rawValue, icon: place.icon, size: 18)
            (Text(name).foregroundStyle(theme.ink) + Text(place.mentions ? " · \(place.title)" : "").foregroundStyle(theme.mute))
                .font(.sans(15, relativeTo: .subheadline))
                .lineLimit(1)
            Spacer(minLength: 0)
            Text(fact).font(.meta(12)).foregroundStyle(theme.mute)
        }
        .frame(minHeight: 44)
        .contentShape(.rect)
    }
}

/// Under a story's row: how many other places have it, which unfolds them.
struct AlsoUnder: View {
    @Environment(\.theme) private var theme
    let also: [Api.AlsoOut]
    let open: (Opened) -> Void
    @State private var unfolded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { unfolded.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                        .rotationEffect(.degrees(unfolded ? 90 : 0))
                    Text(alsoIn(also.count)).font(.sans(14, relativeTo: .footnote))
                }
                .foregroundStyle(theme.accent)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .accessibilityValue(unfolded ? "Open" : "Shut")
            if unfolded {
                ForEach(also) { place in
                    Button { open(Opened(id: place.id)) } label: {
                        PlaceLine(place: place, name: place.mentions ? "Mentioned in \(place.origin)" : place.place, fact: age(of: place.publishedAt))
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// In an open item: the other places its story is in.
struct AlsoIn: View {
    @Environment(\.theme) private var theme
    let also: [Api.AlsoOut]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionLabel("Also in").padding(.top, 10)
            ForEach(also) { place in
                NavigationLink(value: Opened(id: place.id)) {
                    PlaceLine(place: place, name: place.place, fact: "\(place.minutes) min")
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.card, in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.line))
    }
}
