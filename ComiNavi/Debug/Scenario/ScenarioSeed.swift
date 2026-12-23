#if DEBUG
import Foundation

// The scenario world's content. Japanese item names and X accounts are data
// as people type them, so this file is on the CJK allowlist
// (Scripts/xcstrings-allowlist.txt). Circles are real C104 circles from the
// bundled demo catalog, keyed by their public WCId.

/// One edit by one member, applied through that member's own replica.
enum ScenarioEdit: Sendable {
    case addCircle(wcID: Int)
    /// A new need whose requester is the actor ("I want", "Me too").
    case want(need: String, wcID: Int, item: String, price: Int?, quantity: Int)
    case setWanted(need: String, wcID: Int, quantity: Int)
    /// "I'll get it", or assigning a friend as the buyer.
    case assign(need: String, wcID: Int, buyer: ScenarioMember, quantity: Int)
    /// "Got it": the need-level bought count.
    case fulfil(need: String, wcID: Int, quantity: Int)
    case memo(wcID: Int, text: String)
    case outcome(wcID: Int, SharedPlanMemberOutcome)
    /// Any other communication field, such as a sold-out or price mark.
    case mark(wcID: Int, key: String, value: SharedPlanJSONValue)
}

struct ScenarioAuthoredEdit: Sendable {
    let actor: ScenarioMember
    let edit: ScenarioEdit
}

enum ScenarioStep: Sendable {
    case edit(ScenarioAuthoredEdit)
    /// Edits forked from the same document heads and then merged: a real
    /// Automerge conflict, exactly as two offline phones would make it.
    case concurrent([ScenarioAuthoredEdit])

    static func by(_ actor: ScenarioMember, _ edit: ScenarioEdit) -> ScenarioStep {
        .edit(ScenarioAuthoredEdit(actor: actor, edit: edit))
    }

    var edits: [ScenarioAuthoredEdit] {
        switch self {
        case .edit(let edit): [edit]
        case .concurrent(let edits): edits
        }
    }
}

struct ScenarioPlanSeed: Sendable {
    let key: String
    let id: String
    let name: String
    /// Join order; the first member is the owner.
    let members: [ScenarioMember]
    let lifecycle: SharedPlanLifecycle
    let steps: [ScenarioStep]
    /// Members who left the plan after the steps.
    var departed: [ScenarioMember] = []

    var owner: ScenarioMember { members[0] }
}

enum ScenarioSeed {
    static let comiketNo = 104
    /// The evening before C104 day 1, when the friends planned.
    static let authoredBase = Date(timeIntervalSince1970: 1_723_284_000) // 2024-08-10 19:00 JST
    static let inviteToken = "scnInvite01A"

    // Day 1, West 2 wall, block あ (plan A).
    static let smycke = 19_016_572
    static let gloomySunday = 19_019_013
    static let noukouchi = 19_002_241
    static let credensCredit = 19_016_750
    static let purinNoFuta = 19_016_052
    static let sabotagest = 19_000_612
    static let sakuraDream = 19_009_733
    static let yanadaCyberspace = 19_019_574
    /// Added later by a live peer.
    static let irukaGoya = 19_005_943

    // Day 2, East 1 (plan B).
    static let ichigoUraraka = 19_023_725
    static let studioA = 19_000_826
    static let kensouOgawa = 19_002_261
    static let gadgetKoubou = 19_012_781

    // Day 1, East 2 (plan C).
    static let kakiNoTane = 19_000_246
    /// The b space of 柿の種一粒, which has East Ｎ01a and b.
    static let kakiNoTaneSpaceB = 19_000_247
    static let remnants = 19_023_379

    // Day 2, East 123 wall (plan D, the invitation).
    static let yamadaIchizoku = 19_002_498
    static let kinokoNomi = 19_008_504
    static let essentia = 19_023_744

    /// The English text, or the Japanese one while the fictional catalog of
    /// the App Store screenshots is on (`ScenarioFictionalCatalog`).
    static func text(_ english: String, ja japanese: String) -> String {
        ScenarioFictionalCatalog.current == nil ? english : japanese
    }

    private static let shinkanSet = "新刊セット"
    private static let acrylicStand = "アクスタ"
    private static let shinkan = "新刊"
    private static let kikanSet = "既刊セット"
    private static let shikishi = "色紙"
    private static let goodsSet = "グッズセット"

