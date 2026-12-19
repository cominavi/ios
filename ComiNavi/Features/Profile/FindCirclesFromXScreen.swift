import SwiftUI
import UIKit

/// Find Circles from X: start, searching, review and results in one list.
/// The search lives in `XCircleSearch`, so leaving the page does not stop it.
struct FindCirclesFromXScreen: View {
    /// The device the person holds, named as they know it
    /// (cominavi/cominavi#110 PA24).
    private static var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    let dataSource: CirclemsDataSource
    @State private var search: XCircleSearch
    @State private var showsValidation = false
    @State private var openedMatch: XCircleSearch.Match?
    @FocusState private var isFieldFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private let colorLabels = AppData.favoriteColorLabelStore

    init(dataSource: CirclemsDataSource) {
        self.dataSource = dataSource
        _search = State(initialValue: XCircleSearch.shared(for: dataSource))
    }

    private var eventName: String { "C\(dataSource.comiket.number)" }

    var body: some View {
        ScrollViewReader { proxy in
            list
                // Once the circles are added, show the headline that says
                // so; the Add capsule has become Undo.
                .onChange(of: search.lastAdded != nil) { _, didAdd in
                    guard didAdd else { return }
                    withAnimation(reduceMotion ? nil : .default) {
                        proxy.scrollTo(Self.summaryID, anchor: .top)
                    }
                }
        }
    }

    private static let summaryID = "x-search-summary"

    private var list: some View {
        List {
            switch search.phase {
            case .loading:
                EmptyView()
            case .start:
                clearedSection
                introSection
                fieldSection
                issueSection
            case .searching:
                introSection
                searchingSection
            case .review, .results:
                summarySection
                issueSection
                if !search.matches.isEmpty {
                    colorSection
                    resultSections
                }
                clearSection
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .readableFormWidth(ReadableWidth.form)
        .animation(reduceMotion ? nil : .default, value: search.phase)
        .overlay {
            if search.phase == .loading { ProgressView() }
        }
        .navigationTitle(Text("Find Circles from X", tableName: "Profile"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbarContent }
        // The cards' width: `readableFormWidth` above.
        .profileBottomBar(maxWidth: ReadableWidth.form) { bottomBar }
        .navigationDestination(item: $openedMatch) { match in
            CircleDetailView(circles: match.imported.circles, dataSource: dataSource)
        }
        .task { await search.load() }
        .task {
            for await _ in await dataSource.userPlanStore.bookmarkUpdates(eventNumber: search.eventNumber) {
                await search.refreshFavorites()
            }
        }
        .task(id: search.userName) {
            showsValidation = false
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            showsValidation = !search.userName.isEmpty && !search.isUserNameValid
        }
        .onDisappear {
            // Opening a circle keeps the page and its Undo.
            if openedMatch == nil { search.leavePage() }
        }
    }

    // MARK: Start

    /// After Clear Results: what was cleared, and Undo until the page
    /// closes or a new search starts. Undo sits beside the text, and under
    /// it at accessibility sizes, where beside it would leave the text a
    /// word per line.
    @ViewBuilder
    private var clearedSection: some View {
        if let userName = search.clearedUserName {
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.medium))
                : AnyLayout(HStackLayout(alignment: .center, spacing: Spacing.medium))
            Section {
                layout {
                    VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                        Text("Cleared the results for @\(userName)", tableName: "Profile")
                            .font(.body)
                        Text("Your favorites stay as they are.", tableName: "Profile")
                            .font(.rowSubtitle)
                            .foregroundStyle(.secondary)
                    }
                    .wrapsFully()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(1)
                    Button {
                        Task { await search.undoClear() }
                    } label: {
                        Text("Undo", tableName: "Profile")
                            .singleLineToken()
                    }
                    .buttonStyle(.chip(tone: .inset))
                    // The text wraps first; Undo keeps its word.
                    .fixedSize()
                    .accessibilityIdentifier("x-search-undo-clear")
                }
            }
            .transition(.opacity)
        }
    }

