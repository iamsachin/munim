import SwiftUI

/// An item's own headings, to move by (owner's request, mocked and approved 2026-12-10). The
/// server says them, each with the unit it is and how far down the text it stands, only for an
/// item with enough of them to need a list; this only draws them.
struct ContentsSheet: View {
    @Environment(\.theme) private var theme
    let lines: [Api.ContentsLine]
    /// The heading the owner is in, if they have come to one: told by where the headings are
    /// on the screen, since how far down an item is scrolled says nothing sure of its text
    /// (it first marked the heading before the one being read).
    let here: Int?
    let go: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                SectionLabel("Contents")
                Spacer()
                Text("\(lines.count) headings").font(.meta(13)).foregroundStyle(theme.mute)
            }
            .padding(.horizontal, 20)
            .padding(.top, 28)
            .padding(.bottom, 8)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(lines.enumerated()), id: \.element.unit) { n, line in
                        Button {
                            go(line.unit)
                        } label: {
                            HStack(spacing: 12) {
                                Text(line.text)
                                    .font(.sans(line.sub ? 15 : 16, n == here ? .semibold : .regular))
                                    .foregroundStyle(theme.ink)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                                Text("\(Int((line.at * 100).rounded()))%").font(.meta(12)).foregroundStyle(theme.mute)
                            }
                            // A section stands in from its chapter.
                            .padding(.leading, line.sub ? 36 : 20)
                            .padding(.trailing, 20)
                            .frame(minHeight: 44)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .overlay(alignment: .leading) {
                            if n == here { Rectangle().fill(theme.accent).frame(width: 3) }
                        }
                        .accessibilityAddTraits(n == here ? .isSelected : [])
                        Rectangle().fill(theme.line).frame(height: 1).padding(.leading, 20)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.bg)
    }
}
