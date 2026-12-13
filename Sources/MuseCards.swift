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
    let fingerprint: String
    let summary: String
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

    struct Result {
        var cards: [MuseCard] = []
        var redline = 0
        var incomplete = 0
        var pending = false
    }

    static func isMainChat(_ url: URL) -> Bool {
        url.scheme == "https" && url.host == "muse.ai" && url.port == nil && url.user == nil
            && url.password == nil && (url.path.isEmpty || url.path == "/")
    }

    static func requestLabel(_ label: String) -> Bool {
        let normalized = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized.hasPrefix("approval request for ") || normalized.hasSuffix("的批准请求")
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

    static func inspect(_ nodes: [MuseCardNode], webArea: Int) -> Result {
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
        for request in requests {
            // If a parent wraps multiple real requests, process the inner
            // requests independently and never concatenate their controls.
            if requests.contains(where: { contains($0, under: request, in: nodes) }) { continue }
            let subtree = visible.filter { contains($0, under: request, in: nodes) }
            let allText = nodes[request].labels + subtree.flatMap { nodes[$0].labels }
            guard RuntimeApprovalPolicy.permits(allText) else {
                result.redline += 1
                continue
            }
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
            let summary = ([nodes[request].labels.first(where: requestLabel)].compactMap { $0 } + body)
                .map { $0.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? " " : String($0) }.joined() }
                .joined(separator: " ")
            result.cards.append(MuseCard(container: request, allow: allow.first, always: always.first,
                                         opener: openers.count == 1 ? openers[0] : nil, fingerprint: digest,
                                         summary: String(summary.prefix(240))))
        }
        return result
    }
}

enum MuseOwnerReport: Equatable {
    case expectedWindow, application, unavailable, other
}

enum MuseOwnership {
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

    mutating func observe(window: PromptWindowIdentity, present: Set<String>) -> Bool {
        var expected = prompt
        expected.cardFingerprint = nil
        guard expected.mayReferToSameWindow(as: window) else { missing = 0; return false }
        missing = present.contains(fingerprint) ? 0 : missing + 1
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
                       downgraded: Bool) -> Decision {
        if hasAlways {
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

/// Cards for which Always Allow must not be tried again in this process.
struct MuseAlwaysDowngrade {
    static let capacity = 64
    private(set) var entries: [(fingerprint: String, reason: String)] = []

    func contains(_ fingerprint: String) -> Bool { entries.contains { $0.fingerprint == fingerprint } }
    func reason(_ fingerprint: String) -> String? { entries.first { $0.fingerprint == fingerprint }?.reason }

    /// Returns true when the fingerprint was newly recorded.
    @discardableResult
    mutating func record(_ fingerprint: String, reason: String) -> Bool {
        guard !contains(fingerprint) else { return false }
        entries.append((fingerprint, reason))
        if entries.count > Self.capacity { entries.removeFirst(entries.count - Self.capacity) }
        return true
    }
}

enum MuseAlwaysAudit {
    static let prefix = "[ALWAYS-ALLOW]"
    static let fileName = "MuseClicker-always-allow.log"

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
