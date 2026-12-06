import SwiftUI

/// The "Vector Map (Preview)" switch and the "Event Layer: Comiket 109" day for
/// acceptance testing of the vector base map (cominavi/cominavi#85, #86).
/// Profile shows them only where `VectorBaseMapSwitch.isChangeable`: in Debug and Staging builds, and in a
/// TestFlight build with the test build tools (`TestBuildTools`) that
/// TestFlight installed. An App Store install never shows it, and a build
/// for App Review does not contain the tools at all.
struct VectorMapPreviewSection: View {
    @AppStorage(VectorBaseMapSwitch.requestKey) private var isRequested = VectorBaseMapSwitch.isEnabled
    /// The day of `EventLayerComiket.previewComiket` to draw, 0 for none.
    @AppStorage(EventLayerComiket.previewRequestKey) private var eventLayerDay = Self.appliedEventLayerDay

    /// What launch applied, for an install that has no request yet (a
    /// Debug launch argument, or the previous build's switch).
    private static var appliedEventLayerDay: Int {
        let defaults = UserDefaults.standard
        guard defaults.integer(forKey: EventLayerComiket.defaultsKey) == EventLayerComiket.previewComiket else {
            return 0
        }
        return max(defaults.integer(forKey: EventLayerComiket.dayDefaultsKey), 0)
    }

    var body: some View {
        Section {
            Toggle(isOn: $isRequested) {
                ProfileRowLabel(
                    Text("Vector Map (Preview)", tableName: "Profile"),
                    systemImage: "map"
                )
            }
            .accessibilityIdentifier("profile-vector-map-preview")
            Picker(selection: $eventLayerDay) {
                Text("Off", tableName: "Profile").tag(0)
                ForEach(1...3, id: \.self) { day in
                    Text("Day \(day)", tableName: "Profile").tag(day)
                }
            } label: {
                ProfileRowLabel(
                    Text("Event Layer: Comiket \(EventLayerComiket.previewComiket)", tableName: "Profile"),
                    systemImage: "figure.walk"
                )
            }
            .accessibilityIdentifier("profile-event-layer-preview")
        } header: {
            Text("Test Build", tableName: "Profile")
        } footer: {
            Text(
                "Vector Map draws the venue from ComiNavi's own map. Event Layer draws that Comiket's entrances, queues and routes for the chosen day on the vector map of any catalog. Changes take effect after you close ComiNavi in the App Switcher and open it again.",
                tableName: "Profile"
            )
        }
    }

    /// Whether Profile shows the section. A TestFlight install learns its
    /// channel from StoreKit once per launch, so on the first launch after
    /// an install the answer arrives after Profile appears.
    static func isShown() async -> Bool {
        if AppEnvironment.current.build == .testFlight {
            guard TestBuildTools.isCompiledIn else { return false }
            await AppDistribution.resolve()
        }
        return VectorBaseMapSwitch.isChangeable
    }
}