    static let planA = ScenarioPlanSeed(
        key: "A",
        id: ScenarioID.lowercaseUUID("plan:A"),
        name: text("Day 1 West", ja: "1日目 西ホール"),
        members: [
            ScenarioCast.mika, ScenarioCast.aoi, ScenarioCast.ren,
            ScenarioCast.hina, ScenarioCast.sora, ScenarioCast.yuki,
        ],
        lifecycle: .active,
        steps: {
            let (mika, aoi, ren, hina, sora, yuki) = (
                ScenarioCast.mika, ScenarioCast.aoi, ScenarioCast.ren,
                ScenarioCast.hina, ScenarioCast.sora, ScenarioCast.yuki
            )
            return [
                .by(mika, .addCircle(wcID: smycke)),
                .by(mika, .addCircle(wcID: gloomySunday)),
                .by(mika, .addCircle(wcID: noukouchi)),
                .by(mika, .addCircle(wcID: credensCredit)),
                .by(mika, .addCircle(wcID: purinNoFuta)),
                .by(aoi, .addCircle(wcID: sabotagest)),
                .by(aoi, .addCircle(wcID: sakuraDream)),
                .by(aoi, .addCircle(wcID: yanadaCyberspace)),
                // Three friends want the same set at smycke.
                .by(mika, .want(need: "mika-set", wcID: smycke, item: shinkanSet, price: 1_500, quantity: 2)),
                .by(ren, .want(need: "ren-set", wcID: smycke, item: shinkanSet, price: 1_500, quantity: 1)),
                .by(hina, .want(need: "hina-set", wcID: smycke, item: shinkanSet, price: 1_500, quantity: 1)),
                .by(aoi, .assign(need: "mika-set", wcID: smycke, buyer: aoi, quantity: 2)),
                .by(sora, .assign(need: "hina-set", wcID: smycke, buyer: sora, quantity: 1)),
                .by(aoi, .want(need: "aoi-stand", wcID: gloomySunday, item: acrylicStand, price: 1_000, quantity: 1)),
                .by(yuki, .want(need: "yuki-stand", wcID: gloomySunday, item: acrylicStand, price: 1_000, quantity: 1)),
                .by(mika, .assign(need: "aoi-stand", wcID: gloomySunday, buyer: mika, quantity: 1)),
                .by(mika, .assign(need: "yuki-stand", wcID: gloomySunday, buyer: mika, quantity: 1)),
                .by(mika, .memo(wcID: noukouchi, text: text("Opens 10:30. Cash only. Go here first, it sold out by noon last time.", ja: "10時半開始、現金のみ。前回は昼に完売したので最初に行く"))),
                .by(mika, .outcome(wcID: noukouchi, .deferred)),
                .by(ren, .want(need: "ren-book", wcID: credensCredit, item: shinkan, price: 800, quantity: 3)),
                .by(aoi, .assign(need: "ren-book", wcID: credensCredit, buyer: aoi, quantity: 3)),
                .by(hina, .want(need: "hina-back", wcID: purinNoFuta, item: kikanSet, price: 2_000, quantity: 1)),
                .by(yuki, .want(need: "yuki-back", wcID: sabotagest, item: kikanSet, price: 1_000, quantity: 1)),
                .by(hina, .want(need: "hina-card", wcID: sakuraDream, item: shikishi, price: 3_000, quantity: 1)),
                .by(hina, .assign(need: "hina-card", wcID: sakuraDream, buyer: hina, quantity: 1)),
                // The morning of day 1.
                .by(aoi, .fulfil(need: "mika-set", wcID: smycke, quantity: 1)),
                .by(sora, .fulfil(need: "hina-set", wcID: smycke, quantity: 1)),
                .by(hina, .outcome(wcID: purinNoFuta, .unavailable)),
                // Aoi and Sora both record Ren's books at once, offline.
                .concurrent([
                    ScenarioAuthoredEdit(actor: aoi, edit: .fulfil(need: "ren-book", wcID: credensCredit, quantity: 3)),
                    ScenarioAuthoredEdit(actor: sora, edit: .fulfil(need: "ren-book", wcID: credensCredit, quantity: 2)),
                ]),
            ]
        }()
    )

