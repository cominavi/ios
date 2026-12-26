#if DEBUG
import Foundation
import os
import UIKit

/// `-cominavi-scenario-enrichment YES`: fake Circle.ms enrichment for five
/// circles of the C104 demo catalog, so the item list, tag and withdrawal
/// states of circle details can be photographed offline. The demo catalog has
/// no enrichment, so nothing else reaches those states deterministically.
///
/// - 農耕地 (9721): three item-list posts by one author with an avatar. The
///   newest has four photos, the second a long text and one photo, the third
///   a short text at low confidence. The items of the first and the second
///   were read from their pictures: a short list with a set, bonuses, a long
///   name and an unclear item, and a list of thirty.
/// - KONMAI (9732): eighteen tags of mixed kinds and lengths.
/// - きのした (9728): one high-confidence withdrawal claim.
/// - 爆砂ハウス (9743): one post that says it attends, and nothing else.
/// - プリンのフタ (9723): its `ComiketCircleExtend` row is dropped, so
///   favorites and plans are unavailable for it.
///
/// Every picture is drawn here (gradients, shapes and a label), never read
/// from the catalog or the network, and is stored in the image caches before
/// the details that name it are returned, so it shows on the first frame.
/// The posts, names and handles are invented; they are data, not interface
/// copy, and no real account wrote them.
enum ScenarioEnrichment {
    static let launchArgument = "-cominavi-scenario-enrichment"
    /// The fixture is keyed by C104 catalog circle IDs.
    static let comiketNumber = 104

    static let nokochi = 9721
    static let purinNoFuta = 9723
    static let kinoshita = 9728
    static let konmai = 9732
    static let bakusaHouse = 9743

    /// Parsed once from the process arguments.
    static let isEnabled = parse(arguments: ProcessInfo.processInfo.arguments)

