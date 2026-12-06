//
//  DownloadProgressView.swift
//  ComiNavi
//
//  Created by Galvin Gao on 10/2/24.
//

import SwiftUI

/// A focused full-screen state: one bottom-anchored block of a small glyph,
/// the message and its actions, read top to bottom as a unit, as in
/// `ContentUnavailableView`. The scroll view keeps the layout usable at large
/// Dynamic Type sizes without giving short content an arbitrary vertical center.
/// The background is the plain system background: nothing is drawn behind
/// the text, so the title and subtitle keep their full contrast.
struct FocusedActionSurface<Content: View>: View {
    let symbolName: String
    let tint: Color
    @ViewBuilder private let content: () -> Content

    init(
        symbolName: String,
        tint: Color = .accentColor,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.symbolName = symbolName
        self.tint = tint
        self.content = content
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    LucideIcon(symbolName, size: IconSize.hero)
                        .foregroundStyle(tint)
                        .accessibilityHidden(true)
                        .padding(.bottom, Spacing.large)

                    content()
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                // Fill the visible height, so the block sits at the bottom.
                .frame(
                    maxWidth: .infinity,
                    minHeight: max(0, geometry.size.height - Spacing.xxxLarge * 2),
                    alignment: .bottomLeading
                )
                .readableWidth(ReadableWidth.form)
                .padding(.horizontal, Spacing.screenGutter)
                .padding(.vertical, Spacing.xxxLarge)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Secondary actions take the grey fill that shows on this plain
        // background in light mode too.
        .environment(\.actionButtonBackdrop, .plain)
        .background {
            Color(uiColor: .systemBackground)
                .ignoresSafeArea()
        }
    }
}

/// The full-width action of a focused state. It uses the design-system
/// action buttons. A primary destructive action uses the `destructive` style
/// (red text on a pale red fill). A custom tint (red for a destructive action,
/// secondary for cancel) colors the title of a secondary button, or fills a
/// primary one with the system prominent style.
struct FocusedActionButton<Label: View>: View {
    enum Emphasis {
        case primary
        case secondary
    }

    let role: ButtonRole?
    let emphasis: Emphasis
    let tint: Color?
    let action: () -> Void
    @ViewBuilder private let label: () -> Label

    init(
        role: ButtonRole? = nil,
        emphasis: Emphasis = .primary,
        tint: Color? = nil,
        action: @escaping () -> Void,
        @ViewBuilder label: @escaping () -> Label
    ) {
        self.role = role
        self.emphasis = emphasis
        self.tint = tint
        self.action = action
        self.label = label
    }

    var body: some View {
        switch (emphasis, tint) {
        case (.primary, _) where role == .destructive:
            Button(role: role, action: action, label: label)
                .buttonStyle(ActionButtonStyle(role: .destructive, size: .large))
        case (.primary, .none):
            Button(role: role, action: action, label: label)
                .buttonStyle(ActionButtonStyle(role: .primary, size: .large))
        case (.primary, .some(let tint)):
            // A tinted primary action, such as a red destructive button. The
            // system prominent style draws white text on the tint.
            Button(role: role, action: action) {
                label()
                    .font(.largeControl)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .buttonBorderShape(.roundedRectangle(radius: Radius.control))
            .tint(tint)
        case (.secondary, let tint):
            Button(role: role, action: action) {
                if let tint {
                    label().foregroundStyle(tint)
                } else {
                    label()
                }
            }
            .buttonStyle(ActionButtonStyle(role: .secondary, size: .large))
        }
    }
}

/// A shared shell for catalog discovery, download, and initialization.
struct CatalogStatusSurface<Content: View>: View {
    let symbolName: String
    let eyebrow: String
    let title: String
    let subtitle: String
    @ViewBuilder private let content: () -> Content

    init(
        symbolName: String,
        eyebrow: String,
        title: String,
        subtitle: String,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.symbolName = symbolName
        self.eyebrow = eyebrow
        self.title = title
        self.subtitle = subtitle
        self.content = content
    }

    var body: some View {
        FocusedActionSurface(symbolName: symbolName) {
            Text(eyebrow)
                .font(.rowTitle)
                .foregroundStyle(Color.accentColor)

            PhraseText(title)
                .font(.focusedSurfaceTitle)
                .foregroundStyle(.primary)
                .wrapsFully()
                .padding(.top, Spacing.small)

            Text(subtitle)
                .font(.body)
                .foregroundStyle(.secondary)
                .wrapsFully()
                .padding(.top, Spacing.medium)

            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, Spacing.xxxLarge)
        }
        // Scrolling stays on: at accessibility sizes the progress rows are
        // taller than the screen. FocusedActionSurface stops short content
        // from bouncing.
        .accessibilityIdentifier("catalog-status-surface")
    }
}

struct CatalogActivityIndicator: View {
    private let accessibilityLabel: Text

    /// Literal labels resolve through the string catalog, so call sites can
    /// pass an English source string directly.
    init(accessibilityLabel: LocalizedStringResource) {
        self.accessibilityLabel = Text(accessibilityLabel)
    }

