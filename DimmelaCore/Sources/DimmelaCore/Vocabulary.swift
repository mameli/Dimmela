import Foundation

/// The user's terms that speech recognition gets wrong: each entry is the correct term,
/// optionally with the variants usually heard instead and a short description. Written as a
/// list in a Markdown file, one entry per line (ported from Takku).
public struct Vocabulary: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public let term: String
        public let variants: [String]
        public let description: String?

        public init(term: String, variants: [String] = [], description: String? = nil) {
            self.term = term
            self.variants = variants
            self.description = description
        }
    }

    /// Precomputed matcher and prompt block, built once per `Vocabulary` instance so repeated
    /// `correct(_:)` calls and Post-processing requests never recompile the regex.
    private final class Prepared: Sendable {
        let termFor: [String: String]
        let regex: NSRegularExpression?
        let promptBlock: String?

        init(entries: [Entry]) {
            var termFor: [String: String] = [:]
            for entry in entries {
                for variant in entry.variants { termFor[variant.lowercased()] = entry.term }
            }
            self.termFor = termFor

            let alternatives = termFor.keys.sorted { $0.count > $1.count }
                .map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
            // Letters and digits next to a variant stop the match: whole words only.
            if !alternatives.isEmpty {
                self.regex = try? NSRegularExpression(
                    pattern: "(?<![\\p{L}\\p{N}])(?:\(alternatives))(?![\\p{L}\\p{N}])",
                    options: .caseInsensitive
                )
            } else {
                self.regex = nil
            }

            if entries.isEmpty {
                self.promptBlock = nil
            } else {
                let lines = entries.map { entry in
                    var line = "- \(entry.term)"
                    if let description = entry.description { line += ": \(description)" }
                    if !entry.variants.isEmpty {
                        line += " (may be written as \(entry.variants.map { "\"\($0)\"" }.joined(separator: ", ")))"
                    }
                    return line
                }
                self.promptBlock = """
                    Vocabulary, names and technical terms the speaker uses:
                    \(lines.joined(separator: "\n"))
                    The Transcript comes from automatic speech recognition and may spell them wrong. \
                    Use the Vocabulary and the context to write them right, but correct a word only when you are sure; \
                    otherwise leave it as it is.
                    """
            }
        }
    }

    /// How to write entries. The examples sit inside lines of text, so nothing in it counts until
    /// the user adds list items.
    public static let example = """
        Names, acronyms and technical words that speech recognition gets wrong. One entry per line, \
        starting with `- `: the correct term, then after `=` the variants usually heard instead \
        (optional, comma-separated), then after `|` a short description (optional). \
        Example: `- Jira = gira, ira | the issue tracker at work`
        """

    /// What a new Vocabulary file starts with.
    public static let fileTemplate = "# Vocabulary\n\n\(example)\n\n"

    public let entries: [Entry]
    private let prepared: Prepared

    public init(text: String) {
        var seenTerms = Set<String>()
        var seenVariants = Set<String>()
        var entries: [Entry] = []
        for line in text.split(whereSeparator: \.isNewline) where line.hasPrefix("- ") {
            let (rest, description) = Self.split(line.dropFirst(2), on: "|")
            let (term, variants) = Self.split(rest, on: "=")
            // The first entry counts, for a term and for a variant.
            guard !term.isEmpty, seenTerms.insert(term.lowercased()).inserted else { continue }
            let kept = (variants?.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } ?? [])
                .filter { !$0.isEmpty && $0 != term && seenVariants.insert($0.lowercased()).inserted }
            entries.append(Entry(term: term, variants: kept, description: description?.isEmpty == true ? nil : description))
        }
        self.entries = entries
        self.prepared = Prepared(entries: entries)
    }

    public static func == (lhs: Vocabulary, rhs: Vocabulary) -> Bool {
        lhs.entries == rhs.entries
    }

    /// The first terms read from the file, then how many more: "Jira, Claude, OpenRouter, Handy
    /// and 3 more". Shows at a glance whether the lines were written right. `nil` if there are none.
    public var preview: String? {
        let terms = entries.map(\.term)
        switch terms.count {
        case 0: return nil
        case 1: return terms[0]
        case 2...4: return terms.dropLast().joined(separator: ", ") + " and " + terms.last!
        default: return terms.prefix(4).joined(separator: ", ") + " and \(terms.count - 4) more"
        }
    }

    /// What Post-processing adds after the Mode's instructions: the terms with their
    /// description and variants, and the rule for using them. `nil` if there are no entries.
    public var promptBlock: String? { prepared.promptBlock }

    /// Replaces every known variant with its term, whatever its case, whole words only. One pass
    /// with all the variants, longest first, so the longest one wins and a replacement is never
    /// replaced again (ADR 0003).
    public func correct(_ text: String) -> String {
        guard let regex = prepared.regex else { return text }
        let termFor = prepared.termFor

        var output = ""
        var cursor = text.startIndex
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text) else { continue }
            output += text[cursor..<range.lowerBound]
            output += termFor[text[range].lowercased()] ?? String(text[range])
            cursor = range.upperBound
        }
        return output + text[cursor...]
    }

    /// The text before the first `separator`, trimmed, and the trimmed text after it, if any.
    private static func split(_ text: some StringProtocol, on separator: Character) -> (String, String?) {
        guard let index = text.firstIndex(of: separator) else {
            return (text.trimmingCharacters(in: .whitespaces), nil)
        }
        return (
            text[..<index].trimmingCharacters(in: .whitespaces),
            text[text.index(after: index)...].trimmingCharacters(in: .whitespaces)
        )
    }
}

/// Reads and caches a `Vocabulary` from a file, reusing the compiled matcher and prompt block
/// whenever the file's content is unchanged. Edits, atomic replacements, and removals take effect
/// on the next `load()`. Unreadable files throw instead of silently substituting outdated terms.
public final class VocabularyStore: @unchecked Sendable {
    private let url: URL
    private let lock = NSLock()
    private var cachedText: String?
    private var cachedVocabulary = Vocabulary(text: "")
    /// Number of times a non-empty Vocabulary was compiled from new content (useful for tests).
    public private(set) var compileCount = 0

    public init(url: URL) {
        self.url = url
    }

    public func load() throws -> Vocabulary {
        let path = url.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path) else {
            return lock.withLock {
                if cachedText != nil {
                    cachedText = nil
                    cachedVocabulary = Vocabulary(text: "")
                }
                return cachedVocabulary
            }
        }
        let text: String
        do {
            text = try String(contentsOf: url, encoding: .utf8)
        } catch {
            lock.withLock {
                cachedText = nil
                cachedVocabulary = Vocabulary(text: "")
            }
            throw error
        }
        return lock.withLock {
            if cachedText == text {
                return cachedVocabulary
            }
            let compiled = Vocabulary(text: text)
            cachedText = text
            cachedVocabulary = compiled
            compileCount += 1
            return compiled
        }
    }
}
