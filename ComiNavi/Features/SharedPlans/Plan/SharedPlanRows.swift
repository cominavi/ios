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
        /// Tick, name, the wanters, status line.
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
/// the wanters band and the status band, each 44 pt with a control and
/// 30 pt without (§5.3.1).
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
                .opacity(isOff(data.canEdit) ? 0.45 : 1)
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
            // The faces and names need no "Wanted by" label: the status
            // line under them names the buyers (§5.3.1).
            SharedPlanChipLine(chips: data.chips)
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
                // A quiet text button: the only filled button in a row is
                // the next step, I'll Buy or Decide (§5.3.1).
                .buttonStyle(SharedPlanRowButtonStyle(font: .footnote.weight(.semibold), isDimmed: isOff(data.canEdit), isPlain: true))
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
                .foregroundStyle(.secondary)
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
        var label = data.accessibilityLabel
        if data.isJustChanged {
            label += String(localized: " · just now", table: "SharedPlans", comment: "Appended to a status a friend changed in the last few seconds; starts with a separator")
        }
        if data.isUnsent {
            label += String(localized: " · friends can't see this yet", table: "SharedPlans", comment: "Appended to a row whose change by you has not reached the plan; starts with a separator")
        }
        return label
    }

    private var glyphColor: Color {
        switch data.glyph {
        case .decision: .sharedPlanDecision
        case .bought: .sharedPlanAccentText
        case .soldOut, .needsBuyer: .secondary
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
            .buttonStyle(SharedPlanRowButtonStyle(
                font: .subheadline.weight(.semibold),
                isDimmed: isOff(isAllowed),
                // I'll Buy is the row's call to action: an accent capsule,
                // so it stands apart from the grey Me Too (§5.3.1).
                isProminent: verb == .illBuy
            ))
            .accessibilityIdentifier("\(data.id):verb")
        }
    }

    // MARK: Errand line (§5.3.2)

    private func errandLine(note: String?) -> some View {
        band {
            labelledChips(Text("for", tableName: "SharedPlans")) {
                if let note {
                    Text(verbatim: note)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                }
            }
        } trailing: {
            verbButton
        }
    }

    /// "Wanted by" or "for", then the chips. At accessibility sizes the
    /// label takes its own line so the chips wrap across the full width
    /// instead of running past the card (§5.3.1).
    @ViewBuilder
    private func labelledChips<Extra: View>(
        _ label: Text,
        @ViewBuilder extra: () -> Extra
    ) -> some View {
        let label = label
            .font(.footnote)
            .foregroundStyle(.secondary)
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                label
                SharedPlanChipLine(chips: data.chips)
                extra()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(spacing: 6) {
                label.fixedSize()
                SharedPlanChipLine(chips: data.chips)
                extra()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// A 44 pt band with its trailing control centred in it. The control
    /// moves under the text when the two would crowd each other (§5.3.1).
    private func band<Leading: View, Trailing: View>(
        @ViewBuilder _ leading: () -> Leading,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        SharedPlanBandLayout(
            alwaysStacks: dynamicTypeSize.isAccessibilitySize,
            stacksWhenCrowded: dynamicTypeSize > .large
        ) {
            leading()
            trailing()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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

/// A row band: its text, and a row button at the trailing edge on one line.
/// The button is never squeezed into two lines. At sizes above the default
/// the button moves under the text when the text would no longer fit on one
/// line beside it, or the button would take more than 45% of the width; at
/// accessibility sizes it always does. At the default size the text wraps
/// to two lines beside the button, so rows keep the height of §5.3.1.
struct SharedPlanBandLayout: Layout {
    var alwaysStacks: Bool
    var stacksWhenCrowded: Bool
    var spacing: CGFloat = 8
    var stackedSpacing: CGFloat = 6
    var minHeight: CGFloat = 44
    /// The height of a band with no control: it needs no 44 pt target, and
    /// a tall empty band left gaps in the card (owner feedback 2026-12-18).
    var textOnlyMinHeight: CGFloat = 30

    private struct Plan {
        var stacked: Bool
        var leading: CGSize
        var trailing: CGSize
    }

    private func plan(width: CGFloat, subviews: Subviews) -> Plan {
        guard let first = subviews.first else { return Plan(stacked: false, leading: .zero, trailing: .zero) }
        let trailing = subviews.count > 1 ? subviews[1].sizeThatFits(.unspecified) : .zero
        guard trailing.width > 0 else {
            let leading = first.sizeThatFits(ProposedViewSize(width: width, height: nil))
            return Plan(stacked: false, leading: leading, trailing: .zero)
        }
        let beside = max(0, width - trailing.width - spacing)
        var stacked = alwaysStacks
        if !stacked, stacksWhenCrowded {
            let oneLine = first.sizeThatFits(.unspecified)
            stacked = trailing.width > width * 0.45 || oneLine.width > beside
        }
        if stacked {
            let leading = first.sizeThatFits(ProposedViewSize(width: width, height: nil))
            // Under the text a button wider than the band wraps: on one
            // line it lost its end ("自分も欲…" at AX5 on the circle page).
            let under = trailing.width > width
                ? subviews[1].sizeThatFits(ProposedViewSize(width: width, height: nil))
                : trailing
            return Plan(stacked: true, leading: leading, trailing: CGSize(width: min(under.width, width), height: under.height))
        }
        let leading = first.sizeThatFits(ProposedViewSize(width: beside, height: nil))
        return Plan(stacked: false, leading: leading, trailing: trailing)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? subviews.reduce(0) { $0 + $1.sizeThatFits(.unspecified).width } + spacing
        let plan = plan(width: width, subviews: subviews)
        if plan.stacked {
            let height = stackedSpacing + plan.leading.height + stackedSpacing + plan.trailing.height
            return CGSize(width: width, height: max(minHeight, height))
        }
        let floor = plan.trailing.width > 0 ? minHeight : textOnlyMinHeight
        return CGSize(width: width, height: max(floor, plan.leading.height, plan.trailing.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let first = subviews.first else { return }
        let plan = plan(width: bounds.width, subviews: subviews)
        if plan.stacked {
            first.place(
                at: CGPoint(x: bounds.minX, y: bounds.minY + stackedSpacing),
                proposal: ProposedViewSize(plan.leading)
            )
            if subviews.count > 1 {
                subviews[1].place(
                    at: CGPoint(x: bounds.minX, y: bounds.minY + stackedSpacing + plan.leading.height + stackedSpacing),
                    proposal: ProposedViewSize(plan.trailing)
                )
            }
            return
        }
        first.place(
            at: CGPoint(x: bounds.minX, y: bounds.midY),
            anchor: .leading,
            proposal: ProposedViewSize(plan.leading)
        )
        if subviews.count > 1 {
            subviews[1].place(
                at: CGPoint(x: bounds.maxX, y: bounds.midY),
                anchor: .trailing,
                proposal: ProposedViewSize(plan.trailing)
            )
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
                    names(nameFitsAnyWidth: false)
                    HStack(spacing: 8) { trailing }
                }
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                // The space line is never cut. A long name may truncate,
                // but when the space would not fit beside the pill and the
                // count, they move under it instead.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        SharedPlanCircleCut(image: cut, width: 30, height: 42, radius: 6)
                        names(nameFitsAnyWidth: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        trailing
                    }
                    HStack(spacing: 12) {
                        SharedPlanCircleCut(image: cut, width: 30, height: 42, radius: 6)
                        VStack(alignment: .leading, spacing: 4) {
                            names(nameFitsAnyWidth: false)
                            HStack(spacing: 8) { trailing }
                        }
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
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

    /// The name and the space line. With `nameFitsAnyWidth` the name asks
    /// for no width of its own, so whether the row fits on one line is
    /// decided by the space line alone.
    private func names(nameFitsAnyWidth: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: data.name)
                .font(.headline)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .frame(idealWidth: nameFitsAnyWidth ? 0 : nil, alignment: .leading)
            Text(verbatim: data.detail)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(nameFitsAnyWidth ? 1 : nil)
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
        // A circle with nothing wanted says so in the row under it.
        if data.itemCount > 0 {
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
    /// Accent text on an accent tint instead of grey.
    var isProminent = false
    /// Secondary text with no capsule, for a button that sits on every row.
    var isPlain = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let isOn = isEnabled && !isDimmed
        configuration.label
            .font(font)
            .foregroundStyle(foreground(isOn: isOn))
            .padding(.horizontal, isPlain ? 4 : 12)
            .frame(minHeight: 30)
            .background(background(isOn: isOn), in: .capsule)
            .opacity(configuration.isPressed ? 0.55 : 1)
            .frame(minHeight: 44)
            .contentShape(.rect)
    }

    private func foreground(isOn: Bool) -> Color {
        if isPlain { return isOn ? .secondary : Color(uiColor: .tertiaryLabel) }
        if !isOn { return .secondary }
        return isProminent ? .sharedPlanAccentText : .primary
    }

    private func background(isOn: Bool) -> Color {
        if isPlain { return .clear }
        return isProminent && isOn ? Color.accentColor.opacity(0.18) : Color(uiColor: .tertiarySystemFill)
    }
}
