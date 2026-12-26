import CryptoKit
import Foundation

// Nodes retain their actual traversal parent. The planner never pairs text
// from one request with buttons from another request or from the transcript.
struct MuseCardNode {
    let parent: Int?
    let role: String
    let labels: [String]
    // AXExpanded as reported by the element; nil when the attribute is absent.
    // Data only: WebKit reports it on nearly every node, so it identifies nothing.
    var expanded: Bool? = nil
    // AXHasPopup is truthy (true, 1, or a non-empty string such as "menu").
    var hasPopup = false
}

struct MuseCard: Equatable {
    let container: Int
    // The ordinary per-task Allow button, when the card has one.
    let allow: Int?
    // A direct Always Allow button inside the card, when the card has one.
    var always: Int? = nil
    // The single dropdown opener inside the card. Recorded for diagnostics;
    // the live path does not press it yet.
    var opener: Int? = nil
    // Why the Always button of this card must not be pressed; nil when it may be.
    var alwaysBlock: String? = nil
    // Container label plus question text. Muse can render one request twice
    // (in the chat and in the approvals sidebar); both copies share this key.
    var requestKey = ""
    let fingerprint: String
    let summary: String

    /// The identity under which holds, quarantine and the click budget are kept.
    func gateIdentity(in window: PromptWindowIdentity) -> PromptWindowIdentity {
        var identity = window
        // Not the fingerprint: that also changes when details are expanded or another copy is chosen.
        identity.cardFingerprint = requestKey
        return identity
    }
}

enum MuseApprovalPolicy {
    static let bundleID = "com.meta.endo"
    static let review = ["需要审核", "Needs review"]
    static let history = ["批准记录", "Approvals history", "Approval history"]
    static let ordinaryAllow = ApprovalRules().buttonLabels + ["允许这项任务", "允许", "Allow"]
    static let openerRoles = ["AXPopUpButton", "AXMenuButton"]
    static let menuRoles = ["AXMenu", "AXMenuItem"]

    /// AXHasPopup arrives as a Bool/number on some toolkits and as a string on others.
    static func truthyPopup(_ value: Any?) -> Bool {
        if let flag = value as? Bool { return flag }
        if let number = value as? NSNumber { return number.intValue != 0 }
        if let text = value as? String {
            return !["", "false", "0", "none"].contains(text.trimmingCharacters(in: .whitespaces).lowercased())
        }
        return false
    }
    private static let disclosure = ["See details", "Hide details", "查看详情", "显示详情", "隐藏详情"]

