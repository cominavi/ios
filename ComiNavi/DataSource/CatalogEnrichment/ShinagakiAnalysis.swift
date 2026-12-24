import Foundation

/// What a model read from the pictures of one item list post
/// (`GET /api/v2/events/{eventNumber}/posts/{postID}/shinagaki-analysis`).
///
/// Only what the app shows is decoded. Unknown keys and unknown vocabulary
/// values pass, and one malformed product or offer is dropped and counted
/// (`malformedCount`) instead of failing the list: the labeling contract
/// may grow while this build is installed.
struct ShinagakiAnalysis: Equatable, Sendable {
    struct Product: Equatable, Sendable {
        let id: String
        let name: String?
        let productType: String?
        let releaseStatus: String?
        let category: String?
        let availability: String?
        let priceJPY: Int?
        let saleDays: [Int]
        let confidence: Double
    }

    struct Offer: Equatable, Sendable {
        struct Content: Equatable, Sendable {
            let productID: String
            let quantity: Int
            let role: String
        }

        let name: String?
        let type: String?
        let priceJPY: Int?
        let contents: [Content]
        /// The picture ties the offer to something. The words are not kept:
        /// in the C108 analyses they are the model's own remarks.
        let hasCondition: Bool
        let confidence: Double
    }

    /// False when the post is not its circle's item list for this event.
    let isUsable: Bool
    let confidence: Double
    let products: [Product]
    let offers: [Offer]
    let malformedCount: Int
}

/// The response of the route. `analysis` is absent when the active import
/// has nothing for the post; `revision` is `none` before the first import.
struct ShinagakiAnalysisResponse: Decodable, Equatable, Sendable {
    let eventNumber: Int
    let postID: String
    let revision: String
    let analysis: ShinagakiAnalysis?
}

extension ShinagakiAnalysis: Decodable {
    private enum CodingKeys: String, CodingKey {
        case usable, confidence, products, offers
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isUsable = try container.decode(Bool.self, forKey: .usable)
        confidence = try container.decode(Double.self, forKey: .confidence)
        let products = try container.decode([Lenient<Product>].self, forKey: .products)
        let offers = try container.decode([Lenient<Offer>].self, forKey: .offers)
        self.products = products.compactMap(\.value)
        self.offers = offers.compactMap(\.value)
        malformedCount = products.count - self.products.count + offers.count - self.offers.count
    }

    /// An array element that decodes to nil instead of failing the array.
    private struct Lenient<Value: Decodable>: Decodable {
        let value: Value?

        init(from decoder: any Decoder) throws {
            value = try? Value(from: decoder)
        }
    }
}

extension ShinagakiAnalysis.Product: Decodable {
    private enum CodingKeys: String, CodingKey {
        case id, name, productType, releaseStatus, category, availability, priceJPY, saleDays, confidence
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        productType = try container.decodeIfPresent(String.self, forKey: .productType)
        releaseStatus = try container.decodeIfPresent(String.self, forKey: .releaseStatus)
        category = try container.decodeIfPresent(String.self, forKey: .category)
        availability = try container.decodeIfPresent(String.self, forKey: .availability)
        priceJPY = try container.decodeIfPresent(Int.self, forKey: .priceJPY)
        saleDays = try container.decodeIfPresent([Int].self, forKey: .saleDays) ?? []
        confidence = try container.decode(Double.self, forKey: .confidence)
        guard priceJPY.map({ $0 >= 0 }) ?? true else {
            throw DecodingError.dataCorruptedError(forKey: .priceJPY, in: container, debugDescription: "Negative price")
        }
    }
}

extension ShinagakiAnalysis.Offer: Decodable {
    private enum CodingKeys: String, CodingKey {
        case name, type, priceJPY, contents, condition, confidence
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        type = try container.decodeIfPresent(String.self, forKey: .type)
        priceJPY = try container.decodeIfPresent(Int.self, forKey: .priceJPY)
        contents = try container.decode([Content].self, forKey: .contents)
        hasCondition = container.contains(.condition) && (try? container.decodeNil(forKey: .condition)) != true
        confidence = try container.decode(Double.self, forKey: .confidence)
        guard priceJPY.map({ $0 >= 0 }) ?? true else {
            throw DecodingError.dataCorruptedError(forKey: .priceJPY, in: container, debugDescription: "Negative price")
        }
    }
}

