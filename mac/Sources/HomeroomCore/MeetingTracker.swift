import Foundation

public enum JoinPhase: String, Sendable {
    case opening
    case connecting
    case lobby
    case inMeeting
    case needsAttention
    case ended
}

/// Turns observations into stable phase changes. Two consecutive in-meeting
/// observations are required so a transient read cannot mark a lobby as joined.
public final class MeetingTracker {
    private var trackedPresence = false
    private var priorObservation: JoinPhase?
    private var missingObservations = 0
    private var requestedAt = Date.distantPast

    public init() {}

    public func reset() {
        trackedPresence = false
        priorObservation = nil
        missingObservations = 0
        requestedAt = Date.distantPast
    }

    public func begin(_ now: Date) {
        reset()
        requestedAt = now
    }

    public func observe(_ seen: JoinPhase?, now: Date) -> JoinPhase? {
        if seen == .ended {
            return trackedPresence ? .ended : .needsAttention
        }

        if seen == nil {
            missingObservations += 1
            if missingObservations >= 3 { return .needsAttention }
            priorObservation = nil
            return nil
        }

        missingObservations = 0
        if seen == .lobby || (seen == .inMeeting && priorObservation == .inMeeting) {
            trackedPresence = true
            priorObservation = seen
            return seen
        }
        if seen == .needsAttention && now.timeIntervalSince(requestedAt) >= 7 {
            priorObservation = seen
            return seen
        }
        priorObservation = seen
        return nil
    }
}
