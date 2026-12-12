import SwiftUI

/// "New Map (Beta)": the user's choice of the vector venue map
/// (`VectorBaseMapSwitch`). Profile shows it in every build, App Store
/// included: a choice of map, not a test tool (App Review Guideline 2.2).
/// The choice takes effect the next time ComiNavi opens.
struct VectorMapSettingSection: View {
    @AppStorage(VectorBaseMapSwitch.requestKey) private var isRequested = VectorBaseMapSwitch.isEnabled

    var body: some View {
        Section {
            Toggle(isOn: $isRequested) {
                ProfileRowLabel(Text("New Map (Beta)", tableName: "Profile"), systemImage: "map")
            }
            .accessibilityIdentifier("profile-vector-map")
        } header: {
            Text("Map", tableName: "Profile")
        } footer: {
            Text(
                "Shows the venue floor by floor with ComiNavi's own map. Events that the new map does not cover yet keep the current map. Changes take effect after you close ComiNavi in the App Switcher and open it again.",
                tableName: "Profile"
            )
        }
    }
}
