import SwiftUI
import UIKit

/// A person's photo, loaded with the signed-in session and kept in the
/// profile image cache.
///
/// The cache key is the URL plus `revision`. The service gives every photo
/// of a person the same URL, so callers pass a value that changes when the
/// photo changes; for the signed-in person that is the profile's
/// `avatarVersion`. While a new version loads, the previous picture of the
/// same URL stays on screen.
struct AuthenticatedProfileAvatar: View {
    let url: URL?
    let size: CGFloat
    let revision: Int?
    /// When set, a person without a photo shows this initial on a colour
    /// derived from `monogramSeed`, instead of the empty-person glyph.
    let monogramName: String?
    let monogramSeed: String?
    /// True where the words next to the picture already name the person,
    /// such as the Profile tab: the picture then has no label of its own.
    let isDecorative: Bool
    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?
    @State private var imageURL: URL?

    init(
        url: URL?,
        size: CGFloat,
        revision: Int? = nil,
        monogramName: String? = nil,
        monogramSeed: String? = nil,
        isDecorative: Bool = false
    ) {
        self.url = url
        self.size = size
        self.revision = revision
        self.monogramName = monogramName
        self.monogramSeed = monogramSeed
        self.isDecorative = isDecorative
    }

    var body: some View {
        Group {
            if let image, imageURL == url {
                if isDecorative {
                    Image(uiImage: image)
                        .renderingMode(.original)
                } else {
                    Image(uiImage: image)
                        .renderingMode(.original)
                        .accessibilityLabel(Text("Profile picture"))
                }
            } else if let monogramName {
                ProfileMonogram(name: monogramName, seed: monogramSeed ?? monogramName, size: size)
            } else {
                Self.placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
        .task(id: loadID) {
            guard let url else {
                image = nil
                imageURL = nil
                return
            }
            let cacheKey = RemoteImagePipeline.authenticatedCacheKey(for: url, revision: revision)
            let data: Data
            if let cached = await RemoteImagePipeline.cachedImageData(
                forKey: cacheKey,
                category: .profileImages
            ) {
                data = cached
            } else if let downloaded = try? await AppData.avatarLoader.loadAvatarData(from: url) {
                data = downloaded
                await RemoteImagePipeline.storeImageData(
                    downloaded,
                    forKey: cacheKey,
                    category: .profileImages
                )
            } else {
                return
            }
            guard !Task.isCancelled else { return }
            image = AvatarImageProcessor.circularImage(
                from: data,
                pointSize: size,
                displayScale: displayScale
            )
            imageURL = url
        }
    }

    /// The empty avatar. It fills the fixed frame exactly instead of
    /// scaling with Dynamic Type like `LucideIcon`, which would grow the
    /// glyph past the circular clip at large text sizes. It is decorative:
    /// the header text next to it already says that no picture is set.
    static var placeholder: some View {
        Image(decorative: LucideIcon.assetName(for: "circle-user"))
            .resizable()
            .renderingMode(.template)
            .scaledToFit()
            .foregroundStyle(.secondary)
    }

    private var loadID: String {
        "\(url?.relativeString ?? "")#\(revision.map(String.init) ?? "")#\(size)x\(displayScale)"
    }
}

/// The initial of a name on a soft colour that stays the same for a person.
struct ProfileMonogram: View {
    let name: String
    let seed: String
    let size: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let hue = ProfileMonogram.hue(for: seed)
        ZStack {
            Circle().fill(Color(
                hue: hue,
                saturation: colorScheme == .dark ? 0.45 : 0.30,
                brightness: colorScheme == .dark ? 0.45 : 0.96
            ))
            Text(Self.initial(of: name))
                .font(.system(size: size * 0.44, weight: .semibold, design: .rounded))
                .foregroundStyle(Color(
                    hue: hue,
                    saturation: colorScheme == .dark ? 0.25 : 0.75,
                    brightness: colorScheme == .dark ? 0.98 : 0.45
                ))
                .minimumScaleFactor(0.5)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    static func initial(of name: String) -> String {
        guard let first = name.trimmingCharacters(in: .whitespacesAndNewlines).first else {
            return ""
        }
        return String(first).uppercased()
    }

    /// A hue from 0 to 1, the same for the same seed on every launch.
    static func hue(for seed: String) -> Double {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in seed.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return Double(hash % 360) / 360
    }
}

/// The signed-in person's photo as the Profile pages show it: a photo that
/// is still uploading shows at once, and a removed photo turns into the
/// monogram before the service answers.
struct ProfileAvatar: View {
    /// What the picture is drawn from, read from the store or held.
    struct Snapshot: Equatable {
        var profile: CominaviUserProfile?
        var pendingPhotoChange: PendingProfileChange?
        var displayName: String?

        @MainActor
        init(_ profileStore: CominaviProfileStore) {
            profile = profileStore.profile
            pendingPhotoChange = profileStore.pendingPhotoChange
            displayName = profileStore.displayName
        }
    }

    let profileStore: CominaviProfileStore
    let size: CGFloat
    /// When set, the picture is drawn from these values and not from the
    /// store, so it stays as it was while the store changes under it; Sign
    /// Out holds it while its sheet slides away after the session ends.
    var held: Snapshot?
    @Environment(\.displayScale) private var displayScale
    /// The photo picked on this device, kept after the upload is
    /// acknowledged so the picture does not flash while the cache loads.
    @State private var localImage: UIImage?
    @State private var localRequestID: UUID?
    @State private var localAvatarVersion: Int?

    var body: some View {
        let source = held ?? Snapshot(profileStore)
        let profile = source.profile
        let pending = source.pendingPhotoChange
        Group {
            if pending?.kind == .avatarUpload, let localImage, localRequestID == pending?.requestID {
                local(localImage)
            } else if pending?.kind == .avatarDelete || (pending == nil && profile?.avatarURL == nil) {
                ProfileMonogram(
                    name: source.displayName ?? "",
                    seed: profile?.id ?? "",
                    size: size
                )
            } else if pending == nil, let localImage, localAvatarVersion != nil,
                      localAvatarVersion == profile?.avatarVersion
            {
                local(localImage)
            } else {
                AuthenticatedProfileAvatar(
                    url: profile?.avatarURL,
                    size: size,
                    revision: profile?.avatarVersion ?? profile?.revision,
                    monogramName: source.displayName ?? "",
                    monogramSeed: profile?.id
                )
            }
        }
        .frame(width: size, height: size)
        .task(id: pending?.requestID) {
            guard let pending, pending.kind == .avatarUpload, let data = pending.avatarData,
                  pending.requestID != localRequestID
            else { return }
            localImage = AvatarImageProcessor.circularImage(
                from: data,
                pointSize: size,
                displayScale: displayScale
            )
            localRequestID = pending.requestID
            localAvatarVersion = nil
        }
        .onChange(of: profileStore.pendingPhotoChange?.requestID) { old, new in
            // The upload this device made was acknowledged: its picture is
            // the photo of the new avatar version.
            guard held == nil, old != nil, new == nil, old == localRequestID,
                  profileStore.rejection(for: .photo) == nil
            else { return }
            localAvatarVersion = profileStore.profile?.avatarURL == nil
                ? nil
                : profileStore.profile?.avatarVersion
        }
    }

    private func local(_ image: UIImage) -> some View {
        Image(uiImage: image)
            .renderingMode(.original)
            .resizable()
            .scaledToFill()
            .frame(width: size, height: size)
            .clipShape(.circle)
            .accessibilityLabel(Text("Profile picture"))
    }
}
