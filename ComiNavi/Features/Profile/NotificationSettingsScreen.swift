import SwiftUI
import UIKit

/// Whether this iPhone gets notifications: the system permission and the
/// person's device switch, which registers or disables the push
/// installation on the service.
@MainActor
@Observable
final class NotificationSettingsModel {
    static let shared = NotificationSettingsModel()

    /// The system's answer, or until it arrives the last answer this
    /// iPhone saw, so the Profile row has its value from the first frame
    /// instead of drawing it a moment after the row.
    private(set) var authorization: ProfileNotificationAuthorization?
    private(set) var isDeviceEnabled = PushDevicePreference.isEnabled
    private(set) var isUpdating = false
    private(set) var issue: String?

    @ObservationIgnored private let authorizer: any ProfileNotificationAuthorizing
    @ObservationIgnored private let service: () -> any ProfileAccountServicing
    @ObservationIgnored private let defaults: UserDefaults

    init(
        authorizer: any ProfileNotificationAuthorizing = AppData.notificationAuthorization,
        service: @escaping () -> any ProfileAccountServicing = { AppData.profileAccountService },
        defaults: UserDefaults = .standard
    ) {
        self.authorizer = authorizer
        self.service = service
        self.defaults = defaults
        authorization = defaults.string(forKey: Self.lastAuthorizationKey)
            .flatMap(ProfileNotificationAuthorization.init(rawValue:))
    }

    /// A fact about this iPhone, not the account.
    private static var lastAuthorizationKey: String {
        "cominavi.notifications.last-authorization.\(AppEnvironment.current.storageNamespace)"
    }

    private func setAuthorization(_ value: ProfileNotificationAuthorization) {
        authorization = value
        defaults.set(value.rawValue, forKey: Self.lastAuthorizationKey)
    }

    /// What the Profile row says: on only when the system allows
    /// notifications and the device switch is on.
    var isOn: Bool {
        authorization == .authorized && isDeviceEnabled
    }

    func refresh() async {
        setAuthorization(await authorizer.status())
        isDeviceEnabled = PushDevicePreference.isEnabled
    }

    /// The first ask. A yes also turns this iPhone on.
    func turnOn() async {
        let granted = await authorizer.request()
        setAuthorization(await authorizer.status())
        if granted { setDeviceEnabled(true) }
    }

    func setDeviceEnabled(_ enabled: Bool) {
        issue = nil
        if enabled {
            PushDevicePreference.isEnabled = true
            isDeviceEnabled = true
            // The token arrives in the app delegate, which registers it.
            UIApplication.shared.registerForRemoteNotifications()
            return
        }
        isDeviceEnabled = false
        isUpdating = true
        Task {
            defer { isUpdating = false }
            do {
                try await service().disablePushDevice()
                PushDevicePreference.isEnabled = false
                UIApplication.shared.unregisterForRemoteNotifications()
                PushTokenRegistration.isConfirmed = false
            } catch {
                isDeviceEnabled = true
                issue = ProfileFailure.message(for: error, after: .turnOffNotifications)
            }
        }
    }
}

/// Notification Settings: this iPhone, then the event reminders, which
/// live only here.
struct NotificationSettingsScreen: View {
    /// The device the person holds, named as they know it
    /// (cominavi/cominavi#110 PA24).
    private static var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    let profileStore: CominaviProfileStore
    let catalogLibrary: CatalogLibrary
    @State private var model = NotificationSettingsModel.shared
    @State private var reminderStore = ComiketReminderStore()
    @Environment(\.scenePhase) private var scenePhase

    private var edition: ComiketToolboxEdition? {
        ComiketToolboxEdition.current(
            forEventNumber: ComiketToolboxEdition.eventNumber(forCatalog: catalogLibrary.selectedEvent?.number)
        )
    }