    private var introSection: some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.xSmall) {
                Text("Find circles an X account follows", tableName: "Profile")
                    .font(.title3.bold())
                Text("Matches are made with the \(eventName) catalog.", tableName: "Profile")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .listRowBackground(Color.clear)
        }
    }

    private var fieldSection: some View {
        Section {
            HStack(spacing: 2) {
                Text(verbatim: "@")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                // The header names the field; the placeholder shows what
                // goes after the "@".
                TextField(text: $search.userName) {
                    Text("username", tableName: "Profile")
                }
                .accessibilityLabel(Text("X Username", tableName: "Profile"))
                // No content type: `.username` brought up the Passwords
                // bar, which read as signing in to X. Handles are ASCII, so
                // a Japanese keyboard never has to be switched away from.
                .keyboardType(.asciiCapable)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .focused($isFieldFocused)
                .onSubmit { search.search() }
                .accessibilityIdentifier("x-search-username")
            }
        } header: {
            Text("X Username", tableName: "Profile")
        } footer: {
            VStack(alignment: .leading, spacing: Spacing.xSmall) {
                if showsValidation {
                    Text("Use letters, numbers and _ (up to 15).", tableName: "Profile")
                        .foregroundStyle(.red)
                }
                if Self.isPad {
                    Text(
                        "Any public account works, and you don't sign in to X. ComiNavi's server looks up to 5,000 follows through a third-party service; the matches stay on this iPad. You can search once every 6 hours.",
                        tableName: "Profile"
                    )
                } else {
                    Text(
                        "Any public account works, and you don't sign in to X. ComiNavi's server looks up to 5,000 follows through a third-party service; the matches stay on this iPhone. You can search once every 6 hours.",
                        tableName: "Profile"
                    )
                }
            }
        }
    }

    // MARK: Searching

    /// A card, not settings rows: who is being checked, a bar that shows
    /// the search is alive, and the two counts large enough to watch (owner
    /// feedback 2026-12-18, W8.8). No percentage: the total is unknown
    /// until the end (audit F4).
    private var searchingSection: some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.medium) {
                Text("Checking @\(search.searchingUserName ?? search.userName)'s follows", tableName: "Profile")
                    .font(.headline)
                    .wrapsFully()
                XSearchActivityBar()
                HStack(spacing: Spacing.small) {
                    XSearchCount(
                        value: search.progress.accountsChecked,
                        label: Text("Accounts checked", tableName: "Profile")
                    )
                    XSearchCount(
                        value: search.progress.circlesFound,
                        label: Text("Circles found", tableName: "Profile")
                    )
                }
            }
            .padding(.vertical, Spacing.small)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("x-search-progress")
        }
        .animation(reduceMotion ? nil : .default, value: search.progress)
    }

    // MARK: Review and results

    @ViewBuilder
    private var summarySection: some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.medium) {
                if search.lastAdded == nil, search.matches.isEmpty {
                    // An empty result says why, with a glyph, instead of
                    // three lines on an empty page (owner feedback
                    // 2026-12-18, W8.8).
                    LucideIcon("magnifyingglass", size: IconSize.hero)
                        .foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: Spacing.xSmall) {
                    if let added = search.lastAdded {
                        Text("Added \(added.count) to favorites", tableName: "Profile")
                            .font(.headline)
                    } else if search.matches.isEmpty {
                        Text("No circles found", tableName: "Profile")
                            .font(.headline)
                        Text("None of these accounts has a space in the \(eventName) catalog.", tableName: "Profile")
                            .font(.subheadline)
                            .wrapsFully()
                    } else {
                        Text("\(search.matches.count) circles found", tableName: "Profile")
                            .font(.headline)
                    }
                    if let state = search.state {
                        // Who was searched, then where and when: two lines, so
                        // neither breaks at a separator.
                        VStack(alignment: .leading, spacing: 0) {
                            Text(followsText(state))
                            Text(ProfileFormatting.joined([
                                eventName,
                                ProfileFormatting.relativeDayAndTime(state.importedAt),
                            ]))
                        }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        // The row proposed one line's height and cut the
                        // Japanese line at accessibility sizes, "…のフォロー…"
                        // (cominavi/cominavi#110 PA23).
                        .wrapsFully()
                    }
                }
                nextActions
            }
            .listRowBackground(Color.clear)
            .id(Self.summaryID)
        }
    }

    /// Search Again and Change Account on the page, under the summary,
    /// where they were hidden in the ••• menu before (owner feedback
    /// 2026-12-18, W8.10). During the 6-hour wait both are off and one line
    /// says when they come back.
    private var nextActions: some View {
        VStack(alignment: .leading, spacing: Spacing.xSmall) {
            // At AX5 a chip on one line is wider than the column. The last
            // choice lets its title wrap: a fixed chip made the summary wider
            // than the page and cut it at the left (cominavi/cominavi#110 PA19).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.small) { nextActionButtons(wraps: false) }
                VStack(alignment: .leading, spacing: 0) { nextActionButtons(wraps: false) }
                VStack(alignment: .leading, spacing: 0) { nextActionButtons(wraps: true) }
            }
            if let availableAt = search.availableAt {
                Text(
                    "You can search again at \(XCircleSearchRules.availableTimeText(availableAt)).",
                    tableName: "Profile"
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
                .wrapsFully()
            }
        }
    }

    @ViewBuilder
    private func nextActionButtons(wraps: Bool) -> some View {
        Button {
            search.searchAgain()
        } label: {
            LucideLabel(resource: LocalizedStringResource("Search Again", table: "Profile"), icon: "arrow.clockwise")
                .labelStyle(.titleAndIcon)
        }
        .buttonStyle(.chip(tone: .inset))
        .fixedSize(horizontal: !wraps, vertical: true)
        .disabled(search.availableAt != nil || search.isSaving)
        .accessibilityIdentifier("x-search-again")
        // Another account can't be searched until the wait ends either.
        Button {
            search.changeAccount()
        } label: {
            LucideLabel(resource: LocalizedStringResource("Change Account…", table: "Profile"), icon: "at-sign")
                .labelStyle(.titleAndIcon)
        }
        .buttonStyle(.chip(tone: .inset))
        .fixedSize(horizontal: !wraps, vertical: true)
        .disabled(search.availableAt != nil || search.isSaving)
        .accessibilityIdentifier("x-search-change-account")
    }

    /// Clear Results, last on the page: it is the rare step, and it is
    /// undone on the start page rather than asked first.
    private var clearSection: some View {
        Section {
            Button(role: .destructive) {
                Task { await search.clearResults() }
            } label: {
                Text("Clear Results", tableName: "Profile")
            }
            .disabled(search.isSaving)
            .accessibilityIdentifier("x-search-clear")
        } footer: {
            Text("Your favorites stay as they are.", tableName: "Profile")
        }
    }

    private func followsText(_ state: FollowingImportState) -> String {
        let accounts = String(localized: "\(state.followingCount) accounts", table: "Profile")
        return String(localized: "@\(state.twitterUserName) follows \(accounts)", table: "Profile")
    }

    private var colorSection: some View {
        Section {
            Picker(selection: $search.color) {
                ForEach(BookmarkColor.selectableColors) { color in
                    Label {
                        Text(colorTitle(color))
                    } icon: {
                        Image(uiImage: color.swatchImage)
                    }
                    .tag(color)
                }
            } label: {
                Text("Favorite color", tableName: "Profile")
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("x-search-color")
        }
    }

    private func colorTitle(_ color: BookmarkColor) -> String {
        let name = String(localized: color.displayName)
        let label = colorLabels.label(for: color)
        return label == name ? name : ProfileFormatting.joined([name, label])
    }

    private var resultSections: some View {
        ForEach(search.sections, id: \.first?.id) { section in
            Section {
                ForEach(section) { match in
                    XMatchRow(
                        match: match,
                        dataSource: dataSource,
                        favoriteColor: search.favoriteColors[match.id],
                        mode: search.phase == .review
                            ? .select(isSelected: search.selection.contains(match.id))
                            : .star,
                        isBusy: search.isSaving,
                        onOpen: { openedMatch = match },
                        onToggle: {
                            if search.phase == .review {
                                search.toggleSelection(match)
                            } else {
                                search.toggleFavorite(match)
                            }
                        },
                        onDismiss: { search.dismiss(match) }
                    )
                }
            } header: {
                Text(sectionTitle(section.first))
            }
        }
    }

    private func sectionTitle(_ match: XCircleSearch.Match?) -> String {
        guard let address = match?.address else {
            return String(localized: "Space not listed yet", table: "Profile")
        }
        return ProfileFormatting.joined([String(localized: "Day \(address.day)"), address.localizedHallName])
    }

    @ViewBuilder
    private var issueSection: some View {
        if let issue = search.issue {
            Section {
                Label {
                    Text(issue.message)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                if issue.canRetry {
                    Button {
                        if issue == .notSaved {
                            search.dismissIssue()
                        } else if search.phase == .start {
                            search.search()
                        } else {
                            search.searchAgain()
                        }
                    } label: {
                        Text("Try Again", tableName: "Profile")
                    }
                    .accessibilityIdentifier("x-search-retry")
                }
            }
        }
    }

    // MARK: Bars

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if search.phase == .start, search.isChangingAccount {
            ToolbarItem(placement: .cancellationAction) {
                Button {
                    search.cancelChangeAccount()
                } label: {
                    Text("Cancel", tableName: "Profile")
                }
            }
        }
    }

    @ViewBuilder
    private var bottomBar: some View {
        switch search.phase {
        case .start:
            // Change Account… is off during the wait, so the start page
            // meets it only after a refused search, whose issue row says
            // until when; the capsule keeps its title.
            ProfileBottomBarButton(title: Text("Find Circles", tableName: "Profile")) {
                isFieldFocused = false
                search.search()
            }
            .disabled(!search.isUserNameValid || search.availableAt != nil)
            .accessibilityIdentifier("x-search-find")
        case .searching:
            ProfileBottomBarButton(title: Text("Stop", tableName: "Profile"), prominence: .secondary) {
                search.stop()
            }
            .accessibilityIdentifier("x-search-stop")
        case .review:
            if search.addCount > 0 {
                ProfileBottomBarButton(
                    title: Text("Add \(search.addCount) to Favorites", tableName: "Profile"),
                    isBusy: search.isSaving
                ) {
                    search.addSelected()
                }
                .disabled(search.isSaving)
                .accessibilityIdentifier("x-search-add")
            } else {
                ProfileBottomBarButton(title: Text("Select circles to add", tableName: "Profile")) {}
                    .disabled(true)
            }
        case .results:
            // Undo takes the Add capsule's place, where the thumb just was,
            // and lasts until the page closes.
            if search.lastAdded != nil {
                ProfileBottomBarButton(
                    title: Text("Undo", tableName: "Profile"),
                    prominence: .secondary,
                    isBusy: search.isSaving
                ) {
                    search.undoAdd()
                }
                .disabled(search.isSaving)
                .accessibilityIdentifier("x-search-undo")
            }
        case .loading:
            EmptyView()
        }
    }
}

