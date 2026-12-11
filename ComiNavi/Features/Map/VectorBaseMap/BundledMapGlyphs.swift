import Foundation
import MapLibre

/// Serves the glyph ranges that the venue labels need from the app bundle,
/// so hall names, block letters and hall codes draw on a cold start without
/// a network. Every other glyph request still goes to the Americana glyph
/// server.
///
/// The files are the Americana font stack (`osm-americana/fontstack66`, CC0),
/// built from Noto Sans (SIL Open Font License 1.1; the notice is
/// `MapGlyphs/NOTO_SANS_LICENSE.txt` and the Licenses screen). They hold
/// Basic Latin and Latin-1 (`0-255`), general punctuation such as the en
/// dash (`8192-8447`), arrows (`8448-8703`), CJK punctuation (`12288-12543`)
/// and full-width forms (`65280-65535`). Kana and kanji do not need them:
/// MapLibre draws CJK with the device's font.
///
/// Each range also comes as the `-LocalCJK` stack (`LocalCJKBaseline`),
/// which only this bundle has. A `-LocalCJK` range that the bundle lacks is
/// asked for in the Americana stack instead: a range that fails to load
/// takes every label of its tile with it.
///
/// MapLibre asks from its own threads; the object never changes after
/// `init`.
final class BundledMapGlyphs: NSObject, MLNOfflineStorageDelegate, @unchecked Sendable {
    static let shared = BundledMapGlyphs()
    static let glyphHost = "font.americanamap.org"
    static let resourceSubdirectory = "MapGlyphs"

    /// `Americana-Bold.0-255` → its file. Xcode may copy the folder or its
    /// files to the bundle root, so both are read.
    private let files: [String: URL]

    init(bundle: Bundle = .main) {
        let urls =
            (bundle.urls(forResourcesWithExtension: "pbf", subdirectory: Self.resourceSubdirectory) ?? [])
            + (bundle.urls(forResourcesWithExtension: "pbf", subdirectory: nil) ?? [])
        var files: [String: URL] = [:]
        for url in urls where files[url.deletingPathExtension().lastPathComponent] == nil {
            files[url.deletingPathExtension().lastPathComponent] = url
        }
        self.files = files
    }

    var bundledRanges: [String] { files.keys.sorted() }

    /// Sends glyph requests through `shared`. Call before the first map
    /// view loads its style.
    @MainActor
    static func install() {
        if MLNOfflineStorage.shared.delegate !== shared {
            MLNOfflineStorage.shared.delegate = shared
        }
    }

    /// The bundled file for a glyph URL such as
    /// `https://font.americanamap.org/Americana-Bold/0-255.pbf`, or nil.
    func bundledURL(forGlyphURL url: URL) -> URL? {
        guard url.host == Self.glyphHost else { return nil }
        let components = url.pathComponents.filter { $0 != "/" }
        guard components.count == 2, components[1].hasSuffix(".pbf") else { return nil }
        let fontStack = components[0]
        let range = String(components[1].dropLast(".pbf".count))
        return files["\(fontStack).\(range)"]
    }

    func offlineStorage(
        _ storage: MLNOfflineStorage,
        urlForResourceOf kind: MLNResourceKind,
        with url: URL
    ) -> URL {
        guard kind == .glyphs else { return url }
        if let file = bundledURL(forGlyphURL: url) { return file }
        guard let americana = Self.americanaURL(forLocalCJKGlyphURL: url) else { return url }
        return bundledURL(forGlyphURL: americana) ?? americana
    }

    /// `https://font.americanamap.org/Americana-Bold/12288-12543.pbf` for
    /// the same range of `Americana-Bold-LocalCJK`, or nil for another URL.
    static func americanaURL(forLocalCJKGlyphURL url: URL) -> URL? {
        guard url.host == glyphHost else { return nil }
        let components = url.pathComponents.filter { $0 != "/" }
        guard components.count == 2, components[0].hasSuffix(LocalCJKBaseline.fontStackSuffix) else { return nil }
        let stack = String(components[0].dropLast(LocalCJKBaseline.fontStackSuffix.count))
        var result = URLComponents(url: url, resolvingAgainstBaseURL: false)
        result?.percentEncodedPath = "/\(stack)/\(components[1])"
        return result?.url
    }
}
