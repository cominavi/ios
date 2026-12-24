import UIKit
import XCTest

@testable import ComiNavi

/// A circle whose only post says that it attends: which post the page
/// shows, its text and link, and when the page says that it has nothing.
final class CircleAttendancePostTests: XCTestCase {
    func testTheNewestAttendingPostIsShown() {
        let enrichment = CatalogCircleEnrichment(posts: [], attendanceClaims: [
            claim("1", createdAt: 100), claim("3", createdAt: 300), claim("2", createdAt: 200),
            claim("4", .unknown, createdAt: 400),
        ])
        XCTAssertEqual(enrichment.attendancePost?.id, "3")
    }

    func testAnItemListPostOrAReportedAbsenceReplacesIt() {
        XCTAssertNil(CatalogCircleEnrichment(posts: [itemListPost], attendanceClaims: [claim("1")]).attendancePost)
        XCTAssertNil(
            CatalogCircleEnrichment(posts: [], attendanceClaims: [claim("2"), claim("1", .withdrawn)]).attendancePost
        )
    }

    /// The withdrawal notice leaves out an unsure report of an absence. It
    /// never shows as a post that says the circle attends, and hides one
    /// that it contradicts.
    func testAnUnsureReportOfAnAbsenceIsNotAnAttendingPost() {
        let unsure = claim("1", .withdrawn, confidence: .low)
        XCTAssertNil(CatalogCircleEnrichment(posts: [], attendanceClaims: [unsure]).attendancePost)
        XCTAssertNil(CatalogCircleEnrichment(posts: [], attendanceClaims: [unsure, claim("2")]).attendancePost)
    }

    @MainActor
    func testThePageShowsTheTextAndTheLinkAndNoEmptyState() throws {
        let page = CircleDetailSectionsView()
        page.update(content(claim("1")))
        XCTAssertTrue(try XCTUnwrap(page.view("circle-attendance-post")).isShown)
        XCTAssertEqual((page.view("shinagaki-post-text-1") as? UILabel)?.text, "Text of 1")
        XCTAssertEqual(
            (page.view("circle-attendance-post-source") as? UILabel)?.text,
            "@circle · Possible match\nAutomatically matched from public X posts. "
                + "Check the confidence and space before relying on it."
        )
        XCTAssertEqual(page.view("circle-attendance-post-link")?.accessibilityLabel, "Open post on X")
        XCTAssertNil(page.view("circle-detail-empty-state"))

        // The feed can replace the post while the page is open.
        page.update(content(claim("2")))
        XCTAssertNil(page.view("shinagaki-post-text-1"))
        XCTAssertEqual((page.view("shinagaki-post-text-2") as? UILabel)?.text, "Text of 2")
    }

    @MainActor
    func testACircleWithoutAnythingSaysSoAfterItsDetailsLoaded() throws {
        let page = CircleDetailSectionsView()
        page.update(content(nil, hasLoadedDetails: false))
        XCTAssertNil(page.view("circle-detail-empty-state"))
        page.update(content(nil))
        XCTAssertTrue(try XCTUnwrap(page.view("circle-detail-empty-state")).isShown)
        XCTAssertNil(page.view("circle-attendance-post"))
    }

    // MARK: Helpers

    private func content(
        _ post: CatalogAttendanceClaim?,
        hasLoadedDetails: Bool = true
    ) -> CircleDetailSectionsContent {
        CircleDetailSectionsContent(
            tags: [],
            onOpenTag: { _ in },
            withdrawal: [],
            attendancePost: post,
            shinagaki: [],
            itemLists: [:],
            onShowConfidence: { _ in },
            hasLoadedDetails: hasLoadedDetails,
            onShowDataSources: {}
        )
    }

    private func claim(
        _ id: String,
        _ status: CatalogAttendanceStatus = .attending,
        confidence: CatalogConfidence = .medium,
        createdAt: TimeInterval = 0
    ) -> CatalogAttendanceClaim {
        CatalogAttendanceClaim(
            id: id,
            status: status,
            confidence: confidence,
            reasons: [],
            policyID: nil,
            postURL: URL(string: "https://x.com/circle/status/\(id)")!,
            text: "Text of \(id)",
            createdAt: Date(timeIntervalSince1970: createdAt),
            authorHandle: "circle",
            authorName: nil,
            matchingPolicyID: nil,
            matchScore: 100,
            matchReasons: [],
            provenance: [],
            matchedCircleProvenance: []
        )
    }

    private var itemListPost: CatalogShinagakiPost {
        CatalogShinagakiPost(
            id: "9",
            postURL: URL(string: "https://x.com/circle/status/9")!,
            text: "",
            createdAt: nil,
            authorHandle: "circle",
            authorName: nil,
            authorBio: nil,
            authorProfileImageURL: nil,
            media: [],
            tags: [],
            postConfidence: .high,
            placementConfidence: .high,
            matchScore: 100,
            matchReasons: []
        )
    }
}

private extension UIView {
    var isShown: Bool { !isHidden && (superview?.isShown ?? true) }

    func view(_ identifier: String) -> UIView? {
        if accessibilityIdentifier == identifier { return self }
        return subviews.lazy.compactMap { $0.view(identifier) }.first
    }
}
