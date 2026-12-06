import SwiftUI
import UIKit
import XCTest

@testable import ComiNavi

/// The rows of Delete Account's cards at the largest text sizes: the
/// symbol column scales with the text, and beside the text it took about a
/// third of the card, so Japanese wrapped at four or five characters a line.
/// At accessibility sizes the symbol goes above the text and the text gets
/// the card's full width.
final class AccountDeletionRowLayoutTests: XCTestCase {
    /// An iPhone 17 Pro's column: 402 pt less the 20 pt gutters.
    private let cardWidth: CGFloat = 362
    private let title = "参加しているプランのメンバー登録とお気に入りと検索結果"

    @MainActor
    func testAtAccessibilitySizesTheTextWrapsAtTheCardsFullWidth() {
        for size in [DynamicTypeSize.accessibility1, .accessibility3, .accessibility5] {
            let row = height(
                DeletionRow(title: Text(verbatim: title)),
                width: cardWidth,
                size: size
            )
            let text = height(
                Text(verbatim: title).font(.body).wrapsFully(),
                width: cardWidth - 2 * Spacing.cardPadding,
                size: size
            )

            XCTAssertEqual(row, text + 2 * Spacing.medium, accuracy: 0.5, "\(size)")
        }
    }

    @MainActor
    func testAtAccessibilitySizesTheSymbolSitsAboveTheText() {
        let size = DynamicTypeSize.accessibility5
        let withSymbol = height(
            DeletionRow(systemImage: "checklist", tint: .red, title: Text(verbatim: title)),
            width: cardWidth,
            size: size
        )
        let withoutSymbol = height(
            DeletionRow(title: Text(verbatim: title)),
            width: cardWidth,
            size: size
        )

        // The symbol takes a line of its own above the title.
        XCTAssertGreaterThan(withSymbol, withoutSymbol + 20)
    }

    @MainActor
    func testUpToTheLargestStandardSizeTheSymbolStaysBesideTheText() {
        for size in [DynamicTypeSize.large, .xxxLarge] {
            let withSymbol = height(
                DeletionRow(systemImage: "checklist", tint: .red, title: Text(verbatim: "Plans you own")),
                width: cardWidth,
                size: size
            )
            let withoutSymbol = height(
                DeletionRow(title: Text(verbatim: "Plans you own")),
                width: cardWidth,
                size: size
            )

            XCTAssertEqual(withSymbol, withoutSymbol, accuracy: 0.5, "\(size)")
        }
    }

    func testSeparatorsStartUnderTheText() {
        XCTAssertEqual(
            DeletionDivider.leadingInset(glyphWidth: 28, dynamicTypeSize: .large),
            Spacing.cardPadding + 28 + Spacing.medium
        )
        XCTAssertEqual(
            DeletionDivider.leadingInset(glyphWidth: 90, dynamicTypeSize: .accessibility5),
            Spacing.cardPadding
        )
    }

    @MainActor
    private func height(_ view: some View, width: CGFloat, size: DynamicTypeSize) -> CGFloat {
        let host = UIHostingController(
            rootView: view
                .frame(width: width)
                .environment(\.dynamicTypeSize, size)
        )
        return host.sizeThatFits(
            in: CGSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        ).height
    }
}
