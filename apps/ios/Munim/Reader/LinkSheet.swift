import SwiftUI

/// Whether an address leaves Munim: a web page somewhere other than the owner's own server.
/// Such a link asks what to do with it; any other is opened as the system opens it.
func leaves(_ url: URL, from server: URL?) -> Bool {
    guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return false }
    return url.host()?.lowercased() != server?.host()?.lowercased()
}

/// A link that was pressed, for the sheet that asks about it.
struct Pressed: Identifiable {
    let url: URL
    var id: URL { url }
}

/// One of the link sheet's four choices: a tile that gives a little when it is pressed.
private struct Tile: ButtonStyle {
    @Environment(\.theme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(theme.ink)
            .background(theme.card, in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(theme.line))
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// What can be done with a link (owner's request, 2026-12-04; the web app's link menu): open it,
/// look at its page first, or have Munim fetch the page and keep it, among the saved or for
/// later. The owner stays where they are: the sheet says what came of it, and goes away by
/// itself once the page is kept. Preview (owner's request, approved 2026-12-07) grows the sheet
/// to the screen's height and shows the page's article as the server cleaned it; nothing is
/// kept by looking, and keeping it from there does not fetch it again.
struct LinkSheet: View {
    @Environment(Reader.self) private var reader
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    let url: URL
    @State private var working = false
    @State private var came: (says: String, bad: Bool)?
    /// What Preview shows: nothing yet, the page, or why there is none.
    private enum Shown { case fetching, page(Api.PreviewOut), none(String) }
    @State private var shown: Shown?
    @State private var saved = false
    @State private var later = false
    /// Whether what a model said of the page is marked in it, and the mark whose reason is shown.
    @State private var marked = true
    @State private var why: Int?
    /// Whether the four choices are in their places: they come in when the sheet does.
    @State private var here = false
    @Environment(\.accessibilityReduceMotion) private var calm
    /// The interface tests ask for nothing to move (see `MunimApp`).
    private let still = CommandLine.arguments.contains("-munim.still")

    var body: some View {
        Group {
            if let shown { preview(shown) } else { choices }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .presentationDetents(shown == nil ? [.height(152)] : [.large])
        .presentationBackground(theme.panel)
    }

    private var address: some View {
        Text(url.absoluteString).font(.meta(12.5)).foregroundStyle(theme.mute).lineLimit(2).truncationMode(.middle)
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 14) {
            address
            if working {
                // The page is fetched before the server answers, which can take a few seconds.
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Fetching the page…").foregroundStyle(theme.mute)
                }
                .frame(minHeight: 48)
            } else if let came {
                StatusLine(text: came.says, bad: came.bad).frame(minHeight: 48)
            } else {
                // Four across, each a picture with its word and wide enough for a thumb (owner's
                // request, 2026-12-08: stacked one above another they were hard to press).
                HStack(spacing: 10) {
                    choice(0, "Open", "safari") {
                        UIApplication.shared.open(url)
                        dismiss()
                    }
                    choice(1, "Preview", "doc.text.magnifyingglass") { look() }
                    // Named apart from the Save and Read later of the item behind the sheet.
                    choice(2, "Save", "bookmark") { keep(saved: true) }.accessibilityIdentifier("link-save")
                    choice(3, "Read later", "clock") { keep(saved: false) }.accessibilityIdentifier("link-later")
                }
                .onAppear { here = true }
            }
        }
        .padding(.horizontal, 20)
        // In the middle of the card's height, the part under the home bar counted: left at the
        // top, there was three times the room under the tiles as above them (owner, 2026-12-08).
        .frame(maxHeight: .infinity)
        .ignoresSafeArea(edges: .bottom)
    }

    /// One of the four: it springs up into place a moment after the one before it, and they go
    /// the same way before what was chosen happens. With Reduce Motion on they only fade.
    private func choice(_ n: Int, _ name: String, _ picture: String, _ chosen: @escaping () -> Void) -> some View {
        Button {
            here = false
            Task {
                if !still { try? await Task.sleep(for: .seconds(0.2)) }
                chosen()
            }
        } label: {
            VStack(spacing: 6) {
                Image(systemName: picture).font(.sans(22)).frame(height: 26)
                Text(name).font(.sans(13, .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 76)
        }
        .buttonStyle(Tile())
        .scaleEffect(here || calm ? 1 : 0.6)
        .offset(y: here || calm ? 0 : 18)
        .opacity(here ? 1 : 0)
        .animation(still ? nil : .spring(response: 0.4, dampingFraction: 0.68).delay(Double(n) * 0.045), value: here)
    }

    private func preview(_ shown: Shown) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                if case .page(let page) = shown {
                    SourceTag(source: "WEB", icon: page.icon, size: 28).padding(.top, 2)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(page.page.title).font(.sans(19, .semibold)).foregroundStyle(theme.ink)
                        Text("\(page.page.site) · \(page.minutes) min").font(.meta(13)).foregroundStyle(theme.mute)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        address
                        if case .fetching = shown { Text("Fetching the page…").foregroundStyle(theme.mute) }
                    }
                }
                Spacer(minLength: 8)
                Button("Done") { dismiss() }
                    .font(.sans(16, .semibold))
                    .foregroundStyle(theme.accent)
                    .frame(minHeight: 44, alignment: .top)
            }
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 14)
            Rectangle().fill(theme.line).frame(height: 1)
            ScrollViewReader { scroll in
            ScrollView {
                Group {
                    switch shown {
                    case .fetching:
                        // Lines where its words will be, as a linked page that is on its way has.
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach([0.45, 1, 0.92, 0.78, 0.96, 0.6], id: \.self) { part in
                                Capsule().fill(theme.line).frame(height: 10).containerRelativeFrame(.horizontal) { width, _ in width * part * 0.85 }
                            }
                        }
                        .phaseAnimator([1.0, 0.5]) { lines, dim in lines.opacity(dim) } animation: { _ in .easeInOut(duration: 0.9) }
                        .accessibilityElement()
                        .accessibilityLabel("Fetching the page")
                    case .page(let page):
                        // The page's words, not an item's: nothing in them can be highlighted.
                        let text = page.page.blocks.map(\.block)
                        let of = WorthOf.page(url.absoluteString)
                        VStack(alignment: .leading, spacing: 16) {
                            WorthView(of: of, marked: $marked, settings: false) { go(to: $0, in: scroll) }
                            Blocks(
                                blocks: text,
                                marks: marksFor(parts: [text], highlights: [], found: []).with(marked ? reader.worths[of] : nil, chosen: why)[0],
                                actions: TextActions(why: { why = $0 })
                            )
                        }
                    case .none(let why):
                        StatusLine(text: why, bad: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .sheet(isPresented: Binding { why != nil } set: { if !$0 { why = nil } }) {
                ReasonSheet(marks: reader.worths[.page(url.absoluteString)]?.marks ?? [], chosen: $why, marked: $marked)
            }
            .onChange(of: why) { if let why { go(to: why, in: scroll) } }
            .contentMargins(.bottom, why == nil ? 0 : ReasonSheet.height, for: .scrollContent)
            }
            if let came { StatusLine(text: came.says, bad: came.bad).padding(.horizontal, 20).padding(.bottom, 8) }
            // The bar an open item has, cut to what can be done with a link.
            HStack(spacing: 0) {
                tool("Open", "safari") {
                    UIApplication.shared.open(url)
                    dismiss()
                }
                if case .none = shown {} else {
                    tool(saved ? "Saved" : "Save", saved ? "bookmark.fill" : "bookmark") { keep(saved: true) }
                        .accessibilityIdentifier("preview-save")
                    tool("Later", later ? "clock.fill" : "clock") { keep(saved: false) }
                        .accessibilityLabel(later ? "In Read later" : "Read later")
                        .accessibilityIdentifier("preview-later")
                }
            }
            .buttonStyle(TapOnly())
            .foregroundStyle(theme.accent)
            .padding(.horizontal, 8)
            .frame(minHeight: 56)
            .background(theme.card, in: .capsule)
            .padding(.horizontal, 36)
            .padding(.bottom, 8)
        }
    }

    private func go(to n: Int, in scroll: ScrollViewProxy) {
        guard let marks = reader.worths[.page(url.absoluteString)]?.marks, marks.indices.contains(n) else { return }
        withAnimation { scroll.scrollTo(UnitPlace(reply: nil, unit: marks[n].unit), anchor: .center) }
    }

    private func tool(_ name: String, _ picture: String, _ pressed: @escaping () -> Void) -> some View {
        Button(action: pressed) {
            Label(name, systemImage: picture).labelStyle(Stacked()).frame(maxWidth: .infinity, minHeight: 48).contentShape(.rect)
        }
    }

    private func look() {
        shown = .fetching
        Task {
            do {
                // Nothing comes back when the session is over: the sign-in screen takes its place.
                if let page = try await reader.preview(url.absoluteString) { shown = .page(page) }
            } catch {
                shown = .none(reason(error))
            }
        }
    }

    private func keep(saved: Bool) {
        // From the preview the page stays in view, and the bar says what was kept.
        let looking = shown != nil
        working = !looking
        came = nil
        Task {
            do {
                try await reader.savePage(url.absoluteString, saved: saved)
                working = false
                if looking {
                    if saved { self.saved = true } else { later = true }
                    return
                }
                came = (saved ? "Saved" : "Added to Read later", false)
                try? await Task.sleep(for: .seconds(1.2))
                dismiss()
            } catch {
                working = false
                came = (reason(error), true)
            }
        }
    }
}
