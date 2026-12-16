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

if arguments.contains("--teams-diagnostic") {
    print(TeamsAutomation().diagnostic(), terminator: "")
    exit(0)
}

// Refuse to run the test against real Teams or any other desktop application.
if let index = arguments.firstIndex(of: "--teams-test") {
    guard arguments.count == index + 3, let pid = Int32(arguments[index + 1]), pid > 0,
          let fixture = NSRunningApplication(processIdentifier: pid),
          fixture.executableURL?.lastPathComponent == "FakeTeams", fixture.bundleIdentifier == nil else {
        print("Expected the standalone FakeTeams test fixture.")
        exit(2)
    }
    let scenario = arguments[index + 2]
    let teams = TeamsAutomation(testPID: pid)
    let cancel = CancelFlag()
    guard teams.readAccess() == true else { print("No Accessibility access to fixture"); exit(3) }
    let joined = teams.join(again: false, cancel: cancel, open: {
        DistributedNotificationCenter.default().post(name: .init("com.purevices.homeroom.fixture"),
            object: String(pid), userInfo: nil, deliverImmediately: true)
        return true
    }, fallback: { print(teams.diagnostic()) })
    guard case .confirmed(let initial) = joined else {
        print("Join not confirmed: \(joined)\n\(teams.diagnostic())")
        exit(1)
    }
    var seen: [JoinPhase] = [initial]
    for _ in 0..<30 where seen.last != .inMeeting {
        if let phase = teams.status(), phase != seen.last { seen.append(phase) }
        Thread.sleep(forTimeInterval: 0.4)
    }
    guard seen.last == .inMeeting, teams.verifyMeetingMedia(cancel: cancel) else {
        print("Media recheck failed: \(seen)\n\(teams.diagnostic())")
        exit(1)
    }
    let message = "gm po, present ñ 🙏"
    let result = teams.post(message, send: scenario != "draft", cancel: cancel)
    let expected: ChatResult = scenario == "draft" ? .drafted : scenario == "occupied" ? .unconfirmed : .submitted
    print("Scenario: \(scenario), phases: \(seen.map(\.rawValue)), chat: \(result.rawValue)")
    let report = teams.diagnostic()
    guard !report.contains(message), !report.contains("PRIVATE"), result == expected,
          initial == (scenario == "lobby" ? .lobby : .inMeeting) else {
        print(report)
        exit(1)
    }
    exit(0)
}

if arguments.contains("--help") {
    print("""
    \(AppIdentity.name) \(AppIdentity.version)

    Usage:
      Homeroom                 Open the dashboard and start auto-join
      Homeroom --tray          Start in the menu bar without opening the window
      Homeroom --self-test [file]  Run the headless checks and exit
      Homeroom --teams-diagnostic  Print a read-only Teams access report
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
