import Foundation

/// A request the app leaves to the user.
struct WaitingCard: Equatable {
    let requestKey: String
    let connector: String
    /// Why it waits, without any text of the card.
    let reason: String
    /// A real send, payment, unsubscribe or production change, or one of the user's own words.
    var isRedLine = false
    /// What held it back, to tell two requests with the same question apart. Never shown.
    var detail = ""
    var inSidebar = false
    var id: String { requestKey + "\u{1F}" + detail }
}

/// Counts the cards that wait for the user and says when to notify. A notification can appear on a
/// locked screen, so it names the connector and the reason but never repeats the text of a card.
struct WaitingNotice {
    /// Long enough for the user, who may be looking at Muse, to answer first.
    static let settle: TimeInterval = 10
    /// Several cards within this time share one notification.
    static let interval: TimeInterval = 30
    /// Without a complete read for this long nothing is known about the cards.
    static let forgetAfter: TimeInterval = 60

    struct Message: Equatable {
        let title: String
        let body: String
    }

    private struct Entry {
        let card: WaitingCard
        let since: TimeInterval
        var told = false
        // Complete reads in a row without the card. Two mean that it is gone, as everywhere else.
        var missing = 0
    }
    private var entries: [String: Entry] = [:]
    private var order: [String] = []
    private var lastMessage: TimeInterval?
    private var lastRead: TimeInterval?

    /// Cards on screen now, or missing only for a moment.
    var count: Int { entries.count }

    /// Call only with a complete read. Returns what to show, at most once per card.
    mutating func observe(_ cards: [WaitingCard], now: TimeInterval) -> Message? {
        for card in cards {
            if entries[card.id] == nil { order.append(card.id) }
            let known = entries[card.id]
            entries[card.id] = Entry(card: card, since: known?.since ?? now, told: known?.told ?? false)
        }
        lastRead = now
        let present = Set(cards.map(\.id))
        for key in entries.keys where !present.contains(key) { entries[key]?.missing += 1 }
        entries = entries.filter { $0.value.missing < 2 }
        order.removeAll { entries[$0] == nil }
        if let lastMessage, now - lastMessage < Self.interval { return nil }
        let due = order.filter { key in entries[key].map { !$0.told && present.contains(key) && now - $0.since >= Self.settle } == true }
        guard !due.isEmpty else { return nil }
        for key in due { entries[key]?.told = true }
        lastMessage = now
        return Self.message(due.compactMap { entries[$0]?.card })
    }

    /// Muse could not be read in full. Returns the number that is still worth showing.
    mutating func unread(now: TimeInterval) -> Int {
        if let lastRead, now - lastRead >= Self.forgetAfter { forget() }
        return count
    }

    /// Muse is not running.
    mutating func forget() { entries = [:]; order = [] }

    static func message(_ cards: [WaitingCard]) -> Message {
        func name(_ card: WaitingCard) -> String { card.connector.isEmpty ? "Muse" : String(RuntimeLog.oneLine(card.connector).prefix(40)) }
        if cards.count == 1, let card = cards.first {
            return Message(title: "\(name(card)) 的请求在等你", body: "AutoApprove 没有点：\(card.reason)")
        }
        var lines: [String] = []
        for card in cards {
            let line = "\(name(card))：\(card.reason)"
            if !lines.contains(line) { lines.append(line) }
        }
        return Message(title: "\(cards.count) 个请求在等你", body: lines.prefix(3).joined(separator: "\n") + (lines.count > 3 ? "\n…" : ""))
    }

    /// Beside the menu bar symbol; empty when nothing waits.
    static func badge(_ count: Int) -> String { count == 0 ? "" : " \(count)" }
}
