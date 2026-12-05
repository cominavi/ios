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

    #if DEBUG
    /// `-cominavi-notifications authorized|denied|not-determined`: what the
    /// notification settings report instead of the system's answer, so every
    /// state of Notification Settings can be shown on a simulator.
    static var notificationAuthorization: ProfileNotificationAuthorization? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.lastIndex(of: "-cominavi-notifications"),
              arguments.indices.contains(index + 1)
        else { return nil }
        switch arguments[index + 1] {
        case "authorized": return .authorized
        case "denied": return .denied
        case "not-determined": return .notDetermined
        default: return nil
        }
    }
    #endif
}
