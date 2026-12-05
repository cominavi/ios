import SwiftUI
import UIKit

// MARK: Row data

/// Everything an item row draws, as a value, so the list can tell which rows
/// changed and update only those (design §5.3).
struct SharedPlanItemRowData: Equatable {
    enum Verb: Equatable {
        case decide
        case illBuy
    }

    enum Style: Equatable {
        /// Tick, name, "Wanted by", status line.
        case standard
        /// To Buy: tick, name, "for" and the people you buy for (§5.3.2).
        case errand(note: String?)
    }

    let wcID: Int
    let hash: String
    let style: Style
    let name: String
    let priceText: String?
    /// "Add Price" in the price slot once something is bought.
    let showsAddPrice: Bool
    let chips: [SharedPlanChipLine.Chip]
    let showsMeToo: Bool
    let glyph: SharedPlanText.Glyph
    let statusText: String
    /// Your own change to this item has not reached the plan yet.
    let isUnsent: Bool
    /// A friend changed it in the last 10 seconds (§7.2).
    let isJustChanged: Bool
    let verb: Verb?
    let isTicked: Bool
    let canEdit: Bool
    /// Why the controls are off, read as their VoiceOver hint.
    let disabledReason: String?
    let accessibilityLabel: String
    /// Bumped when a friend changes the row; plays the highlight once.
    let highlightGeneration: Int
    /// Removed by someone else while you looked (§7.3).
    let removedBy: String?

    var id: String { "item:\(wcID):\(hash)" }
}

/// What the row's own controls do. Each control is a sibling of the row's
/// tap target, never inside it (§5.3.1).
struct SharedPlanItemRowActions {
    var tick: () -> Void = {}
    var meToo: () -> Void = {}
    var verb: () -> Void = {}
    var addPrice: () -> Void = {}
    /// Opens the Item sheet at your quantity (VoiceOver only).
    var changeQuantity: () -> Void = {}
    /// Marks the item sold out (VoiceOver only).
    var soldOut: () -> Void = {}
    /// Says why a control that is off cannot be used (§8.1).
    var explainDisabled: (String) -> Void = { _ in }
}

/// The first row of a circle's section (§5.2.6).
struct SharedPlanCircleRowData: Equatable {
    let wcID: Int
    let name: String
    let detail: String
    let isSoldOut: Bool
    let itemCount: Int
    let hasCut: Bool
    let accessibilityLabel: String
}

// MARK: Item row

