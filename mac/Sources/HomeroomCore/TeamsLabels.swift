import Foundation

/// The wording Teams uses for the controls Homeroom needs, kept in sync with host/src/teams.rs.
/// Compared after `normalize`, so shortcuts such as "(⌘⇧M)" and trailing dots don't matter.
public enum TeamsLabels {
    // Identifiers locate an action across languages. They do not describe a toggle's state.
    public static let joinID = "prejoin-join-button"
    public static let cameraID = "video-button"
    public static let micID = "microphone-button"
    public static let leaveID = "hangup-button"
    public static let identifiers: Set<String> = [joinID, cameraID, micID, leaveID]
    public static let cameraNames = ["camera", "video", "camera toggle"]
    public static let cameraOff = ["turn camera on", "turn your camera on", "turn video on"]
    public static let cameraOn = ["turn camera off", "turn your camera off", "turn video off"]
    public static let micNames = ["mic", "microphone", "microphone toggle"]
    public static let micOff = ["unmute microphone", "unmute mic", "unmute", "turn microphone on", "turn your mic on", "unmute your microphone"]
    public static let micOn = ["mute microphone", "mute mic", "mute", "turn microphone off", "turn your mic off", "mute your microphone"]
    public static let noAudio = ["audio off", "don't use audio"]
    public static let join = ["join now"]
    public static let lobbyMessages = [
        "someone in the meeting should let you in soon", "we've let people know you're waiting",
        "when the meeting starts, we'll let people know you're waiting", "please wait for the organizer to let you in"
    ]
    public static let lobbyLabels = ["waiting in the lobby", "waiting in lobby", "waiting to be admitted"]
    public static let people = ["people", "show participants", "hide participants", "participants"]
    public static let meeting = [
        "raise", "raise hand", "raise your hand", "react", "share", "share content", "show conversation", "chat"
    ]
    public static let leave = ["leave", "leave meeting", "hang up"]
    public static let chatButtons = ["show conversation", "show chat", "open meeting chat", "chat"]
    public static let compose = [
        "type a message", "type a new message", "type a message here", "message compose box",
        "compose message", "enter a message", "message"
    ]
    public static let send = ["send", "send message"]

    public static func normalize(_ text: String) -> String {
        var value = text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasSuffix(")"), let open = value.lastIndex(of: "(") { value = String(value[..<open]) }
        return value.trimmingCharacters(in: CharacterSet(charactersIn: ".…\u{200b}").union(.whitespacesAndNewlines))
    }

    /// What a Teams window shows, from every visible label and the labels of enabled buttons.
    public static func classify(labels: Set<String>, actions: Set<String>, ids: Set<String> = []) -> JoinPhase? {
        let has = { (list: [String], found: Set<String>) in list.contains { found.contains($0) } }
        if ids.contains(joinID) || has(join, actions) { return .needsAttention }
        let inCall = (has(people, actions) && has(meeting, actions))
            || (ids.contains(micID) && ids.contains(cameraID))
        if has(lobbyMessages, labels) || (has(lobbyLabels, labels) && !inCall) { return .lobby }
        return inCall && (ids.contains(leaveID) || has(leave, actions)) ? .inMeeting : nil
    }

    /// Only known UI vocabulary may leave the machine in a diagnostic.
    public static let knownLabels = Set([
        cameraNames, cameraOff, cameraOn, micNames, micOff, micOn, noAudio, join,
        lobbyMessages, lobbyLabels, people, meeting, leave, chatButtons, compose, send
    ].flatMap { $0 })

    public static func publicID(_ id: String) -> String? {
        if identifiers.contains(id) { return id }
        if id.hasPrefix("new-message-") { return "new-message-*" }
        return nil
    }
}
