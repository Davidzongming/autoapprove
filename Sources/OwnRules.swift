import Foundation

/// Rules the user adds. They can only make the app press less: a word holds a card back like a red
/// line, and a connector can be limited but never freed from any other rule.
struct OwnRules: Hashable, Codable, Sendable {
    enum Limit: String, Codable, CaseIterable, Sendable {
        case ordinaryOnly, never
        var title: String { self == .never ? "从不点" : "只点普通允许" }
    }

    private(set) var words: [String] = []
    /// Connector names as Muse writes them. A connector without an entry follows the other rules.
    private(set) var limits: [String: Limit] = [:]

    static let maxWords = 200
    static let maxLength = 80

    /// One word or phrase per line, as typed. Returns lines that are too long or too many.
    @discardableResult
    mutating func setWords(_ text: String) -> [String] {
        var kept: [String] = [], refused: [String] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let word = line.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !word.isEmpty else { continue }
            // "$" is a word, "---" and "。" would match nothing, or everything.
            guard word.contains(where: { $0.isLetter || $0.isNumber || $0.isSymbol || $0.unicodeScalars.contains { $0.properties.isEmojiPresentation } }), word.count <= Self.maxLength, kept.count < Self.maxWords else { refused.append(word); continue }
            if !kept.contains(where: { Self.plain($0) == Self.plain(word) }) { kept.append(word) }
        }
        words = kept
        return refused
    }

    func limit(for connector: String?) -> Limit? {
        guard let connector, !limits.isEmpty else { return nil }
        let name = Self.plain(connector)
        // Two spellings of one name: the stricter choice counts.
        // "Gmail (work)" is Gmail too.
        let found = limits.filter { name.hasPrefix(Self.plain($0.key)) }.map(\.value)
        return found.contains(.never) ? .never : found.first
    }

    mutating func setLimit(_ limit: Limit?, for connector: String) {
        limits = limits.filter { Self.plain($0.key) != Self.plain(connector) }
        if let limit { limits[connector] = limit }
    }

    var summary: String {
        [words.isEmpty ? nil : "自定义红线词 \(words.count) 个", limits.isEmpty ? nil : "限制连接器 \(limits.count) 个"].compactMap { $0 }.joined(separator: "，")
    }

    /// Without invisible marks, spaces, letter width and capitals.
    static func plain(_ text: String) -> String { visible(text).lowercased().filter { !$0.isWhitespace } }

    static func visible(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter { $0.properties.generalCategory != .format })).precomposedStringWithCompatibilityMapping
    }
}