/// One component for every list of items: the Plan screen, the Circle
/// screen and the intro block. About 124 pt at the default size: the name,
/// a 44 pt "Wanted by" band and a 44 pt status band (§5.3.1).
struct SharedPlanItemRow: View {
    let data: SharedPlanItemRowData
    var actions = SharedPlanItemRowActions()
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var highlight = 0.0

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            tick
            VStack(alignment: .leading, spacing: 0) {
                nameLine
                    .padding(.top, 11)
                switch data.style {
                case .standard:
                    wantedLine
                    statusLine
                case .errand(let note):
                    errandLine(note: note)
                }
            }
            .padding(.trailing, 16)
        }
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(highlight))
        .onChange(of: data.highlightGeneration) { _, _ in
            playHighlight()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: accessibilityLabel))
        .accessibilityHint(Text("Opens the item.", tableName: "SharedPlans"))
        .accessibilityInputLabels([Text(verbatim: data.name)])
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(data.id)
        .modifier(SharedPlanItemRowAccessibilityActions(data: data, actions: actions))
    }

    // MARK: Tick (§5.3.3)

    private var tick: some View {
        Button {
            guarded(data.canEdit, actions.tick)
        } label: {
            Image(systemName: data.isTicked ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 24, weight: .regular))
                .foregroundStyle(data.isTicked ? Color.sharedPlanAccentText : Color(uiColor: .tertiaryLabel))
                .opacity(isOff(data.canEdit) && data.isTicked ? 0.45 : 1)
                .symbolEffect(.bounce, options: .nonRepeating, value: reduceMotion ? false : data.isTicked)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.leading, 8)
        .accessibilityLabel(data.isTicked
            ? Text("Mark as Not Bought", tableName: "SharedPlans")
            : Text("Mark as Bought", tableName: "SharedPlans"))
        .accessibilityIdentifier("\(data.id):tick")
    }

    // MARK: Line 1

    @ViewBuilder
    private var nameLine: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                name
                price
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                name
                Spacer(minLength: 0)
                price
            }
        }
    }

    private var name: some View {
        Text(verbatim: data.name)
            .font(.body.weight(.semibold))
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(.primary)
    }

    @ViewBuilder
    private var price: some View {
        if let priceText = data.priceText {
            Text(verbatim: priceText)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()
        } else if data.showsAddPrice {
            Button {
                guarded(data.canEdit, actions.addPrice)
            } label: {
                Text("Add Price", tableName: "SharedPlans")
                    .font(.footnote)
                    .foregroundStyle(isOff(data.canEdit) ? Color.secondary : Color.accentColor)
            }
            .buttonStyle(.borderless)
            .fixedSize()
        }
    }

    // MARK: Line 2

    private var wantedLine: some View {
        band {
            HStack(spacing: 6) {
                Text("Wanted by", tableName: "SharedPlans")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                SharedPlanChipLine(chips: data.chips)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } trailing: {
            if data.showsMeToo {
                Button {
                    guarded(data.canEdit, actions.meToo)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.caption.weight(.bold))
                        Text("Me Too", tableName: "SharedPlans")
                    }
                }
                .buttonStyle(SharedPlanRowButtonStyle(font: .footnote.weight(.semibold), isDimmed: isOff(data.canEdit)))
                .accessibilityIdentifier("\(data.id):me-too")
            }
        }
    }

    // MARK: Line 3

    private var statusLine: some View {
        band {
            statusText
        } trailing: {
            verbButton
        }
    }

    private var statusText: some View {
        HStack(spacing: 6) {
            Image(systemName: data.removedBy == nil ? data.glyph.systemName : "minus.circle")
                .font(.subheadline)
                .foregroundStyle(glyphColor)
                .frame(minWidth: 18)
            Text(verbatim: statusWords)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                .fixedSize(horizontal: false, vertical: true)
            if data.isUnsent {
                Image(systemName: "clock")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .contentTransition(.identity)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var statusWords: String {
        if let removedBy = data.removedBy {
            return String(localized: "Removed by \(removedBy)", table: "SharedPlans", comment: "Item status for a moment after a friend removed it")
        }
        return data.statusText
    }

    /// VoiceOver hears "just now" after a friend's change. On screen the
    /// highlight says it, so the status line never gains a line (§7.2).
    private var accessibilityLabel: String {
        guard data.isJustChanged else { return data.accessibilityLabel }
        return data.accessibilityLabel + String(localized: " · just now", table: "SharedPlans", comment: "Appended to a status a friend changed in the last few seconds; starts with a separator")
    }

    private var glyphColor: Color {
        switch data.glyph {
        case .decision: .sharedPlanDecision
        case .bought: .sharedPlanAccentText
        case .soldOut, .needsBuyer, .combining: .secondary
        case .buying: .primary
        }
    }

    @ViewBuilder
    private var verbButton: some View {
        if let verb = data.verb {
            let isAllowed = data.canEdit || verb == .decide
            Button {
                guarded(isAllowed, actions.verb)
            } label: {
                HStack(spacing: 5) {
                    switch verb {
                    case .decide:
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(Color.sharedPlanDecision)
                        Text("Decide", tableName: "SharedPlans")
                    case .illBuy:
                        Image(systemName: "bag")
                        Text("I'll Buy", tableName: "SharedPlans")
                    }
                }
            }
            .buttonStyle(SharedPlanRowButtonStyle(font: .subheadline.weight(.semibold), isDimmed: isOff(isAllowed)))
            .accessibilityIdentifier("\(data.id):verb")
        }
    }

    // MARK: Errand line (§5.3.2)

    private func errandLine(note: String?) -> some View {
        band {
            HStack(spacing: 6) {
                Text("for", tableName: "SharedPlans")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                SharedPlanChipLine(chips: data.chips)
                if let note {
                    Text(verbatim: note)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } trailing: {
            verbButton
        }
    }

    /// A 44 pt band with its trailing control centred in it; at
    /// accessibility sizes the control moves under the text at full width.
    @ViewBuilder
    private func band<Leading: View, Trailing: View>(
        @ViewBuilder _ leading: () -> Leading,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 6) {
                leading()
                trailing()
            }
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        } else {
            HStack(spacing: 8) {
                leading()
                trailing()
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
    }

    /// A control that is off stays hit-testable, so its tap never falls
    /// through to the row and opens the Item sheet (§5.3.1): it says why
    /// instead. On a row that a friend just removed it does nothing.
    private func guarded(_ isAllowed: Bool, _ action: () -> Void) {
        if data.removedBy != nil { return }
        if isAllowed {
            action()
        } else if let reason = data.disabledReason {
            actions.explainDisabled(reason)
        }
    }

    private func isOff(_ isAllowed: Bool) -> Bool {
        !isAllowed || data.removedBy != nil
    }

    private func playHighlight() {
        highlight = 0.06
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .easeOut(duration: 1.6)) {
            highlight = 0
        }
    }
}

/// VoiceOver custom actions for an item row: only those that apply
/// (§5.3.5).
private struct SharedPlanItemRowAccessibilityActions: ViewModifier {
    let data: SharedPlanItemRowData
    let actions: SharedPlanItemRowActions

    func body(content: Content) -> some View {
        content
            .accessibilityAction(named: data.isTicked
                ? Text("Mark as Not Bought", tableName: "SharedPlans")
                : Text("Mark as Bought", tableName: "SharedPlans")
            ) {
                if data.canEdit { actions.tick() }
            }
            .modifier(OptionalAction(isOn: data.verb == .illBuy && data.canEdit, name: Text("I'll Buy", tableName: "SharedPlans"), action: actions.verb))
            .modifier(OptionalAction(isOn: data.verb == .decide, name: Text("Decide", tableName: "SharedPlans"), action: actions.verb))
            .modifier(OptionalAction(isOn: data.showsMeToo && data.canEdit, name: Text("Me Too", tableName: "SharedPlans"), action: actions.meToo))
            .modifier(OptionalAction(isOn: data.chips.contains(where: \.isMe) && data.canEdit, name: Text("Change My Quantity", tableName: "SharedPlans", comment: "VoiceOver action: opens the item at your quantity"), action: actions.changeQuantity))
            .modifier(OptionalAction(isOn: data.glyph != .soldOut && data.canEdit, name: Text("Mark as Sold Out", tableName: "SharedPlans", comment: "Action"), action: actions.soldOut))
    }

    private struct OptionalAction: ViewModifier {
        let isOn: Bool
        let name: Text
        let action: () -> Void

        func body(content: Content) -> some View {
            if isOn {
                content.accessibilityAction(named: name, action)
            } else {
                content
            }
        }
    }
}

// MARK: Circle row

/// A real row with highlight and the system chevron, first in its circle's
/// section (§5.2.6).
struct SharedPlanCircleRow: View {
    let data: SharedPlanCircleRowData
    let cut: UIImage?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                // The name and space get the full width; the pill and the
                // count go under them instead of crushing the name.
                VStack(alignment: .leading, spacing: 4) {
                    names
                    HStack(spacing: 8) { trailing }
                }
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 12) {
                    SharedPlanCircleCut(image: cut, width: 30, height: 42, radius: 6)
                    names
                        .frame(maxWidth: .infinity, alignment: .leading)
                    trailing
                }
            }
        }
        .frame(minHeight: 56)
        .padding(.leading, 16)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: data.accessibilityLabel))
        .accessibilityHint(Text("Opens the circle", tableName: "SharedPlans"))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("circle:\(data.wcID)")
    }

    private var names: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: data.name)
                .font(.headline)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
            Text(verbatim: data.detail)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
        }
    }

    @ViewBuilder
    private var trailing: some View {
        if data.isSoldOut {
            Text("Sold out", tableName: "SharedPlans", comment: "Item status")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.primary.opacity(0.08), in: .capsule)
                .fixedSize()
        }
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                // Under the name a bare number would say nothing.
                Text("\(data.itemCount) items", tableName: "SharedPlans", comment: "VoiceOver: a number of items")
            } else {
                Text(verbatim: "\(data.itemCount)")
            }
        }
        .font(.subheadline.monospacedDigit())
        .foregroundStyle(.secondary)
    }
}

/// A circle cut: the catalog image with a hairline, or an empty tile in its
/// shape while there is none.
struct SharedPlanCircleCut: View {
    let image: UIImage?
    let width: CGFloat
    let height: CGFloat
    let radius: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(Color(uiColor: .tertiarySystemFill))
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipShape(.rect(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color.hairline, lineWidth: contrast == .increased ? 1 : 0.5)
            }
            .frame(width: width, height: height)
            .accessibilityHidden(true)
    }
}

/// The small capsule buttons of a row (Me Too, I'll Buy, Decide): a quiet
/// fill around the label, inside a target 44 pt high (§5.3.1).
struct SharedPlanRowButtonStyle: ButtonStyle {
    let font: Font
    /// Drawn as off while still taking its own taps (§5.3.1).
    var isDimmed = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(font)
            .foregroundStyle(isEnabled && !isDimmed ? Color.primary : Color.secondary)
            .padding(.horizontal, 11)
            .frame(minHeight: 30)
            .background(Color(uiColor: .tertiarySystemFill), in: .capsule)
            .opacity(configuration.isPressed ? 0.55 : 1)
            .frame(minHeight: 44)
            .contentShape(.rect)
    }
}