    /// Already-localized runtime text, such as a status message.
    @_disfavoredOverload
    init(accessibilityLabel: String) {
        self.accessibilityLabel = Text(verbatim: accessibilityLabel)
    }

    var body: some View {
        ProgressView()
            .controlSize(.large)
            .tint(Color.accentColor)
            // A row at least 44 pt tall, and as wide as the spinner, which
            // grows with Dynamic Type to about 90 pt. A fixed 44 × 44 frame
            // centered the grown spinner over the screen's leading edge;
            // now it starts at the text's gutter at every size.
            .frame(minHeight: 44)
            .accessibilityLabel(accessibilityLabel)
    }
}

struct CatalogErrorSurface<Actions: View>: View {
    let symbolName: String
    let title: String
    let message: String
    let advice: String
    @ViewBuilder private let actions: () -> Actions

    init(
        symbolName: String,
        title: String,
        message: String,
        advice: String,
        @ViewBuilder actions: @escaping () -> Actions
    ) {
        self.symbolName = symbolName
        self.title = title
        self.message = message
        self.advice = advice
        self.actions = actions
    }

    var body: some View {
        FocusedActionSurface(symbolName: symbolName, tint: .red) {
            PhraseText(title)
                .font(.focusedSurfaceTitle)
                .foregroundStyle(.primary)
                .wrapsFully()

            // What went wrong, then what to do.
            Text(message)
                .font(.body)
                .foregroundStyle(.secondary)
                .wrapsFully()
                .padding(.top, Spacing.medium)

            if Self.showsAdvice(advice, after: message) {
                Text(advice)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .wrapsFully()
                    .padding(.top, Spacing.small)
            }

            VStack(alignment: .leading, spacing: Spacing.medium) {
                actions()
            }
            .padding(.top, Spacing.xxxLarge)
        }
        .accessibilityIdentifier("catalog-error-surface")
    }

    /// A reason that already says the advice ("… Please try again.") does
    /// not repeat it on the next line.
    static func showsAdvice(_ advice: String, after message: String) -> Bool {
        !advice.isEmpty && !message.contains(advice)
    }
}

struct DownloadProgressView: View {
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    var progresses: Readiness.Progresses

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxLarge) {
            VStack(alignment: .leading, spacing: Spacing.large) {
                Text(
                    progresses.fractionCompleted,
                    format: .percent.precision(.fractionLength(1))
                )
                    .font(.focusedSurfaceTitle)
                    .monospacedDigit()
                    .foregroundStyle(Color.accentColor)
                    .singleLineToken()

                CapsuleProgressBar(segments: [
                    .init(fraction: progresses.fractionCompleted, color: .accentColor),
                ])
                    .animation(
                        accessibilityReduceMotion ? nil : .easeOut(duration: 0.22),
                        value: progresses.fractionCompleted
                    )

                DownloadTransferMetricsView(progresses: progresses)
            }

            VStack(alignment: .leading, spacing: Spacing.large) {
                ForEach(progresses, id: \.type) { progress in
                    DatabaseProgressRow(progress: progress)

                    if progress.type != progresses.last?.type {
                        Divider()
                    }
                }
            }
        }
    }

}

private struct DatabaseProgressRow: View {
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    let progress: Readiness.Progress

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.small) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.small) {
                LucideLabel(verbatim: progress.type.localizedName, icon: iconName)
                    .font(.control)
                    .foregroundStyle(.primary)
                    .layoutPriority(1)

                Spacer(minLength: Spacing.small)

                if isComplete {
                    LucideIcon("checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .accessibilityLabel(Text("Complete"))
                } else {
                    Text(
                        progress.fractionCompleted,
                        format: .percent.precision(.fractionLength(1))
                    )
                        .font(.meta)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .singleLineToken()
                }
            }

            ProgressView(value: progress.fractionCompleted, total: 1)
                .progressViewStyle(.linear)
                .tint(isComplete ? .green : Color.accentColor.opacity(0.75))
                .animation(
                    accessibilityReduceMotion ? nil : .easeOut(duration: 0.22),
                    value: progress.fractionCompleted
                )
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(
            isComplete
                ? Text("Complete")
                : Text(
                    progress.fractionCompleted,
                    format: .percent.precision(.fractionLength(1))
                )
        )
    }

    private var isComplete: Bool {
        progress.totalBytes > 0 && progress.completedBytes >= progress.totalBytes
    }

    private var iconName: String {
        switch progress.type {
        case .main:
            "map"
        case .image:
            "photo.stack"
        }
    }
}

#Preview {
    CatalogStatusSurface(
        symbolName: "arrow.down.circle.fill",
        eyebrow: "C108",
        title: String(localized: "Downloading\ncatalog"),
        subtitle: String(localized: "Downloading the catalog, this may take a while…")
    ) {
        DownloadProgressView(progresses: [
            .init(
                type: .main,
                totalBytes: 4_880_130,
                completedBytes: 2_600_000,
                bytesPerSecond: 840_000
            ),
            .init(
                type: .image,
                totalBytes: 341_840_565,
                completedBytes: 94_000_000,
                bytesPerSecond: 7_650_000
            )
        ])
    }
}
