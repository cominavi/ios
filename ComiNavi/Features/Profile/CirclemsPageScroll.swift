import CoreGraphics

/// Where the Circle.ms page scrolls when a tap changes what it says
/// (profile-v2 decisions 55 and 64). Positions are in the scroll content's
/// own coordinates, and an offset is the content's position at the top of
/// the screen, under the bar.
///
/// At accessibility sizes the status card fills the first screen, so Copy
/// Now, the switch and the Link button are tapped with the card's headline
/// out of sight. While a copy runs, the buttons stay under the finger and
/// Copy Now shows its spinner; when the card shows the result, the page
/// brings the card on screen, so the result appears where the person is
/// looking instead of a screen above it.
enum CirclemsPageScroll {
    /// A vertical stretch of the content: a view, or the part on screen.
    struct Span: Equatable {
        var top: CGFloat
        var bottom: CGFloat

        var height: CGFloat { bottom - top }

        func overlaps(_ other: Span) -> Bool {
            top < other.bottom && bottom > other.top
        }
    }

    enum Move: Equatable {
        /// Scroll at once by as much as the buttons moved, so they stay
        /// under the finger.
        case follow(CGFloat)
        /// Scroll, animated, to bring the status card on screen.
        case reveal(CGFloat)
    }

    /// Room left between the bar or the screen's edge and a view brought on
    /// screen.
    static let margin: CGFloat = 12

    /// Where the page scrolls when the buttons under the status card move
    /// from `old` to `new` or the card shows a new state.
    ///
    /// - Parameters:
    ///   - statusTop: The top of the status card, which is above the buttons
    ///     and does not move when the card changes height.
    ///   - showsNewResult: The card now shows a state other than a running
    ///     copy that it did not show before.
    ///   - visible: The part of the content on screen before the change.
    /// - Returns: nil when the page stays where it is: nothing moved, or the
    ///   person had scrolled away from the card and the buttons.
    static func move(
        actionsFrom old: Span,
        to new: Span,
        statusTop: CGFloat,
        showsNewResult: Bool,
        visible: Span
    ) -> Move? {
        // Neither the card nor the buttons on screen: the person is reading
        // something else, and a copy ending in the background moves nothing.
        guard Span(top: statusTop, bottom: old.bottom).overlaps(visible) else { return nil }
        let delta = new.top - old.top
        let followsActions = abs(delta) > 0.5 && old.top >= visible.top && old.top <= visible.bottom
        let top = followsActions ? visible.top + delta : visible.top
        if showsNewResult, statusTop < top {
            return .reveal(max(statusTop - margin, 0))
        }
        return followsActions ? .follow(max(top, 0)) : nil
    }

    /// The offset that brings `span` on screen by scrolling as little as it
    /// can, its top first when it is taller than the screen; nil when it is
    /// on screen already.
    static func offset(revealing span: Span, visible: Span) -> CGFloat? {
        if span.top < visible.top {
            return max(span.top - margin, 0)
        }
        if span.bottom > visible.bottom {
            return max(min(span.bottom + margin - visible.height, span.top - margin), 0)
        }
        return nil
    }
}
