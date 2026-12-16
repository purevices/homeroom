import Foundation

/// A low-key Taglish attendance line, different every class. Port of host/src/generator.rs.
public enum MessageGenerator {
    public static let recentLimit = 20

    private static let morning = [
        "gm", "gm po", "good morning", "good morning po", "morning po", "goodmorning po",
        "magandang umaga po", "magandang umaga", "g'morning po", "morning"
    ]
    private static let afternoon = [
        "good afternoon", "good afternoon po", "magandang hapon po", "magandang hapon", "good aft po", "hapon po"
    ]
    private static let anytime = ["hello po", "hi po", "hello", "hi", "hellooo po"]
    private static let present = [
        "present", "present po", "present po ako", "present na po", "present na", "here po", "here",
        "andito na po", "nandito na po ako", "nandito na po", "andito po", "present po, nakapasok na",
        "nakajoin na po, present", "joined na po, present", "present po, ready na", "present, ready na po",
        "present po sa {s}", "{s} - present po", "present po for {s}", "present for {s} po", "{s} present po",
        "attendance po: present", "ako po ay present", "present po ako for {s}", "here po for {s}"
    ]
    private static let subjectLines: [String: [String]] = [
        "Filipino": ["narito na po ako", "present po, handa na po", "magandang araw po, present po"],
        "English": ["present and ready", "present, good to go", "here and ready po"],
        "Math": ["present po, ready na sa math", "present, dala ko na calculator"],
        "Science": ["present po, ready na sa science"],
        "Homeroom": ["present po sa homeroom", "good day po, present"]
    ]
    private static let spoken: [String: [String]] = [
        "Homeroom": ["homeroom", "Homeroom", "HR"],
        "English": ["english", "English", "eng"],
        "Filipino": ["filipino", "Filipino", "fil"],
        "MAPEH": ["MAPEH", "mapeh"],
        "Math": ["math", "Math"],
        "Values Education": ["values", "Values", "VE", "ESP"],
        "ICT": ["ICT", "ict"],
        "Science": ["science", "Science", "sci"],
        "TLE": ["TLE", "tle"],
        "AP": ["AP", "ap", "araling panlipunan"]
    ]
    private static let thanks = ["ty po", "thank you po", "salamat po", "thanks po", "tysm po", "salamat"]
    private static let joiners = [" ", " ", ", ", ", ", "! ", ". ", " - "]

    private static func capitalize(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }

    private static func chance(_ value: Double) -> Bool { Double.random(in: 0..<1) < value }

    public static func compose(_ subject: String, now: Date) -> String {
        let extra = subjectLines[subject] ?? []
        let core = (present + extra + extra).randomElement()!
            .replacingOccurrences(of: "{s}", with: (spoken[subject] ?? ["class"]).randomElement()!)
        var text = core
        if chance(0.55) {
            let hour = Schedule.calendar.component(.hour, from: now)
            let greetings = chance(0.2) ? anytime : (hour < 12 ? morning : afternoon)
            let joiner = joiners.randomElement()!
            let sentence = joiner == ". " || joiner == "! "
            text = greetings.randomElement()! + joiner + (sentence && chance(0.6) ? capitalize(core) : core)
        }
        if chance(0.22) { text += (chance(0.5) ? ", " : " ") + thanks.randomElement()! }
        if chance(0.5) { text = capitalize(text) }
        if chance(0.2) { text = text.replacingOccurrences(of: " present", with: " Present") }
        let end = Double.random(in: 0..<1)
        return text + (end < 0.18 ? "." : end < 0.26 ? "!" : end < 0.29 ? " 🙏" : "")
    }

    /// Two lines count as the same if only casing or punctuation differ.
    public static func key(_ message: String) -> String {
        message.lowercased().filter { $0.isLetter || $0.isNumber || $0 == " " }
            .split(separator: " ").joined(separator: " ")
    }

    /// A fresh line that does not repeat any of the recent ones.
    public static func next(_ subject: String, now: Date, recent: [String]) -> String {
        let seen = Set(recent.map(key))
        var message = ""
        for _ in 0..<60 {
            message = compose(subject, now: now)
            if !seen.contains(key(message)) && TeamsLink.validChatMessage(message) { break }
        }
        return message
    }

    public static func samples(now: Date, count: Int = 5) -> [String] {
        var picked: [String] = []
        for _ in 0..<count { picked.append(next(Schedule.subjects.randomElement()!, now: now, recent: picked)) }
        return picked
    }
}
