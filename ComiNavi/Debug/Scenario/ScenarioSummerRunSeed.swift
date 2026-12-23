#if DEBUG
import Foundation

// `summer-run`: Mika's group for the summer event, with every item status
// and every kind of decision in docs/design/shared-plans-v2.md (§3.3, §3.6,
// §9.9). Japanese item names are data as people type them, so this file is
// on the CJK allowlist (Scripts/xcstrings-allowlist.txt).

extension ScenarioSeed {
    private static let summerShinkanSet = "新刊セット"
    private static let summerStand = "アクスタ"
    private static let summerShinkan = "新刊"
    private static let summerBacklist = "既刊セット"
    private static let summerShikishi = "色紙"
    private static let summerGoods = "グッズセット"

    /// The communication key that marks an item sold out (§3.5).
    static func soldOutKey(item: String) -> String {
        "so1.\(SharedPlanItemKey.hash(key: SharedPlanItemKey.key(for: item), splitPrice: nil))"
    }

    /// The communication key of the price paid for an item (§3.5).
    static func pricePaidKey(item: String) -> String {
        "pp.\(SharedPlanItemKey.hash(key: SharedPlanItemKey.key(for: item), splitPrice: nil))"
    }

    /// Six friends, Day 1 West and Day 2 East. Kai joined, took Sora's
    /// goods and left, so one want has a buyer who is no longer in the plan.
    static let summerRun = ScenarioPlanSeed(
        key: "S",
        id: ScenarioID.lowercaseUUID("plan:S"),
        name: text("Summer Run", ja: "夏コミ巡回"),
        members: [
            ScenarioCast.mika, ScenarioCast.aoi, ScenarioCast.ren,
            ScenarioCast.hina, ScenarioCast.sora, ScenarioCast.yuki,
            ScenarioCast.kai,
        ],
        lifecycle: .active,
        steps: {
            let (mika, aoi, ren, hina, sora, yuki, kai) = (
                ScenarioCast.mika, ScenarioCast.aoi, ScenarioCast.ren,
                ScenarioCast.hina, ScenarioCast.sora, ScenarioCast.yuki,
                ScenarioCast.kai
            )
            func both(_ edits: (ScenarioMember, ScenarioEdit)...) -> ScenarioStep {
                .concurrent(edits.map { ScenarioAuthoredEdit(actor: $0.0, edit: $0.1) })
            }
            return [
                // Day 1, West.
                .by(mika, .addCircle(wcID: smycke)),
                .by(mika, .addCircle(wcID: gloomySunday)),
                .by(hina, .addCircle(wcID: noukouchi)),
                .by(aoi, .addCircle(wcID: credensCredit)),
                .by(hina, .addCircle(wcID: purinNoFuta)),
                .by(yuki, .addCircle(wcID: sabotagest)),
                .by(aoi, .addCircle(wcID: sakuraDream)),
                // Day 2, East.
                .by(aoi, .addCircle(wcID: ichigoUraraka)),
                .by(mika, .addCircle(wcID: studioA)),
                .by(sora, .addCircle(wcID: kensouOgawa)),
                .by(mika, .addCircle(wcID: gadgetKoubou)),

                // smycke 新刊セット, three wanters: Aoi bought Mika's two, Sora
                // is buying Hina's, nobody has Ren's yet. "Needs a buyer for Ren".
                .by(mika, .want(need: "s-mika-set", wcID: smycke, item: summerShinkanSet, price: 1_500, quantity: 2)),
                .by(ren, .want(need: "s-ren-set", wcID: smycke, item: summerShinkanSet, price: 1_500, quantity: 1)),
                .by(hina, .want(need: "s-hina-set", wcID: smycke, item: summerShinkanSet, price: 1_500, quantity: 1)),
                .by(aoi, .assign(need: "s-mika-set", wcID: smycke, buyer: aoi, quantity: 2)),
                .by(sora, .assign(need: "s-hina-set", wcID: smycke, buyer: sora, quantity: 1)),
                .by(aoi, .fulfil(need: "s-mika-set", wcID: smycke, quantity: 2)),
                // smycke アクスタ: "You're buying".
                .by(yuki, .want(need: "s-yuki-stand", wcID: smycke, item: summerStand, price: 1_000, quantity: 1)),
                .by(mika, .assign(need: "s-yuki-stand", wcID: smycke, buyer: mika, quantity: 1)),
                .by(mika, .memo(wcID: smycke, text: text("Wall circle. The line starts outside, by the shutter.", ja: "壁サー。列はシャッター前の外から"))),

                // gloomySunday アクスタ: "Bought by you".
                .by(aoi, .want(need: "s-aoi-stand", wcID: gloomySunday, item: summerStand, price: 1_000, quantity: 1)),
                .by(yuki, .want(need: "s-yuki-stand-gs", wcID: gloomySunday, item: summerStand, price: 1_000, quantity: 1)),
                .by(mika, .assign(need: "s-aoi-stand", wcID: gloomySunday, buyer: mika, quantity: 1)),
                .by(mika, .assign(need: "s-yuki-stand-gs", wcID: gloomySunday, buyer: mika, quantity: 1)),
                .by(mika, .fulfil(need: "s-aoi-stand", wcID: gloomySunday, quantity: 1)),
                .by(mika, .fulfil(need: "s-yuki-stand-gs", wcID: gloomySunday, quantity: 1)),
                // gloomySunday グッズセット: Kai took it, then left the plan.
                // "Needs a buyer (Kai left)".
                .by(sora, .want(need: "s-sora-goods", wcID: gloomySunday, item: summerGoods, price: 2_500, quantity: 1)),
                .by(kai, .assign(need: "s-sora-goods", wcID: gloomySunday, buyer: kai, quantity: 1)),

                // noukouchi: everything sold out, reported by Hina.
                // "Sold out (whole circle) · Hina".
                .by(hina, .memo(wcID: noukouchi, text: text("Opens 10:30. Cash only.", ja: "10時半開始、現金のみ"))),
                .by(sora, .want(need: "s-sora-book", wcID: noukouchi, item: summerShinkan, price: 800, quantity: 1)),
                .by(ren, .assign(need: "s-sora-book", wcID: noukouchi, buyer: ren, quantity: 1)),
                .by(hina, .outcome(wcID: noukouchi, .unavailable)),

                // credensCredit 新刊: Aoi and Sora each recorded Yuki's one
                // copy at once, offline. A double-bought decision.
                .by(yuki, .want(need: "s-yuki-book", wcID: credensCredit, item: summerShinkan, price: 800, quantity: 1)),
                .by(aoi, .assign(need: "s-yuki-book", wcID: credensCredit, buyer: aoi, quantity: 1)),
                both(
                    (aoi, .fulfil(need: "s-yuki-book", wcID: credensCredit, quantity: 1)),
                    (sora, .fulfil(need: "s-yuki-book", wcID: credensCredit, quantity: 1))
                ),

                // purinNoFuta 既刊セット: Ren got one of Hina's two before it
                // sold out. "Sold out · 1 of 2 bought".
                .by(hina, .want(need: "s-hina-back", wcID: purinNoFuta, item: summerBacklist, price: 2_000, quantity: 2)),
                .by(ren, .assign(need: "s-hina-back", wcID: purinNoFuta, buyer: ren, quantity: 2)),
                .by(ren, .fulfil(need: "s-hina-back", wcID: purinNoFuta, quantity: 1)),
                .by(ren, .mark(wcID: purinNoFuta, key: soldOutKey(item: summerBacklist), value: .boolean(true))),

                // sabotagest 既刊セット: "Nobody's buying yet".
                .by(yuki, .want(need: "s-yuki-back", wcID: sabotagest, item: summerBacklist, price: 1_000, quantity: 1)),

                // sakuraDream 色紙: Ren and Sora both took Aoi's one copy at
                // once. An over-claimed want: "Ren and Sora both buying".
                .by(aoi, .want(need: "s-aoi-card", wcID: sakuraDream, item: summerShikishi, price: 3_000, quantity: 1)),
                both(
                    (ren, .assign(need: "s-aoi-card", wcID: sakuraDream, buyer: ren, quantity: 1)),
                    (sora, .assign(need: "s-aoi-card", wcID: sakuraDream, buyer: sora, quantity: 1))
                ),

                // yanadaCyberspace: Hina and Yuki added the circle at the same
                // time, each with a want. A circle added twice.
                both(
                    (hina, .addCircle(wcID: yanadaCyberspace)),
                    (yuki, .addCircle(wcID: yanadaCyberspace)),
                    (hina, .want(need: "s-hina-yanada", wcID: yanadaCyberspace, item: summerShinkan, price: 700, quantity: 1)),
                    (yuki, .want(need: "s-yuki-yanada", wcID: yanadaCyberspace, item: summerGoods, price: 1_500, quantity: 1))
                ),

                // Day 2. ichigoUraraka 新刊: Aoi bought Yuki's for ¥1,000.
                // "Bought by Aoi".
                .by(yuki, .want(need: "s-yuki-ichigo", wcID: ichigoUraraka, item: summerShinkan, price: 1_000, quantity: 1)),
                .by(aoi, .assign(need: "s-yuki-ichigo", wcID: ichigoUraraka, buyer: aoi, quantity: 1)),
                .by(aoi, .fulfil(need: "s-yuki-ichigo", wcID: ichigoUraraka, quantity: 1)),
                .by(aoi, .mark(wcID: ichigoUraraka, key: pricePaidKey(item: summerShinkan), value: .integer(1_000))),
                // studioA グッズセット: "Ren is buying both · 1 of 2 bought".
                .by(hina, .want(need: "s-hina-studio", wcID: studioA, item: summerGoods, price: 2_500, quantity: 2)),
                .by(ren, .assign(need: "s-hina-studio", wcID: studioA, buyer: ren, quantity: 2)),
                .by(ren, .fulfil(need: "s-hina-studio", wcID: studioA, quantity: 1)),
                // kensouOgawa 新刊: Hina is buying Mika's and Sora's.
                .by(mika, .want(need: "s-mika-kensou", wcID: kensouOgawa, item: summerShinkan, price: 1_000, quantity: 1)),
                .by(sora, .want(need: "s-sora-kensou", wcID: kensouOgawa, item: summerShinkan, price: 1_000, quantity: 1)),
                .by(hina, .assign(need: "s-mika-kensou", wcID: kensouOgawa, buyer: hina, quantity: 1)),
                .by(hina, .assign(need: "s-sora-kensou", wcID: kensouOgawa, buyer: hina, quantity: 1)),
                // gadgetKoubou グッズセット: Mika's own want, nobody buying.
                .by(mika, .want(need: "s-mika-gadget", wcID: gadgetKoubou, item: summerGoods, price: 3_000, quantity: 1)),
                .by(mika, .memo(wcID: gadgetKoubou, text: text("Card OK. Ask for the summer set.", ja: "カード可。夏セットを頼む"))),
            ]
        }(),
        departed: [ScenarioCast.kai]
    )

