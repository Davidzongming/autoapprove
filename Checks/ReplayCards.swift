import Foundation

/// Runs the saved cards in unknown-cards.jsonl through the rules as they are now. Started by
/// replay-cards.sh. It only reads the file and changes nothing.
@main
struct ReplayCards {
    enum Verdict: String, CaseIterable { case redLine = "red line", waits = "waits", allow = "ordinary Allow", always = "Always allow" }

    static func verdict(_ card: UnknownCard, _ strengths: StrengthSettings) -> (Verdict, String) {
        let label = "\(card.connector)的批准请求"
        // The question first: the app takes the first text of a card as the question.
        let texts = [card.question] + card.texts.filter { $0 != card.question && !MuseApprovalPolicy.requestLabel($0) && !ApprovalRules.equals($0, buttons) }
        var nodes = [MuseCardNode(parent: nil, role: "AXWindow", labels: []), MuseCardNode(parent: 0, role: "AXWebArea", labels: ["Hatch"]), MuseCardNode(parent: 1, role: "AXGroup", labels: [label])]
        nodes += texts.map { MuseCardNode(parent: 2, role: "AXStaticText", labels: [$0]) }
        nodes += ["此任务内允许", "始终允许", "拒绝"].map { MuseCardNode(parent: 2, role: "AXButton", labels: [$0]) }
        let result = MuseApprovalPolicy.inspect(nodes, webArea: 1, strengths: strengths)
        guard let found = result.cards.first else {
            return (result.realActions > 0 ? .redLine : .waits, result.rulings.first?.note ?? "")
        }
        return (found.alwaysBlock == nil ? .always : .allow, found.alwaysBlock ?? "")
    }
    static let buttons = MuseApprovalPolicy.ordinaryAllow + ApprovalRules.alwaysLabels + ApprovalRules.denyLabels

    static func main() {
        let arguments = CommandLine.arguments.dropFirst()
        guard let path = arguments.first, let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
            print("Usage: replay-cards.sh [file]. The file could not be read.")
            exit(1)
        }
        let lines = data.split(separator: 0x0A), cards = lines.compactMap { UnknownCardStore.card(in: Data($0)) }
        // Strict is the default; relaxed shows what ticking 措辞未识别 would release.
        var relaxed = StrengthSettings()
        relaxed[.unfamiliar] = .relaxed
        var counts: [Verdict: Int] = [:], changed = 0
        for card in cards {
            let (now, reason) = verdict(card, StrengthSettings()), (loose, _) = verdict(card, relaxed)
            counts[now, default: 0] += 1
            // What a card in the file is known for: nothing could place its wording.
            if now != .waits || loose == .redLine { changed += 1 }
            func line(_ text: String) -> String { RuntimeLog.oneLine(text) }
            print("\(now.rawValue)\(now == .waits ? " (relaxed: \(loose.rawValue))" : "")  ·  \(line(card.connector)): \(line(card.question))")
            for sentence in card.unknown { print("      ? \(line(sentence))") }
            if !reason.isEmpty { print("      = \(line(reason))") }
        }
        print("")
        print("\(cards.count) cards" + (lines.count > cards.count ? ", \(lines.count - cards.count) lines that cannot be read" : ""))
        for verdict in Verdict.allCases { print("  \(counts[verdict, default: 0])  \(verdict.rawValue)") }
        print("  \(changed) of them are no longer unknown to the rules")
    }
}
