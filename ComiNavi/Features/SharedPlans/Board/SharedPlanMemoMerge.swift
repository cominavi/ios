import Foundation

/// One replacement in a circle's note, in Unicode scalars, as the memo
/// splice operation counts them.
struct SharedPlanMemoSplice: Equatable, Sendable {
    let index: Int
    let deleteCount: Int
    let text: String
}

/// Saving a note merges against the text it was read from (design §9.8):
/// your change from that base is moved through what friends changed since,
/// so their concurrent text survives. Diffing the draft against the current
/// text instead would delete whatever they wrote in the meantime.
enum SharedPlanMemoMerge {
    /// Above this many changed scalars on the friends' side the merge treats
    /// their whole changed middle as one replacement instead of diffing it.
    static let detailedDiffLimit = 8_000

    /// The single splice that turns `old` into `new`: the common prefix and
    /// suffix stay, the middle is replaced. Nil when they are equal.
    static func splice(from old: String, to new: String) -> SharedPlanMemoSplice? {
        let a = Array(old.unicodeScalars)
        let b = Array(new.unicodeScalars)
        guard a != b else { return nil }
        let (prefix, suffix) = commonEnds(a, b)
        return SharedPlanMemoSplice(
            index: prefix,
            deleteCount: a.count - prefix - suffix,
            text: string(b[prefix..<(b.count - suffix)])
        )
    }

    /// Your splice from `base` to `draft`, moved onto `current`.
    ///
    /// Your change keeps its place among the characters friends left alone.
    /// It never deletes their text: what they inserted inside the range you
    /// replaced stays, right after your text, and characters they already
    /// deleted are not deleted twice. Text you add where they also added goes
    /// after theirs.
    static func rebase(
        base: String,
        draft: String,
        current: String
    ) -> SharedPlanMemoSplice? {
        guard let mine = splice(from: base, to: draft) else { return nil }
        let baseScalars = Array(base.unicodeScalars)
        let currentScalars = Array(current.unicodeScalars)
        let map = BoundaryMap(base: baseScalars, current: currentScalars)

        let start = map.afterInsertions[mine.index]
        let end = mine.deleteCount == 0
            ? start
            : max(start, map.beforeInsertions[mine.index + mine.deleteCount])
        var text = String.UnicodeScalarView()
        text.append(contentsOf: mine.text.unicodeScalars)
        for position in start..<end where map.inserted.contains(position) {
            text.append(currentScalars[position])
        }
        guard Array(text) != Array(currentScalars[start..<end]) else { return nil }
        return SharedPlanMemoSplice(index: start, deleteCount: end - start, text: String(text))
    }

    /// Where each boundary between base characters lies in the current text.
    private struct BoundaryMap {
        /// Positions in the current text that friends inserted.
        let inserted: Set<Int>
        /// For base boundary i, the current position before and after any
        /// text inserted at that boundary.
        let beforeInsertions: [Int]
        let afterInsertions: [Int]

        init(base: [Unicode.Scalar], current: [Unicode.Scalar]) {
            let (prefix, suffix) = SharedPlanMemoMerge.commonEnds(base, current)
            let oldMiddle = Array(base[prefix..<(base.count - suffix)])
            let newMiddle = Array(current[prefix..<(current.count - suffix)])
            var removed = Set<Int>()
            var inserted = Set<Int>()
            if oldMiddle.count + newMiddle.count <= SharedPlanMemoMerge.detailedDiffLimit {
                for change in newMiddle.difference(from: oldMiddle) {
                    switch change {
                    case let .remove(offset, _, _): removed.insert(prefix + offset)
                    case let .insert(offset, _, _): inserted.insert(prefix + offset)
                    }
                }
            } else {
                removed = Set(prefix..<(base.count - suffix))
                inserted = Set(prefix..<(current.count - suffix))
            }

            var before = [Int](repeating: 0, count: base.count + 1)
            var after = before
            var position = 0
            for boundary in 0...base.count {
                before[boundary] = position
                while position < current.count, inserted.contains(position) {
                    position += 1
                }
                after[boundary] = position
                if boundary < base.count, !removed.contains(boundary) {
                    position += 1
                }
            }
            self.inserted = inserted
            beforeInsertions = before
            afterInsertions = after
        }
    }

    fileprivate static func commonEnds(
        _ a: [Unicode.Scalar],
        _ b: [Unicode.Scalar]
    ) -> (prefix: Int, suffix: Int) {
        var prefix = 0
        while prefix < a.count, prefix < b.count, a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < a.count - prefix, suffix < b.count - prefix,
              a[a.count - 1 - suffix] == b[b.count - 1 - suffix]
        {
            suffix += 1
        }
        return (prefix, suffix)
    }

    private static func string(_ scalars: ArraySlice<Unicode.Scalar>) -> String {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        return String(view)
    }
}
