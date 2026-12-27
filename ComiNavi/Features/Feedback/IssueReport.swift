import Foundation
import ImageIO
import Observation
import PhotosUI
import Sentry
import SwiftUI
import UIKit

struct IssueReportContext: Equatable, Sendable {
    let publicUserID: String?
    let displayName: String?
    let installationID: String
    let appVersion: String
    let deviceModel: String
    let operatingSystem: String
    let buildEnvironment: String
    let catalogMode: String
    let comiketNumber: Int?

    @MainActor
    static func current(
        bundle: Bundle = .main,
        device: UIDevice = .current
    ) -> IssueReportContext {
        let profile = AppData.profileStore.isIdentityVerified
            ? AppData.profileStore.profile
            : nil
        let shortVersion = bundle.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? "unknown"
        let buildNumber = bundle.object(
            forInfoDictionaryKey: "CFBundleVersion"
        ) as? String ?? "unknown"

        return IssueReportContext(
            publicUserID: profile?.id,
            displayName: profile?.displayName,
            installationID: CominaviServiceClient.diagnosticsInstallationID,
            appVersion: "\(shortVersion) (\(buildNumber))",
            deviceModel: device.model,
            operatingSystem: "\(device.systemName) \(device.systemVersion)",
            buildEnvironment: AppEnvironment.current.build.rawValue,
            catalogMode: AppData.catalogLibrary.mode.rawValue,
            comiketNumber: AppData.catalogLibrary.dataSource?.loadedComiketNumber
        )
    }
}

struct IssueReportSubmission: Equatable, Sendable {
    let message: String
    let contactEmail: String?
    let context: IssueReportContext
    let screenshotPNGData: Data?
}

@MainActor
protocol IssueReportSubmitting {
    func submit(_ submission: IssueReportSubmission) throws -> String
}

enum IssueReportError: LocalizedError {
    case emptyMessage
    case screenshotUnavailable
    case unavailable

    var errorDescription: String? {
        switch self {
        case .emptyMessage:
            String(localized: "Please describe the issue before sending.")
        case .screenshotUnavailable:
            String(localized: "The selected screenshot could not be attached. Please choose another screenshot.")
        case .unavailable:
            String(localized: "Issue reporting is unavailable right now.")
        }
    }
}

enum IssueReportScreenshotProcessor {
    static let maximumAttachmentSize = 18 * 1_024 * 1_024

    static func makePNGData(from selectedData: Data) async throws -> Data {
        try await Task.detached(priority: .userInitiated) {
            try autoreleasepool {
                guard let source = CGImageSourceCreateWithData(selectedData as CFData, nil) else {
                    throw IssueReportError.screenshotUnavailable
                }

                for maximumPixelSize in [3_072, 2_560, 2_048, 1_536, 1_024] {
                    let options: [CFString: Any] = [
                        kCGImageSourceShouldCache: false,
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize,
                        kCGImageSourceShouldCacheImmediately: true,
                    ]
                    guard let image = CGImageSourceCreateThumbnailAtIndex(
                        source,
                        0,
                        options as CFDictionary
                    ), let pngData = UIImage(cgImage: image).pngData()
                    else {
                        continue
                    }
                    if pngData.count <= maximumAttachmentSize {
                        return pngData
                    }
                }

                throw IssueReportError.screenshotUnavailable
            }
        }.value
    }
}

