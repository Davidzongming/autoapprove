import Foundation

struct ScanTimeout: Error, LocalizedError {
    var errorDescription: String? { "扫描轮次超时，已取消旧代次并释放扫描占用" }
}

// An unstructured operation may finish late. Only one completion wins; never wait for a
// cancelled/unresponsive operation before returning the timeout to the UI actor.
final class DeadlineCompletion<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Error>?
    private var timer: DispatchWorkItem?
    init(_ continuation: CheckedContinuation<Value, Error>) { self.continuation = continuation }
    func arm(after seconds: TimeInterval, error: Error = ScanTimeout(), timeout: @escaping @Sendable () -> Void) {
        let work = DispatchWorkItem { [self] in
            if resolve(.failure(error)) { timeout() }
        }
        lock.lock()
        if continuation != nil { timer = work } else { work.cancel() }
        lock.unlock()
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + max(0.001, seconds), execute: work)
    }
    @discardableResult func resolve(_ result: Result<Value, Error>) -> Bool {
        lock.lock()
        let saved = continuation
        continuation = nil
        let work = timer
        timer = nil
        lock.unlock()
        guard let saved else { return false }
        work?.cancel()
        saved.resume(with: result)
        return true
    }
}

enum AsyncDeadline {
    static func run<Value>(seconds: TimeInterval, onTimeout: @escaping @Sendable () -> Void = {},
                           operation: @escaping () async throws -> Value) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            let completion = DeadlineCompletion<Value>(continuation)
            completion.arm(after: seconds, timeout: onTimeout)
            Task {
                do { completion.resolve(.success(try await operation())) }
                catch { completion.resolve(.failure(error)) }
            }
        }
    }
}

struct ScanHealth {
    struct Ticket: Equatable { let generation: UInt64; let sequence: UInt64 }
    struct Round {
        let ticket: Ticket
        let startedAt: TimeInterval
        var phase = "读取界面"
    }
    static let roundTimeout: TimeInterval = 30
    static let heartbeatInterval: TimeInterval = 300
    private(set) var generation: UInt64 = 0
    private var sequence: UInt64 = 0
    private(set) var active: Round?
    private(set) var lastStartedAt: TimeInterval?
    private(set) var lastFinishedAt: TimeInterval?
    private(set) var completed: UInt64 = 0
    private var lastHeartbeat: TimeInterval?
    var busy: Bool { active != nil }
    mutating func begin(now: TimeInterval) -> Ticket? {
        guard active == nil else { return nil }
        sequence &+= 1
        let ticket = Ticket(generation: generation, sequence: sequence)
        active = Round(ticket: ticket, startedAt: now)
        lastStartedAt = now
        return ticket
    }
    func accepts(_ ticket: Ticket) -> Bool { active?.ticket == ticket && generation == ticket.generation }
    mutating func phase(_ value: String, ticket: Ticket) {
        if accepts(ticket) { active?.phase = value }
    }
    @discardableResult mutating func finish(_ ticket: Ticket, now: TimeInterval) -> Bool {
        guard accepts(ticket) else { return false }
        active = nil
        lastFinishedAt = now
        completed &+= 1
        return true
    }
    mutating func invalidate() {
        generation &+= 1
        active = nil
    }
    mutating func heartbeat(now: TimeInterval) -> String? {
        guard lastHeartbeat == nil || now - lastHeartbeat! >= Self.heartbeatInterval else { return nil }
        lastHeartbeat = now
        let phase = active.map { "\($0.phase)，已用 \(Int(max(0, now - $0.startedAt))) 秒" } ?? "空闲"
        return "扫描健康：代次 \(generation)，已开始 \(sequence) 轮、完成 \(completed) 轮；\(phase)；上轮起/止 \(lastStartedAt.map { String(Int($0)) } ?? "无")/\(lastFinishedAt.map { String(Int($0)) } ?? "无")（单调时钟秒）"
    }
}

/// Why a scan had to pause the run. Each cause has its own log text, so a later
/// look at the log can tell a lost permission from a changed or closed Muse.
enum PauseCause: Equatable {
    case accessibilityLost
    case processMissing
    case processTerminated
    case bundleChanged(String?)
    case pathChanged(String?)

    /// What was read about the target process; `nil` fields could not be read.
    struct Reading {
        var trusted: Bool
        var found: Bool
        var terminated = false
        var bundleID: String?
        var path: String?
    }

    static func classify(_ reading: Reading, expectedBundleID: String, expectedPath: String) -> PauseCause? {
        guard reading.trusted else { return .accessibilityLost }
        guard reading.found else { return .processMissing }
        guard !reading.terminated else { return .processTerminated }
        guard reading.bundleID == expectedBundleID else { return .bundleChanged(reading.bundleID) }
        guard reading.path == expectedPath else { return .pathChanged(reading.path) }
        return nil
    }

    var message: String {
        switch self {
        case .accessibilityLost: "辅助功能权限读取为未授权"
        case .processMissing: "找不到原来的 Muse 进程"
        case .processTerminated: "Muse 进程已退出"
        case .bundleChanged(let id): "Muse 进程的 bundle ID 不符（读到 \(id ?? "无")）"
        case .pathChanged(let path): "Muse 进程的应用路径不符（读到 \(path ?? "无")）"
        }
    }
}

struct ScanStatusLog {
    private(set) var key: String?
    mutating func change(_ newKey: String, message: String) -> String? {
        guard newKey != key else { return nil }
        key = newKey
        return message
    }
    mutating func reset() { key = nil }
}