/// A thin capsule with a segment that keeps sliding across while the
/// search runs: the total is unknown, so the bar shows activity, not a
/// share. With Reduce Motion the segment holds still.
private struct XSearchActivityBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isMoving = false

    var body: some View {
        GeometryReader { proxy in
            let segment = proxy.size.width * 0.32
            Capsule()
                .fill(Color(uiColor: .tertiarySystemFill))
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: segment)
                        .offset(x: reduceMotion
                            ? (proxy.size.width - segment) / 2
                            : (isMoving ? proxy.size.width : -segment))
                }
                .clipShape(.capsule)
        }
        .frame(height: 6)
        .accessibilityHidden(true)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: false)) {
                isMoving = true
            }
        }
    }
}

/// One count of the running search: a large rolling number over its label.
private struct XSearchCount: View {
    let value: Int
    let label: Text

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxSmall) {
            Text(value, format: .number)
                .font(.title2.bold())
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(value)))
            label
                .font(.footnote)
                .foregroundStyle(.secondary)
                .wrapsFully()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.medium)
        .background(
            Color(uiColor: .tertiarySystemFill),
            in: .rect(cornerRadius: Radius.control, style: .continuous)
        )
    }
}

private struct XMatchRow: View {
    enum Mode: Equatable {
        case select(isSelected: Bool)
        case star
    }

