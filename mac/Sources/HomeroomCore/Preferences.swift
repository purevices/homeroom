import Foundation

public enum MeetingChatMode: String, Codable, Sendable {
    case off = "Off"
    case draftOnly = "DraftOnly"
    case autoSend = "AutoSend"
}

/// Saved settings. Key names stay PascalCase so the file can be moved between
/// the Windows and macOS editions.
public final class Preferences: Codable {
    public var AutoJoin: Bool
    public var InterfaceFont: String?
    public var DesignRevision: Int
    public var ReduceMotion: Bool
    public var AutoPost: Bool
    public var DraftChatOnly: Bool
    public var ChatMessage: String
    public var SubjectMessages: [String: String]
    public var MessageStyle: String
    public var RecentMessages: [String]
    public var CatchUpMinutes: Int
    public var Links: [String: String]
    public var Opened: [String]
    public var ChatAttempts: [String]
    public var NoClassDates: [String]
    public var EarlyDismissal: [String: String]

    public init() {
        AutoJoin = true
        InterfaceFont = nil
        DesignRevision = 0
        ReduceMotion = false
        AutoPost = false
        DraftChatOnly = false
        ChatMessage = "present po"
        SubjectMessages = [:]
        MessageStyle = "Generated"
        RecentMessages = []
        CatchUpMinutes = Schedule.defaultCatchUpMinutes
        Links = [:]
        Opened = []
        ChatAttempts = []
        NoClassDates = []
        EarlyDismissal = [:]
    }

    private enum CodingKeys: String, CodingKey {
        case AutoJoin
        case InterfaceFont
        case DesignRevision
        case ReduceMotion
        case AutoPost
        case DraftChatOnly
        case ChatMessage
        case SubjectMessages
        case MessageStyle
        case RecentMessages
        case CatchUpMinutes
        case Links
        case Opened
        case ChatAttempts
        case NoClassDates
        case EarlyDismissal
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        AutoJoin = (try? container.decode(Bool.self, forKey: .AutoJoin)) ?? true
        InterfaceFont = try? container.decode(String.self, forKey: .InterfaceFont)
        DesignRevision = (try? container.decode(Int.self, forKey: .DesignRevision)) ?? 0
        ReduceMotion = (try? container.decode(Bool.self, forKey: .ReduceMotion)) ?? false
        AutoPost = (try? container.decode(Bool.self, forKey: .AutoPost)) ?? false
        DraftChatOnly = (try? container.decode(Bool.self, forKey: .DraftChatOnly)) ?? false
        ChatMessage = (try? container.decode(String.self, forKey: .ChatMessage)) ?? "present po"
        SubjectMessages = (try? container.decode([String: String].self, forKey: .SubjectMessages)) ?? [:]
        MessageStyle = (try? container.decode(String.self, forKey: .MessageStyle)) ?? "Generated"
        RecentMessages = (try? container.decode([String].self, forKey: .RecentMessages)) ?? []
        CatchUpMinutes = (try? container.decode(Int.self, forKey: .CatchUpMinutes)) ?? Schedule.defaultCatchUpMinutes
        Links = (try? container.decode([String: String].self, forKey: .Links)) ?? [:]
        Opened = (try? container.decode([String].self, forKey: .Opened)) ?? []
        ChatAttempts = (try? container.decode([String].self, forKey: .ChatAttempts)) ?? []
        NoClassDates = (try? container.decode([String].self, forKey: .NoClassDates)) ?? []
        EarlyDismissal = (try? container.decode([String: String].self, forKey: .EarlyDismissal)) ?? [:]
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(AutoJoin, forKey: .AutoJoin)
        try container.encodeIfPresent(InterfaceFont, forKey: .InterfaceFont)
        try container.encode(DesignRevision, forKey: .DesignRevision)
        try container.encode(ReduceMotion, forKey: .ReduceMotion)
        try container.encode(AutoPost, forKey: .AutoPost)
        try container.encode(DraftChatOnly, forKey: .DraftChatOnly)
        try container.encode(ChatMessage, forKey: .ChatMessage)
        try container.encode(SubjectMessages, forKey: .SubjectMessages)
        try container.encode(MessageStyle, forKey: .MessageStyle)
        try container.encode(RecentMessages, forKey: .RecentMessages)
        try container.encode(CatchUpMinutes, forKey: .CatchUpMinutes)
        try container.encode(Links, forKey: .Links)
        try container.encode(Opened, forKey: .Opened)
        try container.encode(ChatAttempts, forKey: .ChatAttempts)
        try container.encode(NoClassDates, forKey: .NoClassDates)
        try container.encode(EarlyDismissal, forKey: .EarlyDismissal)
    }

    public var chatMode: MeetingChatMode {
        get {
            if DraftChatOnly { return .draftOnly }
            if AutoPost { return .autoSend }
            return .off
        }
        set {
            DraftChatOnly = newValue == .draftOnly
            AutoPost = newValue == .autoSend
        }
    }

    public func link(for subject: String) -> String? {
        guard let value = Links[subject], TeamsLink.valid(value) else { return nil }
        return value
    }

    public func message(for subject: String) -> String {
        if let value = SubjectMessages[subject], TeamsLink.validChatMessage(value) {
            return value
        }
        return ChatMessage
    }

    public func normalize() {
        SubjectMessages = SubjectMessages.filter { !$0.key.isEmpty }
        if MessageStyle != "Custom" { MessageStyle = "Generated" }
        RecentMessages = Array(RecentMessages.suffix(MessageGenerator.recentLimit))
        Links = Links.filter { !$0.key.isEmpty && !$0.value.isEmpty }
        if CatchUpMinutes < 1 || CatchUpMinutes > 60 {
            CatchUpMinutes = Schedule.defaultCatchUpMinutes
        }
        NoClassDates = Self.normalizeDates(NoClassDates)
        EarlyDismissal = Self.normalizeTimes(EarlyDismissal)
        if !TeamsLink.validChatMessage(ChatMessage) {
            chatMode = .off
            ChatMessage = "present po"
        }
    }

    public static func normalizeDates(_ values: [String]?) -> [String] {
        guard let values else { return [] }
        let cleaned = values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { Schedule.validDateKey($0) }
        return Array(Set(cleaned)).sorted()
    }

    public static func normalizeTimes(_ values: [String: String]?) -> [String: String] {
        var result: [String: String] = [:]
        guard let values else { return result }
        for (rawKey, rawValue) in values {
            let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
            let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard Schedule.validDateKey(key), let minutes = Schedule.parseClock(value) else { continue }
            result[key] = String(format: "%02d:%02d", minutes / 60, minutes % 60)
        }
        return result
    }
}
