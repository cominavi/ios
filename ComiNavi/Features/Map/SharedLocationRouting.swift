import Foundation

/// Decides what a pending shared location does when the Comiket list or the
/// open catalog changes. The map shows and acknowledges the location once
/// its Comiket is open.
struct SharedLocationRouting {
    enum Trigger {
        /// A link arrived, or another catalog opened.
        case requestOrCatalogChanged
        case eventListSettled
    }

    enum Step: Equatable {
        case show
        case open(CatalogEvent)
        case wait
        case fail(SharedLocationInbox.Issue)
    }

    /// The link that waits for the Comiket list. Only this one may act when
    /// the list settles, so a refresh never moves the user by itself.
    private var heldRequestID: UUID?
    /// The link that already opened its Comiket. A switch that the user
    /// cancelled or that failed does not start again.
    private var openedRequestID: UUID?

    @MainActor
    mutating func step(
        for request: SharedLocationInbox.Request,
        openEventNumber: Int,
        library: CatalogLibrary,
        trigger: Trigger
    ) -> Step {
        if trigger == .eventListSettled, heldRequestID != request.id { return .wait }

        let number = request.location.eventNumber
        guard openEventNumber != number else {
            heldRequestID = nil
            return .show
        }
        guard openedRequestID != request.id else { return .wait }
        if let event = library.events.first(where: { $0.number == number }) {
            heldRequestID = nil
            openedRequestID = request.id
            return .open(event)
        }
        // The list may be older than the link. One refresh decides.
        if heldRequestID != request.id {
            heldRequestID = request.id
            library.refreshEvents()
        }
        guard library.isEventListSettled else { return .wait }
        heldRequestID = nil
        return .fail(
            library.eventListRefreshFailed
                ? .eventListUnavailable(number)
                : .unsupportedEvent(number)
        )
    }
}
