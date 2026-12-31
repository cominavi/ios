import AuthenticationServices
import SwiftUI

/// Copy Favorites to Circle.ms: what copying does, whether it is working,
/// and the link to Circle.ms it needs. Reached from the Profile row of the
/// same name and from Needs Your Attention.
///
/// A page of its own design rather than settings rows: a header that says
/// what the feature does, a status card that says in one headline whether
/// copying is working and offers the action that fixes it, and the facts a
/// person wants before turning it on (profile-v2 §4.8).
struct CirclemsLinkScreen: View {
    let profileStore: CominaviProfileStore
    let catalogLibrary: CatalogLibrary
    @StateObject private var linkViewModel = SignInViewModel()
    @State private var linkIssue: String?
    /// The banner of a sign-in that just failed is brought on screen once it
    /// is laid out: the Link button in the bar can be tapped from anywhere
    /// on the page, and the banner sits under the header or the buttons.
    @State private var revealsLinkIssue = false
    /// The bottom of the header's title in the scroll content, so the bar
    /// shows the title only once the header's own title has scrolled under it.
    @State private var headerTitleBottom: CGFloat = 0
    @State private var showsBarTitle = false
    @State private var scrollPosition = ScrollPosition()
    @State private var visibleContent = CirclemsPageScroll.Span(top: 0, bottom: 0)
    /// The top of the status card in the scroll content.
    @State private var statusTop: CGFloat = 0
    /// The status glyph's column: wide enough for the widest glyph.
    @ScaledMetric(relativeTo: .title3) private var statusGlyphWidth: CGFloat = 28
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let identity = circlemsIdentity, let userID = profileStore.profile?.id {
                page {
                    linkedContent(identity: identity, copyStore: CirclemsCopyStore.shared(for: userID))
                }
            } else {
                page { notLinkedContent }
                    // The cards' width: the page's column less its gutters.
                    .profileBottomBar(maxWidth: ReadableWidth.form - 2 * Spacing.screenGutter) {
                        // The title breaks only at its spaces: Chinese broke
                        // it inside the name, "关联 Circle. / ms 账户"
                        // (cominavi/cominavi#110 PA18).
                        ProfileBottomBarButton(
                            breakingAtSpaces: isLinking
                                ? String(localized: "Linking…", table: "Profile")
                                : String(localized: "Link Circle.ms Account", table: "Profile"),
                            isBusy: isLinking
                        ) {
                            link()
                        }
                        .disabled(isLinking || !profileStore.isIdentityVerified)
                        .accessibilityIdentifier("profile-link-circlems")
                    }
            }
        }
        .navigationTitle(Text("Copy Favorites to Circle.ms", tableName: "Profile"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("Copy Favorites to Circle.ms", tableName: "Profile")
                    .font(.headline)
                    .lineLimit(1)
                    .opacity(barShowsTitle ? 1 : 0)
                    .accessibilityHidden(!barShowsTitle)
            }
        }
    }

    /// The bar shows the title once the header's own title has scrolled
    /// under it, and always at accessibility sizes, where the header leaves
    /// its title out so the status is on the first screen.
    private var barShowsTitle: Bool {
        showsBarTitle || dynamicTypeSize.isAccessibilitySize
    }

    private var circlemsIdentity: CominaviProfileIdentity? {
        profileStore.profile?.identities.first { $0.provider == "circlems" }
    }

    private var isLinking: Bool { linkViewModel.state == .authenticating }

    /// The scroll content's own coordinates, which scrolling doesn't move.
    private static let contentSpace = "circlems-page-content"

    private func page<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView {
            VStack(spacing: Spacing.sectionGap) {
                content()
            }
            .padding(.horizontal, Spacing.screenGutter)
            .padding(.top, Spacing.small)
            .padding(.bottom, Spacing.xxxLarge)
            .readableWidth(ReadableWidth.form)
            .coordinateSpace(.named(Self.contentSpace))
        }
        .scrollPosition($scrollPosition)
        .background(Color(uiColor: .systemGroupedBackground))
        .onScrollGeometryChange(for: Bool.self) { geometry in
            headerTitleBottom > 0 && geometry.contentOffset.y + geometry.contentInsets.top >= headerTitleBottom
        } action: { _, shows in
            withAnimation(.easeOut(duration: 0.15)) { showsBarTitle = shows }
        }
        .onScrollGeometryChange(for: CirclemsPageScroll.Span.self) { geometry in
            // The part of the content on screen, in the content's own
            // coordinates: between the bar and the tab bar or bottom bar
            // (the container is the scroll view's size inside its insets).
            let top = geometry.contentOffset.y + geometry.contentInsets.top
            return CirclemsPageScroll.Span(top: top, bottom: top + geometry.containerSize.height)
        } action: { _, visible in
            visibleContent = visible
        }
    }

    /// Where the buttons under the status card are, and the state the card
    /// shows above them, so one change reports both after the layout.
    private struct ActionsPlacement: Equatable {
        var span: CirclemsPageScroll.Span
        var kind: CirclemsPageStatus.Kind
    }

    /// Keeps the buttons under the finger while a copy runs, and brings the
    /// card on screen when it shows a new result out of sight (decisions 55
    /// and 64). Below accessibility sizes the card keeps one height and
    /// shares the screen with the buttons, so this has nothing to do; at
    /// accessibility sizes the card fits its words and fills the first
    /// screen. While neither the card nor the buttons are on screen, the
    /// page stays where the person put it.
    private func followActions(from old: ActionsPlacement, to new: ActionsPlacement) {
        guard old.span.top > 0,
              let move = CirclemsPageScroll.move(
                  actionsFrom: old.span,
                  to: new.span,
                  statusTop: statusTop,
                  showsNewResult: new.kind != old.kind && new.kind != .copying,
                  visible: visibleContent
              )
        else { return }
        switch move {
        case let .follow(y):
            scrollPosition.scrollTo(y: y)
        case let .reveal(y):
            withAnimation(revealAnimation) { scrollPosition.scrollTo(y: y) }
        }
    }

    private func revealLinkIssue(_ banner: CirclemsPageScroll.Span) {
        guard revealsLinkIssue else { return }
        revealsLinkIssue = false
        guard let y = CirclemsPageScroll.offset(revealing: banner, visible: visibleContent) else { return }
        withAnimation(revealAnimation) { scrollPosition.scrollTo(y: y) }
    }

    private var revealAnimation: Animation? {
        reduceMotion ? nil : .smooth
    }

    private func linkIssueBanner(_ issue: String) -> some View {
        InlineBanner(Text(issue), icon: "triangle-alert", tone: .warning)
            .onGeometryChange(for: CirclemsPageScroll.Span.self) { proxy in
                let frame = proxy.frame(in: .named(Self.contentSpace))
                return CirclemsPageScroll.Span(top: frame.minY, bottom: frame.maxY)
            } action: { banner in
                revealLinkIssue(banner)
            }
            .accessibilityIdentifier("profile-circlems-link-issue")
    }

    // MARK: - Header

    /// The picture, the title and what the feature does. At accessibility
    /// sizes the picture and the title leave (the bar holds the title), and
    /// the sentence too once linked, so the status card leads the page: the
    /// tiles would squeeze the line between them to nothing, and the large
    /// title alone filled the first screen.
    @ViewBuilder
    private func header(_ flow: CirclemsFlowIllustration.State) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            if flow == .notLinked {
                headerSubtitle
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .wrapsFully()
            }
        } else {
            fullHeader(flow)
        }
    }

    private var headerSubtitle: some View {
        Text(
            "Circles you favorite in ComiNavi are added to your Circle.ms favorites too.",
            tableName: "Profile"
        )
        .font(.rowSubtitle)
        .foregroundStyle(.secondary)
    }

    private func fullHeader(_ flow: CirclemsFlowIllustration.State) -> some View {
        VStack(spacing: Spacing.large) {
            CirclemsFlowIllustration(state: flow)
            VStack(spacing: Spacing.small) {
                Text("Copy Favorites to Circle.ms", tableName: "Profile")
                    // The page's own title, drawn large as Settings' feature
                    // pages do under their icon; the bar shows it once this
                    // line scrolls away.
                    .font(.title2.weight(.bold))
                    // The bar's title is the page's heading for VoiceOver
                    // even while it is drawn clear, so this one is not read
                    // a second time.
                    .accessibilityHidden(true)
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.frame(in: .named(Self.contentSpace)).maxY
                    } action: { bottom in
                        headerTitleBottom = bottom
                    }
                headerSubtitle
            }
            .multilineTextAlignment(.center)
            .wrapsFully()
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Spacing.small)
    }

    // MARK: - Not linked

    @ViewBuilder
    private var notLinkedContent: some View {
        header(.notLinked)
        if let linkIssue {
            linkIssueBanner(linkIssue)
        }
        CirclemsFactCard(facts: [
            .init(
                symbol: "checkmark.shield",
                title: Text("Nothing on Circle.ms is deleted", tableName: "Profile"),
                detail: Text(
                    "Copying adds and updates favorites on Circle.ms. It never deletes favorites you made there.",
                    tableName: "Profile"
                )
            ),
            .init(
                symbol: "person.2",
                title: Text("Bring Circle.ms favorites into a shared plan", tableName: "Profile"),
                detail: Text("Add the circles you saved on Circle.ms to a plan with friends.", tableName: "Profile")
            ),
            .init(
                symbol: "lock",
                title: Text("Your password stays with Circle.ms", tableName: "Profile"),
                detail: Text(
                    "You sign in on Circle.ms's own page. ComiNavi keeps the connection on its server and never shows your Circle.ms password to anyone.",
                    tableName: "Profile"
                )
            ),
        ])
    }

    // MARK: - Linked

    @ViewBuilder
    private func linkedContent(
        identity: CominaviProfileIdentity,
        copyStore: CirclemsCopyStore
    ) -> some View {
        let status = CirclemsPageStatus(
            isEnabled: copyStore.isEnabled,
            isCopying: copyStore.isCopying,
            lastOutcome: copyStore.lastOutcome
        )
        header(CirclemsFlowIllustration.State(status.tone))
        VStack(spacing: Spacing.medium) {
            statusCard(status, copyStore: copyStore)
            actions(status, copyStore: copyStore)
            if catalogLibrary.dataSource == nil {
                Text("Open a Comiket catalog first.", tableName: "Profile")
                    .font(.meta)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Spacing.large)
            }
            if let linkIssue {
                linkIssueBanner(linkIssue)
            }
        }
        .onChange(of: status) { old, new in
            // VoiceOver hears how a copy ended wherever its focus is.
            if old.kind == .copying, new.kind != .copying {
                AccessibilityNotification.Announcement(new.spokenSummary).post()
            }
        }
        accountCard(identity)
        CirclemsFactCard(facts: [
            .init(
                symbol: "star",
                title: Text("ComiNavi always keeps your favorites", tableName: "Profile"),
                detail: Text("They stay in your ComiNavi account whether copying is on or off.", tableName: "Profile")
            ),
            .init(
                symbol: "checkmark.shield",
                title: Text("Nothing on Circle.ms is deleted", tableName: "Profile"),
                detail: Text(
                    "Copying adds and updates favorites on Circle.ms. It never deletes favorites you made there.",
                    tableName: "Profile"
                )
            ),
        ])
    }

    /// The headline says whether copying is working; the switch under it
    /// is the choice that headline reports on.
    ///
    /// The words take the height of the tallest state the card can show, so
    /// a copy that starts, finishes or fails never moves the switch or Copy
    /// Now; the lines of a shorter state sit in the middle of that room.
    private func statusCard(_ status: CirclemsPageStatus, copyStore: CirclemsCopyStore) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .leading) {
                // Not at accessibility sizes: there the tallest state is
                // several lines taller than the others, which left half a
                // screen of blank card, and the page scrolls anyway.
                if !dynamicTypeSize.isAccessibilitySize {
                    let date = copyStore.lastOutcome?.date ?? Date()
                    ForEach(Array(CirclemsPageStatus.everyState(date: date).enumerated()), id: \.offset) { _, state in
                        statusLines(state) {
                            Image(systemName: "exclamationmark.triangle.fill")
                        }
                        .hidden()
                    }
                }
                statusLines(status) {
                    CirclemsStatusGlyph(tone: status.tone)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("profile-circlems-status")
            }
            .padding(Spacing.cardPadding)

            Divider()
                .padding(.leading, Spacing.cardPadding)

            Toggle(isOn: Binding(
                get: { copyStore.isEnabled },
                set: { enabled in
                    copyStore.setEnabled(enabled)
                    if enabled, let dataSource = catalogLibrary.dataSource {
                        Task {
                            await copyStore.copy(
                                dataSource: dataSource,
                                importingMissingFromCirclems: true
                            )
                        }
                    }
                }
            )) {
                VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                    Text("Copy Automatically", tableName: "Profile")
                        .font(.body)
                    Text("A moment after you change favorites, and when you open ComiNavi.", tableName: "Profile")
                        .font(.meta)
                        .foregroundStyle(.secondary)
                }
                .wrapsFully()
            }
            .padding(.horizontal, Spacing.cardPadding)
            .padding(.vertical, Spacing.medium)
            .accessibilityIdentifier("profile-circlems-copy-toggle")
        }
        .surface(.card, padding: 0)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.frame(in: .named(Self.contentSpace)).minY
        } action: { top in
            statusTop = top
        }
    }

    /// A state's glyph and words. The glyph has a column of its own width,
    /// so the headline starts at one x whichever glyph is shown. The
    /// headline is primary text: the orange glyph and picture carry the
    /// warning, and orange words on the card read at about 2:1.
    private func statusLines<Glyph: View>(
        _ status: CirclemsPageStatus,
        @ViewBuilder glyph: () -> Glyph
    ) -> some View {
        dynamicTypeSize.circlemsGlyphRow {
            glyph()
                .font(.title3.weight(.semibold))
                .frame(
                    width: dynamicTypeSize.isAccessibilitySize ? nil : statusGlyphWidth,
                    alignment: .leading
                )
            VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                Text(status.headline)
                    .font(.rowTitle)
                Text(status.detail)
                    .font(.rowSubtitle)
                    .foregroundStyle(.secondary)
                if let footnote = status.footnote {
                    Text(footnote)
                        .font(.meta)
                        .foregroundStyle(.secondary)
                }
            }
            .wrapsFully()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// One full-width button in one place: Copy Now, or Sign In Again in its
    /// place when Circle.ms asked for it. When signing in only may help,
    /// Sign In Again is a text button under Copy Now, so Copy Now keeps its
    /// width and place in every state, and stays there, turned off, while
    /// a copy runs.
    @ViewBuilder
    private func actions(_ status: CirclemsPageStatus, copyStore: CirclemsCopyStore) -> some View {
        VStack(spacing: Spacing.xSmall) {
            if status.offersCopyNow {
                Button {
                    guard let dataSource = catalogLibrary.dataSource else { return }
                    Task {
                        await copyStore.copy(
                            dataSource: dataSource,
                            importingMissingFromCirclems: true
                        )
                    }
                } label: {
                    HStack(spacing: Spacing.small) {
                        if copyStore.isCopying { ProgressView() }
                        Text("Copy Now", tableName: "Profile")
                    }
                }
                .buttonStyle(.secondaryAction)
                .disabled(copyStore.isCopying || catalogLibrary.dataSource == nil)
                .accessibilityIdentifier("profile-circlems-copy-now")
            }
            if status.signIn != .none {
                Button {
                    link(copyStore: copyStore)
                } label: {
                    HStack(spacing: Spacing.small) {
                        if isLinking { ProgressView() }
                        Text("Sign In Again", tableName: "Profile")
                    }
                }
                .buttonStyle(status.signIn == .required ? .primaryAction : .tertiaryAction)
                .disabled(isLinking)
                .accessibilityIdentifier("profile-circlems-sign-in-again")
            }
        }
        .onGeometryChange(for: ActionsPlacement.self) { proxy in
            let frame = proxy.frame(in: .named(Self.contentSpace))
            return ActionsPlacement(
                span: CirclemsPageScroll.Span(top: frame.minY, bottom: frame.maxY),
                kind: status.kind
            )
        } action: { old, new in
            followActions(from: old, to: new)
        }
    }

    private func accountCard(_ identity: CominaviProfileIdentity) -> some View {
        // The picture is centred on the two lines beside it, and above them
        // at accessibility sizes.
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.small))
            : AnyLayout(HStackLayout(spacing: Spacing.iconToText))
        return layout {
            Image(systemName: "person.crop.circle.fill")
                .font(.title2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                Text("Circle.ms Account", tableName: "Profile")
                    .font(.meta)
                    .foregroundStyle(.secondary)
                // One line, cut in the middle, until accessibility sizes,
                // where the whole address wraps.
                (identity.email.map(SignInAddress.text) ?? Text("Linked", tableName: "Profile"))
                    .font(.body)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .surface(.card)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Linking

    private func link(copyStore: CirclemsCopyStore? = nil) {
        guard let userID = profileStore.profile?.id else { return }
        linkIssue = nil
        Task {
            do {
                _ = try await linkViewModel.linkCirclems(publicUserID: userID)
                copyStore?.clearSignInRequest()
                await profileStore.load()
                if let dataSource = catalogLibrary.dataSource {
                    try? await dataSource.bookmarkSyncCoordinator?.sync(
                        importingMissingCirclemsFavorites: true
                    )
                }
            } catch {
                let value = error as NSError
                if value.code != ASWebAuthenticationSessionError.canceledLogin.rawValue {
                    let issue = ProfileFailure.message(for: error, after: .linkCirclems)
                    linkIssue = issue
                    revealsLinkIssue = true
                    AccessibilityNotification.Announcement(issue).post()
                }
            }
        }
    }
}

// MARK: - Parts

/// A glyph beside its text, on the text's first line; at accessibility
/// sizes the glyph goes above the text, as Settings puts its icons, so the
/// words keep the whole width.
private extension DynamicTypeSize {
    var circlemsGlyphRow: AnyLayout {
        isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.small))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Spacing.iconToText))
    }
}

