import AppKit
import ApplicationServices
import HomeroomCore

enum ChatResult: String { case drafted, submitted, unconfirmed }
enum JoinResult: Equatable { case confirmed(JoinPhase), noAccess, unconfirmed }

final class CancelFlag {
    private let lock = NSLock()
    private var value = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func cancel() { lock.lock(); value = true; lock.unlock() }
}

/// Teams through macOS Accessibility: press Join with mic and camera off, read whether we are in the
/// lobby or the meeting, and type the attendance line. Port of host/src/teams.rs. Every call blocks,
/// so run it on one serial background queue.
final class TeamsAutomation {
    /// The test drives a stand-in app instead of Teams.
    private let testPID: pid_t?
    init(testPID: pid_t? = nil) { self.testPID = testPID }

    static let bundles = ["com.microsoft.teams2", "com.microsoft.teams"]
    private static let buttonRoles: Set<String> = [
        "AXButton", "AXCheckBox", "AXMenuButton", "AXPopUpButton", "AXRadioButton", "AXSwitch", "AXToggle"
    ]

    private struct Node {
        let element: AXUIElement
        let role: String
        let labels: [String]
        let value: AnyObject?
        let enabled: Bool
        let domID: String
        var isButton: Bool { TeamsAutomation.buttonRoles.contains(role) }
        var isOn: Bool? { (value as? NSNumber)?.boolValue }
        func matches(_ list: [String]) -> Bool { labels.contains { list.contains($0) } }
    }

    private var meeting: AXUIElement?
    private var candidate: AXUIElement?
    private var missingScans = 0
    /// Windows that were open before Join: never mistaken for the meeting.
    private var earlier: [AXUIElement] = []