struct WindowIdentityDiagnostic {
    let role: String?
    let subrole: String?
    let axHash: UInt64
    let pid: Int32?
    let expectedCG: UInt32?
    let matchedCG: UInt32?
    let frame: CGRect?
    var description: String {
        func clean(_ value: String?) -> String {
            String((value ?? "不可读").replacingOccurrences(of: "\n", with: " ").prefix(80))
        }
        let bounds = frame.map { "\(coordinateKey($0.minX)),\(coordinateKey($0.minY)),\(coordinateKey($0.width)),\(coordinateKey($0.height))" } ?? "不可读"
        return "role=\(clean(role)),subrole=\(clean(subrole)),AXhash=\(axHash),pid=\(pid.map(String.init) ?? "不可读"),候选CG=\(expectedCG.map(String.init) ?? "无"),同几何CG=\(matchedCG.map(String.init) ?? "不可确认（可能不在当前 Space）"),frame=\(bounds)"
    }
}

// Keep the established computer-control matcher and its ambiguity checks. Never broaden
// generic Allow to cover purchases, messaging or production approvals across other chats.
enum RuntimeApprovalPolicy {
    static func permits(_ texts: [String]) -> Bool {
        let text = searchable(texts)
        let prohibited = ["purchase", "payment", "checkout", "buy now", "send message", "send email",
                          "production", "付款", "支付", "购买", "发消息", "发送消息", "发送邮件", "生产批准", "生产环境",
                          // Wording Muse itself uses on connector cards and permission pages.
                          "发邮件", "发信息", "发短信", "退订", "send mail", "send an email", "send a message",
                          "unsubscribe"]
        return !prohibited.contains { text.contains(ApprovalRules.normalize($0)) } && sendTerm(texts) == nil
    }

    // Sending is a red line whatever is being sent and however the card words it
    // ("发送草稿", "Send the draft", "Reply to …"). The phrase list above only knows
    // fixed pairs such as 发送邮件, so a send verb on its own is matched here.
    // Specific words only: a bare 发 would also match the noun 发件人 (sender).
    static let sendTerms = ["发送", "发出", "发给", "发信", "发消息", "发邮件", "发短信", "寄出", "寄给", "群发", "转发",
                            "回复", "回信", "答复"]
    // Whole English words, with their regular inflections.
    static let sendWords = ["send", "sent", "resend", "resent", "reply", "replies", "replied", "forward", "respond"]

    /// The send wording found on the card, or nil when there is none.
    static func sendTerm(_ texts: [String]) -> String? {
        let text = searchable(texts)
        if let term = sendTerms.first(where: { text.contains(ApprovalRules.normalize($0)) }) { return term }
        let forms = Set(sendWords.flatMap(inflections))
        return words(texts).first { forms.contains($0) }
    }

    /// Lowercased ASCII words; camelCase and dotted API names are split.
    static func words(_ texts: [String]) -> [String] {
        var out: [String] = []
        var current = ""
        var previousLower = false
        for scalar in texts.joined(separator: " ").unicodeScalars {
            let letter = scalar.isASCII && CharacterSet.letters.contains(scalar)
            let upper = letter && CharacterSet.uppercaseLetters.contains(scalar)
            if !letter || (upper && previousLower) {
                if !current.isEmpty { out.append(current.lowercased()) }
                current = ""
            }
            if letter { current.unicodeScalars.append(scalar) }
            previousLower = letter && !upper
        }
        if !current.isEmpty { out.append(current.lowercased()) }
        return out
    }

    static func inflections(_ word: String) -> Set<String> {
        var forms: Set<String> = [word, word + "s", word + "ed", word + "ing"]
        if word.hasSuffix("e") { forms.formUnion([word + "d", String(word.dropLast()) + "ing"]) }
        return forms
    }

    /// Normalized text with invisible format characters removed. Muse wraps
    /// variable parts of a sentence in bidi isolates, which must not split a term.
    static func searchable(_ texts: [String]) -> String {
        let joined = texts.joined(separator: " ").unicodeScalars
            .filter { $0.properties.generalCategory != .format }
        return ApprovalRules.normalize(String(String.UnicodeScalarView(joined)))
    }
    static func selectAX(controls: [ApprovalControl], texts: [String], frame: CGRect, rules: ApprovalRules) -> PlanResult {
        guard permits(texts) else { return .unsafe("检测到付款、发消息或生产相关内容，不自动批准") }
        return PromptPlanner.selectAX(controls: controls, texts: texts, frame: frame, rules: rules)
    }
    static func selectOCR(_ regions: [TextRegion], rules: ApprovalRules, frame: CGRect) -> PlanResult {
        guard permits(regions.filter { $0.confidence >= 0.4 }.map(\.text)) else {
            return .unsafe("检测到付款、发消息或生产相关内容，不自动批准")
        }
        return OCRMatcher.plan(regions, rules: rules, frame: frame)
    }
}

// Two successive rounds share the same start window, allowing the stable-pair gate to
// complete even when an unusually large AX tree consumes most of the round budget.
enum ExposedWindowOrder {
    static func rotated<T>(_ values: [T], offset: Int) -> [T] {
        guard !values.isEmpty else { return [] }
        let start = max(0, offset) % values.count
        return Array(values[start...]) + Array(values[..<start])
    }
}