    static let planB = ScenarioPlanSeed(
        key: "B",
        id: ScenarioID.lowercaseUUID("plan:B"),
        name: text("Day 2 Sweets", ja: "2日目 東ホール"),
        members: [ScenarioCast.aoi, ScenarioCast.mika, ScenarioCast.yuki],
        lifecycle: .active,
        steps: {
            let (mika, aoi, yuki) = (ScenarioCast.mika, ScenarioCast.aoi, ScenarioCast.yuki)
            return [
                .by(aoi, .addCircle(wcID: ichigoUraraka)),
                .by(aoi, .addCircle(wcID: studioA)),
                .by(aoi, .addCircle(wcID: kensouOgawa)),
                .by(aoi, .addCircle(wcID: gadgetKoubou)),
                .by(yuki, .want(need: "yuki-book", wcID: ichigoUraraka, item: shinkan, price: 1_000, quantity: 1)),
                .by(mika, .want(need: "mika-goods", wcID: studioA, item: goodsSet, price: 2_500, quantity: 1)),
                .by(aoi, .assign(need: "yuki-book", wcID: ichigoUraraka, buyer: aoi, quantity: 1)),
            ]
        }()
    )

    static let planC = ScenarioPlanSeed(
        key: "C",
        id: ScenarioID.lowercaseUUID("plan:C"),
        name: text("C104 trial", ja: "C104 おためし"),
        members: [ScenarioCast.mika, ScenarioCast.ren],
        lifecycle: .archived,
        steps: [
            .by(ScenarioCast.mika, .addCircle(wcID: kakiNoTane)),
            .by(ScenarioCast.mika, .addCircle(wcID: remnants)),
        ]
    )

    /// Owned by Ren. Mika is not a member until she accepts the invitation.
    static let planD = ScenarioPlanSeed(
        key: "D",
        id: ScenarioID.lowercaseUUID("plan:D"),
        name: text("Day 2 Kabe", ja: "2日目 壁サークル"),
        members: [ScenarioCast.ren, ScenarioCast.hina],
        lifecycle: .active,
        steps: {
            let (ren, hina) = (ScenarioCast.ren, ScenarioCast.hina)
            return [
                .by(ren, .addCircle(wcID: yamadaIchizoku)),
                .by(ren, .addCircle(wcID: kinokoNomi)),
                .by(hina, .addCircle(wcID: essentia)),
                .by(ren, .want(need: "ren-set", wcID: yamadaIchizoku, item: shinkanSet, price: 1_500, quantity: 2)),
                .by(hina, .want(need: "hina-stand", wcID: essentia, item: acrylicStand, price: 1_200, quantity: 1)),
            ]
        }()
    )

    /// What friends do to plan A after launch in `live` and `step` modes,
    /// one step at a time.
    static let peerScript: [ScenarioStep] = {
        let (aoi, ren, hina, sora, yuki) = (
            ScenarioCast.aoi, ScenarioCast.ren, ScenarioCast.hina,
            ScenarioCast.sora, ScenarioCast.yuki
        )
        return [
            .by(yuki, .want(need: "yuki-set", wcID: smycke, item: shinkanSet, price: 1_500, quantity: 1)),
            .by(aoi, .assign(need: "ren-set", wcID: smycke, buyer: aoi, quantity: 1)),
            .by(aoi, .fulfil(need: "mika-set", wcID: smycke, quantity: 2)),
            .by(sora, .outcome(wcID: sabotagest, .unavailable)),
            .by(ren, .addCircle(wcID: irukaGoya)),
            .by(ren, .want(need: "ren-iruka", wcID: irukaGoya, item: shinkan, price: 700, quantity: 1)),
            .by(sora, .memo(wcID: credensCredit, text: text("Long line here. Coming back after East.", ja: "列が長いので東のあとで戻る"))),
            .by(hina, .assign(need: "yuki-set", wcID: smycke, buyer: hina, quantity: 1)),
            .concurrent([
                ScenarioAuthoredEdit(actor: aoi, edit: .setWanted(need: "yuki-set", wcID: smycke, quantity: 2)),
                ScenarioAuthoredEdit(actor: ren, edit: .setWanted(need: "yuki-set", wcID: smycke, quantity: 3)),
            ]),
            .by(yuki, .setWanted(need: "yuki-stand", wcID: gloomySunday, quantity: 2)),
        ]
    }()

    static func plans(for scenario: AppScenario.Name) -> [ScenarioPlanSeed] {
        switch scenario {
        case .signedOut, .signedIn, .xImport: []
        case .team, .teamLive: [planA, planB, planC]
        case .invite: [planA, planB, planC, planD]
        case .summerRun, .summerRunNoLease, .summerRunUnsent: [summerRun]
        }
    }

    /// The plan friends edit after launch, and what they do to it.
    static func peerPlan(for scenario: AppScenario.Name) -> (plan: ScenarioPlanSeed, script: [ScenarioStep])? {
        switch scenario {
        case .signedOut, .signedIn, .xImport: nil
        case .team, .teamLive, .invite: (planA, peerScript)
        case .summerRun, .summerRunNoLease, .summerRunUnsent: (summerRun, summerRunPeerScript)
        }
    }

