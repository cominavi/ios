import SwiftUI

/// One limit for every saved image, split across the three image caches in
/// fixed proportions (artwork lists 2, circle artwork 1, profile photos 1).
enum ImageStorageLimit: Int, CaseIterable, Identifiable {
    case megabytes256 = 256
    case megabytes512 = 512
    case gigabyte1 = 1024
    case gigabytes2 = 2048

    var id: Int { rawValue }

    var bytes: Int64 { Int64(rawValue) * 1_024 * 1_024 }

    var categoryLimits: [RemoteImageCacheCategory: RemoteImageCacheLimit] {
        let quarter = rawValue / 4
        return [
            .shinagaki: RemoteImageCacheLimit(rawValue: quarter * 2) ?? .megabytes512,
            .circleArtwork: RemoteImageCacheLimit(rawValue: quarter) ?? .megabytes256,
            .profileImages: RemoteImageCacheLimit(rawValue: quarter) ?? .megabytes256,
        ]
    }

    /// The option closest to the caches' current limits, which may have been
    /// set one by one in an earlier version.
    static func closest(to limits: [RemoteImageCacheCategory: RemoteImageCacheLimit]) -> Self {
        let total = limits.values.reduce(0) { $0 + $1.rawValue }
        return allCases.min { abs($0.rawValue - total) < abs($1.rawValue - total) } ?? .gigabyte1
    }
}

struct StoredCatalog: Identifiable, Equatable {
    let eventNumber: Int
    let directory: URL
    let bytes: Int64
    var id: Int { eventNumber }
}

@MainActor
@Observable
final class StorageModel {
    private(set) var catalogs: [StoredCatalog] = []
    private(set) var imageBytes: Int64 = 0
    private(set) var otherBytes: Int64 = 0
    private(set) var isLoaded = false
    private(set) var imageLimit = ImageStorageLimit.closest(
        to: Dictionary(uniqueKeysWithValues: RemoteImageCacheCategory.allCases.map {
            ($0, RemoteImagePipeline.configuredLimit(for: $0))
        })
    )

    static var catalogsDirectory: URL {
        DirectoryManager.shared.environmentApplicationSupportDirectory
            .appendingPathComponent("CominaviCatalogs/events", isDirectory: true)
    }

    var catalogBytes: Int64 { catalogs.reduce(0) { $0 + $1.bytes } }
    var totalBytes: Int64 { catalogBytes + imageBytes + otherBytes }

    func load() async {
        let catalogsDirectory = Self.catalogsDirectory
        let supportDirectory = DirectoryManager.shared.environmentApplicationSupportDirectory
        let cachesDirectory = DirectoryManager.shared.environmentCachesDirectory
        let measured = await Task.detached(priority: .utility) {
            let catalogs = Self.catalogDirectories(in: catalogsDirectory).map { eventNumber, url in
                StoredCatalog(eventNumber: eventNumber, directory: url, bytes: Self.size(of: url))
            }
            let support = Self.size(of: supportDirectory)
            let caches = Self.size(of: cachesDirectory)
            return (catalogs, support + caches)
        }.value
        let statistics = (try? await RemoteImagePipeline.allStatistics()) ?? []
        let images = statistics.reduce(Int64(0)) { $0 + Int64($1.diskBytes) }
        catalogs = measured.0.sorted { $0.eventNumber > $1.eventNumber }
        imageBytes = images
        otherBytes = max(measured.1 - catalogBytes - images, 0)
        isLoaded = true
    }

    func removeCatalog(_ catalog: StoredCatalog) async {
        let directory = catalog.directory
        await Task.detached(priority: .utility) {
            try? FileManager.default.removeItem(at: directory)
        }.value
        await load()
    }

    func setImageLimit(_ limit: ImageStorageLimit) async {
        imageLimit = limit
        for (category, categoryLimit) in limit.categoryLimits {
            await RemoteImagePipeline.setLimit(categoryLimit, for: category)
        }
        await load()
    }

    func clearImages() async {
        await RemoteImagePipeline.clearAll()
        await load()
    }

    nonisolated private static func catalogDirectories(in directory: URL) -> [(Int, URL)] {
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        return contents.compactMap { url in
            let name = url.lastPathComponent
            guard name.hasPrefix("c"), let number = Int(name.dropFirst()) else { return nil }
            return (number, url)
        }
    }

