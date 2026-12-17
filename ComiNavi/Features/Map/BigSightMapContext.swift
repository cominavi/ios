import CoreGraphics
import Foundation

enum BigSightMapContextCatalog {
    /// Permanent campus and nearby-station amenities. Coordinates are from the
    /// OpenStreetMap snapshot captured 2026-07-22 and cross-checked against the
    /// current Tokyo Big Sight facility/shop directory.
    ///
    /// The set is fixed and curated (cominavi/cominavi#74): what attendees use
    /// on the day. Around the venue only ATMs, convenience stores, and
    /// restrooms stay. Parking, the cruise terminal, pharmacies, and other
    /// distant places are left out on purpose. The map draws the facilities
    /// from the base map; the campus uses these to frame its overview.
    static let permanentFacilities: [BigSightFacilityLocation] = [
        facility("conference-tower", "Conference Tower", .conferenceTower, 35.6297628, 139.7939817),
        facility(
            "general-information", "General Information", .information, 35.6301962, 139.7946672),
        facility(
            "north-concourse-restroom", "North Concourse Restroom", .restroom, 35.6311241,
            139.7935820),
        facility(
            "entrance-hall-restroom", "Entrance Hall Restroom", .restroom, 35.6307891, 139.7937983),
        facility(
            "conference-tower-restroom", "Conference Tower Restroom", .restroom, 35.6300751,
            139.7931608),
        facility(
            "entrance-plaza-restroom", "Entrance Plaza Restroom", .restroom, 35.6299510,
            139.7936510),
        facility(
            "west-atrium-restroom", "West Atrium Restroom", .restroom, 35.6291640, 139.7947830),
        facility(
            "south-concourse-restroom", "South Concourse Restroom", .restroom, 35.6279200,
            139.7950350),
        facility(
            "meeting-plaza-restroom", "Meeting Plaza Restroom", .restroom, 35.6284100, 139.7955550),
        facility(
            "east7-restroom", "East Hall 7 Restroom", .restroom, 35.6333350, 139.7990800),
        facility(
            "east8-restroom", "East Hall 8 Restroom", .restroom, 35.6338250, 139.7997250),
        facility(
            "kokusai-station-restroom", "Kokusai-tenjijo Station Restroom", .restroom, 35.6334851,
            139.7914391),
        facility(
            "ariake-corridor-restroom", "Ariake Corridor Restroom", .restroom, 35.6318525,
            139.7926836),
        facility(
            "entrance-plaza-smoking-area", "Entrance Plaza Smoking Area", .smokingArea, 35.6302819,
            139.7942352),
        facility(
            "conference-tower-smoking-area", "Conference Tower Smoking Area", .smokingArea,
            35.6291328,
            139.7939653),
        facility("bus-terminal", "Tokyo Big Sight Bus Terminal", .bus, 35.6303156, 139.7931589),
        facility(
            "taxi-stand", "Tokyo Big Sight Taxi Stand", .taxi, 35.6304789, 139.7936554),
        facility(
            "tokyo-big-sight-station", "Tokyo Big Sight Station", .train, 35.6301970, 139.7913701),
        facility(
            "kokusai-tenjijo-station", "Kokusai-tenjijo Station · Rinkai Line", .train, 35.6344374,
            139.7917555),

        facility(
            "lawson-kokusai-station", "Lawson · Kokusai-tenjijo Station", .convenienceStore,
            35.6340671,
            139.7912456),
        facility(
            "seven-eleven-kokusai-station", "7-Eleven · Kokusai-tenjijo Station", .convenienceStore,
            35.6346199, 139.7922610),
        facility(
            "daily-yamazaki-ariake", "Daily Yamazaki · Ariake", .convenienceStore, 35.6326970,
            139.7927166),
        facility(
            "familymart-ariake-frontier", "FamilyMart · Ariake Frontier", .convenienceStore,
            35.6318354,
            139.7916974),
        facility(
            "seven-eleven-tft", "7-Eleven · TFT", .convenienceStore, 35.6313923, 139.7904562),
        facility(
            "lawson-ariake-central", "Lawson · Ariake Central Tower", .convenienceStore, 35.6320021,
            139.7940015),
        facility(
            "ministop-tft", "Ministop · TFT", .convenienceStore, 35.6306063, 139.7902689),
        facility(
            "lawson-big-sight", "Lawson · Entrance Hall", .convenienceStore, 35.6302740,
            139.7952500),
        facility(
            "familymart-galleria", "FamilyMart · Galleria", .convenienceStore, 35.6313741,
            139.7966759),
        facility(
            "familymart-entrance", "FamilyMart · Conference Tower", .convenienceStore, 35.6295837,
            139.7933403),
        facility(
            "lawson-south", "Lawson · South Hall", .convenienceStore, 35.6275388, 139.7949276),
        facility(
            "food-east-galleria", "East Galleria Food & Restaurants", .food, 35.6316000,
            139.7972600),
        facility(
            "food-entrance-conference", "Entrance Hall Cafes & Food", .food, 35.6298500,
            139.7944000),
        facility(
            "food-west-cafe", "West Hall Cafe", .food, 35.6289000, 139.7950000),
        facility(
            "food-south-square", "South Hall Food Square", .food, 35.6276000, 139.7952000),

        facility(
            "big-sight-atm", "Tokyo Big Sight ATM", .atm, 35.6299400, 139.7947300),
        facility(
            "seven-bank-kokusai", "Seven Bank ATM · Station", .atm, 35.6341411, 139.7913592),
        facility(
            "japan-post-atm-tft", "Japan Post ATM · TFT", .atm, 35.6308028, 139.7900793),
        facility(
            "mizuho-atm-tft", "Mizuho ATM · TFT", .atm, 35.6308357, 139.7902681),
        facility(
            "seven-bank-atm-tft", "Seven Bank ATM · TFT", .atm, 35.6310453, 139.7906876),
    ]

    private static func facility(
        _ id: String,
        _ name: String.LocalizationValue,
        _ kind: BigSightFacilityLocation.Kind,
        _ latitude: Double,
        _ longitude: Double
    ) -> BigSightFacilityLocation {
        BigSightFacilityLocation(
            id: id,
            name: String(localized: name),
            kind: kind,
            coordinate: GeographicCoordinate(latitude: latitude, longitude: longitude)
        )
    }

}
