import SwiftUI

/// The app's labeled action buttons.
///
/// - `primary`: the lime fill behind dark text. One per screen or card.
/// - `secondary`: a grouped surface with a hairline stroke and primary text.
///   On the plain background of a focused state
///   (`.environment(\.actionButtonBackdrop, .plain)`), a grey system fill
///   instead, because the grouped surface is white on white in light mode.
/// - `inset`: a tertiary fill with primary text, for the secondary action
///   inside a card or a `List` row, whose surface is the secondary one.
/// - `tertiary`: accent text with no fill, for "Show on map"-style links.
/// - `destructive`: red text on a pale red fill, for "Delete plan"-style
///   actions. Pair it with `Button(role: .destructive)` so VoiceOver and
///   menus know the intent; the style only draws it.
///
/// The button fills the width that its container offers. Put two or more of
/// them in an `AdaptiveButtonRow` so the row switches to a column before a
/// title wraps.
struct ActionButtonStyle: ButtonStyle {
    enum Role {
        case primary
        case secondary
        case inset
        case tertiary
        case destructive
    }

    enum Size {
        /// 44 pt minimum height, `Font.control` titles.
        case regular
        /// 50 pt minimum height, `Font.largeControl` titles.
        case large
    }

    var role: Role
    var size: Size = .regular

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.actionButtonBackdrop) private var backdrop

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(size == .large ? .largeControl : .control)
            .multilineTextAlignment(.center)
            .foregroundStyle(foreground)
            .padding(.horizontal, role == .tertiary ? 0 : Spacing.large)
            .padding(.vertical, Spacing.small)
            .frame(
                maxWidth: role == .tertiary ? nil : .infinity,
                minHeight: size == .large ? 50 : HitArea.minimum
            )
            .background { background }
            .contentShape(.rect(cornerRadius: Radius.control, style: .continuous))
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }

    private var foreground: Color {
        switch role {
        case .primary: .onAccentFill
        case .secondary, .inset: .primary
        case .tertiary: .accentColor
        case .destructive: .red
        }
    }

    @ViewBuilder
    private var background: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
        switch role {
        case .primary:
            shape.fill(Color.accentFill)
        case .secondary:
            shape
                .fill(Color(uiColor: Self.secondaryFill(on: backdrop)))
                .overlay {
                    // The grey fill stands out by itself; the hairline only
                    // outlines a white card on a white sheet.
                    if backdrop == .grouped {
                        shape.strokeBorder(Color.hairline, lineWidth: 0.5)
                    }
                }
        case .inset:
            // A secondary fill would vanish into the card or row behind it.
            shape.fill(Color(uiColor: .tertiarySystemFill))
        case .tertiary:
            Color.clear
        case .destructive:
            // 0.12: inside the 0.08–0.14 status-fill range of the Color rules.
            shape.fill(Color.red.opacity(0.12))
        }
    }
}

/// The background that action buttons sit on. A secondary button picks
/// the fill that shows on it in light and dark mode alike.
enum ActionButtonBackdrop {
    /// A grouped background (`systemGroupedBackground`), a sheet, or a card.
    case grouped
    /// The plain `systemBackground`, as behind a `FocusedActionSurface`.
    case plain
}

extension EnvironmentValues {
    /// Set by a container whose background is not grouped, such as
    /// `FocusedActionSurface`. Every secondary action inside follows it.
    @Entry var actionButtonBackdrop: ActionButtonBackdrop = .grouped
}

extension ActionButtonStyle {
    /// The fill of a secondary button. On a grouped background it is the
    /// raised grouped surface, a white card in light mode. On the plain
    /// background that card would be white on white, so it is the
    /// tertiary system fill, a soft grey in both modes, as on a first-party
    /// bordered button.
    static func secondaryFill(on backdrop: ActionButtonBackdrop) -> UIColor {
        switch backdrop {
        case .grouped: .secondarySystemGroupedBackground
        case .plain: .tertiarySystemFill
        }
    }
}