extension ShinagakiAnalysis.Offer.Content: Decodable {}

// MARK: - What the app shows

/// The rows under an item list post's pictures, made from its analysis.
///
/// Only readings that are safe to state become rows:
/// - An analysis that is not usable, or whose confidence is under
///   `minimumConfidence`, has no list.
/// - A product or offer under `minimumConfidence` is left out, and
///   `omitsUnclearItems` says so.
/// - A product without a price of its own that a set or a purchase includes
///   appears in that row, not as a row of its own.
/// - A price of a random draw is never the price of what it can give, and
///   its special prizes are not bonuses.
/// - A price that hangs on a condition is not shown (`price(of:)`); the
///   condition itself is a remark of the model. `soldSeparately` is not
///   read: false does not always mean that an item is only sold in a set.
struct ShinagakiItemList: Equatable, Sendable {
    struct Entry: Equatable, Sendable {
        let name: String
        let quantity: Int
    }

    struct Item: Equatable, Sendable {
        /// Nil for a set that the picture does not name.
        var name: String?
        var priceJPY: Int?
        var isNew = false
        /// Comes with a purchase, and the picture gives it no price.
        var isBonus = false
        var isSoldOut = false
        /// The buyer does not choose what comes: a lottery or a blind pack.
        var isRandom = false
        /// The event days the picture names for the item; empty when it
        /// names none.
        var saleDays: [Int] = []
        /// What a set contains.
        var contents: [Entry] = []
        /// What a buyer gets on top.
        var bonuses: [Entry] = []
    }

    /// The labeling pipeline sends a reading under this to a second review.
    static let minimumConfidence = 0.75

    let items: [Item]
    let omitsUnclearItems: Bool

    /// Nil when there is nothing that is safe to show.
    init?(_ analysis: ShinagakiAnalysis) {
        guard analysis.isUsable, analysis.confidence >= Self.minimumConfidence else { return nil }
        var builder = Builder(analysis)
        let items = builder.items()
        guard !items.isEmpty else { return nil }
        self.items = items
        omitsUnclearItems = builder.omitsUnclearItems
    }

    private struct Builder {
        private(set) var omitsUnclearItems: Bool
        /// Every product in the picture's order, the unclear ones included.
        private let order: [String]
        private let offers: [ShinagakiAnalysis.Offer]
        private let products: [String: ShinagakiAnalysis.Product]
        private var rows: [String: Item] = [:]
        /// Sets, by the product they follow in the list.
        private var sets: [String: [Item]] = [:]
        private var trailingSets: [Item] = []
        /// Products that a shown row already names.
        private var named: Set<String> = []
        /// Products of a draw whose name does not say what it gives.
        private var drawn: Set<String> = []
        /// Products that the picture gives two prices: neither is certain.
        private var conflicts: Set<String> = []

        init(_ analysis: ShinagakiAnalysis) {
            var products: [String: ShinagakiAnalysis.Product] = [:]
            var order: [String] = []
            var unclear = analysis.malformedCount > 0
            for product in analysis.products where products[product.id] == nil {
                order.append(product.id)
                if product.confidence >= ShinagakiItemList.minimumConfidence, Self.name(of: product) != nil {
                    products[product.id] = product
                } else {
                    unclear = true
                }
            }
            self.products = products
            self.order = order
            offers = analysis.offers
            omitsUnclearItems = unclear
        }

