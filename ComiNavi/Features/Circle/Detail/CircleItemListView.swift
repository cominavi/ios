import CoreText
import SwiftUI
import UIKit

/// The items read from an item list post's pictures (`ShinagakiItemList`),
/// under the pictures in the post's card: an inset tile with a row for each
/// item or set, and under it where the text comes from.
@MainActor
final class CircleItemListView: UIView {
    /// A list longer than `longestFullList` shows its first `collapsedCount`
    /// rows until Show more; hiding one or two rows would save nothing.
    static let collapsedCount = 8
    static let longestFullList = 10

    private let toggle = UITertiaryTextButton()
    /// The rows after the first `collapsedCount`, with their dividers.
    private var foldedRows: [UIView] = []
    private var isExpanded = false
    private var itemRows: [CircleItemRow] = []

    func update(plan: CircleItemPlan?) {
        for row in itemRows { row.update(plan: plan) }
    }

    init(list: ShinagakiItemList, postID: String) {
        super.init(frame: .zero)
        let rows = UIStackView()
        rows.axis = .vertical
        rows.alignment = .fill
        rows.spacing = Spacing.small
        for (index, item) in list.items.enumerated() {
            let row = CircleItemRow(item: item, id: "shinagaki-plan-\(postID)-\(index)")
            itemRows.append(row)
            var views: [UIView] = [row]
            if index > 0 { views.insert(Self.divider(), at: 0) }
            views.forEach(rows.addArrangedSubview)
            if list.items.count > Self.longestFullList, index >= Self.collapsedCount {
                foldedRows += views
            }
        }
        foldedRows.forEach { $0.isHidden = true }
        rows.accessibilityIdentifier = "shinagaki-items-\(postID)"

        // `.surface(.inset)`: the tertiary fill, a 12 pt corner and padding.
        let tile = UIView()
        tile.backgroundColor = .tertiarySystemFill
        tile.layer.cornerRadius = Radius.control
        tile.layer.cornerCurve = .continuous
        rows.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(rows)
        NSLayoutConstraint.activate([
            rows.topAnchor.constraint(equalTo: tile.topAnchor, constant: Spacing.medium),
            rows.bottomAnchor.constraint(equalTo: tile.bottomAnchor, constant: -Spacing.medium),
            rows.leadingAnchor.constraint(equalTo: tile.leadingAnchor, constant: Spacing.medium),
            rows.trailingAnchor.constraint(equalTo: tile.trailingAnchor, constant: -Spacing.medium),
        ])

        toggle.accessibilityIdentifier = "shinagaki-items-expand-\(postID)"
        toggle.addAction(UIAction { [weak self] _ in self?.toggleExpansion() }, for: .touchUpInside)
        toggle.isHidden = foldedRows.isEmpty
        updateToggleTitle()
        let toggleRow = UIStackView(arrangedSubviews: [toggle, UIView()])
        toggleRow.isHidden = foldedRows.isEmpty

        let note = UILabel()
        var sentences = [String(localized: "Read automatically from the picture. It may contain mistakes or miss items. If in doubt, go by the picture.")]
        if list.omitsUnclearItems {
            sentences.append(String(localized: "Items that were hard to read are not listed."))
        }
        note.text = sentences.joined(separator: "\n")
        note.font = .textStyle(.footnote)
        note.textColor = .secondaryLabel
        note.adjustsFontForContentSizeCategory = true
        note.numberOfLines = 0
        note.accessibilityIdentifier = "shinagaki-items-note-\(postID)"

        let column = UIStackView(arrangedSubviews: [tile, toggleRow, note])
        column.axis = .vertical
        column.alignment = .fill
        column.spacing = Spacing.small
        // The toggle is 44 pt tall around one line of text.
        column.setCustomSpacing(0, after: toggleRow)
        if !foldedRows.isEmpty { column.setCustomSpacing(0, after: tile) }
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: topAnchor),
            column.bottomAnchor.constraint(equalTo: bottomAnchor),
            column.leadingAnchor.constraint(equalTo: leadingAnchor),
            column.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private static func divider() -> UIView {
        let line = UIView()
        line.backgroundColor = .separator
        line.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
        return line
    }

