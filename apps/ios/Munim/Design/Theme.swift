import SwiftUI

/// A colour as the design states it: lightness, chroma and hue in OKLCH. The values are the
/// ones in the web app's token block (apps/web/src/styles.css), so the two cannot drift apart
/// by a conversion done by hand.
struct Oklch: Hashable {
    var l: Double
    var c: Double
    var h: Double

    init(_ l: Double, _ c: Double, _ h: Double) {
        self.l = l
        self.c = c
        self.h = h
    }

    /// What CSS `color-mix(in oklab, self share, other)` gives.
    func mixed(_ share: Double, into other: Oklch) -> Oklch {
        func part(_ one: Oklch, _ of: (Double) -> Double) -> Double { one.c * of(one.h * .pi / 180) }
        let a = part(other, cos) + (part(self, cos) - part(other, cos)) * share
        let b = part(other, sin) + (part(self, sin) - part(other, sin)) * share
        return Oklch(other.l + (l - other.l) * share, hypot(a, b), atan2(b, a) * 180 / .pi)
    }

    /// Red, green and blue before gamma, by Björn Ottosson's OKLab matrices.
    var linear: (r: Double, g: Double, b: Double) {
        let a = c * cos(h * .pi / 180)
        let b = c * sin(h * .pi / 180)
        let long = pow(l + 0.3963377774 * a + 0.2158037573 * b, 3)
        let medium = pow(l - 0.1055613458 * a - 0.0638541728 * b, 3)
        let short = pow(l - 0.0894841775 * a - 1.2914855480 * b, 3)
        return (
            4.0767416621 * long - 3.3077115913 * medium + 0.2309699292 * short,
            -1.2684380046 * long + 2.6097574011 * medium - 0.3413193965 * short,
            -0.0041960863 * long - 0.7034186147 * medium + 1.7076147010 * short
        )
    }

    var color: Color {
        let (r, g, b) = linear
        return Color(.sRGBLinear, red: r, green: g, blue: b)
    }
}

/// The five accents of the design. The owner picks one.
enum Accent: String, CaseIterable, Identifiable {
    case amber, blue, green, coral, gray

    var id: String { rawValue }
    var name: String { rawValue.capitalized }

    var dark: Oklch {
        switch self {
        case .amber: Oklch(0.82, 0.13, 75)
        case .blue: Oklch(0.76, 0.12, 250)
        case .green: Oklch(0.82, 0.13, 155)
        case .coral: Oklch(0.76, 0.13, 25)
        case .gray: Oklch(0.9, 0.008, 255)
        }
    }

    /// On a light ground the accent keeps its hue and chroma and drops to a lightness that holds contrast.
    func tone(light: Bool) -> Oklch { light ? Oklch(0.45, dark.c, dark.h) : dark }
}

/// How much room a row is given, as the web app's three densities.
enum Density: String, CaseIterable, Identifiable {
    case compact, comfortable, roomy

    var id: String { rawValue }
    var name: String { rawValue.capitalized }

    var rowPadding: CGFloat {
        switch self {
        case .compact: 7
        case .comfortable: 12
        case .roomy: 17
        }
    }
}

/// Every colour a screen may use. Nothing else is written into a view.
struct Theme {
    let light: Bool
    let bg, panel, card, line, ink, mute, dim: Color
    /// The owner's accent, and the colour of what is written on it.
    let accent, onAccent: Color
    /// Links to sources and who wrote a reply; what removes or warns; YouTube; what is well.
    let a2, a3, a4, ok: Color
    /// AI's own colour, whatever the accent (owner's choice): the ground under what a model
    /// wrote, and the fill and edge of what sends something to one.
    let ai, aiFill, aiChip, aiLine: Color
    /// A highlight, and a word a search found.
    let mark, found: Color
    /// A highlight's four colours, each what it is called whatever the accent (`tone`).
    let amber: Color
    /// Under words that lie on a picture, and the time in a sitting that nothing fills.
    let scrim, spare: Color
    let rowPadding: CGFloat

    /// The line between a list's rows. iOS keeps a separator's colour when the theme is changed
    /// (found 2026-12-06: the dark theme's lines in the light one), so this one follows the
    /// system's light or dark itself, which the app sets from the owner's choice.
    static let rule = Color(uiColor: UIColor { $0.userInterfaceStyle == .light ? UIColor(Theme(light: true).line) : UIColor(Theme().line) })

