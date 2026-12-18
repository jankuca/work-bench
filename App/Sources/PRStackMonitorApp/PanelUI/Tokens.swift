import SwiftUI
import PRStackCore

/// Every colour and every measurement the panel draws with, in one place.
///
/// Light values are literal from `design/Tray App.dc.html`, iteration 2a. Dark values are
/// derived: the same hue and the same *relationship* between chip, dot and tint, re-anchored
/// on a dark field. They are not inversions — inverting `#FBE9E8` gives a saturated red
/// panel background, where the design's intent is a tint you notice without reading.
///
/// Nothing here decides *which* token a row gets. That is ``StatusTone`` and it lives in
/// PRStackCore, where it can be tested off-device (IMPLEMENTATION_PLAN §5).
enum Tokens {
    // MARK: - Palette

    /// One colour in both appearances. Resolved through `NSColor` rather than SwiftUI's
    /// `Color(light:dark:)` (which does not exist on macOS 14) so a single value follows
    /// the effective appearance of whatever view it is used in.
    struct Adaptive {
        /// Resolved once, at token definition, rather than on every body evaluation: the
        /// dynamic `NSColor` does the appearance lookup itself, so building a fresh one
        /// per row per redraw buys nothing.
        let color: Color

        private let light: NSColor
        private let dark: NSColor

        init(light: NSColor, dark: NSColor) {
            self.light = light
            self.dark = dark
            color = Color(nsColor: NSColor(name: nil) { $0.isDark ? dark : light })
        }

        /// The same colour, mixed toward white in each appearance.
        ///
        /// Derived rather than written out as its own hex pair so a lighter token can never
        /// drift off the hue it is meant to be a lighter version of.
        ///
        /// Lighter is not the same as quieter, and only one of those is symmetric across
        /// the appearances: white is *away* from a dark field. To soften a colour rather
        /// than lift it, use ``faded(into:light:dark:)``.
        func lightened(light lightAmount: Double, dark darkAmount: Double) -> Adaptive {
            let white = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
            return Adaptive(
                light: blend(light, white, lightAmount),
                dark: blend(dark, white, darkAmount)
            )
        }

        /// The same colour, mixed toward `surface` in each appearance.
        ///
        /// This is the one that means "less visible": each appearance moves toward its own
        /// background, so the token loses contrast in both rather than gaining it in one.
        /// Passing ``Tokens/field`` is the usual case — the surface a row sits on.
        func faded(into surface: Adaptive, light lightAmount: Double, dark darkAmount: Double) -> Adaptive {
            Adaptive(
                light: blend(light, surface.light, lightAmount),
                dark: blend(dark, surface.dark, darkAmount)
            )
        }
    }

    // Surfaces
    static let field = Adaptive(light: hex(0xF5F5F6), dark: hex(0x1C1C1E))
    static let chrome = Adaptive(light: hex(0xF0F0F1), dark: hex(0x232326))
    static let separator = Adaptive(light: black(0.06), dark: white(0.09))
    /// The hovered row's lift. Deliberately a *raise*, not a tint: an attention row must
    /// still read as an attention row while the pointer is on it (§5).
    static let rowHover = Adaptive(light: black(0.04), dark: white(0.06))

    // Text
    static let textPrimary = Adaptive(light: hex(0x1D1D1F), dark: hex(0xF2F2F4))
    static let textSecondary = Adaptive(light: hex(0x57606A), dark: hex(0xA8AEB8))
    static let textTertiary = Adaptive(light: hex(0x8A8F98), dark: hex(0x82868F))
    static let sectionHeading = Adaptive(light: hex(0x3C4149), dark: hex(0xC9CDD4))
    static let sectionCount = Adaptive(light: hex(0xA2A6AE), dark: hex(0x71757D))

    // Status
    static let danger = Adaptive(light: hex(0xCF222E), dark: hex(0xFF6B6B))
    static let dangerChip = Adaptive(light: hex(0xFFD5D1), dark: hex(0x5B2220))
    static let dangerTint = Adaptive(light: hex(0xFBE9E8), dark: hex(0x33201F))

    static let success = Adaptive(light: hex(0x1A7F37), dark: hex(0x4CC46A))
    static let successChip = Adaptive(light: hex(0xBCECC9), dark: hex(0x184024))

    static let mergedPurple = Adaptive(light: hex(0x8250DF), dark: hex(0xB18BF5))
    static let mergedChip = Adaptive(light: hex(0xE6D4FA), dark: hex(0x352247))