    private func updateToggleTitle() {
        toggle.title = String(localized: isExpanded ? "Show less" : "Show more")
    }

    private func toggleExpansion() {
        isExpanded.toggle()
        updateToggleTitle()
        let update = { self.foldedRows.forEach { $0.isHidden = !self.isExpanded } }
        if !isExpanded, let scrollView = enclosingScrollView {
            // Folding takes many rows away above the button.
            scrollView.keepInPlace(toggle, during: update)
        } else {
            update()
        }
        // The new rows are before the button in the reading order.
        let firstNewRow = isExpanded ? foldedRows.first { $0 is CircleItemRow } : nil
        UIAccessibility.post(notification: .layoutChanged, argument: firstNewRow)
    }
}

extension UIView {
    var enclosingScrollView: UIScrollView? {
        var view = superview
        while let current = view {
            if let scroll = current as? UIScrollView { return scroll }
            view = current.superview
        }
        return nil
    }
}

extension UIScrollView {
    /// Makes a change to the content and lays it out. The page scrolls so
    /// that `view` stays where it is on the screen, unless that is above the
    /// top of the content.
    func keepInPlace(_ view: UIView, during change: () -> Void) {
        layoutIfNeeded()
        // From the offset before the change: the scroll view limits its
        // offset itself when the content gets shorter.
        let offset = contentOffset.y
        let position = view.convert(CGPoint.zero, to: self).y
        change()
        layoutIfNeeded()
        let moved = view.convert(CGPoint.zero, to: self).y - position
        contentOffset.y = max(offset + moved, -adjustedContentInset.top)
    }
}

/// One item or set: the name with a "New" mark and the price at the trailing
/// edge, and under them what a set contains and what comes with it. At
/// accessibility sizes the price goes under the name. VoiceOver reads the
/// description together and the optional plan button separately.
@MainActor
private final class CircleItemRow: UIView {
    /// The name and the price.
    private let title = UIStackView()

    private let row = UIStackView()
    private let purchase: SharedPlanMenuItem?
    private let buttonID: String
    private var button: UIButton?