    nonisolated private static func size(of directory: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey],
            options: []
        ) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .isRegularFileKey])
            guard values?.isRegularFile == true else { continue }
            total += Int64(values?.totalFileAllocatedSize ?? 0)
        }
        return total
    }
}

/// Storage: what ComiNavi keeps on this iPhone and how to free it.
struct StorageScreen: View {
    let catalogLibrary: CatalogLibrary
    @State private var model = StorageModel()
    @State private var removingCatalog: StoredCatalog?
    @State private var confirmsClearImages = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var openEventNumber: Int? {
        catalogLibrary.mode == .cominavi ? catalogLibrary.dataSource?.loadedComiketNumber : nil
    }

    var body: some View {
        List {
            summarySection
            catalogsSection
            imagesSection
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .readableFormWidth(ReadableWidth.form)
        .navigationTitle(Text("Storage", tableName: "Profile"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
    }

    private func setRemovingCatalog(_ catalog: StoredCatalog?) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { removingCatalog = catalog }
    }

    private func setConfirmsClearImages(_ confirms: Bool) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { confirmsClearImages = confirms }
    }

    private var summarySection: some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.small) {
                Text(model.totalBytes.formatted(.byteCount(style: .file, spellsOutZero: false)))
                    .font(.title3.bold())
                    .monospacedDigit()
                let currentSegments = segments
                StorageBar(parts: currentSegments.map { ($0.bytes, $0.color) })
                    .frame(height: 10)
                // Each word has its segment's colour beside it, as in the
                // iPhone Storage page, so no part is told apart by colour alone.
                StorageLegend(
                    catalogs: (currentSegments[0].label, currentSegments[0].color),
                    images: (currentSegments[1].label, currentSegments[1].color),
                    other: (currentSegments[2].label, currentSegments[2].color)
                )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .redacted(reason: model.isLoaded ? [] : .placeholder)
            .padding(.vertical, Spacing.xSmall)
            .accessibilityElement(children: .combine)
        }
    }

    private var segments: [(label: String, bytes: Int64, color: Color)] {
        let catalogs = String(
            localized: "Catalogs \(model.catalogBytes.formatted(.byteCount(style: .file, spellsOutZero: false)))",
            table: "Profile"
        )
        let images = String(
            localized: "Images \(model.imageBytes.formatted(.byteCount(style: .file, spellsOutZero: false)))",
            table: "Profile"
        )
        let other = String(
            localized: "Other \(model.otherBytes.formatted(.byteCount(style: .file, spellsOutZero: false)))",
            table: "Profile"
        )
        return [
            (catalogs, model.catalogBytes, Color.accentColor),
            (images, model.imageBytes, Color.orange),
            (other, model.otherBytes, Color.secondary.opacity(0.5)),
        ]
    }

    @ViewBuilder
    private var catalogsSection: some View {
        Section {
            if model.isLoaded, model.catalogs.isEmpty {
                Text("No downloaded catalogs", tableName: "Profile")
                    .foregroundStyle(.secondary)
            }
            ForEach(model.catalogs) { catalog in
                let isOpen = catalog.eventNumber == openEventNumber
                let catalogName = "C\(catalog.eventNumber)"
                let size = catalog.bytes.formatted(.byteCount(style: .file, spellsOutZero: false))
                // The swipe's Delete asks in the row it came from.
                if removingCatalog?.id == catalog.id {
                    InlineConfirmation(
                        title: Text("Remove the \(catalogName) catalog?", tableName: "Profile"),
                        message: Text("This frees \(size). You can download it again.", tableName: "Profile"),
                        cancelTitle: Text("Cancel", tableName: "Profile"),
                        actionTitle: Text("Remove Catalog", tableName: "Profile"),
                        accessibilityIdentifier: "storage-remove-catalog",
                        onCancel: { setRemovingCatalog(nil) },
                        onConfirm: {
                            setRemovingCatalog(nil)
                            Task { await model.removeCatalog(catalog) }
                        }
                    )
                    .padding(.vertical, Spacing.xSmall)
                    .deleteDisabled(true)
                } else {
                    LabeledContent {
                        Text(size)
                            .monospacedDigit()
                    } label: {
                        Text(CatalogEvent(id: catalog.eventNumber, number: catalog.eventNumber).displayName)
                        if isOpen {
                            Text("In use", tableName: "Profile")
                        }
                    }
                    .deleteDisabled(isOpen)
                }
            }
            .onDelete { offsets in
                setRemovingCatalog(offsets.first.map { model.catalogs[$0] })
            }
        } header: {
            Text("Catalogs", tableName: "Profile")
        } footer: {
            if openEventNumber != nil {
                Text("The open catalog can't be removed. Open another Comiket first.", tableName: "Profile")
            }
        }
    }

    private var imagesSection: some View {
        Section {
            LabeledContent {
                Text(model.imageBytes.formatted(.byteCount(style: .file, spellsOutZero: false)))
                    .monospacedDigit()
            } label: {
                Text("Saved images", tableName: "Profile")
            }
            Picker(selection: Binding(
                get: { model.imageLimit },
                set: { limit in Task { await model.setImageLimit(limit) } }
            )) {
                ForEach(ImageStorageLimit.allCases) { limit in
                    Text(limit.bytes.formatted(.byteCount(style: .memory))).tag(limit)
                }
            } label: {
                Text("Keep up to", tableName: "Profile")
            }
            .pickerStyle(.menu)
            if confirmsClearImages {
                let size = model.imageBytes.formatted(.byteCount(style: .file, spellsOutZero: false))
                InlineConfirmation(
                    title: Text("Clear saved images?", tableName: "Profile"),
                    message: Text("This frees \(size). Showing them again needs a connection.", tableName: "Profile"),
                    cancelTitle: Text("Cancel", tableName: "Profile"),
                    actionTitle: Text("Clear Images", tableName: "Profile"),
                    accessibilityIdentifier: "storage-clear-images",
                    onCancel: { setConfirmsClearImages(false) },
                    onConfirm: {
                        setConfirmsClearImages(false)
                        Task { await model.clearImages() }
                    }
                )
                .padding(.vertical, Spacing.xSmall)
            } else {
                Button(role: .destructive) {
                    setConfirmsClearImages(true)
                } label: {
                    Text("Clear Images", tableName: "Profile")
                }
                .disabled(model.imageBytes == 0)
                .accessibilityIdentifier("storage-clear-images")
            }
        } header: {
            Text("Images", tableName: "Profile")
        } footer: {
            Text("Images download again when you need them.", tableName: "Profile")
        }
    }
}