    static let amber = Adaptive(light: hex(0x9A6700), dark: hex(0xE3A72F))
    static let amberChip = Adaptive(light: hex(0xFFF8C5), dark: hex(0x3D3113))
    static let amberText = Adaptive(light: hex(0x7A5200), dark: hex(0xF0C463))

    /// Indigo. Unread dot, Linear links, `Clear all`.
    static let accent = Adaptive(light: hex(0x5E6AD2), dark: hex(0x8B95E8))
    static let accentChip = Adaptive(light: hex(0xECECF8), dark: hex(0x262A45))

    // Solid buttons
    //
    // A fill and a text colour move opposite ways when the field goes dark: text lifts to
    // stay legible *on* the field, a fill has to stay a surface a label can sit *on*. The
    // two agree in light appearance, which is why the connect buttons could borrow the
    // text tokens at first and only came apart in dark — `textPrimary` lifted to near-white
    // under a white label, and `accent` lifted past what a white label can hold (2.8:1).

    /// The neutral solid — `Connect GitHub`. #1D1D1F is the design's button; its dark
    /// counterpart is the inverse of the field, not the same hex.
    static let solidNeutral = Adaptive(light: hex(0x1D1D1F), dark: hex(0xE9E9EC))
    /// The label on ``solidNeutral``, which is the field the button inverts.
    static let solidNeutralLabel = Adaptive(light: hex(0xFFFFFF), dark: hex(0x1C1C1E))
    /// The indigo solid — `Connect Linear`. Deeper than ``accent`` in dark appearance so
    /// the white label keeps the contrast it has in light (4.4:1 → 6.2:1).
    static let solidAccent = Adaptive(light: hex(0x5E6AD2), dark: hex(0x4C57B8))

    /// The ring a reviewer avatar wears, one step lighter than the status colour itself.
    ///
    /// Lighter than ``foreground`` on purpose: the ring is a solid 2 pt band around an
    /// 18 pt circle, so at full status strength it reads as a second chip competing with
    /// the real one. Lifted toward the field it stays legible as state without shouting.
    static let dangerRing = danger.lightened(light: 0.36, dark: 0.24)
    static let successRing = success.lightened(light: 0.36, dark: 0.24)
    static let mergedRing = mergedPurple.lightened(light: 0.36, dark: 0.24)
    static let amberRing = amber.lightened(light: 0.36, dark: 0.24)
    static let accentRing = accent.lightened(light: 0.36, dark: 0.24)

    /// Faded toward the field rather than lifted toward white, and much further than the
    /// coloured rings move at all.
    ///
    /// Neutral is the ring on a reviewer who has said nothing — commented, or asked and
    /// still thinking. It is the only ring carrying no verdict, so it is the only one that
    /// should recede instead of register, and receding is a different operation from
    /// lightening: white softens a ring on the light field and *sharpens* the same ring on
    /// the dark one. Moving each appearance toward its own background is what costs
    /// contrast in both.
    static let neutralRing = textTertiary.faded(into: field, light: 0.62, dark: 0.62)

    static let neutralChip = Adaptive(light: hex(0xE0E1E5), dark: hex(0x35353A))
    static let emptySegment = Adaptive(light: hex(0xE4E4E7), dark: hex(0x38383D))

    /// The sleeve that wraps the chips of one stack run.
    ///
    /// A translucent neutral rather than a flat hex, which is what lets one token sit on
    /// three different backgrounds. An attention row is tinted, a hovered row is lifted,
    /// and an opaque grey would cut a dead stripe across both — the run has to read as
    /// grouped without costing the tint the row earned by needing attention.
    static let stackSleeve = Adaptive(light: black(0.055), dark: white(0.075))

    // MARK: - Tone resolution

    /// The status colour: the dot inside the chip, and the phrase on the meta line.
    static func foreground(_ tone: StatusTone) -> Color {
        switch tone {
        case .neutral: return textTertiary.color
        case .danger: return danger.color
        case .success: return success.color
        case .merged: return mergedPurple.color
        case .inFlight: return amber.color
        case .accent: return accent.color
        }
    }

    /// The ring around a reviewer avatar.
    static func avatarRing(_ tone: StatusTone) -> Color {
        switch tone {
        case .neutral: return neutralRing.color
        case .danger: return dangerRing.color
        case .success: return successRing.color
        case .merged: return mergedRing.color
        case .inFlight: return amberRing.color
        case .accent: return accentRing.color
        }
    }

