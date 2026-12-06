import Foundation

/// The credits the vector base map needs wherever the app shows it
/// (`Tools/MapData/basemap/README.md`): OpenStreetMap (ODbL 1.0) for building
/// footprints and the Yagura Bridge, and GSI for geometry traced on, or
/// fitted to, its aerial photo. GSI's terms ask for this exact Japanese
/// wording, so it is not localized.
enum VectorVenueAttribution {
    static let gsiCredit = "国土地理院の地理院タイル（全国最新写真（シームレス））を加工して作成"
    static let gsiURL = "https://maps.gsi.go.jp/development/ichiran.html"
    static let accessibilityName = "GSI"
}