    init(item: ShinagakiItemList.Item, id: String) {
        purchase = SharedPlanMenuItem(item)
        buttonID = id
        super.init(frame: .zero)
        let name = item.name ?? String(localized: "Set", comment: "Several items sold together; shown when the item list gives the set no name")
        let new = String(localized: "New", comment: "Mark after an item's name: first sold at this Comiket")
        let price = ShinagakiItemText.price(of: item)
        let details = ShinagakiItemText.details(of: item)

        let nameLabel = Self.label(font: .textStyle(.subheadline), color: .label)
        nameLabel.attributedText = Self.marked(name, with: item.isNew ? new : nil)
        title.addArrangedSubview(nameLabel)
        if let price {
            let priceLabel = Self.label(font: .textStyle(.subheadline, weight: .semibold, monospacedDigits: true), color: .label)
            priceLabel.text = price
            priceLabel.numberOfLines = 1
            priceLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
            priceLabel.setContentHuggingPriority(.required, for: .horizontal)
            title.addArrangedSubview(priceLabel)
        }
        let column = UIStackView(arrangedSubviews: [title])
        column.axis = .vertical
        column.alignment = .fill
        column.spacing = Spacing.xxSmall
        for detail in details {
            let label = Self.label(font: .textStyle(.footnote), color: .secondaryLabel)
            label.attributedText = NSAttributedString(
                string: detail,
                attributes: Self.attributes(for: detail, font: .textStyle(.footnote), color: .secondaryLabel)
            )
            column.addArrangedSubview(label)
        }
        row.alignment = .center
        row.spacing = Spacing.small
        row.addArrangedSubview(column)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        updateAxis()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: CircleItemRow, _) in
            view.updateAxis()
        }

        column.isAccessibilityElement = true
        column.accessibilityTraits = .staticText
        column.accessibilityLabel = ([name, item.isNew ? new : nil, price].compactMap(\.self) + details)
            .joined(separator: ", ")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func update(plan: CircleItemPlan?) {
        guard let purchase, let plan else {
            button?.removeFromSuperview()
            button = nil
            return
        }
        if button == nil {
            let control = UIButton(type: .system)
            control.accessibilityIdentifier = buttonID
            let height = control.heightAnchor.constraint(equalToConstant: 44)
            // The stack collapses hidden rows to zero when the list folds.
            height.priority = .defaultHigh
            NSLayoutConstraint.activate([control.widthAnchor.constraint(equalToConstant: 44), height])
            control.setPreferredSymbolConfiguration(.init(pointSize: 22, weight: .medium), forImageIn: .normal)
            row.addArrangedSubview(control)
            button = control
        }
        if let button { plan.configure(button, for: purchase) }
    }

    private func updateAxis() {
        let isLarge = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        title.axis = isLarge ? .vertical : .horizontal
        title.alignment = isLarge ? .leading : .firstBaseline
        title.spacing = isLarge ? Spacing.xxSmall : Spacing.medium
    }

    private static func label(font: UIFont, color: UIColor) -> UILabel {
        let label = UILabel()
        label.font = font
        label.textColor = color
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        return label
    }

    /// The name, and the mark joined to its last word.
    private static func marked(_ name: String, with mark: String?) -> NSAttributedString {
        let text = NSMutableAttributedString(string: name, attributes: attributes(for: name, font: .textStyle(.subheadline), color: .label))
        if let mark {
            text.append(NSAttributedString(string: "\u{00A0}\u{00A0}" + NonBreaking.unit(mark), attributes: [
                .font: UIFont.textStyle(.caption1, weight: .semibold),
                .foregroundColor: UIColor(named: "AccentColor") ?? .tintColor,
            ]))
        }
        return text
    }

    /// Japanese names keep Japanese glyphs and line breaks in every app
    /// language (cominavi/cominavi#110).
    private static func attributes(for text: String, font: UIFont, color: UIColor) -> [NSAttributedString.Key: Any] {
        var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        if JapaneseText.isLikely(text) {
            attributes[NSAttributedString.Key(kCTLanguageAttributeName as String)] = "ja"
        }
        return attributes
    }
}

/// Shared by Circle Detail and Add an Item.
enum ShinagakiItemText {
    static func price(of item: ShinagakiItemList.Item) -> String? {
        if item.isBonus {
            return String(localized: "Bonus", comment: "In the place of a price: the item comes with a purchase")
        }
        return item.priceJPY.map { price in
            price == 0
                ? String(localized: "Free", comment: "In the place of a price: the item is given away")
                : SharedPlanText.yen(price)
        }
    }

    static func details(of item: ShinagakiItemList.Item) -> [String] {
        var details: [String] = []
        if !item.contents.isEmpty {
            details.append(String(localized: "Includes: \(names(item.contents))", comment: "What a set contains; the argument is a list of item names"))
        }
        if !item.bonuses.isEmpty {
            details.append(String(localized: "Bonus: \(names(item.bonuses))", comment: "What a buyer gets on top; the argument is a list of item names"))
        }
        if item.isRandom {
            details.append(String(localized: "Random draw", comment: "Under an item's name: the buyer does not choose what comes, as in a lottery or a blind pack"))
        }
        var status = item.saleDays.map { String(localized: "Day \($0)") }
        if item.isSoldOut { status.append(String(localized: "Sold out")) }
        if !status.isEmpty { details.append(status.joined(separator: " · ")) }
        return details
    }

    /// Joined with a plus: the word that a list ends with in Chinese and
    /// Korean ("和", "및") would read as a part of a Japanese name.
    static func names(_ entries: [ShinagakiItemList.Entry]) -> String {
        entries
            .map { $0.quantity > 1 ? "\($0.name)\u{00A0}×\($0.quantity)" : $0.name }
            .joined(separator: " + ")
    }
}