    /// What friends do to Summer Run after launch in `live` and `step`
    /// modes: claims, purchases, a Me Too and a sold-out mark.
    static let summerRunPeerScript: [ScenarioStep] = {
        let (aoi, ren, hina, sora, yuki) = (
            ScenarioCast.aoi, ScenarioCast.ren, ScenarioCast.hina,
            ScenarioCast.sora, ScenarioCast.yuki
        )
        return [
            // A new item at the first circle: a row appears above everything
            // else on Day 1 (the scroll anchoring test, design §7.3).
            .by(yuki, .want(need: "s-yuki-keychain", wcID: smycke, item: "アクキー", price: 800, quantity: 1)),
            .by(aoi, .assign(need: "s-ren-set", wcID: smycke, buyer: aoi, quantity: 1)),
            .by(sora, .fulfil(need: "s-hina-set", wcID: smycke, quantity: 1)),
            .by(hina, .want(need: "s-hina-gadget", wcID: gadgetKoubou, item: summerGoods, price: 3_000, quantity: 1)),
            .by(ren, .fulfil(need: "s-hina-studio", wcID: studioA, quantity: 2)),
            .by(yuki, .mark(wcID: sabotagest, key: soldOutKey(item: summerBacklist), value: .boolean(true))),
            .by(aoi, .fulfil(need: "s-ren-set", wcID: smycke, quantity: 1)),
            .by(hina, .fulfil(need: "s-mika-kensou", wcID: kensouOgawa, quantity: 1)),
            .by(ren, .memo(wcID: credensCredit, text: text("Long line here. Coming back after East.", ja: "列が長いので東のあとで戻る"))),
        ]
    }()
}
#endif
