import Foundation

/// Whether this binary contains the Profile "Test Build" section and what it
/// turns on: the vector map preview and the event layer preview
/// (`VectorBaseMapSwitch`, `EventLayerComiket`).
///
/// StoreKit cannot keep these tools from App Review: App Review installs the
/// build in the sandbox, which StoreKit reports as TestFlight. So the tools
/// are compiled in only where the build asks for them, with the Swift
/// condition `COMINAVI_TEST_BUILD_TOOLS`. The internal TestFlight lane
/// (`fastlane ios beta`) sets it; every build that may go to App Review
/// leaves it out (`docs/testflight.md`). Debug and Staging builds have the
/// tools whatever the condition.
enum TestBuildTools {
    #if COMINAVI_TEST_BUILD_TOOLS
    static let isCompiledIn = true
    #else
    static let isCompiledIn = false
    #endif
}
