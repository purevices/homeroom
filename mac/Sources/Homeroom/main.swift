import AppKit
import Darwin
import Foundation
import HomeroomCore

let arguments = CommandLine.arguments

if arguments.contains("--version") {
    print("\(AppIdentity.name) \(AppIdentity.version) (macOS)")
    exit(0)
}

if let index = arguments.firstIndex(of: "--self-test") {
    let output = index + 1 < arguments.count && !arguments[index + 1].hasPrefix("--")
        ? arguments[index + 1]
        : nil
    do {
        let result = try SelfTest.run()
        if let output {
            try result.write(toFile: output, atomically: true, encoding: .utf8)
        } else {
            print(result)
        }
        exit(0)
    } catch {
        let message = "Self-test failed: \(error)"
        if let output {
            try? message.write(toFile: output, atomically: true, encoding: .utf8)
        } else {
            FileHandle.standardError.write(Data((message + "\n").utf8))
        }
        exit(1)
    }
}

// CI only: join, wait and post in the stand-in app (Tests/FakeTeams).
if let index = arguments.firstIndex(of: "--teams-test"), index + 1 < arguments.count, let pid = Int32(arguments[index + 1]) {
    guard TeamsAutomation.trusted() else { print("No Accessibility access"); exit(3) }
    TeamsAutomation.testPID = pid
    let teams = TeamsAutomation()
    let cancel = CancelFlag()
    guard teams.join(again: true, cancel: cancel, open: { true }) else { print("Join was not pressed"); exit(1) }
    var seen: [JoinPhase] = []
    for _ in 0..<30 where seen.last != .inMeeting {
        if let phase = teams.status(), phase != seen.last { seen.append(phase) }
        Thread.sleep(forTimeInterval: 0.5)
    }
    let result = teams.post("gm po, present ñ 🙏", send: true, cancel: cancel)
    print("phases: \(seen.map(\.rawValue)), chat: \(result.rawValue)")
    exit(seen.contains(.lobby) && seen.last == .inMeeting && result == .submitted ? 0 : 1)
}

if arguments.contains("--help") {
    print("""
    \(AppIdentity.name) \(AppIdentity.version)

    Usage:
      Homeroom                 Open the dashboard and start auto-join
      Homeroom --tray          Start in the menu bar without opening the window
      Homeroom --self-test [file]  Run the headless checks and exit
      Homeroom --version       Print the version

    The manual edition opens its dashboard directly.
    """)
    exit(0)
}

if let bundleIdentifier = Bundle.main.bundleIdentifier {
    let currentPID = ProcessInfo.processInfo.processIdentifier
    let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
        .filter { $0.processIdentifier != currentPID }
    if let existing = others.first {
        if !arguments.contains("--tray") {
            existing.activate(options: [.activateAllWindows])
            DistributedNotificationCenter.default().post(
                name: AppIdentity.showDashboardNotification,
                object: nil
            )
        }
        exit(0)
    }
}

let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(AppIdentity.isManual ? .regular : .accessory)
application.run()