    var body: some View {
        List {
            thisIPhoneSection
            remindersSection
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .readableFormWidth(ReadableWidth.form)
        .navigationTitle(Text("Notification Settings", tableName: "Profile"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await model.refresh()
            await reminderStore.refresh()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task {
                await model.refresh()
                await reminderStore.refresh()
            }
        }
        .onChange(of: reminderStore.errorMessage) { _, message in
            guard let message else { return }
            AppToast.showError(String(localized: "Could not update reminders"), subtitle: message)
            reminderStore.dismissError()
        }
    }

    @ViewBuilder
    private var thisIPhoneSection: some View {
        Section {
            switch model.authorization {
            case nil:
                LabeledContent {
                    ProgressView()
                } label: {
                    Text("Notifications", tableName: "Profile")
                }
            case .notDetermined:
                Button {
                    Task { await model.turnOn() }
                } label: {
                    Text("Turn On Notifications", tableName: "Profile")
                }
                .accessibilityIdentifier("profile-notifications-turn-on")
            case .denied:
                LabeledContent {
                    Text("Off in Settings", tableName: "Profile")
                } label: {
                    Text("Notifications", tableName: "Profile")
                }
                Button {
                    guard let url = URL(string: UIApplication.openNotificationSettingsURLString) else { return }
                    UIApplication.shared.open(url)
                } label: {
                    Text("Open Settings", tableName: "Profile")
                }
            case .authorized:
                if profileStore.isIdentityVerified {
                    Toggle(isOn: Binding(
                        get: { model.isDeviceEnabled },
                        set: { model.setDeviceEnabled($0) }
                    )) {
                        Self.isPad
                            ? Text("Notifications on This iPad", tableName: "Profile")
                            : Text("Notifications on This iPhone", tableName: "Profile")
                    }
                    .toggleStyle(.titleAboveAtAccessibilitySizes)
                    .disabled(model.isUpdating)
                    .accessibilityIdentifier("profile-notifications-device")
                } else {
                    LabeledContent {
                        Text("On", tableName: "Profile")
                    } label: {
                        Text("Notifications", tableName: "Profile")
                    }
                }
            }
        } header: {
            Self.isPad
                ? Text("This iPad", tableName: "Profile")
                : Text("This iPhone", tableName: "Profile")
        } footer: {
            VStack(alignment: .leading, spacing: Spacing.xSmall) {
                if let issue = model.issue {
                    Text(issue).foregroundStyle(.red)
                }
                switch model.authorization {
                case .notDetermined:
                    Text(
                        "Get told when friends buy your items or a plan needs a decision.",
                        tableName: "Profile"
                    )
                case .authorized where profileStore.isIdentityVerified:
                    Text("Your inbox keeps everything either way.", tableName: "Profile")
                case .authorized:
                    Text("Sign in to get plan updates.", tableName: "Profile")
                default:
                    EmptyView()
                }
            }
        }
    }

    @ViewBuilder
    private var remindersSection: some View {
        // Reminders belong to the newest Comiket that is still ahead; an
        // older catalog shows none.
        if let edition, let schedule = reminderStore.schedule, schedule.eventNumber == edition.eventNumber {
            ComiketReminderSection(store: reminderStore, edition: edition, schedule: schedule)
        } else if ComiketToolboxEdition.hasEnded(days: catalogLibrary.dataSource?.comiket?.days.map(\.date) ?? []) {
            // The open Comiket is over: nothing is left to remind of, and a
            // row saying reminders will come would read as if it were ahead.
            EmptyView()
        } else {
            // No schedule yet: one row that says when reminders come, not
            // a header over an empty section.
            Section {
                VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                    Text("Event Reminders", tableName: "Profile")
                    Text(
                        "Reminders for \(catalogLibrary.selectedEvent?.shortName ?? "Comiket") appear here when the schedule is published.",
                        tableName: "Profile"
                    )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// At accessibility sizes the title stands above the switch. Beside it, the
/// title has a narrow column and "Notifications" breaks inside the word
/// (cominavi/cominavi#110 PA17).
private struct TitleAboveAtAccessibilitySizesToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        TitleAboveToggle(configuration: configuration)
    }

    private struct TitleAboveToggle: View {
        let configuration: ToggleStyleConfiguration
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize

        var body: some View {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Spacing.xSmall) {
                    // VoiceOver reads the title once, on the switch.
                    configuration.label
                        .accessibilityHidden(true)
                    // `.switch`: this style is in the environment, and the
                    // inner toggle would take it again without end.
                    Toggle(isOn: configuration.$isOn) { configuration.label }
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
            } else {
                Toggle(configuration)
            }
        }
    }
}

private extension ToggleStyle where Self == TitleAboveAtAccessibilitySizesToggleStyle {
    static var titleAboveAtAccessibilitySizes: Self { Self() }
}
