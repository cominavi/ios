import Foundation

/// The plan as a spreadsheet (design §5.12.1): one line per want, in
/// walking order, with who wants it, who is buying it and how many are
/// bought. A circle with nothing wanted has one line of its own.
enum SharedPlanSpreadsheet {
    /// The header row is Japanese when the app is in Japanese and English
    /// otherwise, so a sheet shared between friends reads the same.
    enum Language: Equatable, Sendable {
        case english
        case japanese

        static var app: Language {
            Bundle.main.preferredLocalizations.first?.hasPrefix("ja") == true ? .japanese : .english
        }

        var header: [String] {
            switch self {
            case .english:
                ["Day", "Hall", "Space", "Circle", "Item", "Price", "Wanted by", "Wanted", "Buyer", "Bought", "Sold out"]
            case .japanese:
                ["日", "ホール", "スペース", "サークル", "アイテム", "価格", "欲しい人", "欲しい数", "買う人", "買えた数", "完売"] // l10n-allow-cjk
            }
        }

        var yes: String { self == .japanese ? "はい" : "yes" } // l10n-allow-cjk
        var no: String { self == .japanese ? "いいえ" : "no" } // l10n-allow-cjk
    }

    /// What the catalog says about a circle, for its first columns.
    struct Place: Equatable, Sendable {
        var day: Int?
        var hall: String?
        var space: String?
        var name: String
    }

    static func rows(
        board: SharedPlanBoard,
        language: Language,
        place: (Int) -> Place
    ) -> [[String]] {
        var rows = [language.header]
        for circle in board.circles {
            let spot = place(circle.key.wcID)
            let lead = [
                spot.day.map(String.init) ?? "",
                spot.hall ?? "",
                spot.space ?? "",
                spot.name,
            ]
            let wants = circle.items.flatMap { item in item.wants.map { (item, $0) } }
            if wants.isEmpty {
                rows.append(lead + Array(repeating: "", count: language.header.count - lead.count))
                continue
            }
            for (item, want) in wants {
                let soldOut = item.soldOut != nil || circle.soldOut != nil
                rows.append(lead + [
                    item.name,
                    (item.price ?? want.unitPrice).map(String.init) ?? "",
                    name(want.requesterUserID, in: board),
                    String(want.wanted),
                    want.buyers.map { name($0.userID, in: board) }.joined(separator: ", "),
                    String(want.bought),
                    soldOut ? language.yes : language.no,
                ])
            }
        }
        return rows
    }

    /// UTF-8 with a byte order mark and CRLF line ends, which Excel and
    /// Numbers both open with Japanese text intact.
    static func csv(_ rows: [[String]]) -> Data {
        var data = Data([0xEF, 0xBB, 0xBF])
        let text = rows.map { $0.map(field).joined(separator: ",") }.joined(separator: "\r\n")
        data.append(Data((text + "\r\n").utf8))
        return data
    }

    /// "Summer run.csv", with characters a file name cannot hold replaced.
    static func fileName(planName: String) -> String {
        let cleaned = planName
            .components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.newlines))
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        return (cleaned.isEmpty ? "Plan" : String(cleaned.prefix(120))) + ".csv"
    }

    private static func name(_ userID: String, in board: SharedPlanBoard) -> String {
        board.member(userID)?.displayName ?? ""
    }

    private static func field(_ value: String) -> String {
        guard value.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) else { return value }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