private struct StorageBar: View {
    let parts: [(Int64, Color)]

    var body: some View {
        let total = max(parts.reduce(Int64(0)) { $0 + $1.0 }, 1)
        GeometryReader { proxy in
            HStack(spacing: 2) {
                ForEach(parts.indices, id: \.self) { index in
                    let part = parts[index]
                    if part.0 > 0 {
                        Rectangle()
                            .fill(part.1)
                            .frame(width: max(proxy.size.width * CGFloat(part.0) / CGFloat(total) - 2, 2))
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .background(Color(uiColor: .tertiarySystemFill))
        .clipShape(.capsule)
        .accessibilityHidden(true)
    }
}

/// The Storage bar's key: a dot in each segment's colour before its words,
/// on one line when they fit and one per line when they don't.
private struct StorageLegend: View {
    let catalogs: (String, Color)
    let images: (String, Color)
    let other: (String, Color)
    @ScaledMetric(relativeTo: .footnote) private var dotSize: CGFloat = 8

    var body: some View {
        // Avoid ForEach inside ViewThatFits: SwiftUI can evaluate
        // ForEachState.item off the main actor during layout, tripping
        // Swift 6's @MainActor assertion (COMINAVI-17).
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.medium) {
                entries
            }
            VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                entries
            }
        }
    }

    @ViewBuilder
    private var entries: some View {
        entry(catalogs)
        entry(images)
        entry(other)
    }

    private func entry(_ item: (String, Color)) -> some View {
        HStack(spacing: Spacing.xSmall) {
            Circle()
                .fill(item.1)
                .frame(width: dotSize, height: dotSize)
                .accessibilityHidden(true)
            Text(item.0)
                .lineLimit(1)
                .fixedSize()
        }
    }
}
