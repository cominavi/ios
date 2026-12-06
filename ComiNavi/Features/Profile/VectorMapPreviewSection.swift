import SwiftUI

/// The "Vector Map (Preview)" and "Event Layer: Comiket 109" switches for
/// acceptance testing of the vector base map (cominavi/cominavi#85, #86).
/// Profile shows them only where `VectorBaseMapSwitch.isChangeable`: in Debug and Staging builds, and in a
/// TestFlight build that TestFlight installed. An App Store install never
/// shows it, even though it runs the same binary.
struct VectorMapPreviewSection: View {
    @AppStorage(VectorBaseMapSwitch.requestKey) private var isRequested = VectorBaseMapSwitch.isEnabled
    @AppStorage(EventLayerComiket.defaultsKey) private var eventLayerComiket = 0

    /// Draws the preview Comiket's event layer over the open catalog.
    private var drawsPreviewEventLayer: Binding<Bool> {
        Binding {
            eventLayerComiket == EventLayerComiket.previewComiket
        } set: { isOn in
            eventLayerComiket = isOn ? EventLayerComiket.previewComiket : 0
        }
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
            Toggle(isOn: drawsPreviewEventLayer) {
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
                "Vector Map draws the venue from ComiNavi's own map. Event Layer draws that Comiket's entrances, queues and routes on the vector map of any catalog. Changes take effect after you close ComiNavi in the App Switcher and open it again.",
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
