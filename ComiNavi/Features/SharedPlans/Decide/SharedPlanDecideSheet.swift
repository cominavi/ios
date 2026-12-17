import SwiftUI

/// Which question the Decide sheet opens on.
struct SharedPlanDecideReference: Identifiable, Hashable {
    let id: String
}

/// The Decide sheet (design §5.7): a disagreement as a question with names
/// and values. One tap decides; Decide Later or a swipe down leaves it
/// open. When more questions are open the footer offers the next one, and
/// when someone else answers while the sheet is open it says so.
struct SharedPlanDecideSheet: View {
    let model: SharedPlanPlanModel
    /// The presenting screen's action center. The toast on screen moves
    /// there when the sheet closes, so the last answer's Undo shows on
    /// that screen.
    let presenterActions: SharedPlanActionCenter

    /// The sheet's own center: each answer's toast shows over the sheet,
    /// while the next question is on screen.
    @State private var actions: SharedPlanActionCenter
    @State private var currentID: String
    @State private var answeredIDs: Set<String> = []
    @State private var sendingChoiceID: String?
    @State private var settled: Settled?
    /// How long the ledger was when this question appeared, to find who
    /// answered it elsewhere.
    @State private var ledgerMark = 0
    @State private var nestedConflicts: [SharedPlanDocumentConflict] = []
    @State private var nestedSelections: [String: String] = [:]
    @State private var decidedCount = 0
    /// Room under the answers for the toast, once one has shown.
    @State private var toastRoom: CGFloat = 0
    /// The question as last seen open, for the "decided" state.
    @State private var snapshot: SharedPlanOpenDecision?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Someone else answered the question on screen.
    private struct Settled: Equatable {
        let deciderUserID: String?
        let wcID: Int?
        let itemHash: String?
        let subject: SharedPlanDecisionPrompt.Subject
    }

