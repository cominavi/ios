#if DEBUG
import Foundation
import UIKit

/// Avatar pictures of the scenario world, served for the avatar URLs that
/// profiles and members carry. Seeded pictures are soft colored discs with
/// the member's initial, rendered on the device, so no image asset ships.
final class ScenarioAvatarStore: CominaviAvatarLoading, @unchecked Sendable {
    private let lock = NSLock()
    private let members: [ScenarioMember]
    private var pictures: [String: Data] = [:]
    private var rendered = false

    init(members: [ScenarioMember]) {
        self.members = members
    }

    /// Renders every seeded picture. Later lookups only read memory.
    func renderAll() {
        lock.withLock { renderIfNeeded() }
    }

    func loadAvatarData(from url: URL) async throws -> Data {
        let data = lock.withLock { () -> Data? in
            renderIfNeeded()
            return pictures[url.path]
        }
        guard let data else { throw URLError(.fileDoesNotExist) }
        return data
    }

    func setPicture(_ data: Data?, for url: URL) {
        lock.withLock {
            renderIfNeeded()
            pictures[url.path] = data
        }
    }

    private func renderIfNeeded() {
        guard !rendered else { return }
        rendered = true
        for member in members {
            guard let url = member.avatarURL else { continue }
            pictures[url.path] = Self.render(member)
        }
    }

    /// A 256 px square: a soft two-tone fill with the initial in a deeper
    /// shade of the same hue. Avatar views clip it to a circle.
    static func render(_ member: ScenarioMember, pixels: CGFloat = 256) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = CGSize(width: pixels, height: pixels)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let hue = CGFloat(member.hue)
            let top = UIColor(hue: hue, saturation: 0.28, brightness: 0.98, alpha: 1)
            let bottom = UIColor(hue: hue, saturation: 0.42, brightness: 0.90, alpha: 1)
            let colors = [top.cgColor, bottom.cgColor] as CFArray
            if let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: colors,
                locations: [0, 1]
            ) {
                context.cgContext.drawLinearGradient(
                    gradient,
                    start: .zero,
                    end: CGPoint(x: 0, y: pixels),
                    options: []
                )
            }
            let initial = String(member.displayName.prefix(1)).uppercased()
            let font = UIFont.systemFont(ofSize: pixels * 0.46, weight: .semibold)
            let rounded = font.fontDescriptor.withDesign(.rounded)
                .map { UIFont(descriptor: $0, size: font.pointSize) } ?? font
            let attributes: [NSAttributedString.Key: Any] = [
                .font: rounded,
                .foregroundColor: UIColor(hue: hue, saturation: 0.70, brightness: 0.52, alpha: 1),
            ]
            let text = NSAttributedString(string: initial, attributes: attributes)
            let bounds = text.boundingRect(
                with: size,
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                context: nil
            )
            text.draw(at: CGPoint(
                x: (pixels - bounds.width) / 2,
                y: (pixels - bounds.height) / 2
            ))
        }
        return image.pngData() ?? Data()
    }
}
#endif