        mutating func items() -> [Item] {
            for (id, product) in products {
                rows[id] = Item(
                    name: Self.name(of: product),
                    priceJPY: product.priceJPY,
                    isNew: product.releaseStatus == "new",
                    isBonus: product.category == "bonus",
                    isSoldOut: product.availability == "sold_out",
                    saleDays: Set(product.saleDays).filter { $0 > 0 }.sorted()
                )
            }
            for offer in offers where offer.hasCondition && offer.priceJPY ?? 0 == 0 {
                // Free, but not for everybody.
                for content in offer.contents where rows[content.productID]?.priceJPY == 0 {
                    rows[content.productID]?.priceJPY = nil
                }
            }
            for offer in offers { add(offer) }

            var items: [Item] = []
            for id in order {
                if var row = rows[id] {
                    let hasPrice = (row.priceJPY ?? 0) > 0
                    if hasPrice { row.isBonus = false }
                    if hasPrice || !named.contains(id) || drawn.contains(id) { items.append(row) }
                }
                items += sets[id] ?? []
            }
            return items + trailingSets
        }

        private mutating func add(_ offer: ShinagakiAnalysis.Offer) {
            let goods = offer.contents.filter { $0.role == "main" || $0.role == "included" }
            let bonuses = offer.contents.filter { $0.role == "bonus" }
            let goodsIDs = Set(goods.map(\.productID))
            let isOneProduct = goodsIDs.count == 1 && goods.count == 1 && goods[0].quantity <= 1

            guard offer.confidence >= ShinagakiItemList.minimumConfidence else {
                // The product's own row still says what is clear.
                if !isOneProduct { omitsUnclearItems = true }
                return
            }
            if !bonuses.isEmpty, bonuses.count == offer.contents.count {
                // Given to buyers of something else: not simply free.
                for bonus in bonuses { rows[bonus.productID]?.isBonus = true }
                return
            }
            if offer.type == "random" {
                addDraw(offer, goods: goods, prizes: bonuses)
                return
            }
            // An optional part, or a role this build does not know.
            let isComplete = goods.count + bonuses.count == offer.contents.count
            if isOneProduct, isComplete, offer.type != "choose_n" {
                addSingle(offer, productID: goods[0].productID, bonuses: bonuses)
                return
            }
            let price = Self.price(of: offer)
            let name = offer.name.flatMap(Self.displayName)
            if let name, let same = goods.first(where: { rows[$0.productID]?.name.map { Self.isSame($0, name) } ?? false }),
               let ownPrice = rows[same.productID]?.priceJPY, price == nil || price == ownPrice
            {
                // The picture's one set was read twice, as an item and as
                // an offer that contains it.
                if isComplete { addSingle(offer, productID: same.productID, bonuses: bonuses) }
                return
            }

            var item = Item(name: name, priceJPY: price)
            // Only these name exactly what the buyer gets.
            let isDefinite = ["bundle", "complete_set", "single"].contains(offer.type) && !goods.isEmpty && isComplete
            if isDefinite, let contents = entries(goods) {
                item.contents = contents
                named.formUnion(goodsIDs)
            } else if isDefinite {
                omitsUnclearItems = true
            }
            addBonuses(bonuses, to: &item)
            // Without a name and contents there is nothing to tell it apart.
            guard item.name != nil || !item.contents.isEmpty else {
                omitsUnclearItems = true
                return
            }
            place(item, after: order.first(where: goodsIDs.contains))
        }

        /// A draw has a row of its own. A product of the draw keeps its row,
        /// without the price of a draw; one that the draw's name repeats
        /// ("Poster", "Poster lottery") gives way to it.
        private mutating func addDraw(
            _ offer: ShinagakiAnalysis.Offer,
            goods: [ShinagakiAnalysis.Offer.Content],
            prizes: [ShinagakiAnalysis.Offer.Content]
        ) {
            let ids = Set(goods.map(\.productID))
            let only = ids.count == 1 ? ids.first.flatMap { rows[$0] } : nil
            guard let name = offer.name.flatMap(Self.displayName) ?? only?.name else {
                omitsUnclearItems = true
                return
            }
            // The label can give the draw's price to its one product only.
            let isSameWords = only?.name.map { Self.isPart($0, of: name) } ?? false
            let price = Self.price(of: offer) ?? (isSameWords ? only?.priceJPY : nil)
            for id in ids {
                guard let row = rows[id] else { continue }
                if row.priceJPY == price { rows[id]?.priceJPY = nil }
                if let product = row.name, Self.isPart(product, of: name) {
                    named.insert(id)
                } else {
                    drawn.insert(id)
                }
            }
            named.formUnion(prizes.map(\.productID))
            place(
                Item(
                    name: name,
                    priceJPY: price,
                    isNew: only?.isNew ?? false,
                    isSoldOut: only?.isSoldOut ?? false,
                    isRandom: true,
                    saleDays: only?.saleDays ?? []
                ),
                after: order.first(where: ids.contains)
            )
        }