/// The status card's leading glyph: a check while copying is on, a pause
/// while it is off, a turning arrow while a copy runs, and a warning when
/// the person may need to act.
private struct CirclemsStatusGlyph: View {
    let tone: CirclemsPageStatus.Tone
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            // The turning glyph is a view of its own, removed as soon as the
            // copy ends: a rotation switched off finishes its turn first,
            // which held the result's check at an angle for a second.
            if tone == .busy {
                Image(systemName: symbol)
                    .symbolEffect(.rotate, options: .repeat(.continuous), isActive: !reduceMotion)
                    .transition(.opacity)
            } else {
                Image(systemName: symbol)
                    .contentTransition(.symbolEffect(.replace))
                    .transition(.opacity)
            }
        }
        .font(.title3.weight(.semibold))
        .foregroundStyle(color)
        // Only the glyph animates: words that crossfade overlap while they
        // change, so the headline and the buttons change at once.
        .animation(.snappy, value: tone)
        .accessibilityHidden(true)
    }

    private var symbol: String {
        switch tone {
        case .active: "checkmark.circle.fill"
        case .idle: "pause.circle.fill"
        case .busy: "arrow.triangle.2.circlepath.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        }
    }

    private var color: Color {
        switch tone {
        case .active, .busy: .accentColor
        case .idle: .secondary
        case .warning: .orange
        }
    }
}