    // MARK: - Import from X

    /// An X account that the import returns. `wcIDs` are the public IDs of
    /// the demo catalog's C104 spaces whose links name the account: two for
    /// a circle with two spaces, as a real search finds them.
    struct XAccount: Sendable {
        let userName: String
        let name: String
        let wcIDs: [Int]
    }

    static let xAccounts: [XAccount] = [
        XAccount(userName: "kasei_428", name: "カセイ", wcIDs: [smycke]),
        XAccount(userName: "hoshino_draws", name: "Hoshino", wcIDs: []),
        XAccount(userName: "gs_circle", name: "BRAYAN", wcIDs: [gloomySunday]),
        XAccount(userName: "mochi_daily", name: "もち", wcIDs: []),
        XAccount(userName: "tsuki_sketch", name: "Tsuki", wcIDs: []),
        XAccount(userName: "tazikara", name: "畑下 田んぼ", wcIDs: [noukouchi]),
        XAccount(userName: "kuro_neko_art", name: "くろねこ", wcIDs: []),
        XAccount(userName: "umi_no_oto", name: "海の音", wcIDs: []),
        XAccount(userName: "Credens_Credit", name: "朽木 唯", wcIDs: [credensCredit]),
        XAccount(userName: "sakura_print", name: "Sakura Print", wcIDs: []),
        XAccount(userName: "yoru_cafe", name: "夜カフェ", wcIDs: []),
        XAccount(userName: "jumtakeshi", name: "じゅン", wcIDs: [purinNoFuta]),
        XAccount(userName: "pixel_kaze", name: "pixel kaze", wcIDs: []),
        XAccount(userName: "natsu_matsuri_k", name: "なつまつり", wcIDs: []),
        XAccount(userName: "boyonchan", name: "ぼよん", wcIDs: [sakuraDream]),
        XAccount(userName: "aozora_note", name: "あおぞら", wcIDs: []),
        XAccount(userName: "momo_illust", name: "もも", wcIDs: []),
        XAccount(userName: "kumo_studio", name: "Kumo Studio", wcIDs: []),
        XAccount(userName: "DORUKO4", name: "どるこ", wcIDs: [irukaGoya]),
        XAccount(userName: "hikari_doujin", name: "ひかり", wcIDs: []),
        XAccount(userName: "shiro_usagi_k", name: "しろうさぎ", wcIDs: []),
        XAccount(userName: "tanuki_works", name: "Tanuki Works", wcIDs: []),
        XAccount(userName: "ancoromochi0721", name: "あんころもち", wcIDs: [19_015_516]),
        XAccount(userName: "neon_tokyo_c", name: "NEON TOKYO", wcIDs: []),
        XAccount(userName: "ame_furu_hi", name: "雨の日", wcIDs: []),
        XAccount(userName: "koharu_pen", name: "こはる", wcIDs: []),
        XAccount(userName: "narnashi_", name: "柿野なしこ", wcIDs: [kakiNoTane, kakiNoTaneSpaceB]),
        XAccount(userName: "fuyu_no_hoshi", name: "冬の星", wcIDs: []),
        XAccount(userName: "kitsune_lab", name: "Kitsune Lab", wcIDs: []),
        XAccount(userName: "shiriya_shiriya", name: "シリ蔵", wcIDs: [remnants]),
        XAccount(userName: "riku_gamedev", name: "Riku", wcIDs: []),
        XAccount(userName: "mizu_iro_k", name: "みずいろ", wcIDs: []),
        XAccount(userName: "yumiyunoaka", name: "ゆうみ", wcIDs: [19_005_091]),
        XAccount(userName: "hana_bira_7", name: "はなびら", wcIDs: []),
        XAccount(userName: "sora_tobu_ink", name: "空とぶインク", wcIDs: []),
        XAccount(userName: "yume_kobo_z", name: "夢工房", wcIDs: []),
        XAccount(userName: "Michino934", name: "みちのく", wcIDs: [19_004_453]),
        XAccount(userName: "ginga_tetsu_k", name: "ぎんが", wcIDs: []),
        XAccount(userName: "kaze_no_uta", name: "風の歌", wcIDs: []),
        XAccount(userName: "ichigo_milk_c", name: "いちごみるく", wcIDs: []),
    ]

    static let xUserName = "mika_c104"
}
#endif