extension ButtonStyle where Self == ActionButtonStyle {
    /// Lime fill, dark text. Example: `.buttonStyle(.primaryAction)`.
    static var primaryAction: ActionButtonStyle { ActionButtonStyle(role: .primary) }
    /// Grouped surface, primary text. Example: `.buttonStyle(.secondaryAction)`.
    static var secondaryAction: ActionButtonStyle { ActionButtonStyle(role: .secondary) }
    /// Tertiary fill, primary text, inside a card or a `List` row.
    /// Example: `.buttonStyle(.insetAction)`.
    static var insetAction: ActionButtonStyle { ActionButtonStyle(role: .inset) }
    /// Accent text, no fill. Example: `.buttonStyle(.tertiaryAction)`.
    static var tertiaryAction: ActionButtonStyle { ActionButtonStyle(role: .tertiary) }
    /// Red text on a pale red fill. Example:
    /// `Button("Delete plan", role: .destructive) { … }.buttonStyle(.destructiveAction)`.
    static var destructiveAction: ActionButtonStyle { ActionButtonStyle(role: .destructive) }
}

/// A capsule chip for filters, tags, and links. Selected chips use the lime
/// fill behind dark text. The drawn capsule is at least 32 pt tall, and the
/// hit area is at least 44 pt tall.
struct ChipButtonStyle: ButtonStyle {
    enum Tone {
        /// Grouped fill with a hairline, on a grouped background: filters
        /// and links.
        case neutral
        /// Tertiary fill with no stroke, inside a card or a `Form` row, where
        /// the grouped fill would match the row: item presets.
        case inset
        /// A pale accent fill with no stroke: data values such as tags, so
        /// they stay visible on a card fill.
        case accentTint
    }

    var isSelected = false
    var tone: Tone = .neutral

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.control)
            // One line; two at accessibility sizes, where one chip of a
            // flow can be wider than the screen ("Not in favori…").
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
            .foregroundStyle(isSelected ? Color.onAccentFill : Color.primary)
            .padding(.horizontal, Spacing.medium)
            // 6 pt: a control-font line plus 12 pt makes the 32 pt capsule.
            .padding(.vertical, 6)
            .frame(minHeight: 32)
            .background {
                Capsule()
                    .fill(fill)
                    .overlay {
                        Capsule().strokeBorder(Color.hairline.opacity(showsHairline ? 1 : 0), lineWidth: 0.5)
                    }
            }
            // Six points above and below take the 32 pt capsule to a 44 pt target.
            .padding(.vertical, (HitArea.minimum - 32) / 2)
            .contentShape(.rect)
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
    }

    private var fill: Color {
        if isSelected { return .accentFill }
        switch tone {
        case .neutral: return Color(uiColor: .secondarySystemGroupedBackground)
        case .inset: return Color(uiColor: .tertiarySystemFill)
        // 0.12: inside the 0.08–0.14 tint-fill range of the Color rules.
        case .accentTint: return Color.accentColor.opacity(0.12)
        }
    }

    private var showsHairline: Bool {
        !isSelected && tone == .neutral
    }
}

extension ButtonStyle where Self == ChipButtonStyle {
    /// Example: `.buttonStyle(.chip)` or `.buttonStyle(.chip(selected: isOn))`.
    static var chip: ChipButtonStyle { ChipButtonStyle() }
    static func chip(selected: Bool) -> ChipButtonStyle { ChipButtonStyle(isSelected: selected) }
    /// Example: `.buttonStyle(.chip(tone: .inset))` in a `Form` row, or
    /// `.buttonStyle(.chip(tone: .accentTint))` for a tag.
    static func chip(tone: ChipButtonStyle.Tone) -> ChipButtonStyle { ChipButtonStyle(tone: tone) }
}

extension Color {
    /// The 0.5 pt stroke around grouped surfaces, chips, and secondary buttons.
    /// It keeps a white card visible on a white sheet in light mode.
    static var hairline: Color { Color(uiColor: .separator).opacity(0.24) }
}
