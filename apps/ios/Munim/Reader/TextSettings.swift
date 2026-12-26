import SwiftUI

/// How an open item's text is set: its font, size, line spacing and width (owner's request,
/// 2026-12-06, as on the web; not in the mockups). Each choice is seen at once in the item
/// behind the sheet, and reaches nothing but an item's own text and its replies.
struct TextSettings: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(Look.self) private var look

    var body: some View {
        @Bindable var look = look
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Text").font(.sans(20, .semibold, relativeTo: .title3)).foregroundStyle(theme.ink)
                Spacer()
                Button("Done") { dismiss() }.font(.sans(16, .semibold)).frame(minHeight: 44)
            }
            // A font's name is written in that font, and a size's at that size (owner's request).
            row("Font", $look.text.face) { face in
                switch face {
                case .sans: .sans(14, .semibold, relativeTo: .subheadline)
                case .serif: .system(.subheadline, design: .serif, weight: .semibold)
                case .system: .system(.subheadline, weight: .semibold)
                }
            }
            row("Size", $look.text.size) { .sans(14 * $0.scale, .semibold, relativeTo: .subheadline) }
            row("Spacing", $look.text.spacing)
            row("Width", $look.text.width)
            Text("For the text of an item and its replies. Kept on this \(thisDevice) only, on top of the text size set in iOS.")
                .font(.meta(12))
                .foregroundStyle(theme.mute)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .background(theme.panel)
        .tint(theme.accent)
    }

    /// One of the four: its name above its chips, as a field's label is. The chips move sideways
    /// where they do not fit, as a screen's filters do.
    private func row<Choice: CaseIterable & Identifiable & RawRepresentable>(
        _ name: String,
        _ chosen: Binding<Choice>,
        font: @escaping (Choice) -> Font = { _ in .sans(14, .semibold, relativeTo: .subheadline) }
    ) -> some View where Choice: Equatable, Choice.RawValue == String, Choice.AllCases: RandomAccessCollection {
        VStack(alignment: .leading, spacing: 0) {
            Text(name).font(.meta(13)).foregroundStyle(theme.mute)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Choice.allCases) { choice in
                        Chip(title: choice.rawValue.capitalized, on: chosen.wrappedValue == choice, font: font(choice)) {
                            chosen.wrappedValue = choice
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
    }
}
