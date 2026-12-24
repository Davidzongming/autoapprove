import Foundation

/// A request the app leaves to the user.
struct WaitingCard: Equatable {
    let requestKey: String
    let connector: String
    /// The category that holds it back; nil for a real send, payment, unsubscribe or production change.
    let category: StrengthCategory?

    var reason: String { category?.title ?? "可能是发送、付款、退订或生产变更" }
}

/// Counts the cards that wait for the user and says when to notify. A notification can appear on a
/// locked screen, so it names the connector and the reason but never repeats the text of a card.
struct WaitingNotice {
    /// Long enough for the user, who may be looking at Muse, to answer first.
    static let settle: TimeInterval = 10
    /// Several cards within this time share one notification.
    static let interval: TimeInterval = 30
    /// A card missing for this long is gone; one incomplete read or a scroll is not enough.
    static let forgetAfter: TimeInterval = 30

    struct Message: Equatable {
        let title: String
        let body: String
    }

    private struct Entry {
        let card: WaitingCard
        let since: TimeInterval
        var lastSeen: TimeInterval
        var told = false
    }
    private var entries: [String: Entry] = [:]
    private var order: [String] = []
    private var lastMessage: TimeInterval?

    /// Cards on screen now, or missing only for a moment.
    var count: Int { entries.count }

    /// Call only with a complete read. Returns what to show, at most once per card.
    mutating func observe(_ cards: [WaitingCard], now: TimeInterval) -> Message? {
        for card in cards {
            if entries[card.requestKey] == nil { order.append(card.requestKey) }
            let known = entries[card.requestKey]
            entries[card.requestKey] = Entry(card: card, since: known?.since ?? now, lastSeen: now, told: known?.told ?? false)
        }
        entries = entries.filter { now - $0.value.lastSeen < Self.forgetAfter }
        order.removeAll { entries[$0] == nil }
        if let lastMessage, now - lastMessage < Self.interval { return nil }
        let present = Set(cards.map(\.requestKey))
        let due = order.filter { key in entries[key].map { !$0.told && present.contains(key) && now - $0.since >= Self.settle } == true }
        guard !due.isEmpty else { return nil }
        for key in due { entries[key]?.told = true }
        lastMessage = now
        return Self.message(due.compactMap { entries[$0]?.card })
    }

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