@MainActor
struct SentryIssueReporter: IssueReportSubmitting {
    func submit(_ submission: IssueReportSubmission) throws -> String {
        let flow = Workflow(.feedback)
        defer { flow.finish(.failed) }
        guard SentrySDK.isEnabled else {
            throw IssueReportError.unavailable
        }

        let context = submission.context
        var breadcrumbData: [String: Any] = [
            "catalog_mode": context.catalogMode,
            "screenshot_attached": submission.screenshotPNGData != nil,
        ]
        breadcrumbData["comiket_number"] = context.comiketNumber
        let breadcrumb = Breadcrumb(level: .info, category: "user.feedback")
        breadcrumb.type = "user"
        breadcrumb.message = "User submitted an in-app issue report"
        breadcrumb.data = breadcrumbData
        let previous = Telemetry.shared.current.entry.rawValue

        let eventID = SentrySDK.capture(message: "User-submitted issue report") { scope in
            scope.addBreadcrumb(breadcrumb)
            scope.setTag(value: previous, key: "feedback.origin_screen")
            if let publicUserID = context.publicUserID {
                let user = Sentry.User(userId: publicUserID)
                user.name = context.displayName
                scope.setUser(user)
            } else {
                scope.setUser(nil)
            }

            scope.setTag(value: "in_app", key: "feedback.source")
            scope.setTag(
                value: submission.screenshotPNGData == nil ? "false" : "true",
                key: "feedback.screenshot_attached"
            )
            scope.setTag(value: context.installationID, key: "cominavi.installation_id")
            scope.setTag(value: context.buildEnvironment, key: "cominavi.build_environment")
            scope.setTag(value: context.catalogMode, key: "cominavi.catalog_mode")
            if let comiketNumber = context.comiketNumber {
                scope.setTag(value: String(comiketNumber), key: "cominavi.comiket_number")
            }

            var diagnosticContext: [String: Any] = [
                "installation_id": context.installationID,
                "app_version": context.appVersion,
                "device_model": context.deviceModel,
                "operating_system": context.operatingSystem,
                "build_environment": context.buildEnvironment,
                "catalog_mode": context.catalogMode,
            ]
            diagnosticContext["public_user_id"] = context.publicUserID
            diagnosticContext["comiket_number"] = context.comiketNumber
            scope.setContext(value: diagnosticContext, key: "cominavi")
        }

        guard !eventID.isEqual(SentryId.empty) else {
            throw IssueReportError.unavailable
        }

        SentrySDK.capture(
            feedback: SentryFeedback(
                message: submission.message,
                name: context.displayName,
                email: submission.contactEmail,
                source: .custom,
                associatedEventId: eventID,
                attachments: submission.screenshotPNGData.map { [$0] }
            )
        )
        flow.finish(.queued)
        return eventID.sentryIdString
    }
}

@MainActor
@Observable
final class IssueReportModel {
    static let maximumMessageLength = 8_000
    /// The length from which the form warns about the limit. Below it the
    /// form shows no count at all.
    static let lengthWarningThreshold = 7_500

    var message = ""
    var contactEmail = ""
    private(set) var referenceID: String?
    private(set) var errorMessage: String?
    private(set) var screenshotErrorMessage: String?
    private(set) var screenshotPNGData: Data?
    private(set) var screenshotImage: UIImage?
    private(set) var isLoadingScreenshot = false

    let context: IssueReportContext
    @ObservationIgnored private let reporter: any IssueReportSubmitting
    @ObservationIgnored private var screenshotLoadGeneration = 0

    init(
        context: IssueReportContext,
        reporter: any IssueReportSubmitting = SentryIssueReporter()
    ) {
        self.context = context
        self.reporter = reporter
    }

    var canSubmit: Bool {
        !trimmedMessage.isEmpty
            && message.count <= Self.maximumMessageLength
            && !isLoadingScreenshot
    }

    /// The characters left before the limit (negative when over it), or nil
    /// while the message is short enough that no warning is needed.
    var remainingCharactersWhenNearLimit: Int? {
        let count = message.count
        guard count > Self.lengthWarningThreshold else { return nil }
        return Self.maximumMessageLength - count
    }

    func loadScreenshot(from item: PhotosPickerItem) async {
        screenshotLoadGeneration += 1
        let loadGeneration = screenshotLoadGeneration
        isLoadingScreenshot = true
        screenshotErrorMessage = nil

        defer {
            if loadGeneration == screenshotLoadGeneration {
                isLoadingScreenshot = false
            }
        }

        do {
            guard let selectedData = try await item.loadTransferable(type: Data.self) else {
                throw IssueReportError.screenshotUnavailable
            }
            let pngData = try await IssueReportScreenshotProcessor.makePNGData(from: selectedData)
            try Task.checkCancellation()
            guard loadGeneration == screenshotLoadGeneration else { return }
            installPreparedScreenshot(pngData)
        } catch is CancellationError {
            return
        } catch {
            guard loadGeneration == screenshotLoadGeneration else { return }
            screenshotErrorMessage = IssueReportError.screenshotUnavailable.localizedDescription
        }
    }