    /// `ground` is the page of an open book, which may have colours of its own: the web's
    /// `[data-ground]`.
    init(light chosenLight: Bool = false, accent: Accent = .amber, density: Density = .comfortable, ground page: BookLook.Ground = .app) {
        let light = page == .paper || (page == .app && chosenLight)
        func gray(_ dark: Double, _ lit: Double) -> Oklch { Oklch(light ? lit : dark, 0.008, 255) }
        func tone(_ dark: Double, _ chroma: Double, _ hue: Double) -> Oklch { Oklch(light ? 0.45 : dark, chroma, hue) }
        let ground = [.paper: Oklch(0.95, 0.022, 85), .black: Oklch(0, 0, 0)][page] ?? gray(0.16, 0.975)
        let raised = [.paper: Oklch(0.9, 0.026, 85), .black: Oklch(0.19, 0, 0)][page] ?? gray(0.225, 0.925)
        let sheet = [.paper: Oklch(0.93, 0.024, 85), .black: Oklch(0.14, 0, 0)][page] ?? gray(0.185, 0.955)
        let model = light ? Oklch(0.43, 0.065, 205) : Oklch(0.77, 0.065, 200)
        let chosen = accent.tone(light: light)

        self.light = light
        bg = ground.color
        panel = sheet.color
        card = raised.color
        switch page {
        case .app:
            line = gray(0.285, 0.87).color
            ink = gray(0.93, 0.2).color
            mute = gray(0.71, 0.46).color
            dim = gray(0.54, 0.6).color
        case .paper:
            line = Oklch(0.84, 0.028, 85).color
            ink = Oklch(0.26, 0.02, 60).color
            mute = Oklch(0.43, 0.02, 60).color
            dim = Oklch(0.58, 0.02, 60).color
        case .black:
            line = Oklch(0.27, 0, 0).color
            ink = Oklch(0.83, 0, 0).color
            mute = Oklch(0.68, 0, 0).color
            dim = Oklch(0.54, 0, 0).color
        }
        self.accent = chosen.color
        onAccent = ground.color
        a2 = tone(0.78, 0.09, 240).color
        a3 = tone(0.76, 0.1, 20).color
        a4 = tone(0.78, 0.1, 305).color
        ok = tone(0.8, 0.1, 155).color
        ai = model.color
        aiFill = model.mixed(0.09, into: sheet).color
        aiChip = model.mixed(0.18, into: sheet).color
        aiLine = model.color.opacity(0.45)
        amber = tone(0.82, 0.13, 75).color
        mark = amber.opacity(0.22)
        found = tone(0.78, 0.09, 240).color.opacity(0.28)
        scrim = (light ? Oklch(0.99, 0.008, 255) : Oklch(0.1, 0.008, 255)).color.opacity(light ? 0.86 : 0.82)
        spare = chosen.mixed(0.2, into: ground).color
        rowPadding = density.rowPadding
    }
}

extension EnvironmentValues {
    @Entry var theme = Theme()
    /// How an open item's text is set. As designed everywhere but in an open item, which is
    /// given the owner's choices.
    @Entry var textLook = TextLook()
}

/// How an open item's text is set, which is the owner's to choose (2026-12-06, as on the web):
/// its font, its size, its line spacing and its width. It reaches an item's own text and its
/// replies and nothing else. `sans` and `normal` are the design's own.
struct TextLook: Equatable {
    enum Face: String, CaseIterable, Identifiable {
        case sans, serif, system
        var id: Self { self }
        var name: String { rawValue.capitalized }
    }

    /// Times the designed sizes, on top of the text size set in iOS.
    enum Size: String, CaseIterable, Identifiable {
        case small, normal, large, larger, largest
        var id: Self { self }
        var name: String { rawValue.capitalized }
        var scale: CGFloat { [.small: 0.9, .normal: 1, .large: 1.1, .larger: 1.2, .largest: 4 / 3][self] ?? 1 }
    }

    /// Added to the room between lines, as a part of the text's size.
    enum Spacing: String, CaseIterable, Identifiable {
        case tight, normal, loose
        var id: Self { self }
        var name: String { rawValue.capitalized }
        var lead: CGFloat { [.tight: -0.14, .normal: 0, .loose: 0.2][self] ?? 0 }
    }