    private static func withoutDisclosure(_ label: String) -> String {
        for suffix in disclosure where label.lowercased().hasSuffix(suffix.lowercased()) {
            return String(label.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return label
    }

    struct Result {
        var cards: [MuseCard] = []
        var redline = 0
        // Those of them that are real actions, blocked under every setting.
        var realActions = 0
        var incomplete = 0
        var pending = false
        // Which category, strength and word decided, for the log.
        var rulings: [CardRuling.Finding] = []
        // Requests with wording no rule knows, one per request; pressed only when that category is relaxed.
        var unknown: [UnknownCard] = []
        // Requests left to the user, one entry per request.
        var waiting: [WaitingCard] = []
        // The names Muse gives the connectors on screen.
        var connectors: Set<String> = []
        // Every request on screen, including red-lined and incomplete ones.
        var requestKeys: Set<String> = []
        // False while a request, or the review pane, is shown without readable content.
        var requestsReadable = true
    }

    static func isMainChat(_ url: URL) -> Bool {
        url.scheme == "https" && url.host == "muse.ai" && url.port == nil && url.user == nil
            && url.password == nil && (url.path.isEmpty || url.path == "/")
    }

    static func inSidebar(_ container: Int, nodes: [MuseCardNode]) -> Bool {
        nodes.indices.contains { index in
            nodes[index].labels.contains { ApprovalRules.equals($0, review) } && contains(container, under: index, in: nodes)
        }
    }

    static func requestLabel(_ label: String) -> Bool {
        let normalized = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized.hasPrefix("approval request for ") || normalized.hasSuffix("的批准请求")
    }

    /// The connector named by a request label, such as "Gmail" in "Gmail的批准请求".
    static func connectorName(_ labels: [String]) -> String? {
        guard let label = labels.first(where: requestLabel)?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        let name = label.lowercased().hasPrefix("approval request for ")
            ? String(label.dropFirst("approval request for ".count)) : String(label.dropLast("的批准请求".count))
        return name.isEmpty ? nil : name
    }

    static func contains(_ index: Int, under ancestor: Int, in nodes: [MuseCardNode]) -> Bool {
        var parent = nodes[index].parent
        // Parent indices always precede their children. A malformed fixture or
        // duplicate AX link cannot establish ancestry.
        var child = index
        while let current = parent, current >= 0, current < child {
            if current == ancestor { return true }
            child = current
            parent = nodes[current].parent
        }
        return false
    }

    static func inspect(_ nodes: [MuseCardNode], webArea: Int, strengths: StrengthSettings = StrengthSettings()) -> Result {
        var result = Result()
        let inside = nodes.indices.filter { contains($0, under: webArea, in: nodes) }
        let histories = inside.filter { index in
            nodes[index].role == "AXGroup" && nodes[index].labels.contains { ApprovalRules.equals($0, history) }
        }
        let visible = inside.filter { index in
            !histories.contains { contains(index, under: $0, in: nodes) }
        }
        let requests = visible.filter { index in
            nodes[index].role == "AXGroup" && nodes[index].labels.contains(where: requestLabel)
        }
        result.pending = !requests.isEmpty || visible.contains { index in
            nodes[index].labels.contains { ApprovalRules.equals($0, review) }
        }
        var redKeys = Set<String>()
        // What each copy of a request shows, and whether it passed as a reply that is not sent.
        var shownTexts: [String: [(isReply: Bool, texts: Set<String>)]] = [:]
        // Those of them held back by a red line or another category than unfamiliar wording.
        var decidedKeys = Set<String>()
        // Requests with write or Computer control wording on at least one rendered copy.
        var standingBlocks: [String: String] = [:]
        for request in requests {
            // If a parent wraps multiple real requests, process the inner
            // requests independently and never concatenate their controls.
            if requests.contains(where: { contains($0, under: request, in: nodes) }) { continue }
            let subtree = visible.filter { contains($0, under: request, in: nodes) }
            let allText = nodes[request].labels + subtree.flatMap { nodes[$0].labels }
            let question = subtree.filter { ["AXStaticText", "AXHeading"].contains(nodes[$0].role) }
                .flatMap { nodes[$0].labels }.first { !ApprovalRules.normalize($0).isEmpty } ?? ""
            // Copies of one request can differ in invisible characters around the names.
            let requestKey = [nodes[request].labels.first(where: requestLabel) ?? "", question]
                .map { RuntimeApprovalPolicy.searchable([$0]) }.joined(separator: "|")
            result.requestKeys.insert(requestKey)
            if ApprovalRules.normalize(question).isEmpty { result.requestsReadable = false }
            let connector = connectorName(nodes[request].labels)
            if let connector { result.connectors.insert(connector) }
            let verdict = Verdicts.shared.verdict(allText, question: question, connector: connector, strengths: strengths)
            let ruling = verdict.ruling
            for finding in [ruling.stop].compactMap({ $0 }) + ruling.limits where !result.rulings.contains(finding) { result.rulings.append(finding) }
            // Without a Deny button the card is still loading, and so is its text.
            let loaded = subtree.contains { nodes[$0].role == "AXButton" && nodes[$0].labels.contains { ApprovalRules.equals($0, ApprovalRules.denyLabels) } }
            if loaded, !ruling.unfamiliar.isEmpty {
                let allowed = ruling.stop == nil && subtree.contains { index in
                    nodes[index].role == "AXButton" && nodes[index].labels.contains { ApprovalRules.equals($0, ordinaryAllow) }
                }
                // The second copy of a request may hide some of the text; other text is another request.
                if let at = result.unknown.firstIndex(where: {
                    $0.requestKey == requestKey && (Set($0.unknown).isSubset(of: ruling.unfamiliar) || Set(ruling.unfamiliar).isSubset(of: $0.unknown))
                }) {
                    result.unknown[at].add(unknown: ruling.unfamiliar, texts: allText, hasAllow: allowed)
                } else {
                    result.unknown.append(UnknownCard(connector: connector ?? "", question: question, unknown: ruling.unfamiliar, texts: allText,
                                                      mayPress: allowed ? "allow" : "nothing", requestKey: requestKey))
                }
            }
            let isReply = ruling.limits.contains { $0.reply != nil }
            // What a draft says is no instruction on this copy, but it would be one on its own on another.
            let instructions = !isReply ? allText : allText.indices.filter { index in
                index == 0 || !["Subject", "Body", "主题", "正文"].contains(allText[index - 1].trimmingCharacters(in: .whitespacesAndNewlines))
            }.map { allText[$0] }
            shownTexts[requestKey, default: []].append((
                isReply: isReply,
                texts: Set(instructions.filter { !ApprovalRules.equals($0, ordinaryAllow + ApprovalRules.alwaysLabels + ApprovalRules.denyLabels + ["更多允许选项"]) }
                    .map { RuntimeApprovalPolicy.searchable([withoutDisclosure($0)]) }.filter { !$0.isEmpty })))
            guard ruling.stop == nil else {
                if ruling.stop?.category != .unfamiliar { decidedKeys.insert(requestKey) }
                if ruling.stop?.isRedLine == true { result.realActions += 1 }
                result.redline += 1
                redKeys.insert(requestKey)
                // The chat and the sidebar can show one request, held back for different reasons; a real
                // action comes first. Two in the same place are two requests with the same question.
                let entry = WaitingCard(requestKey: requestKey, connector: connector ?? "", reason: ruling.stop?.reason ?? "", isRedLine: ruling.stop?.isRedLine == true,
                                        detail: ruling.stop?.term ?? "", inSidebar: inSidebar(request, nodes: nodes))
                if let at = result.waiting.firstIndex(where: { $0.requestKey == requestKey && ($0.detail == entry.detail || $0.inSidebar != entry.inSidebar) }) {
                    if entry.isRedLine, !result.waiting[at].isRedLine { result.waiting[at] = entry }
                } else { result.waiting.append(entry) }
                continue
            }
            if standingBlocks[requestKey] == nil { standingBlocks[requestKey] = verdict.forbidden ?? ruling.alwaysBlock }
            let buttons = subtree.filter { nodes[$0].role == "AXButton" }
            let allow = buttons.filter { nodes[$0].labels.contains { ApprovalRules.equals($0, ordinaryAllow) } }
            // Exact normalized match only: a broader label such as
            // "Always allow for all apps" is not an Always Allow button.
            let always = buttons.filter { nodes[$0].labels.contains { ApprovalRules.equals($0, ApprovalRules.alwaysLabels) } }
            let deny = buttons.filter { nodes[$0].labels.contains { ApprovalRules.equals($0, ApprovalRules.denyLabels) } }
            let openers = subtree.filter { index in
                openerRoles.contains(nodes[index].role) || nodes[index].hasPopup
            }
            // Text that belongs to an open menu or to the opener is transient
            // and must not change the identity of the card.
            let transient = subtree.filter { menuRoles.contains(nodes[$0].role) } + openers
            let body = subtree.filter { index in
                ["AXStaticText", "AXHeading"].contains(nodes[index].role)
                    && !transient.contains { contains(index, under: $0, in: nodes) }
            }
                .flatMap { nodes[$0].labels }
                .filter {
                    !ApprovalRules.equals($0, disclosure + ordinaryAllow + ApprovalRules.alwaysLabels + ApprovalRules.denyLabels)
                }
            let actions = allow + always
            guard allow.count <= 1, always.count <= 1, !actions.isEmpty, Set(actions).count == actions.count,
                  deny.count == 1, !actions.contains(deny[0]),
                  body.contains(where: { !ApprovalRules.normalize($0).isEmpty }) else {
                result.incomplete += 1
                continue
            }
            // With an ordinary Allow the fingerprint is the same whether or not
            // an Always button is also shown. A card with only Always + Deny
            // is identified by its Always button instead.
            let identity = allow.first ?? actions[0]
            let semantic = nodes[request].labels + body + nodes[identity].labels + nodes[deny[0]].labels
            let canonical = Array(Set(semantic.map(ApprovalRules.normalize))).sorted()
            guard let data = try? JSONEncoder().encode(canonical) else { continue }
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            // Muse puts the task description into the label of the details button. It is what tells
            // two requests with the same question apart, so it goes before the 240-character cut.
            let choices = Set(actions + deny)
            let descriptions = buttons.filter { !choices.contains($0) && !transient.contains($0) }
                .flatMap { nodes[$0].labels }.map(withoutDisclosure).filter { !$0.isEmpty }
            let summary = ([nodes[request].labels.first(where: requestLabel)].compactMap { $0 }
                + Array(body.prefix(1)) + descriptions + Array(body.dropFirst()))
                .map { $0.unicodeScalars.map { CharacterSet.controlCharacters.union(.newlines).contains($0) ? " " : String($0) }.joined() }
                .joined(separator: " ")
            result.cards.append(MuseCard(container: request, allow: allow.first, always: always.first,
                                         opener: openers.count == 1 ? openers[0] : nil,
                                         alwaysBlock: always.isEmpty ? nil : verdict.alwaysBlock ?? ruling.alwaysBlock,
                                         requestKey: requestKey, fingerprint: digest,
                                         summary: String(summary.prefix(240))))
        }
        if result.pending && result.requestKeys.isEmpty { result.requestsReadable = false }
        // A reply got past the red line because its whole card fits. So every copy of the request has to
        // fit too, or show nothing that the accepted copy does not show, like one that is folded up.
        for (key, copies) in shownTexts {
            let accepted = copies.filter(\.isReply)
            guard !accepted.isEmpty, !redKeys.contains(key) else { continue }
            let known = accepted.reduce(into: Set<String>()) { $0.formUnion($1.texts) }
            guard !copies.allSatisfy({ $0.isReply || $0.texts.isSubset(of: known) }) else { continue }
            redKeys.insert(key)
            decidedKeys.insert(key)
            result.realActions += 1
            let connector = result.cards.first { $0.requestKey == key }.flatMap { connectorName(nodes[$0.container].labels) } ?? ""
            result.waiting.append(WaitingCard(requestKey: key, connector: connector, reason: CardRuling.Finding(category: nil, strength: .strict, term: "").reason, isRedLine: true))
        }
        // A red line on any rendered copy of a request blocks every copy of it.
        let blocked = result.cards.filter { redKeys.contains($0.requestKey) }.count
        result.cards.removeAll { redKeys.contains($0.requestKey) }
        result.redline += blocked
        // Only wording nobody has judged is worth a record.
        result.unknown.removeAll { decidedKeys.contains($0.requestKey) }
        for index in result.unknown.indices where redKeys.contains(result.unknown[index].requestKey) { result.unknown[index].mayPress = "nothing" }
        // The same holds for wording that rules out Always allow: one copy may show details
        // that the other copy hides.
        for index in result.cards.indices where result.cards[index].always != nil {
            if let reason = standingBlocks[result.cards[index].requestKey] { result.cards[index].alwaysBlock = reason }
        }
        return result
    }
}

/// What the rules say about a text depends on nothing but the text and the settings, and a waiting card
/// is read about once a second. So the last verdicts are kept instead of working them out again.
private final class Verdicts: @unchecked Sendable {
    struct Verdict {
        let ruling: CardRuling
        /// Why the wording rules out Always allow: on any copy of the request, and on this one.
        var forbidden: String? = nil
        var alwaysBlock: String? = nil
    }
    private struct Key: Hashable {
        let texts: [String]
        let question: String
        let connector: String?
        let strengths: StrengthSettings
    }
    static let shared = Verdicts()
    private static let off = "设置中已关闭始终允许"
    private let lock = NSLock()
    private var kept: [Key: Verdict] = [:]

    func verdict(_ texts: [String], question: String, connector: String?, strengths: StrengthSettings) -> Verdict {
        let key = Key(texts: texts, question: question, connector: connector, strengths: strengths)
        lock.lock()
        let known = kept[key]
        lock.unlock()
        if let known { return known }
        let ruling = CardRuling.judge(texts, question: question, connector: connector, strengths: strengths)
        let verdict = ruling.stop != nil ? Verdict(ruling: ruling) : strengths.neverAlways ? Verdict(ruling: ruling, forbidden: Self.off, alwaysBlock: Self.off)
            // The user's own choice for these cards, and nothing on this copy speaks against it.
            : ruling.screenControl ? Verdict(ruling: ruling) : Verdict(
            ruling: ruling, forbidden: MuseAlwaysEligibility.forbidden(texts), alwaysBlock: MuseAlwaysEligibility.block(texts, question: question, connector: connector))
        lock.lock()
        defer { lock.unlock() }
        // More cards than Muse ever shows at once.
        if kept.count >= 64 { kept.removeAll() }
        kept[key] = verdict
        return verdict
    }
}

enum MuseOwnerReport: Equatable {
    // `invalid`: the control names an owner object that no longer exists
    // (reads on it fail with kAXErrorInvalidUIElement). It names no other window.
    case expectedWindow, application, unavailable, invalid, other
}

enum MuseOwnership {
    /// Classifies what a control's AXWindow attribute returned. Only the
    /// specific invalid-element error on an object of the same process counts
    /// as `invalid`; timeouts and any other error stay `other`.
    static func classify(equalsExpected: Bool, isApplication: Bool, roleReadInvalidElement: Bool,
                         ownerInSameProcess: Bool) -> MuseOwnerReport {
        if equalsExpected { return .expectedWindow }
        if isApplication && ownerInSameProcess { return .application }
        if roleReadInvalidElement && ownerInSameProcess { return .invalid }
        return .other
    }

    static let invalidNote = "所属窗口引用已失效，按读不到处理"

    /// What an ownership attribute actually returned, for the log. No titles or text.
    static func diagnostic(attribute: String, role: String?, subrole: String?, pid: Int32?, equalsExpected: Bool?) -> String {
        guard let equalsExpected else { return "\(attribute)=不可读" }
        return "\(attribute)=\(role ?? "角色不可读")\(subrole.map { "/" + $0 } ?? "") pid=\(pid.map { "\($0)" } ?? "?") 等于预期窗口=\(equalsExpected)"
    }

    static func accepts(descendsFromWindow: Bool, sameProcess: Bool, reportedOwner: MuseOwnerReport) -> Bool {
        // The observed AXApplication fallback proves no specific window. The
        // separately verified child path from the fresh window is mandatory.
        descendsFromWindow && sameProcess && reportedOwner != .other
    }
}

struct MuseActionEvidence {
    let id: UInt64
    let prompt: PromptWindowIdentity
    let fingerprint: String
    let sentAt: Date
    private(set) var missing = 0

    /// `requests` lists every request on screen. A card whose details were expanded has a new
    /// fingerprint but is still the same request, so it is not gone.
    mutating func observe(window: PromptWindowIdentity, present: Set<String>, requests: Set<String> = []) -> Bool {
        var expected = prompt
        expected.cardFingerprint = nil
        guard expected.mayReferToSameWindow(as: window) else { missing = 0; return false }
        let shown = present.contains(fingerprint) || prompt.cardFingerprint.map(requests.contains) == true
        missing = shown ? 0 : missing + 1
        return missing >= 2
    }

    mutating func interrupt() { missing = 0 }
}

// MARK: - Always Allow planning, downgrade and audit (pure, offline-testable)

enum MuseAlwaysPlanner {
    enum Decision: Equatable {
        case always
        case task(note: String?)
        case none(note: String)
    }

    /// Chooses what to press for one card. `alwaysIssue` is nil when the direct
    /// Always button is enabled, in the window and exposes AXPress.
    static func decide(hasAlways: Bool, alwaysIssue: String?, hasAllow: Bool, hasOpener: Bool,
                       downgraded: Bool, alwaysBlock: String? = nil) -> Decision {
        if hasAlways {
            if let alwaysBlock {
                let note = "不点始终允许：\(alwaysBlock)"
                return hasAllow ? .task(note: note + "，改点普通允许") : .none(note: note + "，且没有普通允许按钮")
            }
            if downgraded {
                let note = "始终允许已对该卡降级（此前 AXPress 失败或审计写入失败）"
                return hasAllow ? .task(note: note + "，改点普通允许") : .none(note: note + "，且没有普通允许按钮")
            }
            if let alwaysIssue {
                let note = "始终允许按钮不可用（\(alwaysIssue)）"
                return hasAllow ? .task(note: note + "，改点普通允许") : .none(note: note + "，且没有普通允许按钮")
            }
            return .always
        }
        guard hasAllow else { return .none(note: "卡片没有可用的允许按钮") }
        return .task(note: hasOpener ? "检测到下拉开关；下拉里的始终允许尚待实机 AX 核验，本版不展开，改点普通允许" : nil)
    }
}

/// Decides whether a card whose button lies outside the Muse window may be
/// scrolled into view. Scrolling never presses anything: afterwards the card
/// goes through the same observations and re-checks as any other card.
struct MuseScrollPolicy {
    // Cards are known by request, like holds and budgets. The fingerprint changes when details
    // are opened, which would make a left-over card look new and earn it another scroll.
    enum Decision: Equatable {
        case scroll
        case wait(String)
        case refuse(String)
    }

    /// The copy of a card to scroll to. Muse can show one request in the chat and
    /// again in the sidebar; the sidebar copy is preferred because it leaves the
    /// chat where the user was reading. Two copies in the same place may be two
    /// different requests, so nothing is returned.
    static func copy(of request: String, cards: [MuseCard], nodes: [MuseCardNode]) -> MuseCard? {
        let same = cards.filter { $0.requestKey == request && $0.allow != nil }
        let sidebar = same.filter { MuseApprovalPolicy.inSidebar($0.container, nodes: nodes) }
        guard sidebar.count <= 1, same.count - sidebar.count <= 1 else { return nil }
        return sidebar.first ?? same.first
    }

    /// The Mac must have had no keyboard or pointer input for this long.
    static let idleSeconds: TimeInterval = 30
    /// A card first seen longer ago than this counts as left over.
    static let maxAge: TimeInterval = 1_800
    static let scrollAction = "AXScrollToVisible"

    // Muse shows no creation time on a pending card. The only age known here is
    // how long ago this run first saw it, so cards already present at the first
    // complete read have an unknown age and are never scrolled.
    private var firstSeen: [String: TimeInterval?] = [:]
    private var missing: [String: Int] = [:]
    private var baselineTaken = false
    // Requests that used their one scroll, with the time they were confirmed gone. Many Computer
    // control cards share one question, so the mark must not last for ever.
    private var scrolled: [String: TimeInterval?] = [:]
    private var unsent: [String: Int] = [:]
    private var pressedRequests = Set<String>()
    /// A request that has been gone for this long is a new one when it returns.
    static let forgetAfter: TimeInterval = 600
    static let maxUnsent = 3

    /// A new run starts without knowing any card's age. Cards already scrolled stay used up.
    mutating func restart() {
        firstSeen = [:]
        missing = [:]
        baselineTaken = false
        for request in scrolled.keys { scrolled.updateValue(nil, forKey: request) }
    }

    /// Call only with a complete read of the main chat.
    mutating func observe(present: Set<String>, now: TimeInterval) {
        for request in present {
            missing[request] = nil
            if let gone = scrolled[request], let gone {
                if now - gone >= Self.forgetAfter { forget(request) } else { scrolled.updateValue(nil, forKey: request) }
            }
            if firstSeen[request] == nil {
                firstSeen.updateValue(baselineTaken ? now : nil, forKey: request)
            }
        }
        let waiting = scrolled.filter { $0.value == nil }.keys
        for request in Set(firstSeen.keys).union(pressedRequests).union(waiting).union(unsent.keys).subtracting(present) {
            missing[request, default: 0] += 1
            // Two complete reads, like everywhere else: one read can miss a card that is still there.
            guard missing[request, default: 0] >= 2 else { continue }
            missing[request] = nil
            firstSeen.removeValue(forKey: request)
            // Attempts that never sent anything belong to that card, not to the next one with its question.
            let neverSent = unsent.removeValue(forKey: request).map { $0 >= Self.maxUnsent } == true
            if pressedRequests.remove(request) != nil || neverSent { forget(request) }
            else if scrolled[request] != nil { scrolled.updateValue(now, forKey: request) }
        }
        baselineTaken = true
    }

    private mutating func forget(_ request: String) {
        scrolled.removeValue(forKey: request)
        unsent.removeValue(forKey: request)
    }

    func decide(request: String, unique: Bool, detectOnly: Bool, couldPress: Bool,
                idle: TimeInterval, now: TimeInterval) -> Decision {
        if unsent[request, default: 0] >= Self.maxUnsent { return .refuse("多次尝试滚动都未能发送，该卡不再滚动") }
        if scrolled[request] != nil { return .refuse("相同问题的卡已用掉一次滚动，不再滚动") }
        if detectOnly { return .refuse("仅识别模式不滚动") }
        guard unique else { return .refuse("同一处有多张内容相同的卡，无法确定是哪一张，不滚动") }
        guard let known = firstSeen[request] else { return .refuse("待批列表尚未完整读取，不滚动") }
        guard let seen = known else {
            return .refuse("开始扫描时该卡已存在，无法判断新旧，不滚动")
        }
        guard now - seen <= Self.maxAge else { return .refuse("该卡首次看到已超过 \(Int(Self.maxAge / 60)) 分钟，按遗留卡处理，不滚动") }
        guard couldPress else { return .wait("该卡在等待、冷却或已达点击上限，暂不滚动") }
        guard idle >= Self.idleSeconds else { return .wait("电脑正在使用，空闲 \(Int(Self.idleSeconds)) 秒后再滚动") }
        return .scroll
    }

    /// Recorded before the action, so a failed or uncertain scroll also uses the one attempt.
    mutating func willScroll(_ request: String) { scrolled.updateValue(nil, forKey: request) }

    /// Nothing was sent, for example because the user touched the mouse. The attempt is given
    /// back a few times, but not without end: each one reads the whole window again.
    mutating func notSent(_ request: String) {
        unsent[request, default: 0] += 1
        if unsent[request, default: 0] < Self.maxUnsent { scrolled.removeValue(forKey: request) }
    }

    /// A press ends that card once it is gone; a later card with the same text is then a new
    /// one. AX can report success for a card that stays, which must not make it new again.
    mutating func pressed(_ request: String) { pressedRequests.insert(request) }
}

/// One request rendered more than once yields exactly one candidate.
enum MuseRequestDedup {
    /// Groups card positions by request key, in order of first appearance.
    static func groups(_ keys: [String]) -> [[Int]] {
        var order: [String] = []
        var members: [String: [Int]] = [:]
        for (index, key) in keys.enumerated() {
            if members[key] == nil { order.append(key) }
            members[key, default: []].append(index)
        }
        return order.map { members[$0] ?? [] }
    }

    /// The copy to act on: the first one planned for a direct Always Allow,
    /// otherwise the first one planned for the ordinary Allow, otherwise none.
    /// The result depends only on tree order and decisions, never on scan rotation.
    static func choose(_ decisions: [MuseAlwaysPlanner.Decision]) -> Int? {
        decisions.firstIndex(of: .always) ?? decisions.firstIndex {
            if case .task = $0 { return true }
            return false
        }
    }
}

/// Always Allow is a standing grant, so it is pressed only for a request that is
/// positively recognised as read-only, and never for one that mentions writing,
/// sending or changing anything. Unknown means no. Computer control is not
/// eligible here either: its cards carry generic wording, so a standing grant would
/// cover whatever the assistant does on screen later, including sending. The user can
/// decide otherwise for those cards alone, see `ScreenControl`.
enum MuseAlwaysEligibility {
    // Sending is listed as specific words. A bare 发 would also match the noun
    // 发件人 (sender), which appears on plain read-mail requests.
    static let writeTerms = ["发送", "发邮件", "发信", "发消息", "发布", "转发", "发出", "发给", "群发",
                             "写", "邮件草稿", "回复", "撰写", "创建", "新建", "删除", "移除", "修改", "编辑", "更新",
                             "更改", "上传", "移动", "归档", "退订", "订阅", "标记", "管理", "重命名", "分享", "共享", "提交",
                             "付款", "支付", "购买", "下单", "预订", "预约", "取消", "邀请", "保存", "添加", "敏感",
                             "起草", "草拟", "清空", "清除", "清理", "替换", "更换", "调整", "预定", "改到", "改为", "改成", "改期",
                             "设置", "安装", "卸载", "执行", "运行", "星标", "加入", "启用", "停用", "禁用", "开启", "关闭", "导入",
                             "复制", "恢复", "撤销", "转账", "授权", "登录", "注册", "接受", "点击", "合并", "屏蔽",
                             "check out"]
    // Whole English words, with their regular inflections.
    static let writeWords = ["send", "write", "edit", "mark", "move", "reply", "share", "post", "pay", "buy", "add", "save",
                             "order", "trash", "sent", "wrote", "written", "paid", "bought", "replies", "replied",
                             "change", "replace", "book", "reserve", "empty", "clear", "install", "run", "execute", "copy", "copies",
                             "import", "patch", "put", "set", "star", "make", "accept", "decline", "enable", "disable", "transfer",
                             "restore", "click", "fill", "join", "sign", "merge", "grant", "apply"]
    // Exact forms: the noun "drafts" also names what a read request lists.
    static let writeForms: Set<String> = ["draft", "drafting", "drafted"]
    // Long stems, matched at the start of a word.
    static let writeStems = ["creat", "delet", "remov", "modif", "updat", "unsubscrib", "subscrib", "manag", "archiv",
                             "forward", "upload", "publish", "submit", "purchas", "schedul", "cancel", "invit", "insert",
                             "renam", "compos", "sensitiv"]
    static let readTerms = ["搜索", "查看", "读取", "查找", "查询", "列出", "获取", "浏览", "访问"]
    static let readWords = ["search", "read", "view", "list", "look", "access", "get", "fetch", "find", "browse"]
    static let readStems = ["summar"]
    // Names of the computer-control request, on top of ApprovalRules.contextPhrases.
    // They are matched anywhere on the card, including the request label.
    static let computerControlTerms = ["computer control", "operate your computer", "电脑控制", "控制电脑",
                                       "操作你的电脑", "操作您的电脑", "操作电脑", "屏幕操控", "屏幕控制"]
    // Other ways to name the same request. Matching too much here only costs Always allow.
    static let computerControlPattern = "(control|operat|us)(s|e|es|ing)?(your|the|this|my)(computer|mac|desktop|screen|pc)"
        + "|(控制|操作|操控|使用|接管)(你|您)?的?(这台)?(电脑|计算机|mac|屏幕|桌面)|(电脑|计算机|屏幕|桌面)(控制|操作|操控)"
    // Button wording that contains a read verb but says nothing about the request.
    static let neutral = ["查看详情", "显示详情", "隐藏详情", "显示批准详情", "See details", "Hide details"]

    static func words(_ texts: [String]) -> [String] { RuntimeApprovalPolicy.words(texts) }
    static func inflections(_ word: String) -> Set<String> { RuntimeApprovalPolicy.inflections(word) }

    private static func matches(_ tokens: [String], words: [String], stems: [String]) -> String? {
        let forms = Set(words.flatMap(inflections))
        return tokens.first { token in forms.contains(token) || stems.contains { token.hasPrefix($0) } }
    }

    /// "reschedule" and "untrash" change something just like "schedule" and "trash".
    private static func unprefixed(_ token: String) -> String {
        if ["recreation", "recreational", "remark", "remarks"].contains(token) { return token }
        for prefix in ["re", "un"] where token.hasPrefix(prefix) { return String(token.dropFirst(prefix.count)) }
        return token
    }

    private static func requestText(_ texts: [String]) -> String {
        neutral.reduce(RuntimeApprovalPolicy.searchable(texts)) {
            $0.replacingOccurrences(of: ApprovalRules.normalize($1), with: " ")
        }
    }

    /// One spelling for names that differ only in invisible characters, spacing or letter width.
    private static func plain(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter { $0.properties.generalCategory != .format }))
            .precomposedStringWithCompatibilityMapping.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Returns the reason Always Allow must not be pressed, or nil when it may be.
    /// Forbidden wording counts anywhere in `texts`. The read verb must be in `question`,
    /// which names the permission being granted, and not merely in the name of the connector.
    static func block(_ texts: [String], question: String? = nil, connector: String? = nil,
                      rules: ApprovalRules = ApprovalRules()) -> String? {
        if let reason = forbidden(texts, rules: rules) { return reason }
        var asked = question.map { [$0] } ?? texts
        if let connector { asked = asked.map { plain($0).replacingOccurrences(of: plain(connector), with: " ", options: .caseInsensitive) } }
        let text = requestText(asked)
        return reads(asked, in: text) ? nil : "无法确认是只读请求"
    }

    /// True when there is a read verb.
    static func reads(_ texts: [String]) -> Bool { reads(texts, in: requestText(texts)) }
    private static func reads(_ texts: [String], in text: String) -> Bool {
        readTerms.contains { text.contains(ApprovalRules.normalize($0)) } || matches(words(texts), words: readWords, stems: readStems) != nil
    }

    /// Write, sensitive or Computer control wording, or more than one plain read; nil when there is none.
    static func forbidden(_ texts: [String], rules: ApprovalRules = ApprovalRules()) -> String? {
        if let term = writes(texts) { return "写入类或敏感请求（\(term)）" }
        // Checked before the read verbs: "view the page" on a Computer control card
        // describes the task and does not make the grant read-only.
        if isComputerControl(texts, rules: rules) { return "电脑控制请求只点普通允许" }
        return texts.lazy.compactMap(moreThanARead).first.map { "不是单纯的只读请求（\($0)）" }
    }

    // "Allow Yo to", "Yo wants to"
    private static let subject = "^(?i:(?:allow|let)\\s+[^\\s,]+(?:\\s+assistant)?\\s+to\\s+|allow\\s+|[^\\s,]+(?:\\s+assistant)?\\s+(?:wants|needs|would\\s+like)\\s+to\\s+)?"
    private static let reading = "(?:search|read|view|list|look|access|get|fetch|find|browse|see|check|query|summari[sz]e|review|compare|understand|learn|know)"
    private static let readingChinese = "(?:搜索|查看|读取|查找|查询|列出|获取|浏览|访问|总结|汇总|阅读|看看|看一下|了解|找到|找出|检查|核对|统计)"
    // 允许Yo在Gmail中, "Yo 想要": a name and a place, nothing else before the verb.
    private static let chineseStart = "^(?:是否)?(?:允许)?(?:[A-Za-z]{2,16}|你的助手)?(?:想要|需要|想)?(?:在[^,，、。后和并给]{0,40}?[中里上内])?(?:从[^,，、。后和并给]{1,30}?[中里上内]?)?" + readingChinese

    /// "Allow Yo to frobnicate the list" contains a read verb but does something else.
    static func startsWithRead(_ question: String) -> Bool {
        let text = plain(question)
        return text.firstMatch(subject + "(?:please\\s+)?(?i:" + reading + ")\\b") != nil || text.replacingOccurrences(of: " ", with: "").firstMatch(chineseStart) != nil
    }

    /// The question on a normal card: "Allow Yo to search Gmail", 允许Yo在Gmail中搜索邮件.
    static func isPlainQuestion(_ sentence: String) -> Bool {
        sentence.firstMatch("^(?i:allow\\s+yo\\s+to\\s+(?:search|read|view|browse)(?:\\s+(?:my|your))?)\\s+(?:(?i:emails?|messages?|mail|files|documents|calendar)(?:\\s+(?i:in)\\s+)?)?(?:\\p{Lu}\\p{L}*)?$") != nil
            || sentence.replacingOccurrences(of: " ", with: "")
                .firstMatch("^允许Yo(?:在[A-Za-z]{2,20}[中里上内])?(?:搜索|查看|读取|查找|浏览)(?:邮件|消息|文件|文档|日历|日程|页面)?$") != nil
    }

    // What is read. After "and", a comma and the like only another read or one of these may follow.
    private static let things = "(?:emails?|mail|messages|files?|documents?|docs?|events?|threads?|notes?|pages?|calendars?|contacts?|attachments?|labels?|dates?|times?|subjects?|senders?|amounts?|totals?"
        + "|folders?|spreadsheets?|sheets|slides|comments?|remarks|issues?|pull requests|reviews|reminders?|tasks?|meetings?|channels?|conversations?|contents?|details|metadata|info|information|data"
        + "|availability|schedules?|bookings|reservations|news|prices|weather|locations?|repositories|repos|branches|commits|lists?|results?|history|profiles?|users|links?|summary|summaries|reports?|items|photos|status)\\b"
    // What may follow the object: "emails from Anna", "files shared with you", "page titles".
    private static let goesOnWith = "(?:in|on|at|of|for|from|to|with|without|about|by|via|and|or|then|that|which|who|whose|where|when|while|if|as|is|are|was|were|has|have|had|not|i|you|we|they|it|he|she|after|before|between|during"
        + "|within|since|until|over|under|near|per|containing|matching|mentioning|related|regarding|concerning|sent|received|shared|named|called|titled|tagged|labell?ed|marked|created|modified|updated|assigned|attached|written|left"
        + "|due|starting|ending|happening|scheduled|planned|older|newer|larger|smaller|only|again|online|there|here|so|available|now|titles?|names?|addresses|address|ids?|counts?|numbers?|sizes?|types?|bodies|body|text|headers?"
        + "|settings|options|feeds?|views?|threads?|attachments?|properties|entries|rows?|columns?|cells?|tabs?|versions?|owners?|members|participants|attendees|invites?|requests?|updates?|changes|diffs?|alerts?|notifications?|wrote|got)\\b"
    private static let chineseObjects = "邮件|附件|文件夹|文件|文档|日历|日程|会议|消息|联系人|页面|频道|数据|笔记|表格|照片|列表|新闻|报告|网页|订单"
    private static let chineseJoints = "并|然后|随后|接着|之后|以后|后|再|同时|顺便|以便|来|去|[，,；;：:）)—]"

    // After "and", singulars such as contact, file and comment may be verbs: "find and contact Anna".
    private static let moreThings = "(?:emails|messages|files|documents|docs|events|threads|notes|pages|calendars?|contacts|attachments|labels|dates|times|subjects|senders|amounts|totals"
        + "|folders|spreadsheets|sheets|slides|comments|remarks|issues|pull requests|reviews|reminders|tasks|meetings|channels|conversations|contents|details|metadata|info|information|data"
        + "|availability|bookings|reservations|news|prices|weather|locations|repositories|repos|branches|commits|lists|results|history|profiles|users|links|summaries|reports|items|photos|status"
        + "|email(?=\\s+(?:and|or)\\b))\\b"
    private static let dates = "(?:today|yesterday|tomorrow|last|this|next|january|february|march|april|may|june|july|august|september|october|november|december"
        + "|monday|tuesday|wednesday|thursday|friday|saturday|sunday)\\b"
    private static let which = "(?:(?:the|a|an|my|your|our|their|its|all|any|other|related|recent|latest|newest|upcoming|unread|new|today's|google|gmail|calendar|email(?=\\s+(?:threads|attachments|messages|drafts|labels|addresses)\\b)|stock)\\s+)"
    private static let joints = "(?i:\\b(?:and|then|or|plus|while|before|after|by|so|via|also)\\b)|[,;&+()\\[\\]–—|]|\\s[-/]\\s|:\\s"
    private static let apps = "(?:Gmail|Outlook|Slack|Notion|Dropbox|Drive|GitHub|Google\\s+(?:Calendar|Drive|Docs|Sheets|Slides)|Calendar)(?=\\s*(?:$|,|(?:and|or|for|from|in)\\b))"
    private static let toLeads = "(?i:access|related|similar|reactions?|connected|linked|due|respect|regard)"
    private static let chineseThings = "(?:最近的?|最新的?|未读的?|相关的?|其他|所有|全部|你的|您的|我的|来自|关于|包括)*(?:邮件|附件|文件夹|文件|文档|日历|日程|会议|消息|信息|联系人|内容|详情|日期|时间|金额|主题|发件人|收件人|标题"
        + "|页面|频道|数据|笔记|表格|照片|列表|天气|新闻|历史|状态|结果"
        // Verbs too, unless nothing follows them.
        + "|(?:提醒|标签|评论|任务|链接|记录|报告|安排)(?=$|的|[和与及、]))"
    // After these only a verb can follow, after the others also a noun.
    // 最后一封, 今后一周, 最后的: "last" and "coming", not "and finally".
    private static let lastOnes = "(?<=[最今前]后)(?:的|天|周|月|年|[一二两三四五六七八九十几0-9]+ ?(?:封|个|次|条|份|张|周|天|月|年|页|批|位|名|场|段|句|篇|部))"
    private static let chineseVerbJoints = "并|然后|随后|接着|之后|以后|(?<!背)后(?!台|续|面|端|" + lastOnes + ")|再|同时|顺便|以便(?!回答(?:你|您)的问题)|(?<!未|原|本|近|以|往)来(?!自|源|往|信)|(?<!过)去(?!年)|[，,；;：（()）—]|:(?=\\s|\\p{Han})"
    private static let chineseNounJoints = "和|与(?!会|[^,，。]{1,12}(?:相关|有关))|(?<!涉|普)及(?!时)|、"
    // Rows of the details: names, plain values, search operators, and API methods that read.
    // Only keys that choose what is read or how it is listed: "visibility=public" and "action=close_account"
    // are rows too, and links and paths can do anything.
    private static let key = "(?i:from|in|is|has|label|labelIds?|category|filename|subject|before|after|since|until|newer|older|newer_than|older_than|larger|smaller|max|max_?results|limit|page|page_?size|per_page|page_?token"
        + "|order|order_?by|sort|sort_?by|q|query|search|start|end|date|time_?min|time_?max|updated_?min|created_?after|time_?zone|tz|single_?events|show_?deleted|fields|format|alt|corpora|spaces|mime_?type|supports_?all_?drives|include_?spam_?trash|channel|filter|range|repo|state(?=.(?:open|closed|all)$)|(?:message|thread|event|calendar|file|page|draft|spreadsheet|channel|database|block)_?id|user_?id(?=.me$))"
    private static let read = "(?:list|get|search|history|read|query|fetch|find|info)"
    private static let readable = "(?:messages?|emails?|threads?|drafts?|labels?|events?|files?|folders?|documents?|docs?|pages?|spreadsheets?|values|calendars?|contacts?|settings|profile|channels?|conversations?|comments?|issues?|notes?|tasks?|reminders?|posts?"
        + "|items?|results?|attachments?|details|metadata|info|databases?|blocks?|scheduled|shared|recent|latest|unread|all|gmail|outlook|notion|slack|drive|calendar|google|inbox)"
    // users.messages.list, but not accounts.close.info: the last part reads what stands before it.
    private static let readMethod = "/?(?:[A-Za-z0-9_-]+[./])*(?i:" + readable + "|users|people|connections|freebusy|calendarList|repos|pulls|drives|revisions|changes|web|search)[./]" + read + "(?:[A-Z][A-Za-z]*)?"
    private static let path = "(?i:GET)\\s+(?:/(?:repos/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/" + readable + "|api|gmail|calendar|drive|v[1-9][0-9]?|users|me|primary|search|list|query|threads|[A-Za-z0-9_-]*[0-9][A-Za-z0-9_-]{5,}|\\{[A-Za-z_]+\\}|" + readable + "))+/?"
    private static let row = "^(?:[0-9][0-9.,:-]*|(?:-?" + key + "|(?i:to)(?=:me\\b))[:=][^\\s\\p{Han}&]+(?:\\s+-?(?:" + key + "|(?i:to)(?=:me\\b))[:=][^\\s\\p{Han}&]+)*"
        + "|(?i:max(?:imum)?)\\s+(?:[0-9]+|(?i:size|count|" + readable + "))|(?i:page size|host|method|path|policy|action|search|query|connector|account|limit|details|scope|type|service|name|subject|label|labels|date|folder|calendar)"
        + "|(?i:gmail|outlook|slack|notion|google|google drive|google calendar|drive|dropbox|github|primary|inbox|me|true|false|none)"
        + "|" + path + "|(?i:https?://)[A-Za-z0-9.-]+/?|/?[A-Za-z0-9_-]+(?:[./][A-Za-z0-9_-]+)*[./](?:com|org|net|ai|io)|" + readMethod + "|" + actionKey + "(?:" + readMethod + "|(?i:" + read + "(?:[_-]" + readable + "){1,4}))"
        + "|主机|方法|路径|政策|策略|连接器|操作|动作|参数|详情|任务|账号|账户|发件人|收件人|主题|标题|搜索|数量|日期|时间|最多[\\p{Han}]{1,4})$"
    // "Host: api.notion.com" in one text.
    private static let rowName = "^(?i:host|method|path|policy|action|主机|方法|路径|政策|操作)\\s*[:：]\\s*(?=\\S)"
    // "action=create_draft"
    private static let actionKey = "(?i:action|method|operation|tool|command)[:=]"
    // The title of the chat a task comes from says nothing about the permission.
    private static let origin = "^此任务来自(?:旁聊|侧聊)(?:“[^”]*”)?$|^(?i:this task comes from a side chat)(?:\\s*[“\"][^”\"]*[”\"])?$"
    private static let extraWords = ["restart", "reboot", "terminate", "kill", "stop", "deploy", "upgrade", "downgrade", "wire", "ping", "notify", "whatsapp", "venmo", "zelle", "destroy", "purge",
                                     "erase", "wipe", "drop", "reset", "rotate", "shut", "quit", "unsub", "nuke", "rollback", "call", "scale", "phone", "approve", "rsvp"]
    private static let extraChinese = "重启|停止|终止|部署(?!日志|状态|记录|文档|历史)|升级|回滚(?!日志|记录|历史)|订票|买入|卖出|开通|销毁|留言给|打电话|呼叫|搞定|还款(?!记录|提醒|日|计划|通知|邮件|明细)|缴纳|代扣|(?<!可)联系(?!人|方式|信息)|私聊(?!记录|列表)|杀(?!毒)|[扩缩]容|申请|还(?:花呗|白条|钱|贷)|支出(?!记录|明细|情况|报告|统计)|退货(?!政策|记录|规则)|订房|[@＠]\\p{Han}|外卖(?!订单|记录|平台)|(?:通知|提醒)(?=[他她它\\p{Han}])(?!邮件|设置|中心|列表|记录|事项|历史|内容|消息|和|与|及|的|里|中|时间)|[把给替向](?!我|你|您)"
    static let longest = 4_000

    /// An action in words the write list does not know, or nil.
    static func extra(_ text: String) -> String? {
        let search = RuntimeApprovalPolicy.searchable([text])
        if let match = search.firstMatch(extraChinese) { return String(search[match]) }
        return matches(words([text]), words: extraWords, stems: [])
    }

    /// The part of a text that goes beyond one plain read, or nil. Every sentence has to start by
    /// reading or be a known row of the details, and unknown wording counts as an action.
    private static func moreThanARead(_ text: String) -> String? {
        if isKnownLabel(text) { return nil }
        guard text.count <= longest else { return "文字过长" }
        return sentences(text).compactMap(beyondReading).first
    }

    /// The sentences no rule can place. A plain read is known, and so is an ordinary write on something
    /// harmless such as "create a draft" (see `OrdinaryWrites`), but not "sign the lease", not what follows it, and not a write under a question that only reads:
    /// the question names less than the card will do. On a Computer control card every task is unfamiliar, because the card allows more
    /// than it says. `placed` names wording another rule has already judged.
    static func unfamiliar(_ texts: [String], question: String, knownApp: Bool = true, placed: (String) -> Bool = { _ in false }) -> [String] {
        let anyTask = isComputerControl(texts), onlyReads = writes([question]) == nil && startsWithRead(plain(question))
        var out: [String] = [], value = false
        func add(_ sentence: String) { if !out.contains(sentence) { out.append(sentence) } }
        for text in texts {
            // "Title", "Search" and the like: what stands behind them was typed, not asked for.
            if value { value = false; continue }
            value = plain(text).firstMatch(typed) != nil
            if value || isKnownLabel(text) { continue }
            guard text.count <= longest else { add(String(text.prefix(200))); continue }
            for sentence in sentences(text) where sentence.firstMatch(shown) == nil {
                if Script.foreign(sentence) { add(sentence); continue }
                if isComputerControl([sentence]) {
                    if sentence.firstMatch(computerTask) != nil { add(sentence) }
                } else if placed(sentence) {
                    let others = pieces(sentence).filter { !placed($0) }
                    if !others.isEmpty, others.contains(where: { !isOrdinary($0) }) || !OrdinaryWrites.fit(others, continues: true) { add(sentence) }
                } else if extra(sentence) != nil || beyondReading(sentence) != nil {
                    let ordinaryWrite = extra(sentence) == nil && writes([sentence]) != nil && !anyTask && !onlyReads && !goesOn(sentence)
                        && knownApp && OrdinaryWrites.fit(pieces(sentence.replacingMatches(rowName + "|^" + actionKey, with: "").replacingMatches("与[我你您](?:共享|分享)的", with: "")))
                    if !ordinaryWrite { add(sentence) }
                }
            }
        }
        return out
    }

    private static let typed = "^(?i:to|cc|bcc|search|query|title|subject|location|body|message id|calendar id|event id|file id|thread id|page id|time ?zone|start|end)\\s*[:：]?$"
        + "|^(?:收件人|抄送|搜索|搜索词|关键词|标题|主题|地点|位置|正文|内容|时区|开始|结束|开始时间|结束时间)[:：]?$"
    static let shown = "^(?i:just now|(?:[0-9]+|an?) (?:seconds?|minutes?|mins?|hours?|days?) ago|risk|pending|waiting for approval)$|^(?:风险|刚刚|等待批准|待批准|[0-9]+\\s*(?:秒|分钟|小时|天)前)$"
    // "use your computer to answer Anna", 用电脑回复
    private static let computerTask = "(?i:\\b(?:computer|mac|desktop|screen|pc|browser)(?:\\s+(?:to|and|for|then|by)\\s+|\\s*[,:;(–—-]\\s*)\\S)|(?:电脑|计算机|屏幕|桌面)[，,：:；;（(—]*(?!控制|操作|操控|屏幕)\\p{Han}{2,}"
    private static let plainWrites = "(?i:create|edit|delete|update|modify|add|remove|move|rename|copy|save|label|archive|mark|organi[sz]e|draft|write)\\b|(?:创建|新建|编辑|删除|更新|修改|添加|移除|移动|重命名|复制|保存|归档|标记|整理|起草)"

    /// "Create a draft and phone Anna", "use Chrome to book the flight": more than one ordinary write.
    private static func goesOn(_ sentence: String) -> Bool {
        sentence.replacingMatches(subject, with: "").firstMatch("^(?i:use)\\b.*\\b(?i:to)\\s") != nil || pieces(sentence).dropFirst().contains { !goesWith($0) }
    }

    /// The parts between "and", commas and the like.
    private static func pieces(_ sentence: String) -> [String] {
        let line = sentence.replacingMatches(subject, with: "")
        let joints = line.firstMatch("\\p{Han}") == nil ? self.joints : self.joints + "|" + chineseVerbJoints + "|和"
        return line.replacingMatches(joints, with: "\n").components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// What may follow the first write: another ordinary one, a read, or more of its object.
    private static func goesWith(_ piece: String) -> Bool {
        piece.firstMatch("^(?:(?i:" + reading + "\\b|" + which + "|" + moreThings + "|" + dates + ")|" + readingChinese + "|" + chineseThings + "|" + plainWrites + "|[0-9])") != nil
    }

    private static func isOrdinary(_ piece: String) -> Bool { extra(piece) == nil && (goesWith(piece) || beyondReading(piece) == nil || writes([piece]) != nil) }

    /// "check the calendar" after "create a draft and": a plain read that names no write. A draft and
    /// shared files may be read.
    static func isRead(_ piece: String) -> Bool {
        startsWithRead(piece) && beyondReading(piece) == nil && writes([piece.replacingMatches("(?i:\\bdrafts?\\b)|共享|分享", with: "")]) == nil
    }

    static func isKnownLabel(_ text: String) -> Bool {
        MuseApprovalPolicy.requestLabel(text) || ApprovalRules.equals(text, ApprovalRules.alwaysLabels + ApprovalRules.denyLabels + MuseApprovalPolicy.ordinaryAllow + ["更多允许选项"])
    }

    static func sentences(_ text: String) -> [String] {
        neutral.reduce(text) { $0.replacingOccurrences(of: $1, with: "\n") }.replacingMatches("[.](?=\\s|$)|[!?。！？…]", with: "\n").components(separatedBy: .newlines)
            .map(plain).filter { !$0.isEmpty && $0.firstMatch("^(?i:query|search|搜索词)\\s*[:：]") == nil }
    }

    private static func beyondReading(_ label: String) -> String? {
        if label.firstMatch(origin) != nil { return nil }
        if let term = extra(label) { return term }
        let sentence = label.replacingMatches(rowName, with: "")
        if sentence.firstMatch(row) != nil { return nil }
        // "view=public", "get.account.closed": a row only looks like a sentence that reads.
        guard startsWithRead(sentence), !sentence.contains("="),
              sentence.replacingMatches(subject, with: "").firstMatch("^(?:(?i:" + reading + ")|" + readingChinese + ")(?:[^\\s:./]*[:./][^\\s:.]|-[^\\s-]+-)") == nil else { return String(sentence.prefix(20)) }
        // "Anna and Bob", "Drive, Slack": one more name after a name is one more thing to read.
        let line = sentence.replacingMatches(subject, with: "")
            .replacingMatches("(?<=[\\p{L}])\\s*(?:,|(?:,\\s*)?\\b(?:and|or)\\b)\\s*" + apps, with: "")
            .replacingMatches("(\\b(?:from|in|for|with)\\s+\\p{Lu}\\p{Ll}+)\\s+(?:and|or)\\s+\\p{Lu}\\p{Ll}+$", with: "$1")
        func found(_ pattern: String) -> String? { line.firstMatch(pattern).map { String(line[$0]).trimmingCharacters(in: .whitespaces) } }
        // The rest of a sentence that stops at "and" is in the next label.
        let english = found("(?i:\\b(?:and|then|or|plus|to|by|please))$|(?:并|和|然后|再|与)$")
            ?? found("(?:" + joints + ")\\s*(?!\\s|$|" + joints + "|(?i:" + reading + "\\b(?!\\s+in\\b)|" + which + "|" + moreThings + "|" + dates + ")|(?<=,\\s|,)[0-9]|(?<=before |after )[0-9]|\\p{Han})\\S+")
            ?? found("(?<!\\b" + toLeads + "\\s)(?i:\\bto)\\s+(?!(?i:" + reading + "\\b|" + dates + "|me\\b|you\\b|us\\b|answer your question$)|[0-9])\\S+")
            ?? found("(?i:\\b(?:get(?:s|ting)?|list(?=\\s+(?:my|your|a|an|the)\\b))\\s+(?!" + which + "{0,4}" + things + "(?!.*\\b(?:out|down|off|over|away|back)\\b))\\S+)")
            ?? found("(?i:(?<!^)(?<!\\b(?:and|then|or|to|also)\\s)(?<!,\\s)\\b" + things + ")\\s+(?!(?i:" + goesOnWith + "|" + things + "|" + dates + "))[a-z][\\p{L}'’-]*")
            ?? found("(?i:\\bfetch)\\s+\\p{Lu}\\p{L}+\\s+(?i:an?|the)\\b")
        guard english == nil, line.firstMatch("\\p{Han}") != nil else { return english }
        return found("获取(?!\\s*[A-Za-z ]{0,20}[中里上]?的?(?:后台|最近的?|最新的?)?\\s*" + chineseThings + ")\\S{0,6}")
            ?? found("(?:" + chineseObjects + ")(?!" + chineseObjects + "|[夹的里内和与及、“（(]|中(?!止|断)|[上下](?=的|面|方)|是否|有没有|标题|名称|标签|大小|数量|正文|列表|内容|详情|安排|记录|更新|情况|信息|提醒|通知|设置|地址|编号|类型|" + chineseJoints + ")\\p{Han}{1,6}")
            ?? found("(?:" + chineseVerbJoints + ")\\s*(?!\\s|$|" + chineseVerbJoints + "|" + readingChinese + "|来自|关于|包括|以便回答(?:你|您)的问题)\\S{1,6}")
            ?? found("(?:" + chineseNounJoints + ")\\s*(?!\\s|$|" + chineseNounJoints + "|" + readingChinese + "|" + chineseThings + "|[A-Za-z0-9])\\S{1,6}")
    }

    /// The first write or sensitive word, or nil.
    static func writes(_ texts: [String]) -> String? {
        let text = requestText(texts)
        let tokens = words(texts)
        if let term = writeTerms.first(where: { text.contains(ApprovalRules.normalize($0)) })
            ?? tokens.first(where: writeForms.contains)
            ?? matches(tokens, words: writeWords, stems: writeStems)
            ?? matches(tokens.map(unprefixed), words: writeWords, stems: writeStems) {
            return term
        }
        return nil
    }

    static func isComputerControl(_ texts: [String], rules: ApprovalRules = ApprovalRules()) -> Bool {
        // Muse may wrap "your computer" in bidi isolates, so match without format characters.
        let text = RuntimeApprovalPolicy.searchable(texts)
        return (rules.contextPhrases + computerControlTerms).contains {
            let phrase = ApprovalRules.normalize($0)
            return !phrase.isEmpty && text.contains(phrase)
        } || text.firstMatch(computerControlPattern) != nil
    }
}

/// Requests for which Always Allow must not be tried again in this process. They are kept by
/// request, like holds and budgets: the fingerprint changes when details are opened.
struct MuseAlwaysDowngrade {
    static let capacity = 64

    func contains(_ card: MuseCard) -> Bool { contains(card.requestKey) }
    @discardableResult
    mutating func record(_ card: MuseCard, reason: String) -> Bool { record(card.requestKey, reason: reason) }

    private(set) var entries: [(request: String, reason: String)] = []

    func contains(_ request: String) -> Bool { entries.contains { $0.request == request } }
    func reason(_ request: String) -> String? { entries.first { $0.request == request }?.reason }

    /// Returns true when the request was newly recorded.
    @discardableResult
    mutating func record(_ request: String, reason: String) -> Bool {
        guard !contains(request) else { return false }
        entries.append((request, reason))
        if entries.count > Self.capacity { entries.removeFirst(entries.count - Self.capacity) }
        return true
    }
}

enum MuseAlwaysAudit {
    static let prefix = "[ALWAYS-ALLOW]"
    static let fileName = "AutoApprove-always-allow.log"

    enum Phase: String { case intent, result }
    enum Route: String { case direct = "direct-button", dropdown }

    struct Entry {
        let phase: Phase
        let time: Date
        let route: Route
        let label: String
        let summary: String
        let fingerprint: String
        let pid: Int32
        // "pending" for an intent line, otherwise the AXPress outcome.
        let result: String
        let version: String
    }

    static func timestamp(_ date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = timeZone
        return formatter.string(from: date)
    }

    static func quote(_ text: String) -> String {
        let flat = text.unicodeScalars.map { scalar -> String in
            if CharacterSet.controlCharacters.contains(scalar) || CharacterSet.newlines.contains(scalar) { return " " }
            return scalar == "\"" ? "'" : String(scalar)
        }.joined()
        return "\"\(flat)\""
    }

    static func pressResult(code: Int32) -> String { code == 0 ? "0(success)" : "\(code)(failed)" }

    /// One self-contained line: what was pressed, when, on which card.
    static func line(_ entry: Entry, timeZone: TimeZone = .current) -> String {
        [prefix, timestamp(entry.time, timeZone: timeZone), "phase=\(entry.phase.rawValue)",
         "route=\(entry.route.rawValue)", "label=\(quote(entry.label))", "axpress=\(entry.result)",
         "pid=\(entry.pid)", "fp=\(entry.fingerprint.prefix(12))", "version=\(entry.version)",
         "card=\(quote(String(entry.summary.prefix(240))))"].joined(separator: " ")
    }

    /// The press is allowed only after the intent line reached the dedicated file.
    static func mayPress(intentWritten: Bool) -> Bool { intentWritten }
}

// MARK: - Dropdown sequence (offline only; live closures are not wired yet)

enum MuseMenuRead: Equatable {
    struct Item: Equatable {
        let label: String
        let pressable: Bool
    }
    case closed
    case unreadable
    case open([Item])
}

struct MuseDropdownOperations {
    /// Full pre-press revalidation of window, card, fingerprint and permit.
    var precheck: () -> Bool
    /// AXPress on the opener. No key or pointer events anywhere in this flow.
    var pressOpener: () -> Bool
    var readMenu: () -> MuseMenuRead
    /// Writes the audit intent line for the given label; false blocks the press.
    var auditIntent: (String) -> Bool
    /// AXPress on the menu item at this index of the stable snapshot.
    var pressAlways: (Int) -> Bool
    /// AXPress on the opener again to collapse the menu.
    var collapse: () -> Bool
    var pressAllow: (() -> Bool)?
    var wait: () -> Void = {}
}

enum MuseDropdownWorkflow {
    enum Outcome: Equatable {
        case always(label: String)
        case task
        // Nothing was pressed.
        case unsent(String)
        // Something was pressed and the card must not be pressed again now.
        case skip(String)
    }

    struct Report: Equatable {
        let outcome: Outcome
        var logs: [String] = []
    }

    static let polls = 8

    static func run(_ ops: MuseDropdownOperations) -> Report {
        var logs: [String] = []
        func done(_ outcome: Outcome) -> Report { Report(outcome: outcome, logs: logs) }

        guard ops.precheck() else { return done(.unsent("展开前复核未通过，未发送动作")) }
        guard ops.pressOpener() else { return done(.skip("下拉开关 AXPress 未确认，已跳过")) }
        logs.append("已展开下拉，等待菜单内容稳定")

        var previous: [MuseMenuRead.Item]?
        var stable: [MuseMenuRead.Item]?
        var last = MuseMenuRead.closed
        for _ in 0..<polls {
            ops.wait()
            guard ops.precheck() else { return done(.skip("菜单展开后复核未通过，已跳过")) }
            last = ops.readMenu()
            if case .open(let items) = last, !items.isEmpty {
                if previous == items { stable = items; break }
                previous = items
            } else { previous = nil }
        }

        // Collapses the menu and requires two consecutive closed reads.
        func collapsed() -> Bool {
            guard ops.precheck(), ops.collapse() else { return false }
            var closed = 0
            for _ in 0..<polls {
                ops.wait()
                guard ops.precheck() else { return false }
                closed = ops.readMenu() == .closed ? closed + 1 : 0
                if closed == 2 { return true }
            }
            return false
        }
        func fallback(_ why: String) -> Report {
            logs.append("\(why)，收起菜单后回退：普通允许")
            guard collapsed() else { return done(.skip("无法确认菜单已收起，不点击回退按钮")) }
            guard let pressAllow = ops.pressAllow else { return done(.skip("没有独立的普通允许按钮，已跳过回退")) }
            guard ops.precheck() else { return done(.skip("回退前复核未通过，已跳过")) }
            return pressAllow() ? done(.task) : done(.skip("普通允许 AXPress 未确认，已跳过"))
        }

        guard let menu = stable else {
            logs.append("无法确认稳定的下拉菜单，不猜测菜单内容")
            // Pressing the opener of a menu that never appeared could open it.
            if last == .closed { return done(.skip("菜单未出现，已跳过")) }
            return done(.skip(collapsed() ? "菜单未稳定，已收起并跳过" : "菜单未稳定，且无法确认已收起，已跳过"))
        }
        let matches = menu.indices.filter { ApprovalRules.equals(menu[$0].label, ApprovalRules.alwaysLabels) }
        guard matches.count == 1, let index = matches.first else {
            return fallback(matches.isEmpty ? "菜单没有始终允许" : "菜单中有多个始终允许")
        }
        guard menu[index].pressable else { return fallback("菜单中的始终允许不可点击") }
        guard ops.precheck() else { return done(.skip("选择前复核未通过，已跳过")) }
        guard MuseAlwaysAudit.mayPress(intentWritten: ops.auditIntent(menu[index].label)) else {
            return fallback("始终允许审计记录写入失败")
        }
        // One press only. A failed press is never repeated within the attempt.
        guard ops.pressAlways(index) else { return done(.skip("菜单项始终允许 AXPress 未确认，已跳过")) }
        logs.append("已复核菜单，选择：下拉里的始终允许")
        return done(.always(label: menu[index].label))
    }
}

// MARK: - Passive capture of cards with a dropdown opener (read-only)

/// Formats and bookkeeping for structure samples of requests that show a
/// dropdown opener. Capturing only reads attributes; it never presses anything
/// and never changes what is clicked.
enum MuseCapture {
    static let folderName = "captures"
    static let maxFiles = 200
    static let maxNodes = 400

    struct Row: Equatable {
        var depth = 0
        var role = ""
        var subrole = ""
        var title = ""
        var value = ""
        var description = ""
        var enabled: Bool? = nil
        var hasPopup = false
        var expanded: Bool? = nil
        var actions: [String] = []
    }

    struct Section: Equatable {
        let heading: String
        let rows: [Row]
        // How many nodes the subtree has. A time or size limit may leave some out.
        var total: Int? = nil
    }

    struct Header: Equatable {
        let time: Date
        let fingerprint: String
        let url: String
        let version: String
        let chosen: String
        let plan: String
    }

    /// One file per fingerprint; a second one when a menu is open at that moment.
    static func fileName(fingerprint: String, menuOpen: Bool) -> String {
        let safe = fingerprint.filter { $0.isHexDigit }.prefix(16)
        return "dropdown-\(safe)\(menuOpen ? "-menu" : "").txt"
    }

    /// Captured only for a request that shows a dropdown opener and has no file yet.
    static func shouldCapture(hasOpener: Bool, alreadyCaptured: Bool) -> Bool { hasOpener && !alreadyCaptured }

    /// Keeps the page address but never a thread id, query or fragment.
    static func redact(url: String) -> String {
        var text = url
        for mark in ["?", "#"] { if let cut = text.firstIndex(of: Character(mark)) { text = String(text[..<cut]) } }
        var parts = text.components(separatedBy: "/")
        for index in parts.indices.dropFirst(3) where parts[index].count >= 8 || parts[index].contains(where: \.isNumber) {
            parts[index] = "<redacted>"
        }
        return parts.joined(separator: "/")
    }

    /// Names to delete, oldest first, so that at most `keep` files remain after one more is added.
    static func prune(existing: [(name: String, modified: Date)], keep: Int = maxFiles) -> [String] {
        let excess = existing.count + 1 - keep
        guard excess > 0 else { return [] }
        return existing.sorted { ($0.modified, $0.name) < ($1.modified, $1.name) }.prefix(excess).map(\.name)
    }

    /// A node and its descendants in display order, with depth relative to the root.
    static func subtree(of root: Int, in nodes: [MuseCardNode], limit: Int = maxNodes) -> [(index: Int, depth: Int)] {
        guard nodes.indices.contains(root) else { return [] }
        var out: [(index: Int, depth: Int)] = [(root, 0)]
        var depths = [root: 0]
        var index = root + 1
        // Children always follow their parent, so a subtree is one contiguous run.
        while index < nodes.count, out.count < limit, let parent = nodes[index].parent, let depth = depths[parent] {
            depths[index] = depth + 1
            out.append((index, depth + 1))
            index += 1
        }
        return out
    }

    private static func quote(_ text: String) -> String {
        let flat = text.unicodeScalars.map { scalar -> String in
            if CharacterSet.controlCharacters.contains(scalar) || CharacterSet.newlines.contains(scalar) { return " " }
            return scalar == "\"" ? "'" : String(scalar)
        }.joined()
        return "\"\(flat.prefix(300))\""
    }

    static func line(_ row: Row) -> String {
        var parts = [String(repeating: "  ", count: min(row.depth, 30)) + row.role + (row.subrole.isEmpty ? "" : "/\(row.subrole)")]
        if !row.title.isEmpty { parts.append("title=\(quote(row.title))") }
        if !row.value.isEmpty { parts.append("value=\(quote(row.value))") }
        if !row.description.isEmpty { parts.append("desc=\(quote(row.description))") }
        parts.append("enabled=\(row.enabled.map { "\($0)" } ?? "?")")
        parts.append("hasPopup=\(row.hasPopup)")
        parts.append("expanded=\(row.expanded.map { "\($0)" } ?? "?")")
        parts.append("actions=[\(row.actions.joined(separator: ","))]")
        return parts.joined(separator: " ")
    }

    static func render(_ header: Header, sections: [Section], timeZone: TimeZone = .current) -> String {
        var lines = ["AutoApprove dropdown capture (read-only structure sample)",
                     "time: \(MuseAlwaysAudit.timestamp(header.time, timeZone: timeZone))",
                     "fingerprint: \(header.fingerprint)",
                     "page: \(redact(url: header.url))",
                     "version: \(header.version)",
                     "chosen: \(header.chosen)",
                     "plan: \(header.plan)",
                     "nodes: \(sections.reduce(0) { $0 + $1.rows.count })"]
        for section in sections {
            lines.append("")
            let missing = section.total.map { $0 > section.rows.count ? " of \($0)" : "" } ?? ""
            lines.append("== \(section.heading) (\(section.rows.count)\(missing) nodes\(missing.isEmpty ? "" : ", TRUNCATED"))")
            lines.append(contentsOf: section.rows.map(line))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The one main-log line written for each capture.
    static func logLine(fingerprint: String, file: String, nodes: Int) -> String {
        "已保存带下拉开关的卡片结构样本：指纹 \(fingerprint.prefix(12)) · \(file) · \(nodes) 个节点"
    }
}