    let match: XCircleSearch.Match
    let dataSource: CirclemsDataSource
    let favoriteColor: BookmarkColor?
    let mode: Mode
    let isBusy: Bool
    let onOpen: () -> Void
    let onToggle: () -> Void
    let onDismiss: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: Spacing.medium) {
            Button(action: onOpen) {
                HStack(spacing: Spacing.medium) {
                    // At accessibility sizes the cut leaves the text too
                    // narrow for a name or an X handle, so the row drops it.
                    if !dynamicTypeSize.isAccessibilitySize {
                        CircleCutThumbnail(circle: match.imported.circle, dataSource: dataSource)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name)
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                        subtitle
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: "\(name), \(ProfileFormatting.joined(subtitleParts))"))
            .accessibilityHint(Text("Opens the circle.", tableName: "Profile"))

            trailingControl
        }
        .swipeActions(edge: .trailing) {
            Button(action: onDismiss) {
                Text("Not a Match", tableName: "Profile")
            }
            .tint(.gray)
        }
        .accessibilityAction(named: Text("Not a Match", tableName: "Profile"), onDismiss)
    }

    @ViewBuilder
    private var trailingControl: some View {
        switch mode {
        case .select(let isSelected):
            if let favoriteColor {
                Image(systemName: "star.fill")
                    .foregroundStyle(favoriteColor.swiftUIColor)
                    .frame(width: HitArea.minimum, height: HitArea.minimum)
                    .accessibilityLabel(Text("Already a favorite", tableName: "Profile"))
            } else {
                Button(action: onToggle) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        .frame(width: HitArea.minimum, height: HitArea.minimum)
                        .contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text("Add to Favorites", tableName: "Profile"))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("x-search-select")
            }
        case .star:
            Button(action: onToggle) {
                Image(systemName: favoriteColor == nil ? "star" : "star.fill")
                    .font(.title3)
                    .foregroundStyle(favoriteColor?.swiftUIColor ?? Color.secondary)
                    .frame(width: HitArea.minimum, height: HitArea.minimum)
                    .contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .disabled(isBusy)
            .accessibilityLabel(favoriteColor == nil
                ? Text("Add to Favorites", tableName: "Profile")
                : Text("Remove from Favorites", tableName: "Profile"))
            .accessibilityValue(favoriteColor == nil
                ? Text("Not a favorite", tableName: "Profile")
                : Text("Favorite", tableName: "Profile"))
            .accessibilityIdentifier("x-search-star")
        }
    }

    private var name: String {
        let trimmed = match.imported.circle.circleName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? String(localized: "Unnamed circle") : trimmed
    }

    /// The status, the place and the X handle on one line when they fit,
    /// otherwise one per line. At accessibility sizes they always take a
    /// line each, and the handle stays whole on its line, shrinking a
    /// little rather than breaking inside the name.
    @ViewBuilder
    private var subtitle: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 0) {
                if let status { Text(status) }
                if let place { Text(place) }
                if let handle {
                    Text(handle)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
        } else {
            ProfileSeparatedText(parts: subtitleParts)
        }
    }

    private var subtitleParts: [String] {
        [status, place, handle].compactMap { $0 }
    }

    private var status: String? {
        guard mode != .star, favoriteColor != nil else { return nil }
        return String(localized: "Already a favorite", table: "Profile")
    }

    private var place: String? {
        match.address.map { NonBreaking.unit($0.formatted(.short)) }
    }

    /// The first matching handle, with "+2" when more accounts matched.
    private var handle: String? {
        let handles = match.imported.sources.map { "@\($0.twitterUserName)" }
        guard let first = handles.first else { return nil }
        return handles.count > 1 ? "\(first) +\(handles.count - 1)" : first
    }
}

