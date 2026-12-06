import SwiftUI

/// The "Vector Map (Preview)" switch for acceptance testing of the vector
/// base map (cominavi/cominavi#85). Profile shows it only where
/// `VectorBaseMapSwitch.isChangeable`: in Debug and Staging builds, and in a
/// TestFlight build that TestFlight installed. An App Store install never
/// shows it, even though it runs the same binary.
struct VectorMapPreviewSection: View {
    @AppStorage(VectorBaseMapSwitch.requestKey) private var isRequested = VectorBaseMapSwitch.isEnabled

    var body: some View {
        Section {
            Toggle(isOn: $isRequested) {
                ProfileRowLabel(
                    Text("Vector Map (Preview)", tableName: "Profile"),
                    systemImage: "map"
                )
            }
            .accessibilityIdentifier("profile-vector-map-preview")
        } header: {
            Text("Test Build", tableName: "Profile")
        } footer: {
            Text(
                "Draws the venue from ComiNavi's own map. Takes effect after you close ComiNavi in the App Switcher and open it again.",
                tableName: "Profile"
            )
        }
    }

    /// Whether Profile shows the section. A TestFlight install learns its
    /// channel from StoreKit once per launch, so on the first launch after
    /// an install the answer arrives after Profile appears.
    static func isShown() async -> Bool {
        if AppEnvironment.current.build == .testFlight {
            await AppDistribution.resolve()
        }
        return VectorBaseMapSwitch.isChangeable
    }
}