    /// The chip behind the dot.
    static func chip(_ tone: StatusTone) -> Color {
        switch tone {
        case .neutral: return neutralChip.color
        case .danger: return dangerChip.color
        case .success: return successChip.color
        case .merged: return mergedChip.color
        case .inFlight: return amberChip.color
        case .accent: return accentChip.color
        }
    }

    /// The row background behind an attention row.
    ///
    /// Only `danger` has one, and only `danger` needs one: attention is exactly the three
    /// red statuses (§2), so any other tone reaching here would be a row tinted for a
    /// reason the panel does not have.
    static func rowTint(_ tone: StatusTone) -> Color {
        tone == .danger ? dangerTint.color : Color.clear
    }

    // MARK: - Geometry

    /// 440 pt content width, height to content up to 800 pt, then scrolls (§5).
    enum Panel {
        static let width: CGFloat = 440
        static let maxHeight: CGFloat = 800
        /// Enough for the header, the footer and a message between them.
        static let minBodyHeight: CGFloat = 96
        static let cornerRadius: CGFloat = 10
    }

    enum Row {
        /// `padding: 6 10 6 8`, `margin: 0 6`, `radius: 7`, `gap: 9`.
        static let paddingTop: CGFloat = 6
        static let paddingTrailing: CGFloat = 10
        static let paddingBottom: CGFloat = 6
        static let paddingLeading: CGFloat = 8
        static let horizontalMargin: CGFloat = 6
        static let cornerRadius: CGFloat = 7
        static let gap: CGFloat = 9
        /// Always reserved, so a row never shifts when it is marked read.
        static let unreadGutter: CGFloat = 5
        static let unreadDot: CGFloat = 5
        static let chip: CGFloat = 16
        static let chipRadius: CGFloat = 5
        static let chipDot: CGFloat = 6
        static let chipHalo: CGFloat = 3
        static let titleSize: CGFloat = 12.5
        static let metaSize: CGFloat = 11
        static let metaGap: CGFloat = 7
        /// What separates the `+N` affix from the identifier it counts — a third of a
        /// `metaGap`. At the full gap the two read as two tokens, and the affix is not one:
        /// it is a suffix on the identifier, the way `+2` is on `BIL-312`.
        static let metaAffixGap: CGFloat = 2.5
        static let stackGap: CGFloat = 2
        static let avatar: CGFloat = 18
        static let avatarOverlap: CGFloat = -2
        static let avatarRing: CGFloat = 3
        /// Pinned reviewers: solid 18 pt status circles, 3 pt apart, each with a 12 pt
        /// initials badge pushed 6 pt past its bottom-right edge. The badge overhangs into
        /// the gap and onto the next circle's empty lower-left, which its halo keeps apart.
        static let pinnedSpacing: CGFloat = 3
        static let pinnedBadge: CGFloat = 12
        static let pinnedBadgeOverhang: CGFloat = 6
        static let pinnedBadgeHalo: CGFloat = 1.5
        /// One stroke weight for the check, the dash and the cross, so no state looks
        /// heavier than another.
        static let pinnedGlyphStroke: CGFloat = 1.7
        /// The hairline between the pinned reviewers and everyone else, measured between
        /// the circles themselves, badges ignored: 8 pt from the last pinned circle's edge
        /// and 4 pt from the next avatar's ring, which reaches `avatarRing - 1` past its
        /// frame. Lopsided on purpose — the badges hang into the left gap, so it needs the
        /// extra room to look even.
        static let pinnedSeparatorHeight: CGFloat = 12
        static let pinnedSeparatorLeadingGap: CGFloat = 8
        static let pinnedSeparatorTrailingGap: CGFloat = 4
        static let pinnedSeparatorLeading: CGFloat = pinnedSeparatorLeadingGap - gap
        static let pinnedSeparatorTrailing: CGFloat = pinnedSeparatorTrailingGap + (avatarRing - 1) - gap
        static let segmentWidth: CGFloat = 9
        static let segmentHeight: CGFloat = 3
        static let segmentGap: CGFloat = 2
        static let segmentRadius: CGFloat = 2
        /// A snoozed row's content, gutter to track. Lighter rather than hidden: the row
        /// is still there and still clickable, it just stops competing with the rows that
        /// are asking for something.
        static let snoozedOpacity: Double = 0.5
    }