/// Short facts about copying, each a glyph, a title and a sentence, in one
/// card with a divider between them.
private struct CirclemsFactCard: View {
    struct Fact {
        let symbol: String
        let title: Text
        let detail: Text
    }

    let facts: [Fact]
    /// The glyph column, so every title starts at one x at every text size.
    @ScaledMetric(relativeTo: .body) private var glyphWidth: CGFloat = 28
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(facts.indices, id: \.self) { index in
                if index > 0 {
                    Divider()
                        .padding(
                            .leading,
                            dynamicTypeSize.isAccessibilitySize
                                ? Spacing.cardPadding
                                : Spacing.cardPadding + glyphWidth + Spacing.iconToText
                        )
                }
                let fact = facts[index]
                dynamicTypeSize.circlemsGlyphRow {
                    Image(systemName: fact.symbol)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: dynamicTypeSize.isAccessibilitySize ? nil : glyphWidth)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                        fact.title
                            .font(.rowTitle)
                        fact.detail
                            .font(.rowSubtitle)
                            .foregroundStyle(.secondary)
                    }
                    .wrapsFully()
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(Spacing.cardPadding)
                .accessibilityElement(children: .combine)
            }
        }
        .surface(.card, padding: 0)
    }
}

/// ComiNavi and Circle.ms side by side with the copy between them. The line
/// and its badge show the state: solid with a star while copying is on,
/// moving while a copy runs, dashed with a pause while it is off, dashed in
/// orange when something needs the person, and dashed with a link before
/// Circle.ms is linked. Decorative: the status card says the same in words.
struct CirclemsFlowIllustration: View {
    enum State: Equatable {
        case notLinked
        case active
        case idle
        case busy
        case warning