    func attachPreparedScreenshot(_ pngData: Data) {
        screenshotLoadGeneration += 1
        installPreparedScreenshot(pngData)
        isLoadingScreenshot = false
    }

    func removeScreenshot() {
        screenshotLoadGeneration += 1
        screenshotPNGData = nil
        screenshotImage = nil
        screenshotErrorMessage = nil
        isLoadingScreenshot = false
    }

    func submit() {
        guard canSubmit else {
            errorMessage = IssueReportError.emptyMessage.localizedDescription
            return
        }

        let email = contactEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            referenceID = try reporter.submit(
                IssueReportSubmission(
                    message: trimmedMessage,
                    contactEmail: email.isEmpty ? nil : email,
                    context: context,
                    screenshotPNGData: screenshotPNGData
                )
            )
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func dismissError() {
        errorMessage = nil
    }

    private var trimmedMessage: String {
        message.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func installPreparedScreenshot(_ pngData: Data) {
        screenshotPNGData = pngData
        screenshotImage = UIImage(data: pngData)
        screenshotErrorMessage = nil
    }
}

struct IssueReportScreen: View {
    @Environment(\.dismiss) private var dismiss
    @State private var model: IssueReportModel
    @State private var selectedScreenshotItem: PhotosPickerItem?

    @MainActor
    init(
        context: IssueReportContext = .current(),
        reporter: any IssueReportSubmitting = SentryIssueReporter()
    ) {
        _model = State(initialValue: IssueReportModel(context: context, reporter: reporter))
    }

    var body: some View {
        NavigationStack {
            Form {
                if let referenceID = model.referenceID {
                    submittedContent(referenceID: referenceID)
                } else {
                    reportForm
                }
            }
            .readableFormWidth(ReadableWidth.form)
            .navigationTitle("Report an issue")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if model.referenceID == nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Send report") {
                            model.submit()
                        }
                        .disabled(!model.canSubmit)
                        .accessibilityIdentifier("issue-report-send")
                    }
                } else {
                    // Sent: nothing is left to confirm.
                    ToolbarItem(placement: .topBarTrailing) {
                        SheetCloseButton { dismiss() }
                            .accessibilityIdentifier("issue-report-close")
                    }
                }
            }
            .alert(
                "Report could not be sent",
                isPresented: Binding(
                    get: { model.errorMessage != nil },
                    set: { if !$0 { model.dismissError() } }
                )
            ) {
                Button("OK") { model.dismissError() }
            } message: {
                if let errorMessage = model.errorMessage {
                    Text(errorMessage)
                }
            }
            .task(id: selectedScreenshotItem) {
                guard let selectedScreenshotItem else { return }
                await model.loadScreenshot(from: selectedScreenshotItem)
            }
        }
    }

    @ViewBuilder
    private var reportForm: some View {
        Section("Tell us what happened") {
            ZStack(alignment: .topLeading) {
                if model.message.isEmpty {
                    Text("What happened, and what did you expect?")
                        .foregroundStyle(.tertiary)
                        // 5 and 8 pt: the TextEditor's own text inset, so the
                        // placeholder sits exactly where typed text starts.
                        .padding(.horizontal, 5)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $model.message)
                    .frame(minHeight: 150)
                    .accessibilityIdentifier("issue-report-message")
            }

            // No counter while the message is short (owner feedback
            // 2026-12-18, W8.4): a warning appears only near the limit.
            if let remaining = model.remainingCharactersWhenNearLimit {
                Group {
                    if remaining >= 0 {
                        Text("\(remaining) characters left")
                    } else {
                        Text("\(-remaining) characters over the limit")
                    }
                }
                .font(.meta.monospacedDigit())
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .accessibilityIdentifier("issue-report-length-warning")
            }
        }

        Section {
            TextField("Contact email (optional)", text: $model.contactEmail)
                .textContentType(.emailAddress)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("issue-report-email")
        }

        Section("Screenshot (optional)") {
            if let screenshotImage = model.screenshotImage {
                Image(uiImage: screenshotImage)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 260)
                    .clipShape(.rect(cornerRadius: Radius.control, style: .continuous))
                    .accessibilityLabel("Selected screenshot")

                PhotosPicker(
                    selection: $selectedScreenshotItem,
                    matching: .screenshots,
                    preferredItemEncoding: .current
                ) {
                    LucideLabel("Choose another screenshot", icon: "photo.stack")
                }

                Button(role: .destructive) {
                    selectedScreenshotItem = nil
                    model.removeScreenshot()
                } label: {
                    LucideLabel("Remove screenshot", icon: "xmark")
                }
            } else if model.isLoadingScreenshot {
                HStack(spacing: Spacing.iconToText) {
                    ProgressView()
                    Text("Preparing screenshot…")
                        .foregroundStyle(.secondary)
                }
            } else {
                PhotosPicker(
                    selection: $selectedScreenshotItem,
                    matching: .screenshots,
                    preferredItemEncoding: .current
                ) {
                    LucideLabel("Choose screenshot from Photos", icon: "photo.stack")
                }
                .accessibilityIdentifier("issue-report-choose-screenshot")
            }

            if let screenshotErrorMessage = model.screenshotErrorMessage {
                Label {
                    Text(screenshotErrorMessage)
                        .wrapsFully()
                } icon: {
                    LucideIcon("exclamationmark.triangle.fill", size: IconSize.caption)
                }
                .font(.meta)
                .foregroundStyle(.red)
            }

            Text("ComiNavi can access only the screenshot you choose.")
                .font(.meta)
                .foregroundStyle(.secondary)
        }

        // One short line instead of the whole list (owner feedback
        // 2026-12-18, W8.2). The details stay one tap away.
        Section {
            DisclosureGroup {
                diagnosticsDetails
            } label: {
                Text("App diagnostics are sent with your report.")
                    .font(.meta)
                    .foregroundStyle(.secondary)
                    .wrapsFully()
            }
            .accessibilityIdentifier("issue-report-diagnostics")
        }
    }

    @ViewBuilder
    private var diagnosticsDetails: some View {
        // The name goes with the report (Sentry's user name), so the form
        // shows it with the other data (research R12, Apple's App Privacy
        // Details for feedback forms).
        if let displayName = model.context.displayName {
            LabeledContent("Your name") {
                Text(verbatim: displayName)
                    .lineLimit(1)
            }
        }

        if let publicUserID = model.context.publicUserID {
            LabeledContent("ComiNavi account ID") {
                // An ID is a value from data: one line, both ends kept.
                Text(verbatim: publicUserID)
                    .font(.meta.monospaced())
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
        }

        LabeledContent("App installation ID") {
            Text(verbatim: model.context.installationID)
                .font(.meta.monospaced())
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }

        // No icons: the rows above have none, and the text lines up
        // (review of cominavi/ios#242).
        Text("App version, device model, and operating system")
        Text("Recent app actions and connections")

        Text("Passwords, authentication tokens, and catalog contents are not included. A screenshot is attached only when you choose one.")
            .font(.meta)
            .foregroundStyle(.secondary)
        // Who receives it (App Store Review Guideline 5.1.2(i), research R12).
        Text("ComiNavi receives reports through Sentry, an error reporting service.")
            .font(.meta)
            .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private func submittedContent(referenceID: String) -> some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.medium) {
                LucideIcon("checkmark.circle.fill", size: IconSize.hero)
                    .foregroundStyle(Color.accentColor)
                Text("Report queued")
                    .font(.sectionTitle)
                Text("Thanks. Your report reaches ComiNavi now, or as soon as you're online.")
                    .foregroundStyle(.secondary)
                    .wrapsFully()
            }
            .padding(.vertical, Spacing.small)
        }

        Section("Reference ID") {
            Text(verbatim: referenceID)
                .font(.meta.monospaced())
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
    }
}