    enum Stack {
        /// How far the sleeve reaches past the chip on every side: 4 pt around a 16 pt
        /// chip is a 24 pt sleeve, narrow enough to stay inside the 9 pt gaps it overhangs
        /// into and wide enough that the chip never touches the rounded cap.
        static let inset: CGFloat = 4
        /// Rounded, not a capsule. At half the 24 pt width the ends would read as two
        /// circles with a bar between them; at 8 the sleeve keeps flat sides, which is
        /// what makes a run of five look like one object rather than five.
        static let capRadius: CGFloat = 8
    }

    enum Section {
        static let headingSize: CGFloat = 11.5
        static let headingWeight: Font.Weight = .semibold
        static let countSize: CGFloat = 11
        static let topPadding: CGFloat = 16
        /// The first heading sits closer to the header than the rest do to each other.
        static let firstTopPadding: CGFloat = 14
        static let bottomPadding: CGFloat = 6
        static let horizontalPadding: CGFloat = 12
        /// The fold chevron's point size, shown after the count while it is hovered.
        static let chevronSize: CGFloat = 8
        /// A folded section's status counts: the row chip at 12 pt rather than 16, with a
        /// 5 pt dot rather than 6, and the entries 9 pt apart — the row's own gap.
        static let overviewChip: CGFloat = 12
        static let overviewDot: CGFloat = 5
        static let overviewChipRadius: CGFloat = 4
        static let overviewGap: CGFloat = 9
    }

    /// A milestone inside a split project section. The first one follows the section
    /// heading directly, whose own bottom padding already separates the two.
    enum Subsection {
        static let headingSize: CGFloat = 11
        static let headingWeight: Font.Weight = .medium
        static let countSize: CGFloat = 10.5
        static let topPadding: CGFloat = 10
        static let firstTopPadding: CGFloat = 0
        static let bottomPadding: CGFloat = 4
        static let horizontalPadding: CGFloat = 12
        /// One step down from ``Section`` throughout, like the heading itself.
        static let chevronSize: CGFloat = 7
        static let overviewChip: CGFloat = 10
        static let overviewDot: CGFloat = 4
        static let overviewChipRadius: CGFloat = 3
        static let overviewGap: CGFloat = 8
    }

    // MARK: - Typography

    /// No monospaced type anywhere, and tabular figures everywhere a numeral runs
    /// (PRD §11). `.monospacedDigit` on the system font gives even columns without a
    /// monospaced face.
    static func text(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight).monospacedDigit()
    }

    /// 2a runs 500 → 560 across the three tiers. AppKit exposes named weights, so these
    /// are the nearest three that stay visually distinct at 12.5 pt.
    static func titleWeight(_ emphasis: TitleEmphasis) -> Font.Weight {
        switch emphasis {
        case .dim: return .regular
        case .normal: return .medium
        case .strong: return .semibold
        }
    }

    static func titleColor(_ emphasis: TitleEmphasis) -> Color {
        emphasis == .dim ? textSecondary.color : textPrimary.color
    }

    // MARK: - Hex

    private static func hex(_ value: UInt32) -> NSColor {
        NSColor(
            srgbRed: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255,
            alpha: 1
        )
    }

    private static func black(_ alpha: Double) -> NSColor {
        NSColor(srgbRed: 0, green: 0, blue: 0, alpha: alpha)
    }

    private static func white(_ alpha: Double) -> NSColor {
        NSColor(srgbRed: 1, green: 1, blue: 1, alpha: alpha)
    }
}

/// Moves `color` `amount` of the way to `target`, in sRGB.
///
/// Component-wise rather than an HSB interpolation: the status colours are already at or
/// near full brightness in dark appearance, so only losing saturation changes them, and a
/// hue-space walk between two greys of different lightness has no hue to walk along.
private func blend(_ color: NSColor, _ target: NSColor, _ amount: Double) -> NSColor {
    let base = color.usingColorSpace(.sRGB) ?? color
    let onto = target.usingColorSpace(.sRGB) ?? target
    func mix(_ from: CGFloat, _ to: CGFloat) -> CGFloat { from + (to - from) * CGFloat(amount) }
    return NSColor(
        srgbRed: mix(base.redComponent, onto.redComponent),
        green: mix(base.greenComponent, onto.greenComponent),
        blue: mix(base.blueComponent, onto.blueComponent),
        alpha: base.alphaComponent
    )
}

private extension NSAppearance {
    var isDark: Bool {
        bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }
}