    /// On a phone the width of the text is the margin at either side of it: this is added to it.
    enum Width: String, CaseIterable, Identifiable {
        case narrow, normal, wide
        var id: Self { self }
        var name: String { rawValue.capitalized }
        var margin: CGFloat { [.narrow: 16, .normal: 0, .wide: -10][self] ?? 0 }
        /// On an iPad it is a column's own width.
        var column: CGFloat { [.narrow: 560, .normal: 660, .wide: 780][self] ?? 660 }
    }

    var face = Face.sans
    var size = Size.normal
    var spacing = Spacing.normal
    var width = Width.normal
}

/// How a book's text is set, apart from an article's: a novel is read in another way. The web's
/// choices (`reader/book.ts`), kept on this device.
struct BookLook: Equatable {
    enum Layout: String, CaseIterable, Identifiable { case pages, scrolling; var id: Self { self } }
    /// The page's own ground, for whoever does not want the app's. For books only.
    enum Ground: String, CaseIterable, Identifiable {
        case app, paper, black
        var id: Self { self }
        var name: String { self == .app ? "As the app" : rawValue.capitalized }
    }

    var layout = Layout.pages
    var face = TextLook.Face.serif
    var size = TextLook.Size.normal
    var spacing = TextLook.Spacing.normal
    var width = TextLook.Width.normal
    var ground = Ground.app

    /// The room at either side of a page on a phone.
    var margin: CGFloat { [.narrow: 40, .normal: 26, .wide: 16][width] ?? 26 }
    /// The widest a column is on an iPad.
    var column: CGFloat { ([.narrow: 440, .normal: 520, .wide: 620][width] ?? 520) * max(1, size.scale * 0.95) }
}

/// How much of what a hand drew is put in order. The drawing itself is kept as it was: this is
/// only how it is shown.
enum Tidying: String, CaseIterable {
    case off = "Off", light = "Light", medium = "Medium", strong = "Strong"
    /// For writing alone: the words read from it, in a tidy hand's typeface.
    case neat = "Neat hand"

    static let marks: [Tidying] = [.off, .light, .medium, .strong]

    var amount: Double {
        switch self {
        case .off: 0
        case .light: 0.35
        case .medium: 0.65
        case .strong, .neat: 1
        }
    }
}

/// How the Pencil works and how what it made looks, on an iPad.
struct PencilLook: Equatable {
    enum Tool: String { case pen, highlighter, eraser }
    var tool = Tool.pen
    /// The one before, which a double tap can go back to.
    var before = Tool.eraser
    /// How much marks are tidied, and notes written from now on: each note keeps its own.
    var marks = Tidying.off
    var hand = Tidying.off
    /// Handwritten notes as writing, or as the words read from it.
    var writing = true
    /// Whether a finger draws as well.
    var finger = false
}

/// How the owner wants Munim to look. Kept on this iPhone: it depends on the screen in front of them.
@MainActor @Observable final class Look {
    var light: Bool { didSet { UserDefaults.standard.set(light, forKey: "munim.light") } }
    var accent: Accent { didSet { UserDefaults.standard.set(accent.rawValue, forKey: "munim.accent") } }
    var density: Density { didSet { UserDefaults.standard.set(density.rawValue, forKey: "munim.density") } }
    var text: TextLook {
        didSet {
            let kept = UserDefaults.standard
            kept.set(text.face.rawValue, forKey: "munim.text.face")
            kept.set(text.size.rawValue, forKey: "munim.text.size")
            kept.set(text.spacing.rawValue, forKey: "munim.text.spacing")
            kept.set(text.width.rawValue, forKey: "munim.text.width")
        }
    }

    /// How a book's pages are set.
    var book: BookLook {
        didSet {
            let kept = UserDefaults.standard
            kept.set(book.layout.rawValue, forKey: "munim.book.layout")
            kept.set(book.face.rawValue, forKey: "munim.book.face")
            kept.set(book.size.rawValue, forKey: "munim.book.size")
            kept.set(book.spacing.rawValue, forKey: "munim.book.spacing")
            kept.set(book.width.rawValue, forKey: "munim.book.width")
            kept.set(book.ground.rawValue, forKey: "munim.book.ground")
        }
    }

