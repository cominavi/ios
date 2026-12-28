import PhotosUI
import SwiftUI
import UIKit

/// A sign-in address as Profile shows it. At accessibility sizes the
/// address wraps; it may break before "@" and ".", where addresses are
/// broken in print, so it breaks there instead of hyphenating a word: a hyphen
/// added there reads as part of the address.
enum SignInAddress {
    static func wrappable(_ address: String) -> String {
        address
            .replacingOccurrences(of: "@", with: "\u{200B}@")
            .replacingOccurrences(of: ".", with: "\u{200B}.")
    }

    /// The address drawn with its break points, and read by VoiceOver as
    /// it is stored, without the invisible characters.
    static func text(_ address: String) -> Text {
        Text(verbatim: wrappable(address))
            .accessibilityLabel(Text(verbatim: address))
    }
}

/// Account: the name and photo, edited in place, the sign-in methods, Sign
/// Out and Delete Account.
struct ProfileAccountScreen: View {
    let profileStore: CominaviProfileStore
    let catalogLibrary: CatalogLibrary
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appHapticFeedback) private var hapticFeedback
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var nameEditor = ProfileNameEditor(saved: "")
    @FocusState private var isNameFocused: Bool
    /// Set by Return on a name that is too long, so the focus change that
    /// follows puts the focus back instead of saving.
    @State private var keepsNameFocusAfterReturn = false
    @State private var isPickingPhoto = false
    @State private var pickedItem: PhotosPickerItem?
    @State private var isTakingPhoto = false
    /// The camera's picture, held until the camera has closed.
    @State private var capturedPhoto: UIImage?
    @State private var cropRequest: AvatarCropRequest?
    @State private var isConfirmingPhotoRemoval = false
    @State private var photoMessage: ProfileError?
    @State private var isConfirmingSignOut = false
    @State private var isShowingDeletion = false

    var body: some View {
        List {
            photoAndNameSection
            signInMethodsSection
            signOutSection
            deleteSection
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .readableFormWidth(ReadableWidth.form)
        .navigationTitle(Text("Account", tableName: "Profile"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { nameEditor = ProfileNameEditor(saved: profileStore.displayName ?? "") }
        .onChange(of: profileStore.displayName) { _, name in
            if !isNameFocused { nameEditor.savedNameChanged(to: name ?? "") }
        }
        .onChange(of: isNameFocused) { _, focused in
            guard !focused else {
                // The name is aligned to the trailing edge, so a tap on the
                // row's empty middle put the caret before it, and what the
                // person typed went in front of the name (cominavi/cominavi#110).
                let focusedDraft = nameEditor.draft
                ActiveTextFieldCaret.moveToEndOfFirstResponder()
                DispatchQueue.main.async {
                    guard isNameFocused, nameEditor.draft == focusedDraft else { return }
                    ActiveTextFieldCaret.moveToEndOfFirstResponder()
                }
                return
            }
            if keepsNameFocusAfterReturn {
                // Return on a name that is too long: SwiftUI ended editing,
                // so the field takes focus straight back with the draft.
                keepsNameFocusAfterReturn = false
                isNameFocused = true
                return
            }
            // Return ends editing too, so this saves it.
            commitName()
        }
        // Back, another tab or a page that covers this one ends editing
        // without a focus change reaching the page, so leaving saves too.
        // The editor sends a name once, whichever comes first.
        .onDisappear { commitName(isLeaving: true) }
        .onChange(of: profileStore.isIdentityVerified) { _, verified in
            // Signed out or deleted elsewhere: Account no longer exists.
            if !verified, profileStore.profile == nil { dismiss() }
        }
        .photosPicker(
            isPresented: $isPickingPhoto,
            selection: $pickedItem,
            matching: .images,
            preferredItemEncoding: .current
        )
        .onChange(of: pickedItem) { _, item in
            guard let item else { return }
            pickedItem = nil
            Task { await openCrop(for: item) }
        }
        // The crop opens once the camera has closed, never in the same
        // update, and the full-size photo is encoded off the main actor.
        .fullScreenCover(isPresented: $isTakingPhoto, onDismiss: {
            guard let photo = capturedPhoto else { return }
            capturedPhoto = nil
            Task {
                let image = await Task.detached(priority: .userInitiated) {
                    photo.jpegData(compressionQuality: 0.95)
                        .flatMap { AvatarImageProcessor.downsampledImage(from: $0) }
                }.value
                guard let image else {
                    photoMessage = .photoUnreadable
                    return
                }
                cropRequest = AvatarCropRequest(image: image)
            }
        }) {
            CameraPicker { image in
                capturedPhoto = image
                isTakingPhoto = false
            }
            .ignoresSafeArea()
        }
        .fullScreenCover(item: $cropRequest) { request in
            AvatarCropScreen(
                image: request.image,
                onCancel: { cropRequest = nil },
                onChoose: { data in
                    cropRequest = nil
                    savePhoto(data)
                }
            )
        }
        .sheet(isPresented: $isShowingDeletion) {
            AccountDeletionScreen(profileStore: profileStore)
        }
        .sheet(isPresented: $isConfirmingSignOut) {
            SignOutSheet(profileStore: profileStore, catalogLibrary: catalogLibrary) {
                isConfirmingSignOut = false
                dismiss()
            }
        }
    }

    // MARK: - Photo and name

    /// The photo sits on the page background in a section of its own, so the
    /// Name row below keeps the rounded corners of its own card.
    @ViewBuilder
    private var photoAndNameSection: some View {
        Section {
            VStack(spacing: Spacing.small) {
                ZStack {
                    if isConfirmingPhotoRemoval {
                        // What people will see once the photo is removed.
                        ProfileMonogram(
                            name: profileStore.displayName ?? "",
                            seed: profileStore.profile?.id ?? "",
                            size: 88
                        )
                        .accessibilityLabel(Text("Profile photo", tableName: "Profile"))
                        .transition(.opacity)
                    } else {
                        ProfileAvatar(profileStore: profileStore, size: 88)
                            .accessibilityLabel(Text("Profile photo", tableName: "Profile"))
                            .transition(.opacity)
                    }
                    if isUploadingPhoto {
                        AvatarUploadRing(size: 88, reduceMotion: reduceMotion)
                    }
                }
                .frame(width: 96, height: 96)

                if isConfirmingPhotoRemoval {
                    InlineConfirmation(
                        title: Text("Remove your photo?", tableName: "Profile"),
                        message: Text("People in your shared plans will see your initial instead.", tableName: "Profile"),
                        cancelTitle: Text("Cancel", tableName: "Profile"),
                        actionTitle: Text("Remove Photo", tableName: "Profile"),
                        placement: .centered,
                        accessibilityIdentifier: "profile-remove-photo",
                        onCancel: { setConfirmingPhotoRemoval(false) },
                        onConfirm: {
                            setConfirmingPhotoRemoval(false)
                            removePhoto()
                        }
                    )
                    .padding(.horizontal, Spacing.large)
                    .transition(.opacity)
                } else {
                    changePhotoMenu
                        .transition(.opacity)
                }

                if let photoMessage = photoMessage ?? profileStore.rejection(for: .photo) {
                    VStack(spacing: Spacing.xSmall) {
                        Text(photoMessage.localizedDescription)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                        Button {
                            self.photoMessage = nil
                            profileStore.dismissRejection(for: .photo)
                            isPickingPhoto = true
                        } label: {
                            Text("Try Again", tableName: "Profile")
                                .font(.footnote.weight(.semibold))
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.small)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        }
        Section {
            nameRow
        } footer: {
            nameFooter
        }
    }

    /// One layout whatever the name's length: the label, then a one-line
    /// field that scrolls. At accessibility sizes the field goes under the
    /// label, still independent of the text.
    private var nameRow: some View {
        let isStacked = dynamicTypeSize.isAccessibilitySize
        let layout = isStacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.xxSmall))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Spacing.medium))
        return layout {
            Text("Name", tableName: "Profile")
                .fixedSize()
                // The field reads its own label.
                .accessibilityHidden(true)
            TextField(
                text: Binding(
                    get: { nameEditor.draft },
                    set: { text in
                        guard text != nameEditor.draft else { return }
                        keepsNameFocusAfterReturn = false
                        nameEditor.edit(text)
                        if profileStore.rejection(for: .name) != nil {
                            profileStore.dismissRejection(for: .name)
                        }
                    }
                ),
                prompt: Text(profileStore.profile?.displayName ?? "")
            ) {
                Text("Name", tableName: "Profile")
            }
            .lineLimit(1)
            .multilineTextAlignment(isStacked ? .leading : .trailing)
            .textContentType(.nickname)
            .submitLabel(.done)
            .focused($isNameFocused)
            .onSubmit {
                // Return does nothing while the name is too long. Otherwise
                // it ends editing, and losing focus saves the name.
                if nameEditor.ignoresReturn {
                    keepsNameFocusAfterReturn = true
                } else {
                    isNameFocused = false
                }
            }
            .onKeyPress(.escape) {
                nameEditor.restore(saved: profileStore.displayName ?? "")
                isNameFocused = false
                return .handled
            }
            .accessibilityIdentifier("profile-name-field")
        }
    }

    private var changePhotoMenu: some View {
        Menu {
            // Each action ends name editing first, which saves the name, so
            // the keyboard doesn't stay up over the picker or the dialog.
            Button {
                isNameFocused = false
                isPickingPhoto = true
            } label: {
                Label {
                    Text("Choose Photo", tableName: "Profile")
                } icon: {
                    Image(systemName: "photo.on.rectangle")
                }
            }
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button {
                    isNameFocused = false
                    isTakingPhoto = true
                } label: {
                    Label {
                        Text("Take Photo", tableName: "Profile")
                    } icon: {
                        Image(systemName: "camera")
                    }
                }
            }
            if hasPhoto {
                Divider()
                Button(role: .destructive) {
                    isNameFocused = false
                    setConfirmingPhotoRemoval(true)
                } label: {
                    Label {
                        Text("Remove Photo", tableName: "Profile")
                    } icon: {
                        Image(systemName: "trash")
                    }
                }
            }
        } label: {
            Text("Change Photo", tableName: "Profile")
                .font(.body.weight(.medium))
                .frame(minHeight: HitArea.minimum)
                .padding(.horizontal, Spacing.medium)
                .contentShape(.rect)
        }
        .disabled(!profileStore.isIdentityVerified)
        .accessibilityIdentifier("profile-change-photo")
    }

    /// Remove Photo asks in place of Change Photo, with the initial that
    /// people will see in place of the photo.
    private func setConfirmingPhotoRemoval(_ isConfirming: Bool) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            isConfirmingPhotoRemoval = isConfirming
        }
    }

    /// One line: the message or the hint leading, the counter trailing on
    /// the same baseline.
    private var nameFooter: some View {
        let draft = nameEditor.draft
        let length = ProfileNameRules.length(draft)
        let isTooLong = length > ProfileNameRules.maximumLength
        return HStack(alignment: .firstTextBaseline, spacing: Spacing.small) {
            nameFooterMessage(isTooLong: isTooLong)
                .frame(maxWidth: .infinity, alignment: .leading)
            if ProfileNameRules.showsCounter(draft) {
                Text(verbatim: "\(length)/\(ProfileNameRules.maximumLength)")
                    .monospacedDigit()
                    .foregroundStyle(isTooLong ? Color.red : Color.secondary)
                    .fixedSize()
                    .accessibilityLabel(Text(
                        "\(length) of \(ProfileNameRules.maximumLength) characters",
                        tableName: "Profile"
                    ))
            }
        }
    }

    @ViewBuilder
    private func nameFooterMessage(isTooLong: Bool) -> some View {
        if isTooLong {
            Text(ProfileError.nameTooLong.localizedDescription)
                .foregroundStyle(.red)
        } else if let message = nameEditor.message ?? profileStore.rejection(for: .name) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.xSmall) {
                Text(message.localizedDescription)
                    .foregroundStyle(.red)
                if message == .nameNotSaved, let rejected = profileStore.rejectedName {
                    Button {
                        Task { try? await profileStore.setDisplayName(rejected) }
                    } label: {
                        Text("Try Again", tableName: "Profile")
                            .fontWeight(.semibold)
                    }
                    .buttonStyle(.borderless)
                    .font(.footnote)
                }
            }
        } else {
            Text("Shown to people in your shared plans.", tableName: "Profile")
        }
    }

    // MARK: - Sign-in methods

    /// One sign-in method. Every row has the same shape at a given size:
    /// name and address side by side, or from xxxLarge the address under
    /// the name. `LabeledContent` stacked only the rows whose address was
    /// too long, so the rows disagreed.
    @ViewBuilder
    private func signInMethodRow(_ name: String, value: Text) -> some View {
        if dynamicTypeSize >= .xxxLarge {
            VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                Text(verbatim: name)
                value
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.small) {
                Text(verbatim: name)
                    .layoutPriority(1)
                Spacer(minLength: 0)
                value
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var signInMethodsSection: some View {
        Section {
            signInMethodRow("Circle.ms", value: circlemsValue)
            if let apple = identity("apple") {
                signInMethodRow("Apple", value: Self.isPrivateRelay(apple.email)
                    ? Text("Hidden email", tableName: "Profile")
                    : apple.email.map(SignInAddress.text) ?? Text("Linked", tableName: "Profile"))
            }
            if let google = identity("google") {
                signInMethodRow(
                    "Google",
                    value: google.email.map(SignInAddress.text) ?? Text("Linked", tableName: "Profile")
                )
            }
        } header: {
            Text("Sign-In Methods", tableName: "Profile")
        } footer: {
            Text("You can sign in with any of these.", tableName: "Profile")
        }
        // Addresses keep one line, cut in the middle, until accessibility
        // sizes, where they wrap.
        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
        .truncationMode(.middle)
    }

    private var circlemsValue: Text {
        guard let circlems = identity("circlems") else {
            return Text("Not Linked", tableName: "Profile")
        }
        return circlems.email.map(SignInAddress.text) ?? Text("Linked", tableName: "Profile")
    }

    private func identity(_ provider: String) -> CominaviProfileIdentity? {
        profileStore.profile?.identities.first { $0.provider == provider }
    }

    static func isPrivateRelay(_ email: String?) -> Bool {
        email?.lowercased().hasSuffix("@privaterelay.appleid.com") == true
    }

    // MARK: - Sign out and delete

    private var signOutSection: some View {
        Section {
            Button(role: .destructive) {
                isNameFocused = false
                isConfirmingSignOut = true
            } label: {
                Text("Sign Out", tableName: "Profile")
                    .frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("profile-sign-out")
        }
    }

    private var deleteSection: some View {
        Section {
            Button(role: .destructive) {
                isShowingDeletion = true
            } label: {
                Text("Delete Account…", tableName: "Profile")
                    .frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("profile-delete-account")
        } footer: {
            Text(
                "Deletes your ComiNavi account. Your Circle.ms account is separate and isn't affected.",
                tableName: "Profile"
            )
        }
    }

    // MARK: - Actions

    private var hasPhoto: Bool {
        switch profileStore.pendingPhotoChange?.kind {
        case .avatarUpload: true
        case .avatarDelete: false
        default: profileStore.profile?.avatarURL != nil
        }
    }

    private var isUploadingPhoto: Bool {
        profileStore.isSaving && profileStore.pendingPhotoChange?.kind == .avatarUpload
            && !profileStore.isWaitingForConnection
    }

    /// Saves the name the person typed. Once the page has closed, nothing
    /// under the field is seen any more, so a name that can't be saved is
    /// said in a toast instead. An emptied field just keeps the saved name,
    /// which it showed as its placeholder.
    private func commitName(isLeaving: Bool = false) {
        let saved = profileStore.displayName ?? ""
        guard let name = nameEditor.commit(saved: saved) else {
            if isLeaving, nameEditor.message == .nameTooLong {
                Self.showNameNotChanged(.nameTooLong)
            }
            return
        }
        AppTrack.userIntent(.profileUpdated, data: ["display_name_changed": true, "avatar_action": "unchanged"])
        Task {
            do throws(ProfileError) {
                try await profileStore.setDisplayName(name)
            } catch {
                if isLeaving {
                    Self.showNameNotChanged(error)
                } else {
                    nameEditor.show(error)
                    hapticFeedback?.play(.error)
                }
            }
        }
    }

    private static func showNameNotChanged(_ error: ProfileError) {
        AppToast.showError(
            String(localized: "Your name wasn't changed", table: "Profile"),
            subtitle: error.localizedDescription
        )
    }

    private func openCrop(for item: PhotosPickerItem) async {
        photoMessage = nil
        guard let data = try? await item.loadTransferable(type: Data.self),
              let image = await Task.detached(priority: .userInitiated, operation: {
                  AvatarImageProcessor.downsampledImage(from: data)
              }).value
        else {
            photoMessage = .photoUnreadable
            return
        }
        cropRequest = AvatarCropRequest(image: image)
    }

    private func savePhoto(_ data: Data) {
        AppTrack.userIntent(.profileUpdated, data: ["display_name_changed": false, "avatar_action": "replaced"])
        Task {
            do throws(ProfileError) {
                try await profileStore.setAvatar(data, contentType: "image/jpeg")
            } catch {
                photoMessage = error
                hapticFeedback?.play(.error)
            }
        }
    }

    private func removePhoto() {
        AppTrack.userIntent(.profileUpdated, data: ["display_name_changed": false, "avatar_action": "removed"])
        Task {
            do throws(ProfileError) {
                try await profileStore.removeAvatar()
            } catch {
                photoMessage = error
            }
        }
    }
}

struct AvatarCropRequest: Identifiable {
    let id = UUID()
    let image: UIImage
}

/// The 3 pt accent ring that runs around the avatar while its photo uploads.
private struct AvatarUploadRing: View {
    let size: CGFloat
    let reduceMotion: Bool
    @State private var isRotating = false

    var body: some View {
        Group {
            if reduceMotion {
                Circle()
                    .stroke(Color.accentColor.opacity(0.6), lineWidth: 3)
            } else {
                Circle()
                    .trim(from: 0, to: 0.3)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(isRotating ? 360 : 0))
                    .onAppear {
                        withAnimation(.linear(duration: 1).repeatForever(autoreverses: false)) {
                            isRotating = true
                        }
                    }
            }
        }
        .frame(width: size + 7, height: size + 7)
        .accessibilityHidden(true)
    }
}

/// The camera, for Take Photo. Returns nil when the person cancels.
private struct CameraPicker: UIViewControllerRepresentable {
    let onFinish: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.allowsEditing = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onFinish: (UIImage?) -> Void

        init(onFinish: @escaping (UIImage?) -> Void) {
            self.onFinish = onFinish
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            onFinish(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onFinish(nil)
        }
    }
}

@MainActor
enum ActiveTextFieldCaret {
    /// Moves `field`'s caret to `endOfDocument` via UIKit's `UITextInput` API
    /// unless an IME marked-text composition is active. Avoids SwiftUI
    /// `TextSelection(insertionPoint:)`, which on iOS 18 passes a UTF-8
    /// `String.Index` into `UITextField`'s UTF-16 bridged `NSString` and traps
    /// on non-ASCII display names (Sentry COMINAVI-1M).
    @discardableResult
    static func moveToEnd(of field: UITextField) -> Bool {
        guard field.markedTextRange == nil,
              let end = field.textRange(from: field.endOfDocument, to: field.endOfDocument)
        else { return false }
        field.selectedTextRange = end
        return true
    }

    static func moveToEndOfFirstResponder() {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                if let field = firstResponderTextField(in: window) {
                    moveToEnd(of: field)
                    return
                }
            }
        }
    }

    private static func firstResponderTextField(in root: UIView) -> UITextField? {
        if let field = root as? UITextField, field.isFirstResponder {
            return field
        }
        for subview in root.subviews {
            if let found = firstResponderTextField(in: subview) {
                return found
            }
        }
        return nil
    }
}
