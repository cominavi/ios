import XCTest

/// The language and region a UI test runs the app in.
///
/// Assertions match localized labels, so a test that leaves the language to
/// the simulator fails on a simulator that is set to another language.
enum UITestLanguage {
    case english
    case japanese
    case simplifiedChinese
    case traditionalChinese
    case korean

    var launchArguments: [String] {
        switch self {
        case .english: ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        case .japanese: ["-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        case .simplifiedChinese: ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        case .traditionalChinese: ["-AppleLanguages", "(zh-Hant)", "-AppleLocale", "zh_TW"]
        case .korean: ["-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR"]
        }
    }
}

/// The tab the app opens on (`AppTab` in the app). The app restores the last
/// tab from scene storage, so without one a test starts on the tab where the
/// previous test left the simulator.
enum UITestTab: String {
    case map
    case explore
    case plans
    case profile
}

extension XCUIApplication {
    /// The app under test. Every UI test builds its app here, so every launch
    /// starts in a known language and region and on a known tab, whatever
    /// the simulator or an earlier test left behind.
    ///
    /// Add fixture flags with `arguments` or with `launchArguments +=`.
    /// `Scripts/check` rejects `XCUIApplication()`, an assignment to
    /// `launchArguments`, and hand-written language or tab arguments anywhere
    /// else in ComiNaviUITests.
    ///
    /// - Parameter initialTab: `nil` leaves the tab to `arguments`, for the
    ///   agent driver, whose caller chooses the launch arguments.
    static func cominavi(
        _ arguments: [String] = [],
        language: UITestLanguage = .english,
        initialTab: UITestTab? = .map
    ) -> XCUIApplication {
        let app = XCUIApplication()
        let tab = initialTab.map { ["-cominavi-ui-testing-initial-tab", $0.rawValue] } ?? []
        app.launchArguments = language.launchArguments + tab + arguments
        return app
    }
}