    var pencil: PencilLook {
        didSet {
            if pencil.tool != oldValue.tool { pencil.before = oldValue.tool }
            let kept = UserDefaults.standard
            kept.set(pencil.marks.rawValue, forKey: "munim.pencil.marks")
            kept.set(pencil.hand.rawValue, forKey: "munim.pencil.hand")
            kept.set(!pencil.writing, forKey: "munim.pencil.words")
            kept.set(pencil.finger, forKey: "munim.pencil.finger")
        }
    }

    init(_ kept: UserDefaults = .standard) {
        func said(_ name: String) -> String { kept.string(forKey: "munim.book.\(name)") ?? "" }
        book = BookLook(
            layout: .init(rawValue: said("layout")) ?? .pages, face: .init(rawValue: said("face")) ?? .serif,
            size: .init(rawValue: said("size")) ?? .normal, spacing: .init(rawValue: said("spacing")) ?? .normal,
            width: .init(rawValue: said("width")) ?? .normal, ground: .init(rawValue: said("ground")) ?? .app
        )
        pencil = PencilLook(
            marks: Tidying(rawValue: kept.string(forKey: "munim.pencil.marks") ?? "") ?? .off, hand: Tidying(rawValue: kept.string(forKey: "munim.pencil.hand") ?? "") ?? .off,
            writing: !kept.bool(forKey: "munim.pencil.words"), finger: kept.bool(forKey: "munim.pencil.finger")
        )
        light = kept.bool(forKey: "munim.light")
        accent = Accent(rawValue: kept.string(forKey: "munim.accent") ?? "") ?? .amber
        density = Density(rawValue: kept.string(forKey: "munim.density") ?? "") ?? .comfortable
        // Anything missing or not a choice is the design's own.
        text = TextLook(
            face: .init(rawValue: kept.string(forKey: "munim.text.face") ?? "") ?? .sans,
            size: .init(rawValue: kept.string(forKey: "munim.text.size") ?? "") ?? .normal,
            spacing: .init(rawValue: kept.string(forKey: "munim.text.spacing") ?? "") ?? .normal,
            width: .init(rawValue: kept.string(forKey: "munim.text.width") ?? "") ?? .normal
        )
    }

    var theme: Theme { Theme(light: light, accent: accent, density: density) }
    /// What an open book is drawn in.
    var page: Theme { Theme(light: light, accent: accent, density: density, ground: book.ground) }
}

extension Font {
    /// IBM Plex Sans, which grows with the text size chosen in iOS.
    static func sans(_ size: CGFloat, _ weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom("IBM Plex Sans", size: size, relativeTo: style).weight(weight)
    }

    /// Dates, counts and small labels: the same typeface as everything else, with figures of
    /// one width so that they line up (owner's decision, 2026-12-06: one typeface, two weights).
    static func meta(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom("IBM Plex Sans", size: size, relativeTo: .caption).weight(weight).monospacedDigit()
    }

    /// IBM Plex Mono, for what is code: the boxes a sign-in code is typed into.
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom("IBM Plex Mono", size: size, relativeTo: .caption).weight(weight)
    }
}

/// The colours a highlight can have, by the names the server knows them by (owner's choice,
/// 2026-12-27). The next is made in the one last picked on this device.
enum Tint: String, CaseIterable, Identifiable {
    case amber, blue, red, violet

    var id: Self { self }
    var name: String { rawValue.capitalized }

    static var now: Tint {
        get { Tint(rawValue: UserDefaults.standard.string(forKey: "munim.colour") ?? "") ?? .amber }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "munim.colour") }
    }

    func tone(_ theme: Theme) -> Color {
        switch self {
        case .amber: theme.amber
        case .blue: theme.a2
        case .red: theme.a3
        case .violet: theme.a4
        }
    }

    /// What lies under the words.
    func mark(_ theme: Theme) -> Color { tone(theme).opacity(self == .amber ? 0.22 : 0.26) }
}

/// The four colours to pick from. Where none is a choice, the one picked takes itself off.
struct TintDots: View {
    @Environment(\.theme) private var theme
    let on: Tint?
    let pick: (Tint) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Tint.allCases) { tint in
                Button { pick(tint) } label: {
                    Circle().fill(tint.tone(theme)).frame(width: 24, height: 24)
                        .padding(4)
                        .overlay { if on == tint { Circle().strokeBorder(theme.ink, lineWidth: 2) } }
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tint.name)
                .accessibilityAddTraits(on == tint ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Colour")
    }
}