/// The circle cut at list size, 36 × 51, loaded from the catalog.
private struct CircleCutThumbnail: View {
    let circle: CirclemsDataSchema.ComiketCircleWC
    let dataSource: CirclemsDataSource
    @State private var image: UIImage?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Color(uiColor: .secondarySystemFill)
            }
        }
        .frame(width: 36, height: 51)
        .clipShape(shape)
        .overlay { shape.strokeBorder(Color.hairline, lineWidth: 0.5) }
        .accessibilityHidden(true)
        .task(id: circle.id) {
            guard let data = await dataSource.getCircleImage(circleId: circle.id), !Task.isCancelled else { return }
            image = UIImage(data: data)
        }
    }
}

extension XCircleSearch.Match: Hashable {
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

extension BookmarkColor {
    /// A filled dot that keeps its colour inside menus, which tint
    /// template images. The dot sits centred in a wider canvas: a menu
    /// picker's value draws the image right against its title, and the
    /// clear margin is the space between them.
    var swatchImage: UIImage {
        let dot: CGFloat = 14
        let margin = Spacing.xSmall
        let size = CGSize(width: dot + margin * 2, height: dot)
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            uiColor.setFill()
            UIBezierPath(ovalIn: CGRect(x: margin, y: 0, width: dot, height: dot)).fill()
        }
        return image.withRenderingMode(.alwaysOriginal)
    }
}
