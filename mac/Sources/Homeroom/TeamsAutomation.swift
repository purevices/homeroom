import AppKit
import ApplicationServices
import HomeroomCore

enum ChatResult: String { case drafted, submitted, unconfirmed }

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
    static var testPID: pid_t?
    private static let bundles = ["com.microsoft.teams2", "com.microsoft.teams"]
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
    /// Windows that were open before Join: never mistaken for the meeting.
    private var earlier: [AXUIElement] = []

    static func trusted(prompt: Bool = false) -> Bool {
        prompt ? AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) : AXIsProcessTrusted()
    }

    // MARK: - Reading Teams

    private func apps() -> [AXUIElement] {
        let pids = Self.testPID.map { [$0] } ?? Self.bundles
            .flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }
            .map(\.processIdentifier)
        return pids.map { pid in
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 2)
            // Chromium builds its accessibility tree only when asked.
            AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            return app
        }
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

    private func scan(_ root: AXUIElement) -> [Node] {
        let wanted = [
            kAXRoleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute,
            kAXEnabledAttribute, "AXDOMIdentifier", kAXChildrenAttribute
        ] as CFArray
        let deadline = Date().addingTimeInterval(6)
        var nodes: [Node] = []
        var queue = [root]
        var index = 0
        while index < queue.count, index < 20_000, Date() < deadline {
            let element = queue[index]
            index += 1
            var raw: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(element, wanted, AXCopyMultipleAttributeOptions(), &raw) == .success,
                  let values = raw as? [AnyObject], values.count == 7 else { continue }
            let role = values[0] as? String ?? ""
            nodes.append(Node(
                element: element,
                role: role,
                labels: [values[1], values[2], values[3]].compactMap { $0 as? String }
                    .map(TeamsLabels.normalize).filter { !$0.isEmpty },
                value: values[3],
                enabled: values[4] as? Bool ?? true,
                domID: values[5] as? String ?? ""
            ))
            if role != "AXStaticText", let children = values[6] as? [AXUIElement] { queue.append(contentsOf: children) }
        }
        return nodes
    }

    private func find(_ nodes: [Node], _ list: [String]) -> Node? {
        nodes.first { $0.isButton && $0.matches(list) }
    }

    private func press(_ node: Node) -> Bool {
        AXUIElementPerformAction(node.element, kAXPressAction as CFString) == .success
    }

    private func classify(_ nodes: [Node]) -> JoinPhase? {
        TeamsLabels.classify(
            labels: Set(nodes.flatMap(\.labels)),
            actions: Set(nodes.filter { $0.isButton && $0.enabled }.flatMap(\.labels))
        )
    }

    /// The meeting's phase, or nil when Teams shows nothing certain.
    func status() -> JoinPhase? {
        if let meeting, !isGone(meeting) { return classify(scan(meeting)) }
        // Teams can move the call to a new window after Join.
        for window in windows() where !earlier.contains(where: { CFEqual($0, window) }) {
            let phase = classify(scan(window))
            if phase == .inMeeting || phase == .lobby {
                meeting = window
                return phase
            }
        }
        return .ended
    }

    // MARK: - Joining

    /// Opens the meeting with `open`, then presses Join once mic and camera are off.
    /// `again` is a retry of the same link, when a pre-join screen may already be waiting.
    func join(again: Bool, cancel: CancelFlag, open: () -> Bool) -> Bool {
        meeting = nil
        earlier = windows()
        let waiting = again ? [] : earlier.compactMap { find(scan($0), TeamsLabels.join)?.element }
        guard !cancel.isCancelled, open() else { return false }

        let deadline = Date().addingTimeInterval(90) // a cold Teams start on an older Mac is slow
        var seen: [String] = []
        while Date() < deadline, !cancel.isCancelled {
            for window in windows() {
                let nodes = scan(window)
                guard let join = find(nodes, TeamsLabels.join),
                      !waiting.contains(where: { CFEqual($0, join.element) }) else { continue }
                seen = nodes.filter(\.isButton).flatMap(\.labels)
                // Re-read changed controls on a later pass before pressing Join.
                guard isOff(nodes, TeamsLabels.cameraNames, TeamsLabels.cameraOff, TeamsLabels.cameraOn),
                      noAudio(nodes) || isOff(nodes, TeamsLabels.micNames, TeamsLabels.micOff, TeamsLabels.micOn),
                      join.enabled, !cancel.isCancelled else { continue }
                if press(join) {
                    meeting = window
                    return true
                }
            }
            Thread.sleep(forTimeInterval: 0.5)
        }
        if !cancel.isCancelled {
            Log.warn("Teams did not present a joinable screen. Buttons seen: \(seen.prefix(40).joined(separator: " | "))")
        }
        return false
    }

    /// True when the device is already off. Otherwise switches it off and returns false, so the next
    /// pass re-reads the screen. Join is never pressed while this is unsure.
    private func isOff(_ nodes: [Node], _ names: [String], _ off: [String], _ on: [String]) -> Bool {
        if find(nodes, off) != nil { return true }
        if let action = find(nodes, on) {
            if action.enabled { _ = press(action) }
            return false
        }
        guard let toggle = nodes.first(where: { $0.isButton && $0.isOn != nil && $0.matches(names) }) else { return false }
        if toggle.isOn == false { return true }
        if toggle.enabled { _ = press(toggle) }
        return false
    }

    private func noAudio(_ nodes: [Node]) -> Bool {
        nodes.contains { $0.role == "AXRadioButton" && $0.isOn == true && $0.matches(TeamsLabels.noAudio) }
    }

    // MARK: - Meeting chat

    /// Types one line in the meeting chat, and presses Send for auto-send. Anything already typed
    /// there is left alone.
    func post(_ message: String, send: Bool, cancel: CancelFlag) -> ChatResult {
        guard TeamsLink.validChatMessage(message), status() == .inMeeting, let window = meeting else { return .unconfirmed }
        if editor(window) == nil {
            guard let button = find(scan(window), TeamsLabels.chatButtons), button.enabled, press(button) else { return .unconfirmed }
        }
        guard let editor = wait(6, { self.editor(window) }), read(editor) == "", !cancel.isCancelled,
              type(message, in: editor, window: window, cancel: cancel),
              wait(3, { self.read(editor) == message ? true : nil }) != nil else { return .unconfirmed }
        guard send else { return .drafted }
        guard let button = wait(4, { self.find(self.scan(window), TeamsLabels.send).flatMap { $0.enabled ? $0 : nil } }),
              read(editor) == message, !cancel.isCancelled, press(button) else { return .unconfirmed }
        return wait(5, { self.editor(window).flatMap { self.read($0) == "" ? true : nil } }) == nil ? .unconfirmed : .submitted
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
        return (boxes.first { $0.domID.hasPrefix("new-message-") } ?? boxes.first { $0.matches(TeamsLabels.compose) })?.element
    }

    private func read(_ editor: AXUIElement) -> String? {
        guard let text = attribute(editor, kAXValueAttribute) as? String else { return nil }
        let value = text.trimmingCharacters(in: CharacterSet(charactersIn: "\r\n\u{200b}\u{fffc}"))
        // An empty Teams box reports its placeholder.
        return TeamsLabels.normalize(value) == "type a message" ? "" : value
    }

    private func type(_ message: String, in editor: AXUIElement, window: AXUIElement, cancel: CancelFlag) -> Bool {
        var pid: pid_t = 0
        guard AXUIElementGetPid(window, &pid) == .success else { return false }
        NSRunningApplication(processIdentifier: pid)?.activate(options: [.activateIgnoringOtherApps])
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        let focused = { self.attribute(editor, kAXFocusedAttribute) as? Bool == true }
        guard wait(3, { () -> Bool? in
            if focused() { return true }
            AXUIElementSetAttributeValue(editor, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            return nil
        }) != nil else { return false }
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
