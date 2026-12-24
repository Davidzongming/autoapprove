import Foundation

/// A request that gets the ordinary Allow although part of its wording is unknown to the rules.
/// Its full text is kept so that the wording can be reviewed and the rules improved from real cards.
struct UnknownCard: Codable, Equatable {
    var time: Date? = nil
    var app: String? = nil
    let connector: String
    let question: String
    /// The sentences no rule could place.
    var unknown: [String]
    /// Everything the card showed, as it was.
    var texts: [String]
    /// "allow" or, when the card has no ordinary Allow button, "nothing".
    var mayPress: String
    var requestKey = ""

    private enum CodingKeys: String, CodingKey { case time, app, connector, question, unknown, texts, mayPress }

    /// Muse can show one request twice.
    mutating func add(unknown more: [String], texts moreTexts: [String], hasAllow: Bool) {
        unknown += more.filter { !unknown.contains($0) }
        texts += moreTexts.filter { !texts.contains($0) }
        if hasAllow { mayPress = "allow" }
    }

    /// Cards that differ only in numbers and invisible characters have the same wording.
    var wording: Set<String> {
        Set(texts.map { RuntimeApprovalPolicy.searchable([$0]).replacingMatches("[0-9]+", with: "0") })
    }
}

/// One JSON object per line, in a local file that only the user can read. Nothing reads it back to
/// decide about a card, and a failed write never changes what is pressed.
final class UnknownCardStore: @unchecked Sendable {
    enum Outcome: Equatable { case saved, known, full, failed(String) }

    static let fileName = "unknown-cards.jsonl"
    static let shared = UnknownCardStore(url: FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/AutoApprove/\(fileName)"))
    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    private let url: URL
    private let limit: Int
    private let lock = NSLock()
    private var known: Set<Set<String>>?
    // Not written, but reported once already.
    private var skipped: Set<Set<String>> = []

    init(url: URL, limit: Int = 5_000_000) {
        self.url = url
        self.limit = limit
    }

    func record(_ card: UnknownCard, app: String, time: Date) -> Outcome {
        lock.lock(); defer { lock.unlock() }
        let wording = card.wording
        guard !skipped.contains(wording) else { return .known }
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? nil
        // The user may delete the file at any time.
        if known == nil || size == nil { known = size == nil ? [] : load() }
        guard known?.contains(wording) != true else { return .known }
        guard size ?? 0 < limit else { skipped.insert(wording); return .full }
        var card = card
        card.time = time
        card.app = app
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        do {
            try RuntimeLog(url: url).append(String(decoding: encoder.encode(card), as: UTF8.self))
            known?.insert(wording)
            return .saved
        } catch {
            skipped.insert(wording)
            return .failed(error.localizedDescription)
        }
    }

    private func load() -> Set<Set<String>> {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return Set(text.split(separator: "\n").compactMap { try? Self.decoder.decode(UnknownCard.self, from: Data($0.utf8)).wording })
    }
}