    private static let log = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "llc.mikunet.cominavi",
        category: "scenario"
    )

    static func parse(arguments: [String]) -> Bool {
        guard let index = arguments.lastIndex(of: launchArgument) else { return false }
        let rawValue = arguments.indices.contains(index + 1) ? arguments[index + 1] : ""
        switch rawValue.lowercased() {
        case "yes", "true", "1": return true
        case "no", "false", "0": return false
        default:
            // A typo must not silently photograph the catalog without it.
            fatalError("Unknown value '\(rawValue)' for \(launchArgument). Use YES or NO.")
        }
    }

    // MARK: - Data source seam

    /// The details `CirclemsDataSource.getCircleDetails` returns under the
    /// fixture: the fixture's enrichment merged over any real one, and no
    /// extension record for a circle the fixture strips.
    static func decorate(
        _ details: CatalogCircleDetails,
        circleID: Int,
        comiketNumber: Int
    ) async -> CatalogCircleDetails {
        guard isEnabled, comiketNumber == Self.comiketNumber else { return details }
        let fixture = enrichments[circleID]
        let dropsExtension = circleID == purinNoFuta
        guard fixture != nil || dropsExtension else { return details }
        await prepareImages()
        let enrichment: CatalogCircleEnrichment? = if let fixture {
            details.enrichment?.merging(fixture) ?? fixture
        } else {
            details.enrichment
        }
        return CatalogCircleDetails(
            extensionRecord: dropsExtension ? nil : details.extensionRecord,
            enrichment: enrichment
        )
    }

    /// `CirclemsDataSource.getCircleEnrichments` under the fixture, so the
    /// Explore gallery shows the same covers and tags as circle details.
    static func decorate(
        _ enrichmentsByCircleID: [Int: CatalogCircleEnrichment],
        comiketNumber: Int
    ) async -> [Int: CatalogCircleEnrichment] {
        guard isEnabled, comiketNumber == Self.comiketNumber else { return enrichmentsByCircleID }
        await prepareImages()
        var result = enrichmentsByCircleID
        for (circleID, fixture) in enrichments {
            result[circleID] = result[circleID]?.merging(fixture) ?? fixture
        }
        return result
    }

    // MARK: - Fixture

    private static let mediaBase = AppScenario.serviceOrigin.appendingPathComponent("media")

    private static func mediaURL(_ name: String) -> URL {
        mediaBase.appendingPathComponent(name)
    }

    /// A noon-UTC date, so the post footer shows the same day in every
    /// time zone the simulator might use.
    private static func date(_ month: Int, _ day: Int) -> Date {
        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.timeZone = TimeZone(identifier: "UTC")
        components.year = 2024
        components.month = month
        components.day = day
        components.hour = 12
        return components.date!
    }

    private static let nokochiHandle = "nokochi_demo"
    private static let nokochiName = "のこち＠西あ02a"
    private static let nokochiAvatar = mediaURL("avatar-nokochi.png")

    /// Every picture the fixture names, with how to draw it.
    private static let pictures: [Picture] = [
        Picture(url: mediaURL("9721-1-1.png"), label: "Item list 1/4", size: CGSize(width: 1200, height: 900), hue: 0.08, shape: .circles),
        Picture(url: mediaURL("9721-1-2.png"), label: "New book 2/4", size: CGSize(width: 900, height: 1200), hue: 0.58, shape: .stripes),
        Picture(url: mediaURL("9721-1-3.png"), label: "Goods 3/4", size: CGSize(width: 1200, height: 1200), hue: 0.33, shape: .grid),
        Picture(url: mediaURL("9721-1-4.png"), label: "Prices 4/4", size: CGSize(width: 1200, height: 900), hue: 0.83, shape: .circles),
        Picture(url: mediaURL("9721-2-1.png"), label: "Sample page", size: CGSize(width: 900, height: 1200), hue: 0.15, shape: .stripes),
        Picture(url: nokochiAvatar, label: "N", size: CGSize(width: 400, height: 400), hue: 0.40, shape: .avatar),
    ]

    private static let enrichments: [Int: CatalogCircleEnrichment] = [
        nokochi: CatalogCircleEnrichment(posts: nokochiPosts),
        konmai: CatalogCircleEnrichment(posts: [], tags: konmaiTags),
        kinoshita: CatalogCircleEnrichment(posts: [], attendanceClaims: [kinoshitaWithdrawal]),
        bakusaHouse: CatalogCircleEnrichment(posts: [], attendanceClaims: [bakusaHouseAttendance]),
    ]

    private static var nokochiPosts: [CatalogShinagakiPost] {
        func post(
            _ number: Int,
            text: String,
            created: Date,
            media: [String],
            confidence: CatalogConfidence,
            placement: CatalogConfidence
        ) -> CatalogShinagakiPost {
            let postID = nokochiPostID(number)
            return CatalogShinagakiPost(
                id: postID,
                postURL: URL(string: "https://x.com/\(nokochiHandle)/status/\(postID)")!,
                text: text,
                createdAt: created,
                authorHandle: nokochiHandle,
                authorName: nokochiName,
                authorBio: "Fixture account for screenshots.",
                authorProfileImageURL: nokochiAvatar,
                media: media.map {
                    CatalogShinagakiMedia(kind: .photo, url: mediaURL($0), previewURL: nil)
                },
                tags: [],
                postConfidence: confidence,
                placementConfidence: placement,
                matchScore: confidence == .high ? 96 : confidence == .medium ? 71 : 38,
                matchReasons: ["space_code", "circle_name"]
            )
        }
        return [
            post(
                1,
                text: "C104 1日目 西あ02a 農耕地 お品書きです！\n新刊「畑のある暮らし」500円\n既刊セット 1000円",
                created: date(8, 9),
                media: ["9721-1-1.png", "9721-1-2.png", "9721-1-3.png", "9721-1-4.png"],
                confidence: .high,
                placement: .high
            ),
            post(
                2,
                text: """
                    夏コミ受かりました！日曜日 西あ02a です。
                    今回は新刊のフルカラーイラスト本と、春に出した本の再販を持っていきます。
                    サンプルを一枚だけ先に載せます。頒布価格は当日のお品書きでお知らせします。
                    アクリルスタンドは数が少ないので、お早めにどうぞ。
                    通販は後日、委託で予定しています。よろしくお願いします！
                    """,
                created: date(7, 20),
                media: ["9721-2-1.png"],
                confidence: .medium,
                placement: .high
            ),
            post(
                3,
                text: "ステッカーも少しだけ持っていく予定です。",
                created: date(7, 2),
                media: [],
                confidence: .low,
                placement: .medium
            ),
        ]
    }

    private static func nokochiPostID(_ number: Int) -> String {
        "18200000000000000\(number)"
    }

    // MARK: - Items read from the pictures

    /// The service's answer to `ShinagakiAnalysisStore` in a scenario: the
    /// analyses of the fixture's posts, and none for any other post.
    static func analysisResponse(to request: URLRequest) throws -> (Data, URLResponse) {
        let parts = request.url?.pathComponents ?? []
        guard isEnabled, let url = request.url,
              let events = parts.firstIndex(of: "events"),
              parts.count > events + 3,
              let eventNumber = Int(parts[events + 1])
        else { throw URLError(.notConnectedToInternet) }
        let postID = parts[events + 3]
        var body: [String: Any] = [
            "eventNumber": eventNumber,
            "postID": postID,
            "revision": String(repeating: "a", count: 64),
        ]
        let analyses = [
            nokochiPostID(1): analysis(products: nokochiProducts, offers: nokochiOffers),
            nokochiPostID(2): analysis(products: thirtyProducts, offers: []),
        ]
        body["analysis"] = analyses[postID]
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        return (try JSONSerialization.data(withJSONObject: body), response)
    }

    private static func analysis(products: [[String: Any]], offers: [[String: Any]]) -> [String: Any] {
        ["usable": true, "confidence": 0.93, "products": products, "offers": offers]
    }

    private static func product(
        _ id: String,
        _ name: String,
        price: Int? = nil,
        release: String = "new",
        category: String = "merchandise",
        confidence: Double = 0.95,
        extra: [String: Any] = [:]
    ) -> [String: Any] {
        var product: [String: Any] = [
            "id": id, "name": name, "releaseStatus": release, "category": category, "confidence": confidence,
        ]
        product["priceJPY"] = price
        return product.merging(extra) { $1 }
    }

    private static var nokochiProducts: [[String: Any]] {
        [
            product("p1", "畑のある暮らし", price: 500, category: "book"),
            product("p2", "アクリルスタンド"),
            product("p3", "クリアファイル", category: "bonus"),
            product(
                "p4",
                "春夏秋冬の農耕地をめぐるフルカラーイラスト集「種まきから収穫まで」描き下ろし表紙つき総集編 第1巻",
                price: 2500, release: "existing", category: "book"
            ),
            product("p5", "ステッカー3種", price: 300, release: "existing", extra: ["saleDays": [1]]),
            product("p6", "Tシャツ", price: 3000, release: "existing", extra: ["availability": "sold_out"]),
            product("p7", "ペーパー", price: 0, category: "free_distribution"),
            product("p8", "しおり", category: "bonus"),
            product("p9", "ぬいぐるみ", price: 9000, confidence: 0.5),
            product("p10", "缶バッジ", release: "existing"),
        ]
    }

    private static var nokochiOffers: [[String: Any]] {
        func content(_ id: String, _ role: String, quantity: Int = 1) -> [String: Any] {
            ["productID": id, "quantity": quantity, "role": role]
        }
        return [
            [
                "name": "新刊セット", "type": "complete_set", "priceJPY": 1500, "confidence": 0.97,
                "contents": [content("p1", "main"), content("p2", "included", quantity: 2), content("p3", "bonus")],
            ],
            [
                "type": "single", "priceJPY": 500, "confidence": 0.97,
                "contents": [content("p1", "main"), content("p8", "bonus")],
            ],
            [
                "name": "缶バッジガチャ 1回", "type": "random", "priceJPY": 200, "confidence": 0.97,
                "contents": [content("p10", "main")],
            ],
        ]
    }

    private static var thirtyProducts: [[String: Any]] {
        let names = ["イラスト集", "アクリルキーホルダー", "ポストカード", "缶バッジ", "マスキングテープ", "Tote bag"]
        return (0 ..< 30).map { index in
            product(
                "g\(index)",
                "\(names[index % names.count]) \(index + 1)",
                price: 300 + 100 * index,
                release: index < 4 ? "new" : "existing"
            )
        }
    }

    private static var konmaiTags: [CatalogEnrichmentTag] {
        let tags: [(String, String)] = [
            ("Original", "genre"),
            ("Rhythm games", "genre"),
            ("Music", "genre"),
            ("CD", "format"),
            ("新刊", "status"),
            ("オリジナル", "genre"),
            ("Illustration", "format"),
            ("イラスト集", "format"),
            ("Full color", "format"),
            ("Postcards", "goods"),
            ("Stickers", "goods"),
            ("アクリルスタンド", "goods"),
            ("Sci-fi", "theme"),
            ("Mecha", "theme"),
            ("音楽CD", "format"),
            ("A remarkably long tag that is wider than the card and truncates in the middle", "theme"),
            ("Fan art", "genre"),
            ("Free paper", "goods"),
        ]
        return tags.enumerated().map { index, tag in
            CatalogEnrichmentTag(
                termID: "scenario-tag-\(index + 1)",
                canonicalLabel: tag.0,
                kind: tag.1,
                provenance: [],
                matchedAlias: nil,
                evidenceLine: nil,
                mediaPath: nil,
                score: 100 - index
            )
        }
    }

    private static var kinoshitaWithdrawal: CatalogAttendanceClaim {
        CatalogAttendanceClaim(
            id: "scenario-9728-withdrawal",
            status: .withdrawn,
            confidence: .high,
            reasons: ["explicit_withdrawal"],
            policyID: nil,
            postURL: URL(string: "https://x.com/kinoshita_demo/status/1820000000000000100")!,
            text: "申し訳ありません、体調不良のため今回の夏コミは欠席します。",
            createdAt: date(8, 8),
            authorHandle: "kinoshita_demo",
            authorName: "きのした",
            matchingPolicyID: nil,
            matchScore: 94,
            matchReasons: ["space_code", "circle_name"],
            provenance: [],
            matchedCircleProvenance: []
        )
    }

    private static var bakusaHouseAttendance: CatalogAttendanceClaim {
        CatalogAttendanceClaim(
            id: "scenario-9743-attendance",
            status: .attending,
            confidence: .medium,
            reasons: ["attendance_announcement"],
            policyID: nil,
            postURL: URL(string: "https://x.com/bakusa_demo/status/1820000000000000200")!,
            text: "C104 1日目 西あ13a「爆砂ハウス」で参加します！\n新刊は間に合えば出ます。既刊は少しだけ持っていきます。\n\n当日は10時半ごろから準備しています。差し入れは受け取れませんので、お気持ちだけいただきます。\n\nお品書きは前日の夜にこのアカウントで告知します。\nよろしくお願いします！",
            createdAt: date(8, 7),
            authorHandle: "bakusa_demo",
            authorName: "ばくさ",
            matchingPolicyID: nil,
            matchScore: 88,
            matchReasons: ["space_code", "circle_name"],
            provenance: [],
            matchedCircleProvenance: []
        )
    }

    // MARK: - Pictures

    private struct Picture: Sendable {
        enum Shape: Sendable { case circles, stripes, grid, avatar }

        let url: URL
        let label: String
        let size: CGSize
        let hue: CGFloat
        let shape: Shape

        /// The cache each picture is read through: avatars go through the
        /// profile-image cache, post media through the item-list cache.
        var category: RemoteImageCacheCategory {
            shape == .avatar ? .profileImages : .shinagaki
        }
    }

    /// Draws and stores every picture once per launch. Later callers wait for
    /// the same work.
    private static let imageSeeding = Task<Void, Never>(priority: .userInitiated) {
        for picture in pictures {
            guard let data = render(picture) else {
                log.error("Rendering the fixture picture \(picture.url.lastPathComponent, privacy: .public) failed")
                continue
            }
            await RemoteImagePipeline.storeImageData(
                data,
                forKey: picture.url.absoluteString,
                category: picture.category
            )
        }
    }

    static func prepareImages() async {
        await imageSeeding.value
    }

    /// A deterministic PNG: a two-tone gradient, a few shapes and the label.
    private static func render(_ picture: Picture) -> Data? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = picture.size
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cgContext = context.cgContext
            let hue = picture.hue
            let top = UIColor(hue: hue, saturation: 0.35, brightness: 0.97, alpha: 1)
            let bottom = UIColor(hue: hue, saturation: 0.60, brightness: 0.80, alpha: 1)
            if let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [top.cgColor, bottom.cgColor] as CFArray,
                locations: [0, 1]
            ) {
                cgContext.drawLinearGradient(
                    gradient,
                    start: .zero,
                    end: CGPoint(x: size.width, y: size.height),
                    options: []
                )
            }

            let ink = UIColor(hue: hue, saturation: 0.75, brightness: 0.45, alpha: 1)
            let light = UIColor(white: 1, alpha: 0.35)
            switch picture.shape {
            case .circles:
                light.setFill()
                for index in 0 ..< 5 {
                    let diameter = size.width * (0.18 + 0.06 * CGFloat(index))
                    let x = size.width * (0.08 + 0.17 * CGFloat(index))
                    let y = size.height * (index.isMultiple(of: 2) ? 0.12 : 0.55)
                    cgContext.fillEllipse(in: CGRect(x: x, y: y, width: diameter, height: diameter))
                }
            case .stripes:
                light.setFill()
                let stripe = size.height / 12
                for index in stride(from: 0, to: 12, by: 2) {
                    cgContext.fill(CGRect(x: 0, y: CGFloat(index) * stripe, width: size.width, height: stripe))
                }
            case .grid:
                light.setStroke()
                cgContext.setLineWidth(size.width / 120)
                let step = size.width / 6
                for index in 1 ..< 6 {
                    let offset = CGFloat(index) * step
                    cgContext.stroke(CGRect(x: offset, y: 0, width: 0, height: size.height))
                    cgContext.stroke(CGRect(x: 0, y: offset, width: size.width, height: 0))
                }
            case .avatar:
                break
            }

            let fontSize = picture.shape == .avatar ? size.height * 0.46 : size.height * 0.09
            let font = UIFont.systemFont(ofSize: fontSize, weight: .bold)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: ink,
            ]
            let text = NSAttributedString(string: picture.label, attributes: attributes)
            let textSize = text.size()
            text.draw(at: CGPoint(
                x: (size.width - textSize.width) / 2,
                y: (size.height - textSize.height) / 2
            ))
        }
        return image.pngData()
    }
}
#endif