    init(model: SharedPlanPlanModel, actions: SharedPlanActionCenter, decisionID: String) {
        self.model = model
        presenterActions = actions
        _actions = State(initialValue: SharedPlanActionCenter(
            store: model.store,
            planID: model.planID,
            board: { [weak model] in model?.board }
        ))
        _currentID = State(initialValue: decisionID)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                Group {
                    if let settled {
                        settledContent(settled)
                    } else if let decision, let prompt = model.prompt(for: decision, nestedConflicts: nestedConflicts) {
                        questionContent(decision: decision, prompt: prompt)
                    } else {
                        settledContent(Settled(deciderUserID: nil, wcID: nil, itemHash: nil, subject: .init(itemName: nil, circleName: "")))
                    }
                }
                .id(currentID)
                .transition(.opacity)
                .frame(maxWidth: 680, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
                .padding(.top, 4)
                .padding(.bottom, 24)
            }
            // The next question's answers can scroll clear of the
            // toast for the last one. The room stays when the toast goes,
            // so the answers do not jump down under a finger.
            .contentMargins(.bottom, toastRoom, for: .scrollContent)
            .onChange(of: actions.undoOffer == nil ? 0 : actions.toastHeight) { _, height in
                toastRoom = max(toastRoom, height)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle(Text("Decide", tableName: "SharedPlans", comment: "Title of the sheet that asks a person to settle a disagreement"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if settled != nil {
                    ToolbarItem(placement: .confirmationAction) {
                        SharedPlanDoneButton { close() }
                    }
                }
            }
        }
        .sharedPlanSheetDetents([.medium, .large])
        .presentationBackground(Color(uiColor: .systemGroupedBackground))
        .sharedPlanActions(actions)
        // A swipe down closes the sheet without `close()`.
        .onDisappear { actions.handOffToast(to: presenterActions) }
        .sensoryFeedback(.success, trigger: decidedCount)
        .onAppear {
            ledgerMark = model.store.boardSources[model.planID]?.ledger.count ?? 0
            snapshot = decision
        }
        .onChange(of: model.openDecisions) { _, decisions in
            if let current = decisions.first(where: { $0.id == currentID }) {
                snapshot = current
                return
            }
            guard settled == nil, sendingChoiceID == nil, !answeredIDs.contains(currentID)
            else { return }
            settled = settledElsewhere()
        }
        .task(id: currentID) { await loadNestedConflicts() }
    }

    private var decision: SharedPlanOpenDecision? {
        model.openDecisions.first { $0.id == currentID }
    }

    /// Questions still open other than this one.
    private var others: [SharedPlanOpenDecision] {
        model.openDecisions.filter { $0.id != currentID && !answeredIDs.contains($0.id) }
    }

    private var canEdit: Bool { model.disabledReason == nil }

    // MARK: The question

    @ViewBuilder
    private func questionContent(
        decision: SharedPlanOpenDecision,
        prompt: SharedPlanDecisionPrompt
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            contextRow(wcID: decision.wcID, subject: model.decisionSubject(decision))
            Text(verbatim: prompt.question)
                .font(.title3.bold())
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
                .accessibilityAddTraits(.isHeader)
            if let detail = prompt.detail {
                Text(verbatim: detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
            if let reason = model.disabledReason {
                Label {
                    Text(verbatim: reason)
                } icon: {
                    Image(systemName: "lock")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.top, 8)
            }

            ForEach(prompt.valueQuestions) { question in
                Text(verbatim: question.title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.top, 18)
                    .padding(.bottom, 6)
                VStack(spacing: 8) {
                    ForEach(question.choices) { choice in
                        choiceButton(
                            choice,
                            isSelected: nestedSelections[question.id] == choice.actionHash
                        ) {
                            nestedSelections[question.id] = choice.actionHash
                        }
                    }
                }
            }

            VStack(spacing: 10) {
                ForEach(prompt.choices) { choice in
                    choiceButton(choice, isSelected: false) {
                        choose(choice, decision: decision, prompt: prompt)
                    }
                    .disabled(!allValuesChosen(prompt))
                }
            }
            .padding(.top, 16)

            Button {
                close()
            } label: {
                Text("Decide Later", tableName: "SharedPlans", comment: "Decide sheet: leave the question open")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.sharedPlanAccentText)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .padding(.top, 6)
            .accessibilityIdentifier("decide-later")

            Text("Everyone in the plan will see your choice.", tableName: "SharedPlans", comment: "Decide footer")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
                .padding(.top, 4)
            nextButton
        }
    }

    private func contextRow(wcID: Int?, subject: SharedPlanDecisionPrompt.Subject) -> some View {
        HStack(spacing: 10) {
            if let wcID {
                SharedPlanCircleCut(
                    image: model.directory.cuts[wcID],
                    width: 22,
                    height: 31,
                    radius: 3
                )
            }
            Text(verbatim: [subject.itemName, subject.circleName]
                .compactMap { $0?.isEmpty == false ? $0 : nil }
                .joined(separator: SharedPlanText.separator))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .accessibilityElement(children: .combine)
    }

    private func choiceButton(
        _ choice: SharedPlanDecisionPrompt.Choice,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                choiceFaces(choice)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: choice.title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                    if let subtitle = choice.subtitle, !subtitle.isEmpty {
                        Text(verbatim: subtitle)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if sendingChoiceID == choice.id {
                    ProgressView()
                } else if isSelected {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.sharedPlanAccentText)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: 56)
            .background(
                Color(uiColor: .secondarySystemGroupedBackground),
                in: .rect(cornerRadius: 14, style: .continuous)
            )
            .contentShape(.rect(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(SharedPlanPressableStyle(scale: 0.98))
        .disabled(!canEdit || sendingChoiceID != nil)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("decide-choice-\(choice.id)")
    }

    @ViewBuilder
    private func choiceFaces(_ choice: SharedPlanDecisionPrompt.Choice) -> some View {
        let members = choice.faceUserIDs.compactMap { model.board?.member($0) }
        if members.count == 1, let member = members.first {
            SharedPlanFace(member: member, size: 28)
        } else if members.count > 1 {
            HStack(spacing: -10) {
                ForEach(members.prefix(2)) { member in
                    SharedPlanFace(member: member, size: 28)
                        .overlay(Circle().strokeBorder(Color(uiColor: .secondarySystemGroupedBackground), lineWidth: 1.5))
                }
            }
        } else if choice.action == .combine {
            Image(systemName: "arrow.triangle.merge")
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.sharedPlanAccentText)
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var nextButton: some View {
        let others = others
        if let next = others.first {
            Button {
                show(next.id)
            } label: {
                HStack(spacing: 0) {
                    Text("\(others.count) more to decide", tableName: "SharedPlans", comment: "Decide footer: how many other questions are open")
                        .foregroundStyle(.secondary)
                    Text(verbatim: SharedPlanText.separator)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text("Next", tableName: "SharedPlans", comment: "Decide footer: show the next open question")
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.sharedPlanAccentText)
                }
                .font(.footnote)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("decide-next")
        }
    }

    // MARK: Decided elsewhere

    @ViewBuilder
    private func settledContent(_ settled: Settled) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if settled.wcID != nil {
                contextRow(wcID: settled.wcID, subject: settled.subject)
                    .padding(.bottom, 12)
            }
            HStack(spacing: 12) {
                if let decider = settled.deciderUserID {
                    SharedPlanFace(member: model.board?.member(decider), size: 28)
                }
                Text(verbatim: settledTitle(settled))
                    .font(.title3.bold())
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let status = settledStatus(settled) {
                Text(verbatim: status)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
            }
            nextButton
                .padding(.top, 12)
        }
    }

    private func settledTitle(_ settled: Settled) -> String {
        guard let decider = settled.deciderUserID, let board = model.board else {
            return String(localized: "This was decided", table: "SharedPlans", comment: "Decide sheet: the question was answered somewhere else")
        }
        let name = SharedPlanText.name(decider, in: board)
        return String(localized: "\(name) decided", table: "SharedPlans", comment: "Decide sheet: this person answered the question while it was open")
    }

    /// What is true now, in the item's status words.
    private func settledStatus(_ settled: Settled) -> String? {
        guard let board = model.board, let wcID = settled.wcID, let hash = settled.itemHash,
              let item = board.item(wcID: wcID, hash: hash)
        else { return nil }
        return SharedPlanText.status(of: item, wcID: wcID, in: board)
    }

    /// The newest change to this circle since the question appeared names
    /// who answered it.
    private func settledElsewhere() -> Settled {
        let decision = snapshot
        let wcID = decision?.wcID
        let ledger = model.store.boardSources[model.planID]?.ledger ?? []
        let fresh = ledger.count > ledgerMark ? ledger[ledgerMark...] : []
        let decider = fresh.last { entry in
            entry.wcID == wcID && (decision?.needID == nil || entry.needID == nil || entry.needID == decision?.needID)
        }?.actorUserID
        let itemHash = decision.flatMap { decision in model.board.flatMap { decision.itemHash(in: $0) } }
        return Settled(
            deciderUserID: decider,
            wcID: wcID,
            itemHash: itemHash,
            subject: decision.map(model.decisionSubject) ?? .init(itemName: nil, circleName: "")
        )
    }

    // MARK: Answering

    private func allValuesChosen(_ prompt: SharedPlanDecisionPrompt) -> Bool {
        prompt.valueQuestions.allSatisfy { nestedSelections[$0.id] != nil }
    }

    /// Closes the sheet, moving its toast to the screen underneath first
    /// so it does not leave with the sheet.
    private func close() {
        actions.handOffToast(to: presenterActions)
        dismiss()
    }

    private func show(_ id: String) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) {
            settled = nil
            nestedConflicts = []
            nestedSelections = [:]
            currentID = id
        }
        ledgerMark = model.store.boardSources[model.planID]?.ledger.count ?? 0
        snapshot = decision
    }

    private func choose(
        _ choice: SharedPlanDecisionPrompt.Choice,
        decision: SharedPlanOpenDecision,
        prompt: SharedPlanDecisionPrompt
    ) {
        sendingChoiceID = choice.id
        Task {
            let succeeded = await send(choice.action, decision: decision, prompt: prompt)
            sendingChoiceID = nil
            guard succeeded else { return }
            answeredIDs.insert(decision.id)
            decidedCount += 1
            if let next = others.first {
                show(next.id)
            } else {
                close()
            }
        }
    }

    private func send(
        _ action: SharedPlanDecisionPrompt.Action,
        decision: SharedPlanOpenDecision,
        prompt: SharedPlanDecisionPrompt
    ) async -> Bool {
        guard let board = model.board, let wcID = decision.wcID, let circle = board.circle(wcID) else {
            return false
        }
        let want = decision.needID.flatMap { needID in
            circle.items.flatMap(\.wants).first { $0.needID == needID }
        }
        // Decide answers several questions in a row, so each toast names
        // its item.
        let itemName = want.flatMap { want in
            circle.items.first { $0.wants.contains { $0.needID == want.needID } }?.name
        } ?? ""
        switch action {
        case .keepBuyer(let buyer):
            guard let want else { return false }
            let who = SharedPlanText.name(buyer, in: board)
            return await actions.perform(undo: String(localized: "\(who) buys \(itemName)", table: "SharedPlans", comment: "Undo toast after Decide keeps a buyer; the arguments are the buyer and the item")) {
                try SharedPlanWritePlanner.keepBuyer(buyer, of: want, in: circle)
            }
        case .wantEvery(let quantity):
            guard let want, let me = board.me else { return false }
            return await actions.perform(undo: String(localized: "Changed how many \(itemName) you want", table: "SharedPlans", comment: "Undo toast after Decide changes your quantity; the argument is the item")) {
                try SharedPlanWritePlanner.changeQuantity(of: want, to: quantity, in: circle, me: me)
            }
        case .settleBoughtCount(let quantity):
            guard let want else { return false }
            // Like picking one of the counts, Count Both records the
            // choice for everyone and has no Undo: Undo could write back
            // only one of the counts and drop the other purchase.
            return await write {
                let writes = try SharedPlanWritePlanner.settleBoughtCount(of: want, to: quantity, in: circle)
                let outcome = try await model.store.perform(writes, planID: model.planID)
                if let failure = outcome.failure { throw failure }
                return outcome.completedCount > 0
            }
        case .selectCandidate(let changeHash):
            let conflictID: String? = switch decision {
            case .person(let person): person.conflict?.conflictID
            case .automatic(let resolution): resolution.conflict.conflictID
            }
            guard let conflictID else { return false }
            return await write {
                try await model.store.resolveDocumentConflict(
                    planID: model.planID,
                    conflictID: conflictID,
                    selectedChangeHash: changeHash
                )
            }
        case .combine:
            let oldest: UUID? = switch decision {
            case .person(let person): person.oldestRootOperationID
            case .automatic(let resolution): resolution.oldestRootOperationID
            }
            guard let oldest else { return false }
            let nested = prompt.valueQuestions.compactMap { question -> SharedPlanNestedConflictResolution? in
                guard let hash = nestedSelections[question.id],
                      let candidate = question.conflict.candidates.first(where: { $0.changeHash == hash })
                else { return nil }
                return SharedPlanNestedConflictResolution(
                    conflictID: question.conflict.conflictID,
                    path: question.conflict.path,
                    selectedChangeHash: hash,
                    value: candidate.value
                )
            }
            return await write {
                if let needID = decision.needID {
                    try await model.store.resolveNeedParent(
                        planID: model.planID,
                        circle: circle.key,
                        needID: needID,
                        selectedParentOperationID: oldest,
                        state: .active,
                        nestedResolutions: nested
                    )
                } else {
                    try await model.store.resolveCircleParent(
                        planID: model.planID,
                        circle: circle.key,
                        selectedParentOperationID: oldest,
                        state: .active,
                        nestedResolutions: nested
                    )
                }
            }
        }
    }

    /// Records an answer. The store returns false when it wrote nothing;
    /// the question then stays on screen rather than counting as answered.
    private func write(_ body: () async throws -> Bool) async -> Bool {
        do {
            guard try await body() else {
                AppToast.showError(
                    String(localized: "Couldn't change the plan", table: "SharedPlans", comment: "Toast when a change could not be recorded"),
                    subtitle: nil
                )
                return false
            }
            return true
        } catch {
            AppToast.showError(
                String(localized: "Couldn't change the plan", table: "SharedPlans", comment: "Toast when a change could not be recorded"),
                subtitle: error.localizedDescription
            )
            return false
        }
    }

    /// A circle or want added twice with values that differ asks about
    /// each value; the store lists them for the copy that is kept.
    private func loadNestedConflicts() async {
        guard case .person(let person) = decision,
              case .addedTwice = person.kind,
              let oldest = person.oldestRootOperationID,
              let plan = model.plan,
              let circle = SharedPlanCircleKey(comiketNo: plan.comiketNo, wcID: person.wcID)
        else { return }
        let inventory: SharedPlanParentResolutionInventory? = if let needID = person.needID {
            try? await model.store.needParentResolutionInventory(
                planID: model.planID,
                circle: circle,
                needID: needID,
                selectedParentOperationID: oldest
            )
        } else {
            try? await model.store.circleParentResolutionInventory(
                planID: model.planID,
                circle: circle,
                selectedParentOperationID: oldest
            )
        }
        nestedConflicts = inventory?.requiredNestedConflicts ?? []
    }
}

private extension SharedPlanDecisionPrompt.Choice {
    /// The candidate a value choice selects.
    var actionHash: String? {
        if case .selectCandidate(let hash) = action { return hash }
        return nil
    }
}

/// Press feedback for cards and rows that are buttons: they sink a little
/// and dim while held; under Reduce Motion they only dim.
struct SharedPlanPressableStyle: ButtonStyle {
    var scale: CGFloat = 0.97
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
            .opacity(isEnabled ? (configuration.isPressed ? 0.82 : 1) : 0.45)
            .animation(.spring(response: 0.28, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// Done in a sheet's toolbar: the system's confirm button on iOS 26.
struct SharedPlanDoneButton: View {
    let action: () -> Void

    var body: some View {
        if #available(iOS 26, *) {
            Button(role: .confirm, action: action)
        } else {
            Button(action: action) {
                Text("Done", tableName: "SharedPlans", comment: "Button")
                    .fontWeight(.semibold)
            }
        }
    }
}
