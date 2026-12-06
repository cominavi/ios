import Foundation

/// Copies favorites to Circle.ms on its own while "Copy Automatically" is on:
/// after this device's favorite changes reach ComiNavi, and when the app
/// opens. The copy runs through the service, which holds the Circle.ms
/// connection, whichever tab is open.
@MainActor
final class CirclemsAutoCopy {
    static let shared = CirclemsAutoCopy()

    private weak var catalogLibrary: CatalogLibrary?
    private var observer: (any NSObjectProtocol)?
    private var scheduledCopy: Task<Void, Never>?

    /// Starts listening for sent favorite changes. Calling it again only
    /// updates the catalog library.
    func start(catalogLibrary: CatalogLibrary) {
        self.catalogLibrary = catalogLibrary
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: .cominaviFavoritesSent,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.favoritesSent(at: Date())
            }
        }
    }

    /// The app became active, or a catalog finished opening.
    func copyIfDue() {
        guard let (store, dataSource) = target() else { return }
        Task { await store.copyIfDue(dataSource: dataSource) }
    }

    private func favoritesSent(at date: Date) {
        guard let (store, _) = target(),
              let copyDate = CirclemsCopyStore.copyDate(afterChangeAt: date, lastOutcome: store.lastOutcome)
        else { return }
        scheduledCopy?.cancel()
        scheduledCopy = Task { [weak self] in
            let delay = copyDate.timeIntervalSinceNow
            if delay > 0 {
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            }
            guard let self else { return }
            // Once copying begins, a change sent meanwhile, even by this
            // copy's own sync, schedules a copy of its own instead of
            // cancelling this one.
            self.scheduledCopy = nil
            // A copy since the change, such as Copy Now, may already have
            // carried it.
            guard let (store, dataSource) = self.target(),
                  let eventNumber = dataSource.loadedComiketNumber,
                  !CirclemsCopyStore.hasCopied(changeAt: date, eventNumber: eventNumber, lastOutcome: store.lastOutcome)
            else { return }
            await store.copy(dataSource: dataSource)
        }
    }

    /// The signed-in account's copy store and the open catalog, when
    /// copying is on and nothing stands in its way.
    private func target() -> (CirclemsCopyStore, CirclemsDataSource)? {
        let profileStore = AppData.profileStore
        guard profileStore.isIdentityVerified,
              let profile = profileStore.profile,
              profile.identities.contains(where: { $0.provider == "circlems" }),
              let dataSource = catalogLibrary?.dataSource
        else { return nil }
        let store = CirclemsCopyStore.shared(for: profile.id)
        guard store.isEnabled, store.lastOutcome?.kind != .needsSignIn else { return nil }
        return (store, dataSource)
    }
}
