import Foundation

/// The filter of a venue style layer for a level, an event day and a local
/// time. A port of `venue_filter` in `Tools/MapPreview/make_styles.py`; the
/// tests compare the two on the committed styles.
///
/// Each venue layer's `metadata` holds `cominavi:filter` (its class filter),
/// `cominavi:level` (`"on"`: features on the level; `"off"`: the faint
/// outline and name of a hall on another level) and `cominavi:day` (`true` on
/// event layers, which also take the day and the time window).
/// `cominavi:partition` divides the movable partitions: `"open"` takes those
/// the Comiket opens (`TableRegistration.openPartitions`), `"closed"` the rest.
enum VenueStyleFilter {
    static let levels = [1, 2, 4]
    static let defaultLevel = 1

    /// `day` nil draws every day (outside the event); `time` `"HH:MM"` draws
    /// only features whose `from`/`until` window holds it.
    static func filter(
        metadata: [String: Any],
        level: Int,
        day: Int? = nil,
        time: String? = nil,
        openPartitions: Set<String> = []
    ) -> [Any] {
        let onLevel: [Any] = ["in", level, ["get", "levels"]]
        var parts: [Any] = ["all", metadata["cominavi:filter"] ?? true]
        let levelMode = metadata["cominavi:level"] as? String ?? "on"
        parts.append(levelMode == "on" ? onLevel : ["!", onLevel])
        if metadata["cominavi:day"] as? Bool == true {
            if let day {
                parts.append(["in", day, ["get", "days"]])
            }
            if let time {
                parts.append(["any", ["!", ["has", "from"]], ["<=", ["get", "from"], time]])
                parts.append(["any", ["!", ["has", "until"]], [">", ["get", "until"], time]])
            }
        }
        if let side = metadata["cominavi:partition"] as? String {
            let isOpen: [Any] = ["in", ["get", "id"], ["literal", openPartitions.sorted()]]
            parts.append(side == "open" ? isOpen : ["!", isOpen])
            // One line where the shown level has a partition in the same place.
            if levelMode == "off" {
                parts.append(["!", ["in", level, ["get", "coveredOn"]] as [Any]])
            }
        }
        return parts
    }
}
