import SwiftUI

/// The "Event Layer · Comiket 109" day for testers (cominavi/cominavi#86):
/// the C109 entrances, queues and routes over any catalog's vector map,
/// such as the C104 demo, for a tester without the C109 catalog.
/// Profile shows it only where `TestBuildTools.isAvailable`: in Debug and
/// Staging builds, and in a TestFlight build with the test build tools that
/// TestFlight installed. An App Store install never shows it, and a build
/// for App Review does not contain the tools at all.
struct TestBuildSection: View {
    /// The day of `EventLayerComiket.previewComiket` to draw, 0 for none.
    @AppStorage(EventLayerComiket.previewRequestKey) private var eventLayerDay = Self.appliedEventLayerDay

    /// What launch applied, for an install that has no request yet (a
    /// Debug launch argument, or the previous build's choice).
    private static var appliedEventLayerDay: Int {
        let defaults = UserDefaults.standard
        guard defaults.integer(forKey: EventLayerComiket.defaultsKey) == EventLayerComiket.previewComiket else {
            return 0
        }
        return max(defaults.integer(forKey: EventLayerComiket.dayDefaultsKey), 0)
    }

    var body: some View {
        Section {
            Picker(selection: Binding(
                get: { eventLayerDay },
                set: { day in
                    eventLayerDay = day
                    // At once, not at the next launch (owner feedback
                    // 2026-12-18, W7.12+W8.1).
                    EventLayerPreview.shared.choose(day: day)
                }
            )) {
                Text("Off", tableName: "Profile").tag(0)
                ForEach(1...3, id: \.self) { day in
                    Text("Day \(day)", tableName: "Profile").tag(day)
                }
            } label: {
                // A short title, so the chosen day stays on the title's
                // line; the Comiket goes under it.
                ProfileRowLabel(
                    Text("Event Layer", tableName: "Profile"),
                    systemImage: "figure.walk",
                    subtitle: Text("Comiket \(EventLayerComiket.previewComiket)", tableName: "Profile")
                )
            }
            .accessibilityIdentifier("profile-event-layer-preview")
        } header: {
            Text("Test Build", tableName: "Profile")
        } footer: {
            Text(
                "Draws the entrances, queues and routes of Comiket \(EventLayerComiket.previewComiket) for the chosen day on the map of the open catalog.",
                tableName: "Profile"
            )
        }
    }

    /// Whether the section has anything to change for the open catalog.
    /// Over the preview Comiket's own catalog it draws that layer already,
    /// and the catalog's day picker chooses the day, so the row would do
    /// nothing (owner feedback 2026-12-18, W7.12+W8.1).
    static func isUseful(catalogComiket: Int?) -> Bool {
        catalogComiket != EventLayerComiket.previewComiket
    }

    /// Whether Profile shows the section. A TestFlight install learns its
    /// channel from StoreKit once per launch, so on the first launch after
    /// an install the answer arrives after Profile appears.
    static func isShown() async -> Bool {
        if AppEnvironment.current.build == .testFlight {
            guard TestBuildTools.isCompiledIn else { return false }
            await AppDistribution.resolve()
        }
        return TestBuildTools.isAvailable
    }
}