        /// Nil for "free" on a condition: it is not free for everybody.
        private static func price(of offer: ShinagakiAnalysis.Offer) -> Int? {
            offer.hasCondition && offer.priceJPY == 0 ? nil : offer.priceJPY
        }

        /// One product on its own, perhaps with a bonus: its price and the
        /// bonus belong in the product's row. A price that the offer's own
        /// words explain gets a row with those words.
        private mutating func addSingle(
            _ offer: ShinagakiAnalysis.Offer,
            productID: String,
            bonuses: [ShinagakiAnalysis.Offer.Content]
        ) {
            guard var row = rows[productID] else { return }
            let price = Self.price(of: offer)
            let otherName = offer.name.flatMap(Self.displayName).flatMap { name in
                row.name.map { Self.isSame(name, $0) } ?? false ? nil : name
            }
            let isConditional = offer.hasCondition && (offer.priceJPY == 0 || offer.type == "other")
            // "Set of 2", "With the book": not the price of the product.
            let isSpecial = isConditional || offer.type == "bundle" || offer.type == "complete_set"
            let isKnownPrice = price != nil && price == row.priceJPY
            let isOtherPrice = price != nil && row.priceJPY != nil && !isKnownPrice
            if let otherName, offer.priceJPY != nil, !isKnownPrice, isOtherPrice || isSpecial {
                var item = Item(name: otherName, priceJPY: price)
                addBonuses(bonuses, to: &item)
                place(item, after: productID)
                return
            }
            if !isConditional {
                if isOtherPrice {
                    conflicts.insert(productID)
                    row.priceJPY = nil
                } else if !conflicts.contains(productID) {
                    row.priceJPY = row.priceJPY ?? price
                }
            }
            addBonuses(bonuses, to: &row)
            rows[productID] = row
        }

        private mutating func place(_ item: Item, after productID: String?) {
            if let productID {
                sets[productID, default: []].append(item)
            } else {
                trailingSets.append(item)
            }
        }

        private mutating func addBonuses(_ bonuses: [ShinagakiAnalysis.Offer.Content], to item: inout Item) {
            for bonus in bonuses {
                guard let entry = entries([bonus])?.first else { continue }
                named.insert(bonus.productID)
                if !item.bonuses.contains(entry) { item.bonuses.append(entry) }
            }
        }

        /// Nil when one of the products is unclear.
        private func entries(_ contents: [ShinagakiAnalysis.Offer.Content]) -> [Entry]? {
            let entries = contents.compactMap { content in
                products[content.productID].flatMap(Self.name(of:)).map {
                    Entry(name: $0, quantity: max(1, content.quantity))
                }
            }
            return entries.count == contents.count ? entries : nil
        }

        /// The item's name, or its type when the picture gives it no name.
        private static func name(of product: ShinagakiAnalysis.Product) -> String? {
            product.name.flatMap(displayName) ?? product.productType.flatMap(displayName)
        }

        /// Pictures and labels mix full-width and half-width characters.
        private static func folded(_ name: String) -> String {
            name.folding(options: [.widthInsensitive, .caseInsensitive], locale: nil)
                .filter { !$0.isWhitespace }
        }

        private static func isSame(_ name: String, _ other: String) -> Bool {
            folded(name) == folded(other)
        }

        private static func isPart(_ name: String, of other: String) -> Bool {
            folded(other).contains(folded(name))
        }

        private static func displayName(_ text: String) -> String? {
            let words = text.split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            return words.isEmpty ? nil : words.joined(separator: " ")
        }
    }
}