    static func trusted(prompt: Bool = false) -> Bool {
        prompt ? AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary) : AXIsProcessTrusted()
    }

    // MARK: - Reading Teams

    private var running: [NSRunningApplication] {
        if let testPID { return [NSRunningApplication(processIdentifier: testPID)].compactMap { $0 } }
        return Self.bundles.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }
    }

    private func apps(prepare: Bool = true) -> [AXUIElement] {
        running.map { process in
            let app = AXUIElementCreateApplication(process.processIdentifier)
            AXUIElementSetMessagingTimeout(app, 2)
            if prepare {
                // Chromium builds its accessibility tree only when asked.
                AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
                AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            }
            return app
        }
    }

    /// A per-app grant can differ from the global flag. A missing or still-starting
    /// Teams app is inconclusive. Only a failed permission check means denied.
    func readAccess() -> Bool? {
        var denied = false
        for app in apps(prepare: false) {
            var value: CFTypeRef?
            let result = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value)
            if result == .success { return true }
            if result == .apiDisabled { denied = true }
        }
        return denied ? false : nil
    }

    private func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private func windows() -> [AXUIElement] {
        apps().flatMap { attribute($0, kAXWindowsAttribute) as? [AXUIElement] ?? [] }
    }

    private func isGone(_ element: AXUIElement) -> Bool {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &value) == .invalidUIElement
    }

    private func scan(_ root: AXUIElement, cancel: CancelFlag? = nil, diagnostic: Bool = false) -> [Node] {
        let wanted = [
            kAXRoleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, diagnostic ? kAXRoleAttribute : kAXValueAttribute,
            kAXEnabledAttribute, "AXDOMIdentifier", kAXChildrenAttribute, kAXIdentifierAttribute, kAXHelpAttribute
        ] as CFArray
        let deadline = Date().addingTimeInterval(6)
        var nodes: [Node] = []
        var queue = [root]
        var index = 0
        while index < queue.count, index < 20_000, Date() < deadline, cancel?.isCancelled != true {
            let element = queue[index]
            index += 1
            var raw: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(element, wanted, AXCopyMultipleAttributeOptions(), &raw) == .success,
                  let values = raw as? [AnyObject], values.count == 9 else { continue }
            let role = values[0] as? String ?? ""
            nodes.append(Node(
                element: element,
                role: role,
                labels: [values[1], values[2], values[3], values[8]].compactMap { $0 as? String }
                    .map(TeamsLabels.normalize).filter { !$0.isEmpty },
                value: values[3],
                enabled: values[4] as? Bool ?? true,
                domID: values[5] as? String ?? values[7] as? String ?? ""
            ))
            if role != "AXStaticText", let children = values[6] as? [AXUIElement] { queue.append(contentsOf: children) }
        }
        return nodes
    }

    private func find(_ nodes: [Node], _ list: [String], id: String? = nil) -> Node? {
        if let id, let target = nodes.first(where: { $0.isButton && $0.domID == id }) { return target }
        return nodes.first { $0.isButton && $0.matches(list) }
    }

    private func press(_ node: Node) -> Bool {
        AXUIElementPerformAction(node.element, kAXPressAction as CFString) == .success
    }

    private func classify(_ nodes: [Node]) -> JoinPhase? {
        let buttons = nodes.filter(\.isButton)
        return TeamsLabels.classify(
            labels: Set(nodes.filter { $0.role == "AXStaticText" || $0.isButton }.flatMap(\.labels)),
            actions: Set(buttons.filter { $0.enabled || $0.matches(TeamsLabels.join) }.flatMap(\.labels)),
            ids: Set(buttons.map(\.domID))
        )
    }

    /// Read-only, deliberately restricted to fixed UI vocabulary. Never save
    /// window titles, arbitrary identifiers, message values, links or screenshots.
    func diagnostic() -> String {
        var lines = [
            "Homeroom \(AppIdentity.version)",
            "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "Global Accessibility: \(Self.trusted())",
            "Teams window access: \(readAccess().map { $0 ? "allowed" : "denied" } ?? "unknown")",
            "Teams processes: \(running.count)"
        ]
        for process in running {
            let version = process.bundleURL.flatMap { Bundle(url: $0) }?
                .object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
            lines.append("Teams version: " + version.filter { $0.isNumber || $0 == "." })
        }
        let windows = apps(prepare: false).flatMap { attribute($0, kAXWindowsAttribute) as? [AXUIElement] ?? [] }
        lines.append("Windows: \(windows.count)")
        for (i, window) in windows.enumerated() {
            let nodes = scan(window, diagnostic: true)
            let controls = nodes.filter { $0.isButton || ["AXTextArea", "AXTextField"].contains($0.role) }
            lines.append("Window \(i + 1), controls: \(controls.count)")
            for node in controls {
                let labels = node.isButton ? node.labels.filter(TeamsLabels.knownLabels.contains) : []
                let id = TeamsLabels.publicID(node.domID)
                guard id != nil || !labels.isEmpty else { continue }
                lines.append(([node.role, id ?? "-", node.enabled ? "enabled" : "disabled"] + labels).joined(separator: " "))
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// A replacement call window must be new, unambiguous, and show positive evidence.
    private func replacement(_ windows: [AXUIElement], except: AXUIElement?, cancel: CancelFlag? = nil) -> (AXUIElement, JoinPhase)? {
        var result: (AXUIElement, JoinPhase)?
        for window in windows {
            if let except, CFEqual(except, window) { continue }
            if earlier.contains(where: { CFEqual($0, window) }) { continue }
            let phase = classify(scan(window, cancel: cancel))
            guard phase == .lobby || phase == .inMeeting, let phase else { continue }
            guard result == nil else { return nil }
            result = (window, phase)
        }
        return result
    }

    /// One missing window is inconclusive. A Space change or window handoff
    /// should not end the call or cause a second chat attempt.
    func status() -> JoinPhase? {
        guard let current = meeting else { return nil }
        let gone = isGone(current)
        if !gone, let phase = classify(scan(current)) {
            missingScans = 0
            return phase
        }
        if let (window, phase) = replacement(windows(), except: current) {
            meeting = window
            missingScans = 0
            return phase
        }
        missingScans += 1
        if missingScans == 2, let app = running.first, !app.isActive {
            _ = app.activate(options: [])
        }
        if missingScans >= 3 && (running.isEmpty || (gone && readAccess() == true)) { return .ended }
        return nil
    }

    // MARK: - Joining

    /// The fixture begins on a neutral page so the real baseline-window
    /// exclusion and open callbacks run exactly as they do with Teams.
    func openFixture() -> Bool {
        guard testPID != nil else { return false }
        return wait(5) {
            for window in self.windows() {
                if let start = self.find(self.scan(window), ["start homeroom test"]) {
                    return self.press(start)
                }
            }
            return nil
        } ?? false
    }

    /// The same pre-join window may remain after an ignored press. Never adopt
    /// an unrelated window that was already waiting before this link opened.
    func join(again: Bool, cancel: CancelFlag, open: () -> Bool, fallback: () -> Void) -> JoinResult {
        meeting = nil
        missingScans = 0
        if !again { candidate = nil }
        earlier = windows()
        let excluded = earlier.filter { window in
            if let candidate, CFEqual(window, candidate) { return false }
            return joinButton(scan(window, cancel: cancel)) != nil
        }
        guard !cancel.isCancelled, open() else { return .unconfirmed }

        let clock = { ProcessInfo.processInfo.systemUptime }
        var attempt = JoinConfirmation(now: clock())
        var lastPhaseWindow: AXUIElement?
        var noAccessSince: TimeInterval?
        while !cancel.isCancelled {
            let current = windows()
            if current.isEmpty && (readAccess() ?? Self.trusted()) == false {
                if noAccessSince == nil { noAccessSince = clock() }
                if clock() - (noAccessSince ?? clock()) >= 5 { return .noAccess }
            } else { noAccessSince = nil }

            var screen: Node?
            var safe = false
            var observed: JoinPhase?
            var owner: AXUIElement?
            if let target = candidate, current.contains(where: { CFEqual($0, target) }) {
                let nodes = scan(target, cancel: cancel)
                screen = joinButton(nodes)
                if screen != nil {
                    safe = mediaOff(nodes, cancel: cancel)
                } else if attempt.hasPressed {
                    observed = classify(nodes)
                    owner = target
                }
            } else if !attempt.hasPressed {
                candidate = nil
                for window in current where !excluded.contains(where: { CFEqual($0, window) }) {
                    let nodes = scan(window, cancel: cancel)
                    guard let button = joinButton(nodes) else { continue }
                    guard candidate == nil else { return .unconfirmed }
                    candidate = window
                    screen = button
                }
            }
            if attempt.hasPressed, screen == nil, observed == nil,
               let (window, phase) = replacement(current, except: candidate, cancel: cancel) {
                owner = window
                observed = phase
            }
            if let owner, let lastPhaseWindow, !CFEqual(owner, lastPhaseWindow) {
                observed = nil // require consecutive reads from a single window
            }
            lastPhaseWindow = owner
            guard !cancel.isCancelled else { break }
            switch attempt.observe(now: clock(), screen: screen != nil,
                                   safeToPress: safe && screen?.enabled == true, phase: observed) {
            case .press:
                guard let screen, press(screen) else { return .unconfirmed }
            case .confirmed(let phase):
                guard let owner else { return .unconfirmed }
                meeting = owner
                candidate = nil
                return .confirmed(phase)
            case .fallback:
                fallback()
            case .failed:
                Log.warn("Teams did not confirm joining. Use Save Teams diagnostic from the bell menu.")
                return .unconfirmed
            case .wait:
                break
            }
            Thread.sleep(forTimeInterval: 0.4)
        }
        return .unconfirmed
    }

    private func joinButton(_ nodes: [Node]) -> Node? {
        find(nodes, TeamsLabels.join, id: TeamsLabels.joinID)
    }

    /// State must be known on a fresh scan after a change. An ID alone never
    /// implies off. A disabled control or conflicting labels cannot be toggled.
    private func isOff(_ nodes: [Node], id: String, names: [String], off: [String], on: [String], cancel: CancelFlag) -> Bool {
        let byID = nodes.filter { $0.isButton && $0.domID == id }
        let choices = byID.isEmpty ? nodes.filter { $0.isButton && $0.matches(names + off + on) } : byID
        guard choices.count == 1, let toggle = choices.first, !cancel.isCancelled else { return false }
        let saysOff = toggle.matches(off)
        let saysOn = toggle.matches(on)
        guard !saysOn || !saysOff else { return false }
        if saysOff { return true }
        if !saysOn {
            guard ["AXCheckBox", "AXSwitch", "AXToggle"].contains(toggle.role),
                  let isOn = toggle.isOn else { return false }
            if !isOn { return true }
        }
        if toggle.enabled { _ = press(toggle) }
        return false
    }

    private func mediaOff(_ nodes: [Node], cancel: CancelFlag) -> Bool {
        let camera = isOff(nodes, id: TeamsLabels.cameraID, names: TeamsLabels.cameraNames,
                           off: TeamsLabels.cameraOff, on: TeamsLabels.cameraOn, cancel: cancel)
        let noAudio = nodes.contains { $0.role == "AXRadioButton" && $0.isOn == true && $0.matches(TeamsLabels.noAudio) }
        let mic = noAudio || isOff(nodes, id: TeamsLabels.micID, names: TeamsLabels.micNames,
                                   off: TeamsLabels.micOff, on: TeamsLabels.micOn, cancel: cancel)
        return camera && mic
    }

    /// Check again once when admitted. After that, leave manual changes alone.
    func verifyMeetingMedia(cancel: CancelFlag) -> Bool {
        guard let meeting else { return false }
        for _ in 0..<5 where !cancel.isCancelled {
            let nodes = scan(meeting, cancel: cancel)
            if classify(nodes) == .inMeeting, mediaOff(nodes, cancel: cancel) { return true }
            Thread.sleep(forTimeInterval: 0.5)
        }
        return false
    }

    // MARK: - Meeting chat

    /// Types one line in the meeting chat, and presses Send for auto-send. Anything already typed
    /// there is left alone.
    func post(_ message: String, send: Bool, cancel: CancelFlag) -> ChatResult {
        guard !cancel.isCancelled, TeamsLink.validChatMessage(message), status() == .inMeeting, let window = meeting else { return .unconfirmed }
        if editor(window) == nil {
            guard let button = find(scan(window, cancel: cancel), TeamsLabels.chatButtons), button.enabled, !cancel.isCancelled, press(button) else { return .unconfirmed }
        }
        guard let editor = wait(6, { self.editor(window) }), read(editor) == "", !cancel.isCancelled,
              type(message, in: editor, window: window, cancel: cancel) else { return .unconfirmed }
        // Some rich-text editors ignore simulated Unicode keys. Paste only if
        // the same focused editor stayed completely empty, never over a partial line.
        var sawContent = false
        let typed = wait(3) { () -> Bool? in
            guard !cancel.isCancelled, let text = self.read(editor) else { return false }
            if !text.isEmpty { sawContent = true }
            return text == message ? true : nil
        }
        if typed != true {
            guard !sawContent, typed == nil,
                  paste(message, in: editor, window: window, cancel: cancel) else { return .unconfirmed }
        }
        guard !cancel.isCancelled, read(editor) == message else { return .unconfirmed }
        guard send else { return .drafted }
        guard let button = wait(4, { () -> Node? in
            let nodes = self.scan(window, cancel: cancel)
            let buttons = nodes.filter { $0.isButton && $0.enabled && $0.matches(TeamsLabels.send) }
            guard buttons.count == 1, self.classify(nodes) == .inMeeting else { return nil }
            return buttons.first
        }), read(editor) == message, !cancel.isCancelled, press(button) else { return .unconfirmed }
        return wait(5, { self.read(editor) == "" ? true : nil }) == nil ? .unconfirmed : .submitted
    }

    /// Restore a plain-text clipboard if it is still ours. Do not touch
    /// multi-item, confidential, file, image or rich-format pasteboards.
    private func paste(_ message: String, in editor: AXUIElement, window: AXUIElement, cancel: CancelFlag) -> Bool {
        var pid: pid_t = 0
        let ready = {
            !cancel.isCancelled && self.read(editor) == "" &&
                self.attribute(editor, kAXFocusedAttribute) as? Bool == true
        }
        guard AXUIElementGetPid(window, &pid) == .success, ready(),
              classify(scan(window, cancel: cancel)) == .inMeeting else { return false }
        let board = NSPasteboard.general
        let oldCount = board.changeCount
        let items = board.pasteboardItems ?? []
        guard items.isEmpty || (items.count == 1 && items[0].types == [.string]) else { return false }
        let saved = items.first?.string(forType: .string)
        guard (items.isEmpty || saved != nil), ready(), board.changeCount == oldCount else { return false }
        board.clearContents()
        let written = board.setString(message, forType: .string)
        let ours = board.changeCount
        defer {
            if board.changeCount == ours {
                board.clearContents()
                if let saved { board.setString(saved, forType: .string) }
            }
        }
        guard written, ready(), board.changeCount == ours,
              let down = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: false) else { return false }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.postToPid(pid)
        up.postToPid(pid)
        return wait(3, { self.read(editor) == message ? true : nil }) == true
    }

    private func wait<T>(_ seconds: TimeInterval, _ probe: () -> T?) -> T? {
        let deadline = Date().addingTimeInterval(seconds)
        repeat {
            if let found = probe() { return found }
            Thread.sleep(forTimeInterval: 0.2)
        } while Date() < deadline
        return nil
    }

    private func editor(_ window: AXUIElement) -> AXUIElement? {
        let boxes = scan(window).filter { ["AXTextArea", "AXTextField"].contains($0.role) && $0.enabled }
        let identified = boxes.filter { $0.domID.hasPrefix("new-message-") }
        let candidates = identified.isEmpty ? boxes.filter { $0.matches(TeamsLabels.compose) } : identified
        return candidates.count == 1 ? candidates.first?.element : nil
    }

    private func read(_ editor: AXUIElement) -> String? {
        guard let text = attribute(editor, kAXValueAttribute) as? String else { return nil }
        return text.trimmingCharacters(in: CharacterSet(charactersIn: "\r\n\u{200b}\u{fffc}"))
    }

    private func type(_ message: String, in editor: AXUIElement, window: AXUIElement, cancel: CancelFlag) -> Bool {
        var pid: pid_t = 0
        guard AXUIElementGetPid(window, &pid) == .success else { return false }
        NSRunningApplication(processIdentifier: pid)?.activate(options: [])
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        let focused = { self.attribute(editor, kAXFocusedAttribute) as? Bool == true }
        guard wait(3, { () -> Bool? in
            guard !cancel.isCancelled else { return false }
            if focused() { return true }
            AXUIElementSetAttributeValue(editor, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            return nil
        }) == true, read(editor) == "" else { return false }
        for character in message {
            // Keys go to Teams only, and stop if the box loses focus.
            guard !cancel.isCancelled, focused() else { return false }
            let units = Array(String(character).utf16)
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down) else { return false }
                event.flags = []
                event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                event.postToPid(pid)
            }
            Thread.sleep(forTimeInterval: 0.015)
        }
        return true
    }
}
