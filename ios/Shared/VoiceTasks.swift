import Foundation

/// Voice capture: what was said becomes one or more tasks, each read by quick add afterwards.
/// Mirrors windows/ui/voice-tasks.js; cases in shared/test-cases/voice-tasks.json.
enum VoiceTasks {
    struct Spoken: Equatable {
        var text: String
        var category: String?
    }

    /// Words that start a new task when they join two ("…bread then email Sam").
    private static let joins = #"\s*(?:,\s*)?\b(?:and then|and also|after that|next task|new task|then|also|plus)\b,?\s*"#
    private static let opener = #"^(?:(?:and|so|um+|uh+|er+|okay|ok|oh|well|also|then|plus)\b[,.]?\s*|(?:i (?:need|have|want|got) to|i've got to|i gotta|i should|i must|i'll need to|we need to|remind me to|don't forget to|remember to|please)\s+)"#

    private static func replacing(_ pattern: String, in text: String, with template: String = "") -> String {
        let regex = try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        return regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }
    private static func matches(_ pattern: String, _ text: String) -> Bool {
        let regex = try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
    private static func pieces(_ text: String, by pattern: String) -> [String] {
        let regex = try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        var result: [String] = [], start = text.startIndex
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text) else { continue }
            result.append(String(text[start..<range.lowerBound])); start = range.upperBound
        }
        result.append(String(text[start...]))
        return result
    }

    static func tidy(_ text: String) -> String {
        var piece = replacing(#"\s+"#, in: text.lowercasedMeridiem(), with: " ").trimmingCharacters(in: .whitespaces)
        var before = ""
        while before != piece { before = piece; piece = replacing(opener, in: piece).trimmingCharacters(in: .whitespaces) }
        piece = replacing(#"[\s,.!?;:]+$"#, in: piece)
        return replacing(#"\s+please$"#, in: piece)
    }

    /// A category the person already has, named in the piece: "in Work", "for home", "to my Errands list",
    /// or "For work, …" at the start. The longest matching name wins.
    static func category(_ text: String, categories: [String]) -> Spoken {
        for name in categories.sorted(by: { $0.count > $1.count }) {
            let n = NSRegularExpression.escapedPattern(for: name)
            let first = #"^(?:for|in)\s+(?:my\s+|the\s+)?"# + n + #"(?:\s+(?:list|category))?\s*[,:]?\s+"#
            if matches(first, text) { return Spoken(text: replacing(first, in: text), category: name) }
            let within = #"\s+(?:(?:in|for|under)\s+(?:my\s+|the\s+)?"# + n + #"(?:\s+(?:list|category))?|(?:to|into|on|onto)\s+(?:my\s+|the\s+)?"# + n + #"\s+(?:list|category))(?=\s|$)"#
            if matches(within, text) {
                return Spoken(text: replacing(within, in: text).trimmingCharacters(in: .whitespaces), category: name)
            }
        }
        return Spoken(text: text, category: nil)
    }

    static func split(_ transcript: String, categories: [String] = []) -> [Spoken] {
        pieces(transcript, by: #"[.!?;]+(?=\s|$)"#)
            .flatMap { pieces($0, by: joins) }
            .map(tidy)
            .filter { $0.count > 1 }
            .compactMap { piece in
                let found = category(piece, categories: categories)
                let text = tidy(found.text)
                guard text.count > 1 else { return nil }
                return Spoken(text: text.prefix(1).uppercased() + text.dropFirst(), category: found.category)
            }
    }
}

private extension String {
    /// "10 PM" or "10 p.m." from speech reads like "10 pm" typed, which quick add already knows.
    func lowercasedMeridiem() -> String {
        let regex = try! NSRegularExpression(pattern: #"(\d)\s?([AaPp])\.?\s?[Mm]\b\.?"#)
        var result = self
        for match in regex.matches(in: self, range: NSRange(startIndex..., in: self)).reversed() {
            guard let range = Range(match.range, in: result), let letter = Range(match.range(at: 2), in: self) else { continue }
            let digit = String(self[Range(match.range(at: 1), in: self)!])
            result.replaceSubrange(range, with: digit + " " + self[letter].lowercased() + "m")
        }
        return result
    }
}
