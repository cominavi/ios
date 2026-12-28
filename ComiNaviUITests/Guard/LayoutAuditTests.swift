import XCTest

/// The layout guard's rules on small trees, without a simulator. Each defect
/// class of cominavi/cominavi#110 has a tree the guard must flag, and each
/// look that is meant has a tree it must leave alone.
final class LayoutAuditTests: XCTestCase {
    private let window = CGRect(x: 0, y: 0, width: 400, height: 800)
    private let safeArea = CGRect(x: 0, y: 59, width: 400, height: 707)

    private func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
        CGRect(x: x, y: y, width: w, height: h)
    }

    private func app(_ children: [AuditNode]) -> AuditNode {
        AuditNode("Application", frame: window, children: [
            AuditNode("Window", frame: window, children: children),
        ])
    }

    private func findings(
        _ root: AuditNode,
        language: String = "en",
        strings: StringCatalogIndex? = nil
    ) -> [AuditFinding] {
        LayoutAudit.findings(in: root, context: AuditContext(
            window: window, safeArea: safeArea, language: language, strings: strings
        ))
    }

    // MARK: Overlap

    /// The owner's example: a tooltip opens over a card and covers a row's label.
    func testAFloatingTipOverARowLabelIsAnOverlap() {
        let tree = app([
            AuditNode("Other", id: "card", frame: rect(20, 300, 360, 200), children: [
                AuditNode("StaticText", "Hall East 7", frame: rect(36, 320, 200, 22)),
            ]),
            AuditNode("StaticText", "Tap to open the floor", id: "tip", frame: rect(120, 310, 220, 40)),
        ])
        let found = findings(tree)
        XCTAssertEqual(found.map(\.rule), [.overlap])
        XCTAssertTrue(found[0].description.contains("Hall East 7"))
    }

    /// A toast over a list row's text is an overlap, even though the list scrolls.
    /// A toast floats over the list, which scrolls out from under it.
    func testAToastOverScrollingTextIsNotAnOverlap() {
        let tree = app([
            AuditNode("ScrollView", frame: rect(0, 0, 400, 800), children: [
                AuditNode("Button", "smycke, 新刊セット", frame: rect(16, 640, 368, 56)),
            ]),
            AuditNode("Other", id: "shared-plan-toast", frame: rect(16, 650, 368, 48), children: [
                AuditNode("StaticText", "Marked as bought", frame: rect(32, 662, 200, 22)),
                AuditNode("Button", "Undo", id: "shared-plan-undo", frame: rect(320, 658, 50, 32)),
            ]),
        ])
        XCTAssertEqual(findings(tree), [])
    }

    /// cominavi/ios#268: the Undo toast covered the item sheet's lone Sold
    /// Out capsule. Neither scrolls.
    func testAToastOverTheSheetsBarIsAnOverlap() {
        let tree = app([
            AuditNode("Button", "Sold Out", id: "shared-plan-item-sold-out", frame: rect(262, 700, 100, 50)),
            AuditNode("Other", id: "shared-plan-toast", frame: rect(16, 696, 368, 52), children: [
                AuditNode("StaticText", "Marked as bought", frame: rect(32, 710, 200, 22)),
                AuditNode("Button", "Undo", id: "shared-plan-undo", frame: rect(296, 706, 80, 32)),
            ]),
        ])
        XCTAssertEqual(findings(tree).map(\.rule), [.overlap], "Undo over Sold Out")
    }

    /// P02: the plan's header pins over the board; its lens chips scroll
    /// sideways in a scroll view of their own, and the rows pass under it.
    func testRowsUnderAPinnedHeaderAreNotAnOverlap() {
        let tree = app([
            AuditNode("ScrollView", frame: rect(0, 0, 400, 800), children: [
                AuditNode("Button", "新刊セット, ¥1,500", frame: rect(24, 70, 326, 105)),
            ]),
            AuditNode("ScrollView", "Lenses", frame: rect(0, 0, 400, 136), children: [
                AuditNode("Button", "All", id: "lens:all", frame: rect(16, 92, 94, 34)),
            ]),
        ])
        XCTAssertEqual(findings(tree), [])
    }

    /// C19 on the iPad: a menu picture in a carousel scrolls with the page
    /// under the top tab bar, which lies outside the carousel.
    func testACarouselPageUnderTheTabBarIsNotAnOverlap() {
        let tree = app([
            AuditNode("ScrollView", frame: rect(0, 0, 400, 800), children: [
                AuditNode("ScrollView", frame: rect(16, 79, 368, 500), children: [
                    AuditNode("Button", "Menu picture 1 of 1", frame: rect(16, 79, 368, 500)),
                ]),
            ]),
            AuditNode("Button", "Explore", frame: rect(160, 76, 64, 36)),
        ])
        XCTAssertEqual(findings(tree), [])
    }

    /// P32: the Inbox's "Today" header pins to the top of the list; the
    /// first row scrolls under it.
    func testAPinnedSectionHeaderIsNotAnOverlap() {
        let tree = app([
            AuditNode("CollectionView", frame: rect(0, 0, 400, 800), children: [
                AuditNode("Cell", frame: rect(0, 10, 400, 68), children: [
                    AuditNode("Button", "Sora marked 2 items", frame: rect(0, 10, 400, 68), children: [
                        AuditNode("StaticText", "S", frame: rect(17, 22, 35, 35)),
                    ]),
                ]),
                AuditNode("Cell", frame: rect(0, 24, 400, 40), children: [
                    AuditNode("StaticText", "Today", frame: rect(0, 24, 400, 40)),
                ]),
            ]),
        ])
        XCTAssertEqual(findings(tree), [])
    }

    /// The folded iPhone Duo's tab bar is a column right of the safe area;
    /// rows run under it at the end of a list by design (P32).
    func testTheEndOfAListUnderTheDuosTabColumnIsNotAnOverlap() {
        let duo = CGRect(x: 0, y: 0, width: 466, height: 678)
        let tree = AuditNode("Application", frame: duo, children: [
            AuditNode("Window", frame: duo, children: [
                AuditNode("CollectionView", frame: duo, children: [
                    AuditNode("Button", "Hina marked 1 item", frame: rect(0, 508, 466, 68)),
                ]),
                AuditNode("Button", "Explore", frame: rect(396, 494, 44, 58)),
            ]),
        ])
        let found = LayoutAudit.findings(in: tree, context: AuditContext(
            window: duo, safeArea: rect(0, 0, 382, 644), language: "en", strings: nil, scrolledToEnd: true
        ))
        XCTAssertEqual(found, [])
    }

    /// #110 PA2: scrolled to its end, the last row stays under the floating
    /// button at the bottom.
    func testTheEndOfAListUnderAFloatingButtonIsAnOverlap() throws {
        let tree = app([
            AuditNode("ScrollView", frame: rect(0, 0, 400, 800), children: [
                AuditNode("Button", "Licenses", frame: rect(16, 680, 368, 52)),
            ]),
            AuditNode("Button", "Link Circle.ms Account", frame: rect(40, 700, 320, 50)),
        ])
        XCTAssertEqual(findings(tree), [])
        let atTheEnd = LayoutAudit.findings(in: tree, context: AuditContext(
            window: window, safeArea: safeArea, language: "en", strings: nil, scrolledToEnd: true
        ))
        XCTAssertEqual(atTheEnd.map(\.rule), [.overlap])
    }

    func testBottomTabsCanCoverRowsOnlyWhileScrolling() {
        func list(endingAt bottom: CGFloat) -> AuditNode {
            app([
                AuditNode("ScrollView", frame: window, children: [
                    AuditNode("Button", "Last circle", frame: rect(0, bottom - 160, 400, 160)),
                ]),
                AuditNode("TabBar", frame: rect(0, 717, 400, 83), children: [
                    AuditNode("Button", "Map", frame: rect(25, 721, 96, 54)),
                    AuditNode("Button", "Explore", frame: rect(101, 721, 96, 54)),
                ]),
            ])
        }
        let end = AuditContext(window: window, safeArea: safeArea, language: "en", strings: nil, scrolledToEnd: true)
        XCTAssertEqual(findings(list(endingAt: 780)), [])
        XCTAssertEqual(LayoutAudit.findings(in: list(endingAt: 717), context: end), [])
        // The first row reaches only the bar's upper edge, the second
        // shares 9 pt with its buttons and the third covers both buttons.
        for bottom: CGFloat in [719, 730, 780] {
            let found = LayoutAudit.findings(in: list(endingAt: bottom), context: end)
            XCTAssertEqual(found.map(\.rule), [.overlap])
            XCTAssertTrue(found.first?.element.contains("Last circle") == true)
        }
    }

    func testTwoSiblingTextsThatOverlapAreAnOverlap() {
        let tree = app([
            AuditNode("Cell", frame: rect(0, 200, 400, 44), children: [
                AuditNode("StaticText", "サークル名がとても長い場合", frame: rect(16, 210, 260, 22)),
                AuditNode("StaticText", "東7ホール ア01a", frame: rect(240, 210, 140, 22)),
            ]),
        ])
        XCTAssertEqual(findings(tree).map(\.rule), [.overlap])
    }

    func testAControlThatContainsItsOwnTextIsNotAnOverlap() {
        let tree = app([
            AuditNode("Button", "Open", frame: rect(20, 300, 360, 60)),
            AuditNode("StaticText", "Open", frame: rect(40, 318, 100, 22)),
        ])
        XCTAssertEqual(findings(tree), [])
    }

    func testAdjacentSystemTabHitAreasAreWiderThanTheirLabels() {
        func tabs(_ parent: String, secondX: CGFloat) -> AuditNode {
            app([AuditNode(parent, frame: rect(20, 700, 360, 62), children: [
                AuditNode("Button", "Map", frame: rect(25, 704, 101, 54)),
                AuditNode("Button", "Explore", frame: rect(secondX, 704, 101, 54)),
            ])])
        }
        XCTAssertEqual(findings(tabs("TabBar", secondX: 98)), [])
        XCTAssertEqual(findings(tabs("TabBar", secondX: 60)).map(\.rule), [.overlap])
        XCTAssertEqual(findings(tabs("Other", secondX: 98)).map(\.rule), [.overlap])
    }

    func testScrollingContentUnderABarIsNotAnOverlap() {
        let tree = app([
            AuditNode("NavigationBar", frame: rect(0, 59, 400, 54), children: [
                AuditNode("Button", "Back", id: "BackButton", frame: rect(8, 64, 44, 44)),
            ]),
            AuditNode("ScrollView", frame: window, children: [
                AuditNode("StaticText", "A row that scrolled up", frame: rect(16, 70, 300, 22)),
            ]),
            AuditNode("TabBar", frame: rect(20, 720, 360, 60), children: [
                AuditNode("Button", "Map", frame: rect(30, 726, 80, 48)),
            ]),
        ])
        XCTAssertEqual(findings(tree), [])
    }

    /// M29 on the iPad: the sheet's title stands under the grabber's tap
    /// area, not under its pill.
    func testATitleUnderTheGrabbersTapAreaIsNotAnOverlap() {
        let tree = app([
            AuditNode("Button", "Sheet Grabber", frame: rect(160, 457, 100, 24)),
            AuditNode("StaticText", "柿の種一粒", frame: rect(152, 475, 116, 35)),
        ])
        XCTAssertEqual(findings(tree), [])
    }

    /// M24 (all languages): the sheet's content scrolls under its grabber.
    func testSheetContentUnderTheGrabberIsNotAnOverlap() {
        let tree = app([
            AuditNode("Button", "シートグラバー", frame: rect(183, 64, 100, 24)),
            AuditNode("ScrollView", frame: rect(0, 64, 400, 700), children: [
                AuditNode("Button", "GLOOMY SUNDAYの詳細を開く", id: "map-circle-artwork-b", frame: rect(201, -100, 161, 350)),
            ]),
        ])
        XCTAssertEqual(findings(tree), [])
    }

    func testTheKeyboardOverAFieldIsAnOverlap() {
        let tree = app([
            AuditNode("TextField", "Plan name", id: "shared-plan-new-plan-name", frame: rect(20, 560, 360, 44)),
            AuditNode("Other", id: "inputView", frame: rect(0, 500, 400, 300), children: [
                AuditNode("Other", id: "SystemInputAssistantView", frame: rect(0, 500, 400, 44), children: [
                    AuditNode("Button", frame: rect(0, 500, 133, 44)),
                ]),
                AuditNode("Keyboard", frame: rect(0, 544, 400, 256), children: [
                    AuditNode("Button", "shift", id: "shift", frame: rect(4, 660, 50, 44)),
                ]),
            ]),
        ])
        let found = findings(tree)
        XCTAssertEqual(found.map(\.rule), [.overlap])
        XCTAssertEqual(found.first?.other, "Keyboard")
    }

    /// Map controls stay under the keyboard while a person types a search.
    func testTheKeyboardOverFloatingChromeIsNotAnOverlap() {
        let tree = app([
            AuditNode("Button", "Floor 1", id: "map-level-1", frame: rect(322, 532, 44, 44)),
            AuditNode("Keyboard", frame: rect(0, 418, 400, 245)),
        ])
        XCTAssertEqual(findings(tree), [])
    }

    // MARK: The map

    /// cominavi/cominavi#110, guard run 1, M17 (iPhone Duo, en): "Go to a
    /// space by block and number" runs under the floor switcher and wraps
    /// to four lines.
    func testGoToASpaceUnderTheFloorSwitcherIsAnOverlap() {
        let tree = app([
            AuditNode("Other", id: "unified-map-canvas", frame: window),
            AuditNode("Button", "Go to a space by block and number", id: "map-go-to-space-button",
                      frame: rect(16, 452, 350, 44)),
            AuditNode("Other", id: "map-level-switcher", frame: rect(322, 444, 44, 132), children: [
                AuditNode("Button", "Floor 4", id: "map-level-4", frame: rect(322, 444, 44, 44)),
                AuditNode("Button", "Floor 2", id: "map-level-2", frame: rect(322, 488, 44, 44)),
            ]),
        ])
        let found = findings(tree)
        XCTAssertEqual(found.map(\.rule), [.overlap])
        XCTAssertTrue(found[0].description.contains("map-go-to-space-button"))
        XCTAssertTrue(found[0].description.contains("map-level-4"))
    }

    func testAMapMarkUnderTheChromeOrPastTheEdgeIsNotADefect() {
        let tree = app([
            AuditNode("Button", "Floor 2", id: "map-level-2", frame: rect(322, 488, 44, 44)),
            AuditNode("Button", "Smoking area", id: "map-venue-facility-facility.smoking-west-atrium",
                      frame: rect(291, 493, 44, 44)),
            AuditNode("Button", "Toilets", id: "map-venue-facility-facility.toilet-west-1f-07",
                      frame: rect(-5, 355, 44, 44)),
            AuditNode("Button", "Smoking area", id: "map-venue-facility-facility.smoking-conference",
                      frame: rect(104, 760, 44, 44)),
        ])
        XCTAssertEqual(findings(tree), [])
    }

    /// The event layer's areas overlap each other and the chrome by nature.
    func testEventLayerAreasAreNotAnOverlap() {
        let tree = app([
            AuditNode("Button", "C104 · Day 1", id: "global-event-day-banner", frame: rect(16, 67, 297, 44)),
            AuditNode("Button", "East Hall 6", id: "map-event-feature-hall-use.e6", frame: rect(0, 0, 156, 86)),
            AuditNode("Button", "East Hall 3", id: "map-event-feature-hall-use.e3", frame: rect(100, 40, 156, 86)),
            AuditNode("Button", "Station route", id: "map-event-feature-route.station-u11-to-east", frame: rect(200, 700, 80, 90)),
        ])
        XCTAssertEqual(findings(tree), [])
    }

    /// M13: the callout card covers the compass. The card scrolls and the
    /// compass floats; one covers the other.
    func testACalloutOverTheCompassIsAnOverlap() {
        let tree = app([
            AuditNode("Button", "Reset map to north", id: "map-compass-button", frame: rect(270, 584, 44, 44)),
            // M13's frames: the callout's scroll view ends at 612, inside the
            // compass, which reaches to 628.
            AuditNode("ScrollView", id: "map-event-feature-callout", frame: rect(32, 445, 318, 167), children: [
                AuditNode("StaticText", "Official information as of Dec 4, 2026", id: "map-event-feature-information",
                          frame: rect(32, 582, 318, 30)),
            ]),
        ])
        XCTAssertEqual(findings(tree).map(\.rule), [.overlap])
    }

    /// Two marks on the map that cover each other (M06: the first-aid room
    /// over a toilet).
    func testTwoMapMarksThatCollideAreAnOverlap() {
        let tree = app([
            AuditNode("Button", "First aid room", id: "map-venue-facility-facility.first-aid-west",
                      frame: rect(98, 309, 44, 44)),
            AuditNode("Button", "Toilet", id: "map-venue-facility-facility.toilet-west-1f-14",
                      frame: rect(110, 293, 44, 44)),
        ])
        XCTAssertEqual(findings(tree).map(\.rule), [.overlap])
    }

    // MARK: Shapes that overlap by design

    /// M18 at AX5: the list's "Day 1" section header pins to the top while
    /// the first row scrolls under it. The header is a child of the table.
    func testATableSectionHeaderOverAScrolledRowIsPinned() {
        let tree = app([
            AuditNode("Table", frame: rect(16, 266, 350, 170), children: [
                AuditNode("Other", id: "Day 1", frame: rect(16, 266, 350, 61), children: [
                    AuditNode("StaticText", "Day 1", frame: rect(16, 266, 350, 61)),
                ]),
                AuditNode("Cell", frame: rect(16, 306, 350, 206), children: [
                    AuditNode("Button", "しばのしっぽ, East Ａ01b", frame: rect(16, 306, 350, 205)),
                ]),
            ]),
        ])
        XCTAssertEqual(findings(tree), [])
    }

    /// M17 after cominavi/ios#296: a result row scrolled out of the list
    /// keeps its cell's right frame, but its button reports the list's top.
    func testARowScrolledOutOfItsListIsNotAnOverlap() {
        let tree = app([
            AuditNode("Table", frame: rect(16, 266, 350, 280), children: [
                AuditNode("Cell", frame: rect(16, 266, 350, 206), children: [
                    AuditNode("Button", "smycke, West あ01a", frame: rect(16, 266, 350, 205)),
                ]),
                AuditNode("Cell", frame: rect(16, 1132, 350, 267), children: [
                    AuditNode("Button", "みずきちゃんくらぶ, West あ01b", frame: rect(16, 266, 350, 267)),
                ]),
            ]),
        ])
        XCTAssertEqual(findings(tree), [])
    }

    /// cominavi/cominavi#110 g5: the two West/South entrance features stand
    /// at one point and the map draws them as one mark (S1's decision).
    func testTwoMapMarksAtOnePointAreOneMark() {
        let tree = app([
            AuditNode("Button", "West/South Entry", id: "map-event-feature-entrance.west-south",
                      frame: rect(207, 490, 44, 44)),
            AuditNode("Button", "West/South Entry", id: "map-event-feature-entrance.west-south-after-noon",
                      frame: rect(207, 490, 44, 44)),
        ])
        XCTAssertEqual(findings(tree), [])
    }

    /// M62: the tap areas of two food marks overlap; their icons stand apart.
    func testMapMarksWhoseTapAreasOverlapAreNotAnOverlap() {
        let tree = app([
            AuditNode("Button", "Cafeteria Mermaid", id: "map-venue-facility-facility.food-mermaid",
                      frame: rect(271, 284, 44, 44)),
            AuditNode("Button", "Starbucks", id: "map-venue-facility-facility.food-starbucks",
                      frame: rect(297, 312, 44, 44)),
        ])
        XCTAssertEqual(findings(tree), [])
    }

    func testTabItemsThatShareAStripOfTapAreaAreNotAnOverlap() {
        let tree = app([
            AuditNode("Button", "Map", frame: rect(352, 444, 44, 58)),
            AuditNode("Button", "Explore", frame: rect(352, 494, 44, 58)),
        ])
        XCTAssertEqual(findings(tree), [])
    }

    /// C23: the lightbox's buttons float over the picture.
    func testControlsOverAPictureAreNotAnOverlap() {
        let tree = app([
            AuditNode("Image", "Shinagaki", id: "shinagaki-zoom-image", frame: rect(0, 100, 400, 560)),
            AuditNode("Button", "Close", id: "shinagaki-lightbox-close", frame: rect(16, 120, 44, 44)),
        ])
        XCTAssertEqual(findings(tree), [])
    }

    func testAStackOfAvatarsIsNotAnOverlap() {
        let tree = app([
            AuditNode("StaticText", "M", frame: rect(74, 244, 20, 20)),
            AuditNode("StaticText", "R", frame: rect(91, 244, 20, 20)),
            AuditNode("Image", "Selected", id: "checkmark.circle.fill", frame: rect(87, 256, 10, 10)),
        ])
        XCTAssertEqual(findings(tree), [])
    }

    // MARK: Window and safe area

    func testTextPastTheWindowEdgeIsOffWindow() {
        let tree = app([
            AuditNode("StaticText", "A title too long for the screen", frame: rect(200, 300, 260, 22)),
        ])
        XCTAssertEqual(findings(tree).map(\.rule), [.offWindow])
    }

    func testASwitchPastTheWindowEdgeIsOffWindow() {
        let tree = app([
            AuditNode("Switch", "Copy Automatically", value: "1", frame: rect(370, 300, 51, 31)),
        ])
        XCTAssertEqual(findings(tree).map(\.rule), [.offWindow])
    }

    /// cominavi/cominavi#110 plans-circle 22 (C21 at AX5): "High
    /// confidence" runs past the sheet's trailing edge.
    func testTextPastTheSideOfItsCardIsOffContainer() {
        let tree = app([
            AuditNode("StaticText", "Post confidence, High confidence", frame: rect(24, 354, 358, 400), children: [
                AuditNode("StaticText", "High confidence", frame: rect(38, 406, 360, 59)),
            ]),
        ])
        XCTAssertEqual(findings(tree).map(\.rule), [.offContainer])
    }

    /// cominavi/cominavi#110 plans-circle 23 (E14 at AX5): the long count
    /// pushes the filter chip wholly under the folded Duo's status column.
    func testAChipPushedBesideTheSafeAreaIsUnsafe() {
        let duo = CGRect(x: 0, y: 0, width: 466, height: 678)
        let tree = AuditNode("Application", frame: duo, children: [
            AuditNode("Window", frame: duo, children: [
                AuditNode("ScrollView", frame: duo, children: [
                    AuditNode("StaticText", "4 of 11,348 circles", frame: rect(16, 97, 358, 53)),
                    AuditNode("ScrollView", frame: rect(0, 82, 466, 83), children: [
                        AuditNode("Button", "Remove Favorites only filter", frame: rect(386, 82, 387, 83)),
                    ]),
                    // A row that only runs under the column is fine.
                    AuditNode("Button", "Hina marked 1 item", frame: rect(0, 300, 466, 68)),
                ]),
            ]),
        ])
        let found = LayoutAudit.findings(in: tree, context: AuditContext(
            window: duo, safeArea: rect(0, 0, 382, 644), language: "en", strings: nil
        ))
        XCTAssertEqual(found.map(\.rule), [.unsafeArea])
    }

    /// P32: a list's section header is a row as wide as the window.
    func testAHeaderAsWideAsTheWindowIsNotOffContainer() {
        let tree = app([
            AuditNode("Other", frame: rect(0, 100, 382, 40), children: [
                AuditNode("StaticText", "Today", frame: rect(0, 100, 400, 40)),
            ]),
        ])
        XCTAssertEqual(findings(tree), [])
    }

    func testScrollingTextPastTheEdgeIsNotOffWindow() {
        let tree = app([
            AuditNode("ScrollView", frame: window, children: [
                AuditNode("StaticText", "A chip in a carousel", frame: rect(340, 300, 120, 22)),
            ]),
        ])
        XCTAssertEqual(findings(tree), [])
    }

    func testTextUnderTheStatusBarIsOutsideTheSafeArea() {
        let tree = app([
            AuditNode("StaticText", "Offline", id: "banner", frame: rect(16, 20, 200, 22)),
        ])
        XCTAssertEqual(findings(tree).map(\.rule), [.unsafeArea])
    }

    // MARK: Truncation

    /// cominavi/cominavi#110, guard run 1, C01 (iPhone Duo, en): the X
    /// account row shows "@ka…428".
    func testATruncatedLabelTheProbeReportsIsTruncated() {
        let probe = #"[{"frame":[250,184,78,18],"kind":"truncated","lines":1,"owner":"circle-x-profile-row","text":"@kasei_428"}]"#
        let tree = app([
            AuditNode("Other", "Layout probe", id: LayoutAudit.probeIdentifier, value: probe, frame: safeArea),
        ])
        let found = findings(tree)
        XCTAssertEqual(found.map(\.rule), [.truncated])
        XCTAssertTrue(found[0].element.contains("circle-x-profile-row"))
    }

    /// cominavi/cominavi#110 map-3: the station name breaks after its
    /// hyphen, "Kokusai-" over "tenjijo Station".
    func testANameBrokenAfterItsHyphenIsABrokenWord() {
        let probe = #"[{"at":"Kokusai-⏎tenjijo Stati","frame":[40,500,90,40],"kind":"broken-word","lines":0,"owner":"map-place-callout","text":"Kokusai-tenjijo Station"}]"#
        let tree = app([
            AuditNode("Other", "Layout probe", id: LayoutAudit.probeIdentifier, value: probe, frame: safeArea),
        ])
        XCTAssertEqual(findings(tree).map(\.rule), [.brokenWord])
    }

    func testTheProbeItselfIsNotContent() {
        let tree = app([
            AuditNode("Other", "Layout probe", id: LayoutAudit.probeIdentifier, value: "[]", frame: safeArea),
            AuditNode("StaticText", "Title", frame: rect(16, 100, 100, 22)),
        ])
        XCTAssertEqual(findings(tree), [])
    }

    // MARK: Text

    private func strings() throws -> StringCatalogIndex {
        let catalog = """
        {"sourceLanguage": "en", "strings": {
          "Mark as Bought": {"localizations": {"ja": {"stringUnit": {"value": "購入済みにする"}}}},
          "Day %lld": {"localizations": {"ja": {"stringUnit": {"value": "%lld日目"}}}},
          "Circle.ms": {"localizations": {"ja": {"stringUnit": {"value": "Circle.ms"}}}},
          "%lld circles": {"localizations": {
            "en": {"variations": {"plural": {"one": {"stringUnit": {"value": "%lld circle"}},
                                             "other": {"stringUnit": {"value": "%lld circles"}}}}},
            "ja": {"variations": {"plural": {"other": {"stringUnit": {"value": "%lldサークル"}}}}}}}
        }}
        """
        var index = StringCatalogIndex()
        try index.add(catalog: Data(catalog.utf8))
        return index
    }

    func testAnEnglishStringInJapaneseIsUntranslated() throws {
        let tree = app([
            AuditNode("Button", "Mark as Bought", frame: rect(16, 100, 160, 44)),
            AuditNode("StaticText", "smycke, Day 2", frame: rect(16, 200, 160, 22)),
            AuditNode("StaticText", "1 circle", frame: rect(16, 300, 160, 22)),
        ])
        let found = findings(tree, language: "ja", strings: try strings())
        XCTAssertEqual(found.map(\.rule), [.untranslated, .untranslated, .untranslated])
        XCTAssertEqual(findings(tree, language: "en", strings: try strings()), [])
    }

    func testAStringItsTranslationKeepsIsNotUntranslated() throws {
        let tree = app([AuditNode("StaticText", "Circle.ms", frame: rect(16, 100, 160, 22))])
        // M23, M36: the whole Japanese address, for staff and signs.
        let address = app([AuditNode("StaticText", "1日目 西2ホール あ01付近", frame: rect(16, 100, 200, 22))])
        XCTAssertEqual(findings(address, language: "en", strings: try strings()), [])
        let japanese = app([AuditNode("StaticText", "1日目 · 東123", frame: rect(16, 100, 160, 22))])
        XCTAssertEqual(findings(japanese, language: "ja", strings: try strings()), [])
    }

    /// cominavi/cominavi#110 map-4 and map-6: a place name from the map
    /// data shows in English on a Chinese screen ("Toilets (women)" under
    /// 洗手間). A Latin circle name is not English words.
    func testEnglishPlaceNamesInChineseAreUntranslated() throws {
        var index = try strings()
        let catalog = """
        {"sourceLanguage": "en", "strings": {
          "Women's toilets": {"localizations": {"zh-Hant": {"stringUnit": {"value": "女洗手間"}}}},
          "First aid room": {"localizations": {"zh-Hant": {"stringUnit": {"value": "救護室"}}}},
          "Conference Tower": {"localizations": {"zh-Hant": {"stringUnit": {"value": "會議棟"}}}},
          "Comic Market %lld": {"localizations": {"zh-Hant": {"stringUnit": {"value": "Comic Market %lld"}}}},
          "Market hours": {"localizations": {"zh-Hant": {"stringUnit": {"value": "Comic Market 開放時間"}}}}
        }}
        """
        try index.add(catalog: Data(catalog.utf8))
        let tree = app([
            AuditNode("StaticText", "洗手間", frame: rect(16, 100, 160, 22)),
            AuditNode("StaticText", "Toilets (women)", frame: rect(16, 130, 160, 22)),
            AuditNode("StaticText", "First aid room (Conference Tower 1F)", frame: rect(16, 160, 300, 22)),
            AuditNode("StaticText", "GLOOMY SUNDAY", frame: rect(16, 190, 160, 22)),
            AuditNode("Button", "Comic Market 104, 第1天", frame: rect(16, 220, 160, 22)),
        ])
        let found = findings(tree, language: "zh-Hant", strings: index)
        XCTAssertEqual(found.map(\.rule), [.untranslated, .untranslated])
    }

    /// cominavi/cominavi#110 PA4: the Printable Map's hall headers show the
    /// catalog's Japanese ("Day 1 · 東123", "西12") in en, zh and ko.
    func testACatalogHallNameOutsideJapaneseIsUntranslated() throws {
        let tree = app([
            AuditNode("StaticText", "Day 1 · 東123", frame: rect(16, 100, 160, 22)),
            AuditNode("StaticText", "東1–3館", frame: rect(16, 130, 160, 22)),
        ])
        XCTAssertEqual(findings(tree, language: "en", strings: try strings()).map(\.rule), [.untranslated, .untranslated])
        XCTAssertEqual(findings(tree, language: "zh-Hant", strings: try strings()).map(\.rule), [.untranslated])
        let simplified = app([AuditNode("StaticText", "西2馆", frame: rect(16, 100, 160, 22))])
        XCTAssertEqual(findings(simplified, language: "zh-Hans", strings: try strings()), [])
        // M23, M36: the whole Japanese address, for staff and signs.
        let address = app([AuditNode("StaticText", "1日目 西2ホール あ01付近", frame: rect(16, 100, 200, 22))])
        XCTAssertEqual(findings(address, language: "en", strings: try strings()), [])
        let japanese = app([AuditNode("StaticText", "1日目 · 東123", frame: rect(16, 100, 160, 22))])
        XCTAssertEqual(findings(japanese, language: "ja", strings: try strings()), [])
    }

    func testAnUnfilledPlaceholderIsARawKey() throws {
        let tree = app([
            AuditNode("StaticText", "%@ added a circle", frame: rect(16, 100, 200, 22)),
            AuditNode("StaticText", "100% done", frame: rect(16, 200, 200, 22)),
        ])
        XCTAssertEqual(findings(tree, strings: try strings()).map(\.rule), [.rawKey])
    }

    func testTheAppCatalogsLoad() throws {
        let index = try StringCatalogIndex.load()
        XCTAssertNotNil(index.untranslatedEnglish(in: "Entrance", language: "ja"))
        XCTAssertNil(index.untranslatedEnglish(in: "入場口", language: "ja"))
    }

    // MARK: Allowlist

    func testTheAllowlistExcusesOnlyWhatItNames() {
        let finding = AuditFinding(rule: .overlap, element: "Button #map-compass-button", other: "Button #map-level-1", detail: "")
        let entry = LayoutGuardAllowlist.Entry(
            rule: .overlap, states: ["M0"], element: "#map-compass-button", other: "#map-level-", reason: "test"
        )
        XCTAssertEqual(LayoutGuardAllowlist.split([finding], state: "M01-x", entries: [entry]).kept, [])
        XCTAssertEqual(LayoutGuardAllowlist.split([finding], state: "C01-x", entries: [entry]).kept, [finding])
    }

    /// C09 in ko: the scenario plan's name inside the button's sentence.
    /// C26: a long post clamps under its More toggle. A cut X handle stays.
    func testTheAllowlistExcusesScenarioDataAndClampedPosts() {
        let plan = AuditFinding(
            rule: .untranslated, element: "Button #circle-plan-open \"Day 1 West에서 열기\"", other: nil,
            detail: "\"Day %@\" is English; the ko catalog has its own text"
        )
        let post = AuditFinding(
            rule: .truncated, element: "UILabel #shinagaki-post-text-182000000000000002 \"夏コミ\"", other: nil, detail: ""
        )
        let handle = AuditFinding(rule: .truncated, element: "UILabel #circle-x-profile-row \"@kasei_428\"", other: nil, detail: "")
        XCTAssertEqual(LayoutGuardAllowlist.split([plan], state: "C09-plan").kept, [])
        XCTAssertEqual(LayoutGuardAllowlist.split([post], state: "C26-data").kept, [])
        XCTAssertEqual(LayoutGuardAllowlist.split([handle], state: "C01-bare").kept, [handle])
    }

    // MARK: Declarations

    func testGuardStatesAreDeclaredConsistently() {
        let catalog = LayoutGuardStates.catalog
        let ids = catalog.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "duplicate state ids")
        for state in LayoutGuardStates.all {
            XCTAssertNotNil(state.id.range(of: #"^G\d\d-[a-z0-9-]+$"#, options: .regularExpression), state.id)
            // A state that continues after another runs in that state's group.
            if case .after(let parentID) = state.start {
                let parent = catalog.first { $0.id == parentID }
                XCTAssertNotNil(parent, "\(state.id) continues after unknown \(parentID)")
                XCTAssertEqual(state.group, parent?.group, state.id)
            } else {
                XCTAssertEqual(state.group, .guardCases, state.id)
            }
        }
    }
}
