import Observation

/// Holds back the change to today's day until the person is back on Map or
/// Explore. A return to the app while a circle page, a search or a sheet is
/// open must not change the day under it.
///
/// Only `openings` is observed. The views report every page and sheet here,
/// and an observed report would update the whole app shell each time.
@MainActor
@Observable
final class TodaysDayGate {
    /// Counts the moments when today's day must show now.
    private(set) var openings = 0

    @ObservationIgnored private var isWaiting = false
    @ObservationIgnored private var tab: AppTab?
    @ObservationIgnored private var showsDaySheet = false
    @ObservationIgnored private var tabsWithDetail: Set<AppTab> = []

    /// The person came back to the app. `isDue` is false when today's day
    /// was already used, and then nothing waits.
    func returnToApp(isDue: Bool) {
        isWaiting = isDue
        openIfPossible()
    }

    func show(_ tab: AppTab) {
        self.tab = tab
        openIfPossible()
    }

    func setShowsDaySheet(_ shows: Bool) {
        showsDaySheet = shows
        openIfPossible()
    }

    /// Whether `tab` shows a circle page, a search or a sheet.
    func setShowsDetail(_ shows: Bool, in tab: AppTab) {
        if shows {
            tabsWithDetail.insert(tab)
        } else {
            tabsWithDetail.remove(tab)
        }
        openIfPossible()
    }

    private func openIfPossible() {
        guard isWaiting, !showsDaySheet,
              let tab, tab == .map || tab == .explore,
              !tabsWithDetail.contains(tab)
        else { return }
        isWaiting = false
        openings += 1
    }
}