        init(_ tone: CirclemsPageStatus.Tone) {
            switch tone {
            case .active: self = .active
            case .idle: self = .idle
            case .busy: self = .busy
            case .warning: self = .warning
            }
        }
    }

    let state: State
    @ScaledMetric(relativeTo: .title) private var scaledTile: CGFloat = 64
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Grows with the text a little, then stops: the tiles are pictures,
    /// and at accessibility sizes the words below need the room.
    private var tile: CGFloat { min(scaledTile, 84) }
    private var badge: CGFloat { (tile * 0.47).rounded() }

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.small) {
            endpoint(name: "ComiNavi") {
                Image("Logo")
                    .resizable()
                    .scaledToFit()
                    .background(Color.white)
            }
            connector
                .frame(maxWidth: 112)
                .frame(height: tile)
            endpoint(name: "Circle.ms") {
                // The service's name set as letters on a tinted plate, not
                // its logo and not a generic globe, which reads as "the web".
                ZStack {
                    Color(uiColor: .secondarySystemGroupedBackground)
                    // 0.12: inside the 0.08–0.14 tint-fill range of the Color rules.
                    Color.accentColor.opacity(0.12)
                    Text(verbatim: "C.ms")
                        .font(.system(size: tile * 0.3, weight: .heavy, design: .rounded))
                        .foregroundStyle(Color.accentColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
        .animation(.snappy, value: state)
    }

    private func endpoint<Picture: View>(name: String, @ViewBuilder picture: () -> Picture) -> some View {
        let shape = RoundedRectangle(cornerRadius: tile * 0.225, style: .continuous)
        return VStack(spacing: Spacing.small) {
            picture()
                .frame(width: tile, height: tile)
                .clipShape(shape)
                .overlay { shape.strokeBorder(Color.hairline, lineWidth: 0.5) }
            Text(verbatim: name)
                .font(.meta.weight(.medium))
                .foregroundStyle(.secondary)
                .singleLineToken()
        }
    }

    private var connector: some View {
        ZStack {
            if state == .busy, !reduceMotion {
                TimelineView(.animation) { context in
                    let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.6) / 0.6
                    line(dashPhase: -phase * 10)
                }
            } else {
                line(dashPhase: 0)
            }
            ZStack {
                Circle().fill(Color(uiColor: .systemGroupedBackground))
                Circle().fill(badgeFill)
                Image(systemName: badgeSymbol)
                    .font(.system(size: badge * 0.42, weight: .bold))
                    .foregroundStyle(badgeForeground)
                    .contentTransition(.symbolEffect(.replace))
            }
            .frame(width: badge, height: badge)
        }
    }

    private func line(dashPhase: CGFloat) -> some View {
        ConnectorLine()
            .stroke(
                lineColor,
                style: StrokeStyle(
                    lineWidth: 2,
                    lineCap: .round,
                    dash: isSolid ? [] : [1, 6],
                    dashPhase: dashPhase
                )
            )
            .frame(height: 2)
    }

    /// Solid while copying is on; the copy in progress marches.
    private var isSolid: Bool { state == .active }

    private var lineColor: Color {
        switch state {
        case .active, .busy: .accentColor
        case .warning: .orange
        case .notLinked, .idle: Color(uiColor: .tertiaryLabel)
        }
    }

    private var badgeSymbol: String {
        switch state {
        case .notLinked: "link"
        case .active: "star.fill"
        case .idle: "pause.fill"
        case .busy: "arrow.right"
        case .warning: "exclamationmark"
        }
    }

    private var badgeFill: Color {
        switch state {
        case .active, .busy: .accentFill
        // 0.14: inside the 0.08–0.14 status-fill range of the Color rules.
        case .warning: Color.orange.opacity(0.14)
        case .notLinked, .idle: Color(uiColor: .tertiarySystemFill)
        }
    }

    private var badgeForeground: Color {
        switch state {
        case .active, .busy: .onAccentFill
        case .warning: .orange
        case .notLinked, .idle: .secondary
        }
    }
}

private struct ConnectorLine: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        }
    }
}
