//
//  ScenarioLaunch.swift
//  ComiNavi
//

import Foundation

/// What a Debug scenario (`-cominavi-scenario <name>`, see `AppScenario` and
/// docs/agent-debugging.md) changes in shared code. Release builds have no
/// scenarios, so every answer there is the plain launch-argument answer.
enum ScenarioLaunch {
    /// True while a Debug scenario is active.
    static var isActive: Bool {
        #if DEBUG
        AppScenario.current != nil
        #else
        false
        #endif
    }

    /// `-cominavi-demo-data`, which every scenario implies.
    static var usesDemoData: Bool {
        isActive || ProcessInfo.processInfo.arguments.contains("-cominavi-demo-data")
    }

    /// `-cominavi-ui-testing-hide-debugger`, which every scenario implies.
    static var hidesDebugger: Bool {
        isActive
            || ProcessInfo.processInfo.arguments.contains("-cominavi-ui-testing-hide-debugger")
    }
}
