import SwiftUI

/// Add to Plan (design §5.8): pick circles from your favorites or a search
/// of the whole catalog and add them in one batch. One circle goes on to
/// "What do you want at …?".
struct SharedPlanAddCirclesSheet: View {
    /// Where the sheet was opened from, which decides whether search starts
    /// focused.
    enum Start: Hashable {
        /// The Plan screen's `plus`: search is focused unless you have
        /// favorites to add, which the keyboard would cover.
        case plus
        /// "Search Circles" in the empty plan.
        case search
        /// "Add from Favorites" in the empty plan.
        case favorites
    }

    let model: SharedPlanPlanModel
    let start: Start
    /// Opens Circle.ms favorites import, when Circle.ms is linked.
    let importCirclemsFavorites: (() -> Void)?

    @State private var query = ""
    @State private var isSearchPresented: Bool
    @State private var selection: Set<Int> = []
    @State private var favorites: [Int]?
    @State private var results: [Int] = []
    @State private var search: SharedPlanCircleSearch?
    @State private var isAdding = false
    @State private var confirmsDiscard = false
    @State private var path: [Int] = []
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appHapticFeedback) private var hapticFeedback

    init(
        model: SharedPlanPlanModel,
        start: Start,
        importCirclemsFavorites: (() -> Void)?
    ) {
        self.model = model
        self.start = start
        self.importCirclemsFavorites = importCirclemsFavorites
        _isSearchPresented = State(initialValue: start == .search)
    }

    /// Nothing to pick from yet: no favorite left to add and nothing to
    /// import, so the sheet says what the search is for instead of
    /// standing empty.
    private var showsSearchHint: Bool {
        trimmedQuery.isEmpty && favorites != nil && favoritesToAdd.isEmpty && importCirclemsFavorites == nil
    }

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var inPlan: Set<Int> {
        Set(model.board?.circles.map(\.key.wcID) ?? [])
    }

    /// Favorites not in the plan yet, in walking order.
    private var favoritesToAdd: [Int] {
        let inPlan = inPlan
        let candidates = (favorites ?? []).filter { !inPlan.contains($0) }
        let places = model.directory.places
        return candidates.sorted { lhs, rhs in
            switch (places[lhs], places[rhs]) {
            case let (left?, right?): left < right
            case (.some, nil): true
            case (nil, .some): false
            case (nil, nil): lhs < rhs
            }
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List(selection: $selection) {
                if trimmedQuery.isEmpty {
                    favoritesSection
                } else {
                    resultsSection
                }
            }
            .environment(\.editMode, .constant(.active))
            .overlay {
                if showsSearchHint {
                    ContentUnavailableView {
                        Label {
                            Text("Search Circles", tableName: "SharedPlans", comment: "Button in the empty plan")
                        } icon: {
                            Image(systemName: "magnifyingglass")
                        }
                    } description: {
                        searchHint
                    }
                }
            }
            .searchable(
                text: $query,
                isPresented: $isSearchPresented,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: Text("Circle, pen name, or space", tableName: "SharedPlans", comment: "Add to Plan search prompt")
            )
            // Searching keeps the bar, so the title still says which plan
            // the circles go to when the sheet opens with search focused.
            .searchPresentationToolbarBehavior(.avoidHidingContent)
            .navigationTitle(Text("Add to \(model.plan?.name ?? "")", tableName: "SharedPlans", comment: "Add to Plan sheet title; the argument is the plan's name"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetCloseButton(fallback: .cancel, action: cancel)
                        .accessibilityIdentifier("shared-plan-add-circles-cancel")
                }
            }
            .safeAreaInset(edge: .bottom) { addBar }
            .navigationDestination(for: Int.self) { wcID in
                SharedPlanAddItemSheet(
                    model: model,
                    wcID: wcID,
                    prompt: .firstWant,
                    isPushed: true,
                    onFinish: { dismiss() }
                )
            }
        }
        .interactiveDismissDisabled(!selection.isEmpty)
        .alert(
            selection.count == 1
                ? Text("Discard the selected circle?", tableName: "SharedPlans", comment: "Add to Plan: leaving with one circle selected")
                : Text("Discard \(selection.count) selected circles?", tableName: "SharedPlans", comment: "Add to Plan: leaving with circles selected; the argument is how many"),
            isPresented: $confirmsDiscard
        ) {
            Button(role: .destructive) {
                dismiss()
            } label: {
                Text("Discard", tableName: "SharedPlans", comment: "Button")
            }
            Button(role: .cancel) {} label: {
                Text("Keep Choosing", tableName: "SharedPlans", comment: "Add to Plan: stay in the sheet")
            }
        }
        // The sheet can be open before the catalog is: both reads run again
        // when it opens.
        .task(id: model.isCatalogOpen) {
            let isFirstRead = favorites == nil
            await loadFavorites()
            if isFirstRead, start == .plus, favoritesToAdd.isEmpty {
                isSearchPresented = true
            }
        }
        .task(id: SearchRequest(query: trimmedQuery, isCatalogOpen: model.isCatalogOpen)) {
            guard !trimmedQuery.isEmpty else {
                results = []
                return
            }
            // The directory keeps the search, so asking each time is cheap
            // and never answers from a catalog that is no longer open.
            search = await model.circleSearch()
            guard !Task.isCancelled else { return }
            let found = search?.results(for: trimmedQuery) ?? []
            results = found
            await loadCatalog(found)
        }
        .accessibilityIdentifier("shared-plan-add-circles")
    }

    private struct SearchRequest: Equatable {
        let query: String
        let isCatalogOpen: Bool
    }

    // MARK: Sections

    @ViewBuilder
    private var favoritesSection: some View {
        let favorites = favoritesToAdd
        Section {
            ForEach(favorites, id: \.self) { wcID in
                row(wcID)
            }
            if let importCirclemsFavorites {
                Button(action: importCirclemsFavorites) {
                    Text("Import Circle.ms Favorites…", tableName: "SharedPlans", comment: "Add to Plan row")
                }
                .selectionDisabled()
                .accessibilityIdentifier("shared-plan-add-circles-import")
            }
        } header: {
            if !favorites.isEmpty {
                Text("Your Favorites · \(favorites.count)", tableName: "SharedPlans", comment: "Add to Plan section; the argument is how many favorites are not in the plan")
            }
        } footer: {
            if self.favorites != nil, favorites.isEmpty, !showsSearchHint {
                searchHint
            }
        }
    }

    @ViewBuilder
    private var resultsSection: some View {
        Section {
            ForEach(results, id: \.self) { wcID in
                row(wcID)
            }
        } footer: {
            if results.isEmpty, search != nil {
                Text("No circles match “\(trimmedQuery)”.", tableName: "SharedPlans", comment: "Add to Plan: nothing matches the search; the argument is the search text")
            } else if !model.isCatalogOpen {
                // An empty list would look like no match.
                searchHint
            }
        }
    }

    /// What the search is for or, without the plan's catalog, why there is
    /// nothing to search.
    @ViewBuilder
    private var searchHint: some View {
        if !model.isCatalogOpen, let comiketNo = model.plan?.comiketNo {
            Text("This plan is for C\(comiketNo). Open the C\(comiketNo) catalog to see circle names and spaces.", tableName: "SharedPlans", comment: "Notice row when the plan's catalog is not open")
        } else {
            Text("Search for circles by name, pen name or space.", tableName: "SharedPlans", comment: "Add to Plan footer when no favorite is left to add")
        }
    }

    private func row(_ wcID: Int) -> some View {
        let catalog = model.directory.circles[wcID]
        let isInPlan = inPlan.contains(wcID)
        return HStack(spacing: 12) {
            if isInPlan {
                // Where the selection circle is on the other rows, so the
                // cuts line up.
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.tertiary)
                    .frame(width: 24)
                    .padding(.trailing, 3)
                    .accessibilityHidden(true)
            }
            SharedPlanCircleCut(image: model.directory.cuts[wcID], width: 30, height: 42, radius: 4)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: catalog?.name ?? model.circleName(wcID))
                    .font(.headline)
                    .lineLimit(2)
                if let catalog {
                    Text(verbatim: placeText(catalog))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            if isInPlan {
                Text("In Plan", tableName: "SharedPlans", comment: "Add to Plan and circle detail: this circle is already in the plan")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .tag(wcID)
        .selectionDisabled(isInPlan)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("shared-plan-add-circles-row-\(wcID)")
    }

    /// "Day 1 · East C54b".
    private func placeText(_ circle: SharedPlanCatalogCircle) -> String {
        var parts: [String] = []
        if circle.day > 0 {
            parts.append(String(localized: "Day \(circle.day)", table: "SharedPlans", comment: "A Comiket day"))
        }
        if let space = circle.space { parts.append(space) }
        return parts.joined(separator: SharedPlanText.separator)
    }

    // MARK: Bottom

    private var addBar: some View {
        let count = selection.count
        let title = switch count {
        case 0: String(localized: "Add Circles", table: "SharedPlans", comment: "Add to Plan button with nothing selected")
        case 1: String(localized: "Add 1 Circle", table: "SharedPlans", comment: "Add to Plan button with one circle selected")
        default: String(localized: "Add \(count) Circles", table: "SharedPlans", comment: "Add to Plan button; the argument is how many circles are selected")
        }
        return SharedPlanPrimaryButton(
            title: title,
            isEnabled: count > 0 && !isAdding && model.disabledReason == nil
        ) {
            add()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(.bar)
    }

    // MARK: Actions

    private func cancel() {
        if selection.isEmpty {
            dismiss()
        } else {
            confirmsDiscard = true
        }
    }

    private func loadFavorites() async {
        let ids = await model.favoriteWCIDs()
        await loadCatalog(ids)
        favorites = ids
    }

    private func loadCatalog(_ wcIDs: [Int]) async {
        guard let plan = model.plan, !wcIDs.isEmpty else { return }
        await model.directory.load(
            wcIDs: wcIDs,
            planComiketNo: plan.comiketNo,
            dataSource: model.catalogDataSource
        )
    }

    private func add() {
        guard let plan = model.plan, !selection.isEmpty, !isAdding else { return }
        let keys = selection.sorted().compactMap { SharedPlanCircleKey(comiketNo: plan.comiketNo, wcID: $0) }
        isAdding = true
        let store = model.store
        let planID = model.planID
        Task {
            defer { isAdding = false }
            do {
                try await store.addCircles(keys, to: planID)
                hapticFeedback?.play(.completion)
                if keys.count == 1, let key = keys.first {
                    selection = []
                    isSearchPresented = false
                    path = [key.wcID]
                } else {
                    AppToast.showSuccess(
                        String(localized: "Added \(keys.count) circles", table: "SharedPlans", comment: "Toast after adding circles to a plan; the argument is how many"),
                        subtitle: nil
                    )
                    selection = []
                    dismiss()
                }
            } catch {
                hapticFeedback?.play(.error)
                AppToast.showError(
                    String(localized: "Couldn't change the plan", table: "SharedPlans", comment: "Toast when a change could not be recorded"),
                    subtitle: error.localizedDescription
                )
            }
        }
    }
}
