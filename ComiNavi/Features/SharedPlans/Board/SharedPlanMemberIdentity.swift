import Foundation

/// An sRGB colour as 0xRRGGBB, with the WCAG 2 arithmetic the design's
/// contrast rules are written in.
struct SharedPlanRGB: Equatable, Hashable, Sendable {
    let hex: UInt32

    init(_ hex: UInt32) { self.hex = hex }

    var red: Double { Double((hex >> 16) & 0xFF) / 255 }
    var green: Double { Double((hex >> 8) & 0xFF) / 255 }
    var blue: Double { Double(hex & 0xFF) / 255 }

    static let white = SharedPlanRGB(0xFFFFFF)
    /// The label on every lime fill.
    static let nearBlack = SharedPlanRGB(0x141414)
    /// `AccentFill`.
    static let lime = SharedPlanRGB(0xA3D21B)
    /// The app tint, and the accent text colour in light mode.
    static let olive = SharedPlanRGB(0x4F6B00)
    /// The decision glyph.
    static let decisionOrange = SharedPlanRGB(0xB45309)
    /// The dark-mode grouped cell background.
    static let darkCell = SharedPlanRGB(0x1C1C1E)
    /// A primary capsule that is off: a grey fill and a grey label that
    /// still reads, so it neither looks tappable nor disappears (§5).
    static let disabledFillLight = SharedPlanRGB(0xE3E3E8)
    static let disabledLabelLight = SharedPlanRGB(0x5E5E63)
    static let disabledFillDark = SharedPlanRGB(0x2C2C2E)
    static let disabledLabelDark = SharedPlanRGB(0xA1A1A6)

    /// WCAG relative luminance.
    var luminance: Double {
        func channel(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(red) + 0.7152 * channel(green) + 0.0722 * channel(blue)
    }

    /// WCAG contrast ratio, from 1 to 21.
    func contrast(with other: SharedPlanRGB) -> Double {
        let (lighter, darker) = luminance >= other.luminance
            ? (luminance, other.luminance)
            : (other.luminance, luminance)
        return (lighter + 0.05) / (darker + 0.05)
    }

    /// This colour mixed with white, `fraction` of the way (0...1).
    func mixed(withWhite fraction: Double) -> SharedPlanRGB {
        func mix(_ shift: UInt32) -> UInt32 {
            let value = Double((hex >> shift) & 0xFF)
            return UInt32((value + (255 - value) * fraction).rounded())
        }
        return SharedPlanRGB((mix(16) << 16) | (mix(8) << 8) | mix(0))
    }
}

/// Member colours and monograms (design §3.8). The colour is identity only:
/// it never encodes state, and a name or "You" always appears beside it.
enum SharedPlanMemberIdentity {
    struct PaletteEntry: Equatable, Sendable {
        let name: String
        let fill: SharedPlanRGB
    }

    /// Eight hues spread around the wheel, each passing 4.5:1 with white text.
    static let palette: [PaletteEntry] = [
        PaletteEntry(name: "Indigo", fill: SharedPlanRGB(0x4C5FD5)),
        PaletteEntry(name: "Teal", fill: SharedPlanRGB(0x0E7C73)),
        PaletteEntry(name: "Rust", fill: SharedPlanRGB(0xB8562B)),
        PaletteEntry(name: "Plum", fill: SharedPlanRGB(0x8E4FB0)),
        PaletteEntry(name: "Green", fill: SharedPlanRGB(0x2E7D32)),
        PaletteEntry(name: "Rose", fill: SharedPlanRGB(0xC03B6B)),
        PaletteEntry(name: "Slate", fill: SharedPlanRGB(0x56677A)),
        PaletteEntry(name: "Amber", fill: SharedPlanRGB(0x9A6700)),
    ]

    /// Dark mode lightens rings and chip tints by mixing this much white, so
    /// they stay at 3:1 against the dark cell background.
    static let darkModeWhiteMix = 0.25

    /// Palette index per user ID, by join order. Removed members keep their
    /// index, so nobody's colour shifts when someone leaves. Ties on
    /// `joinedAt` fall back to the user ID so every device agrees.
    static func colorIndices(members: [SharedPlanMember]) -> [String: Int] {
        let ordered = members.sorted {
            ($0.joinedAt, $0.userID) < ($1.joinedAt, $1.userID)
        }
        var indices: [String: Int] = [:]
        for (position, member) in ordered.enumerated() where indices[member.userID] == nil {
            indices[member.userID] = position % palette.count
        }
        return indices
    }

    /// The first grapheme of each display name, or the first two for
    /// active members whose first graphemes collide ("Ao", "An").
    static func monograms(members: [SharedPlanMember]) -> [String: String] {
        func first(_ name: String, _ count: Int) -> String {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            return String(trimmed.prefix(count))
        }
        let active = members.filter { $0.membershipStatus == .active }
        var activeCounts: [String: Int] = [:]
        for member in active {
            activeCounts[first(member.displayName, 1).lowercased(), default: 0] += 1
        }
        var result: [String: String] = [:]
        for member in members {
            let initial = first(member.displayName, 1)
            let collides = member.membershipStatus == .active
                && (activeCounts[initial.lowercased()] ?? 0) > 1
            result[member.userID] = collides ? first(member.displayName, 2) : initial
        }
        return result
    }
}
