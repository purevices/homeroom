import Foundation

/// A successful AXPress only means the event was delivered. Require a transition
/// out of pre-join. Retry a swallowed press only on the same, still-safe screen.
public struct JoinConfirmation {
    public enum Decision: Equatable { case wait, press, fallback, confirmed(JoinPhase), failed }

    private let started: TimeInterval
    private var firstScreen: TimeInterval?
    private var lastPress: TimeInterval?
    private var presses = 0
    private var triedFallback = false
    private var previous: JoinPhase?
    public var hasPressed: Bool { lastPress != nil }

    public init(now: TimeInterval) { started = now }

    public mutating func observe(now: TimeInterval, screen: Bool, safeToPress: Bool, phase: JoinPhase?) -> Decision {
        guard now - started < 90 else { return .failed }
        defer { previous = screen ? nil : phase }
        if screen {
            if firstScreen == nil { firstScreen = now }
            if let lastPress {
                guard now - lastPress >= 3 else { return .wait }
                if presses >= 3 { return .failed }
            }
            guard safeToPress, now - (firstScreen ?? now) >= 1.25 else { return .wait }
            lastPress = now
            presses += 1
            return .press
        }
        if hasPressed {
            if phase == .lobby { return .confirmed(.lobby) }
            if phase == .inMeeting && previous == .inMeeting { return .confirmed(.inMeeting) }
        } else if firstScreen == nil && !triedFallback && now - started >= 20 {
            triedFallback = true
            return .fallback
        }
        return .wait
    }
}
