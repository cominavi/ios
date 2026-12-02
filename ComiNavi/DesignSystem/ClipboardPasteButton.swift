import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The app's one system paste control: a `UIPasteControl` with the shared
/// tint and shape, at least 44 pt tall.
///
/// SwiftUI's `PasteButton` sizes itself to about 34 pt and ignores both
/// `.controlSize` and `.frame`, so it stayed under the 44 pt hit area. This
/// view hosts the same system control and gives it the minimum height, so
/// every paste control in the app has one size. Use it instead of a bare
/// `PasteButton`.
///
/// `ClipboardPasteButton(accessibilityIdentifier: "…") { strings in … }`
struct ClipboardPasteButton: UIViewRepresentable {
    var accessibilityIdentifier: String?
    let onPaste: ([String]) -> Void

    init(accessibilityIdentifier: String? = nil, onPaste: @escaping ([String]) -> Void) {
        self.accessibilityIdentifier = accessibilityIdentifier
        self.onPaste = onPaste
    }

    func makeCoordinator() -> PasteTarget {
        PasteTarget()
    }

    func makeUIView(context: Context) -> UIPasteControl {
        var configuration = UIPasteControl.Configuration()
        configuration.displayMode = .iconAndLabel
        configuration.cornerStyle = .fixed
        configuration.cornerRadius = Radius.control
        // The control draws a white title on its tint. See
        // `Color.whiteTitleTint`.
        configuration.baseBackgroundColor = UIColor(Color.whiteTitleTint)
        configuration.baseForegroundColor = .white
        let control = UIPasteControl(configuration: configuration)
        control.target = context.coordinator
        control.setContentHuggingPriority(.required, for: .horizontal)
        return control
    }

    func updateUIView(_ control: UIPasteControl, context: Context) {
        context.coordinator.onPaste = onPaste
        control.accessibilityIdentifier = accessibilityIdentifier
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        uiView control: UIPasteControl,
        context: Context
    ) -> CGSize? {
        let natural = control.intrinsicContentSize
        return CGSize(
            width: natural.width,
            height: max(natural.height, HitArea.minimum)
        )
    }

    /// Receives the paste from the control and hands the strings to SwiftUI.
    final class PasteTarget: UIResponder {
        var onPaste: ([String]) -> Void = { _ in }

        override init() {
            super.init()
            pasteConfiguration = UIPasteConfiguration(forAccepting: NSString.self)
        }

        override func paste(itemProviders: [NSItemProvider]) {
            let providers = itemProviders.filter { $0.canLoadObject(ofClass: NSString.self) }
            guard !providers.isEmpty else { return }
            let onPaste = onPaste
            Task { @MainActor in
                var strings: [String] = []
                for provider in providers {
                    if let string = await Self.loadString(from: provider) {
                        strings.append(string)
                    }
                }
                guard !strings.isEmpty else { return }
                onPaste(strings)
            }
        }

        private static func loadString(from provider: NSItemProvider) async -> String? {
            await withCheckedContinuation { continuation in
                _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                    continuation.resume(returning: object as? String)
                }
            }
        }
    }
}
