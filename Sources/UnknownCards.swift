import Foundation

/// A request with wording the rules do not know. It waits, or gets the ordinary Allow when that is relaxed.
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
    /// "allow", or "nothing" when the card waits or has no ordinary Allow button.
    var mayPress: String
    var requestKey = ""

    private enum CodingKeys: String, CodingKey { case time, app, connector, question, unknown, texts, mayPress }

    /// Muse can show one request twice.
    mutating func add(unknown more: [String], texts moreTexts: [String], hasAllow: Bool) {
        unknown += more.filter { !unknown.contains($0) }
        texts += moreTexts.filter { !texts.contains($0) }
        if hasAllow { mayPress = "allow" }
    }

    /// Cards that differ only in numbers, invisible characters or wording the rules know are the same.
    var wording: Set<String> {
        Set((["=" + connector, "?" + question] + unknown).map { RuntimeApprovalPolicy.searchable([$0]).replacingMatches("[0-9]+", with: "0") })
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

    /// Nil for a damaged line. JSONDecoder can end the app on one, so JSONSerialization reads it first.
    static func card(in line: Data) -> UnknownCard? {
        guard (try? JSONSerialization.jsonObject(with: line)) != nil else { return nil }
        return try? decoder.decode(UnknownCard.self, from: line)
    }

    private let url: URL
    private let limit: Int
    private let lock = NSLock()
    private var known: Set<Set<String>>?
    // Not written, and reported once.
    private var reported: Set<Set<String>> = []
    private var lastFailure: Date?

    init(url: URL, limit: Int = 5_000_000) {
        self.url = url
        self.limit = limit
    }

    func record(_ card: UnknownCard, app: String, time: Date) -> Outcome {
        lock.lock(); defer { lock.unlock() }
        // A folder that cannot be written is tried again after a minute, not in every scan.
        if let lastFailure, abs(time.timeIntervalSince(lastFailure)) < 60 { return .known }
        let wording = card.wording
        func once(_ outcome: Outcome) -> Outcome { reported.insert(wording).inserted ? outcome : .known }
        do {
            // Does not follow a link.
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            if let attributes, attributes[.type] as? FileAttributeType != .typeRegular { throw NotAFile() }
            let size = attributes?[.size] as? Int
            // The user may delete the file at any time.
            if size == nil { known = [] }
            if known?.contains(wording) == true { return .known }
            guard size ?? 0 < limit else { return once(.full) }
            var cut = false
            if known == nil || size != nil {
                if known == nil { known = try load() }
                if known?.contains(wording) == true { return .known }
                cut = try endsInsideALine()
                if attributes?[.posixPermissions] as? Int != 0o600 {
                    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                }
            }
            var card = card
            card.time = time
            card.app = app
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            try RuntimeLog(url: url).append((cut ? "\n" : "") + String(decoding: encoder.encode(card), as: UTF8.self))
            known?.insert(wording)
            reported.remove(wording)
            lastFailure = nil
            return .saved
        } catch {
            lastFailure = time
            return once(.failed(error.localizedDescription))
        }
    }

    private struct NotAFile: LocalizedError { var errorDescription: String? { "不是普通文件" } }

    /// A line that cannot be read, for example one cut off by a full disk, does not hide the others.
    private func load() throws -> Set<Set<String>> {
        Set(try Data(contentsOf: url).split(separator: 0x0A).compactMap { Self.card(in: Data($0))?.wording })
    }

    private func endsInsideALine() throws -> Bool {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let end = try handle.seekToEnd()
        guard end > 0 else { return false }
        try handle.seek(toOffset: end - 1)
        return try handle.read(upToCount: 1) != Data([0x0A])
    }
}
