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
    /// `onFinish` receives the operation's value before the caller does, and also when the
    /// deadline has already passed and the caller will never see it.
    static func run<Value>(seconds: TimeInterval, onTimeout: @escaping @Sendable () -> Void = {},
                           onFinish: @escaping (Value) async -> Void = { _ in },
                           operation: @escaping () async throws -> Value) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            let completion = DeadlineCompletion<Value>(continuation)
            completion.arm(after: seconds, timeout: onTimeout)
            Task {
                do {
                    let value = try await operation()
                    await onFinish(value)
                    completion.resolve(.success(value))
                }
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
    case appMissing

    /// What was read about the target process; `nil` fields could not be read.
    struct Reading {
        var trusted: Bool
        var found: Bool
        var terminated = false
        var bundleID: String?
        var path: String?
    }

    /// The app on disk, checked before every scan: what is wrong at the chosen path, if anything.
    static func installed(exists: Bool, movedTo: String?, bundleID: String?, expectedBundleID: String) -> PauseCause? {
        guard exists else { return .appMissing }
        if let movedTo { return .pathChanged(movedTo) }
        return bundleID == expectedBundleID ? nil : .bundleChanged(bundleID)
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
        case .bundleChanged(let id): "Muse 的 bundle ID 不符（读到 \(id ?? "无")）"
        case .pathChanged(let path): "Muse 的应用路径不符（读到 \(path ?? "无")）"
        case .appMissing: "所选路径下已没有 Muse"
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

/// What a scan round does before it reads anything.
enum ScanPrecheck: Equatable {
    case proceed, wait(String), pause(PauseCause)

    /// Muse having quit, or being about to (its details can no longer be read), does not need
    /// the user: the next tick waits for it. A lost permission or a different app does.
    static func decide(active: Bool, cause: PauseCause?) -> ScanPrecheck {
        guard active else { return .wait("本轮扫描已取消") }
        switch cause {
        case nil: return .proceed
        case .processMissing, .processTerminated, .bundleChanged(nil), .pathChanged(nil): return .wait(cause?.message ?? "")
        case let cause?: return .pause(cause)
        }
    }
}

/// Which pending cards already have a line in the log. With several cards on screen the scan
/// rotates between them, so remembering only the last one would log every turn.
struct CandidateLog {
    private var logged: Set<String> = []

    /// True when this card has no line yet. Cards no longer on screen are forgotten.
    mutating func isNew(_ key: String, current: [String]) -> Bool {
        logged.formIntersection(current)
        return logged.insert(key).inserted
    }
    mutating func reset() { logged = [] }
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
    static func permits(_ texts: [String]) -> Bool { redTerm(texts) == nil }

    /// The wording that makes this card a real send, payment, unsubscribe or production change, or
    /// nil when there is none. No setting reaches this function: such a card is never pressed.
    static func redTerm(_ texts: [String]) -> String? {
        let text = searchable(texts)
        let prohibited = ["purchase", "payment", "buy now", "send message", "send email",
                          "付款", "支付", "购买", "发消息", "发送消息", "发送邮件", "生产批准", "生产环境",
                          // Wording Muse itself uses on connector cards and permission pages.
                          "发邮件", "发短信", "退订", "send mail", "send an email", "send a message",
                          "unsubscribe", "取消订阅", "下单", "订购", "转账", "转帐", "汇款", "打款", "缴费", "结账", "买票", "购票",
                          "生产服务器", "生产数据库", "生产系统", "生产集群", "部署到生产"]
        if let term = prohibited.first(where: { text.contains(ApprovalRules.normalize($0)) }) { return term }
        let tokens = words(texts)
        // "Best Buy" is a shop and 生产库存 is stock, not a production database.
        let named = tokens.indices.filter { !($0 > 0 && tokens[$0] == "buy" && tokens[$0 - 1] == "best") }.map { tokens[$0] }
        if let word = named.first(where: isProhibited) { return word }
        if mentions(purchasePhrases, in: tokens) { return "order/transfer" }
        if text.range(of: "生产库(?!存)", options: .regularExpression) != nil { return "生产库" }
        if sentences(texts).contains(where: checksOut) { return "check out" }
        if let match = text.range(of: "买了?\(quantity)(张|件|个|份|台|本)", options: .regularExpression) { return String(text[match]) }
        return sendTerm(texts) ?? MessageRecipient.sendTerm(texts)
    }

    // Whole English words, so that "display" is not "pay". "order" and "transfer" are
    // too common on their own ("in order to") and only count with an object.
    // Past forms such as "paid" describe a record ("search paid invoices"), not a payment.
    static let prohibitedWords: Set<String> = ["pay", "pays", "paying", "buy", "buys", "buying", "purchasing",
                                               "unsubscribing", "prod"]
    // Matched inside one word: "reproduction" is not "production".
    private static func isProhibited(_ word: String) -> Bool {
        prohibitedWords.contains(word) || word.contains("checkout")
            // Only at the start of a word: "preproduction" contains "reproduction" too.
            || (word.hasPrefix("reproduction") ? word.dropFirst("reproduction".count) : word[...]).contains("production")
    }
    static let purchasePhrases: [(verbs: Set<String>, objects: Set<String>)] = [
        (["place", "places", "placing", "submit", "submits", "submitting"], ["order", "orders", "the order", "an order", "your order", "my order"]),
        (["transfer", "transfers", "transferring", "wire", "wires", "wiring"], ["money", "funds", "the money", "the funds"]),
    ]

    /// "check out" means paying unless it is followed by something to look at
    /// ("check out the latest events") that is not a cart or an order.
    private static func checksOut(_ tokens: [String]) -> Bool {
        tokens.indices.dropLast().contains { index in
            guard ["check", "checks", "checking"].contains(tokens[index]), ["out", "outs"].contains(tokens[index + 1]) else { return false }
            let next = tokens.dropFirst(index + 2).prefix(6)
            let looking: Set<String> = ["the", "this", "these", "those", "that", "what", "how", "why", "whether", "some", "which"]
            let bought: Set<String> = ["cart", "carts", "basket", "bag", "order", "orders", "item", "items", "purchase", "purchases"]
            return tokens[index + 1] == "outs" || !looking.contains(next.first ?? "") || next.contains(where: bought.contains)
                || (index >= 1 && ["click", "press", "tap", "choose", "select"].contains(tokens[index - 1]))
                || (index >= 2 && tokens[index - 1] == "to" && ["proceed", "continue", "ready", "go"].contains(tokens[index - 2]))
        }
    }

    /// The words of each sentence or clause. A label is a unit of its own; when it goes on in
    /// lower case it may also continue the one before, so both readings are returned.
    static func sentences(_ texts: [String]) -> [[String]] {
        let pieces = texts.flatMap { $0.components(separatedBy: .newlines) }
        var joined = ""
        for piece in pieces {
            let first = piece.unicodeScalars.first { $0.properties.generalCategory != .format && $0 != " " }
            joined += (first.map { ("a"..."z").contains($0) } == true ? " " : "\n") + piece
        }
        return (pieces + joined.components(separatedBy: .newlines)).flatMap {
            $0.components(separatedBy: CharacterSet(charactersIn: ".!?。！？;；,，、…"))
        }.map { words([$0]) }
    }

    /// True when a verb is directly followed by one of its objects.
    private static func mentions(_ phrases: [(verbs: Set<String>, objects: Set<String>)], in tokens: [String]) -> Bool {
        tokens.indices.contains { index in
            let next = tokens.dropFirst(index + 1).prefix(2)
            guard let first = next.first else { return false }
            return phrases.contains {
                $0.verbs.contains(tokens[index]) && ($0.objects.contains(first) || $0.objects.contains(next.joined(separator: " ")))
            }
        }
    }

    // Sending is a red line whatever is being sent and however the card words it
    // ("发送草稿", "Send the draft", "Reply to …"). The phrase list above only knows
    // fixed pairs such as 发送邮件, so a send verb on its own is matched here.
    // Specific words only: a bare 发 would also match the noun 发件人 (sender).
    static let sendTerms = ["发送", "发消息", "发邮件", "发短信", "寄出", "寄给", "群发", "转发",
                            "回复", "答复"]
    // Whole English words, with their regular inflections.
    static let sendWords = ["send", "sent", "resend", "resent", "reply", "replies", "replied", "forward", "respond"]

    // "email", "message" and "text" are usually nouns. They count as verbs only in front of
    // a recipient ("email the landlord"), not in "read the email from the landlord".
    private static let messageVerbs: Set<String> = ["email", "message", "mail", "text"]
    private static let messagingVerbs: Set<String> = ["emailing", "messaging", "mailing", "texting"]
    private static let recipients: Set<String> = ["the", "him", "her", "them", "us", "me", "everyone"]
    // Words that make the next one a noun: "read the email the landlord wrote". "her" is not
    // among them ("let her email the landlord"), and "first" only counts after "the".
    static let determiners: Set<String> = ["the", "a", "an", "this", "that", "your", "my", "his", "their", "our", "its", "s",
                                                   "each", "every", "any", "which"]
    static let nounLeads: Set<String> = determiners.union(
        ["latest", "newest", "new", "unread", "recent", "oldest", "previous", "original", "of", "from", "for", "by", "via", "about",
         "read", "open", "view", "find", "search", "summarize", "get", "fetch", "see", "show", "list"])

    private static func messagesSomeone(_ tokens: [String]) -> Bool {
        tokens.indices.dropLast().contains { index in
            guard recipients.contains(tokens[index + 1]) else { return false }
            if messagingVerbs.contains(tokens[index]) { return true }
            guard messageVerbs.contains(tokens[index]) else { return false }
            guard index > 0 else { return true }
            if ["first", "last", "next"].contains(tokens[index - 1]) { return index < 2 || !determiners.contains(tokens[index - 2]) }
            return !nounLeads.contains(tokens[index - 1])
        }
    }

    // 发 followed by a quantity, an object or a recipient: 发一封邮件, 发个短信, 发到群里, 发我.
    private static let quantity = "(一|两|二|三|四|五|六|七|八|九|十|几|这|那|某|每|[0-9])*"
    private static let sendPattern = "(发|寄)(了|过)?\(quantity)(封|条|个|份|则|张|篇|些)|回(了|过)?\(quantity)(封|条)"
        + "|发(出|给|信|到|往|至|回|我|你|您|他|她|文件|图片|照片|附件|通知|邀请|私信|微信)|回(邮件|消息|短信)"
    // Compounds whose last character is 发 or 回 but which send nothing (开发, 触发, 返回).
    // The character in front decides: 调研|发到群里, 分开|发 and 标签|发 do send. In doubt it is sending.
    private static let compounds = "(?<![公分拆打展离避])开发|(?<![调教科钻])研发|(?<!接)触发|(?<![指索牵吸导])引发"
        + "|激发|启发|爆发|突发|(?<![一这那两整大每几])批发|颁发|沙发|(?<!开)始发|(?<![标书])签发|并发(?=个数|数|量)"
        + "|(?<![取拿导找列挑选调写做输提抽截转划画整])出发|返回|撤回|找回|取回|收回|退回|召回|驳回"
    // 发出, 发给, 发信 and 回信 always count, except in these phrases when nothing after them is given to anyone.
    private static let certainTerms = ["发出", "发给", "发信", "回信"]
    private static let harmless = "((?<![公分拆打展离避])开发|(?<![调教科钻])研发)(信息|给出)(?![^,.!?;。]*给)"
        + "|(返回|撤回|找回|取回|收回|退回|召回|驳回)信"

    /// The send wording found on the card, or nil when there is none.
    static func sendTerm(_ texts: [String]) -> String? {
        let text = searchable(texts)
        if let term = sendTerms.first(where: { text.contains(ApprovalRules.normalize($0)) }) { return term }
        let certain = text.replacingOccurrences(of: harmless, with: "·", options: .regularExpression)
        if let term = certainTerms.first(where: certain.contains) { return term }
        let plain = withoutCompounds(text)
        if let match = plain.range(of: sendPattern, options: .regularExpression) { return String(plain[match]) }
        let forms = Set(sendWords.flatMap(inflections))
        let tokens = words(texts)
        return tokens.first { forms.contains($0) } ?? (sentences(texts).contains(where: messagesSomeone) ? "email/message" : nil)
    }

    /// 开发布局 does not contain 发布.
    static func withoutCompounds(_ text: String) -> String {
        text.replacingOccurrences(of: compounds, with: "·", options: .regularExpression)
    }

    /// Lowercased ASCII words; camelCase and dotted API names are split.
    /// An invisible character may sit inside a word or between two, so when there is one the
    /// text is also read with all of them removed and with all of them as spaces.
    static func words(_ texts: [String]) -> [String] {
        let joined = texts.joined(separator: " ")
        // Bidi isolates usually separate words: Muse puts them around names.
        let main = split(joined.unicodeScalars.filter { !invisible.contains($0) })
        guard joined.unicodeScalars.contains(where: { $0.properties.generalCategory == .format }) else { return main }
        let removed = split(joined.unicodeScalars.filter { $0.properties.generalCategory != .format })
        let spaced = split(joined.unicodeScalars.map { $0.properties.generalCategory == .format ? " " : $0 })
        return main + [removed, spaced].filter { $0 != main }.flatMap { [""] + $0 }
    }

    private static func split(_ plain: [Unicode.Scalar]) -> [String] {
        var out: [String] = []
        var current = ""
        var previousLower = false
        // "SMTPSend" is also read as "smtp send". The extra words follow the original ones, set
        // apart by an empty word so that they never form a phrase with them.
        var extra: [String] = []
        func finish() {
            guard !current.isEmpty else { return }
            out.append(current.lowercased())
            let capitals = current.prefix { $0.isUppercase }.count
            if capitals > 1, capitals < current.count {
                extra += ["", current.prefix(capitals - 1).lowercased(), current.dropFirst(capitals - 1).lowercased()]
            }
            current = ""
        }
        // Full-width letters read as ASCII.
        for scalar in String(String.UnicodeScalarView(plain)).precomposedStringWithCompatibilityMapping.unicodeScalars {
            let letter = scalar.isASCII && CharacterSet.letters.contains(scalar)
            let upper = letter && CharacterSet.uppercaseLetters.contains(scalar)
            if !letter || (upper && previousLower) {
                finish()
            }
            if letter { current.unicodeScalars.append(scalar) }
            previousLower = letter && !upper
        }
        finish()
        return out + extra
    }
    // Soft hyphen, zero-width characters and direction marks, word joiner, byte order mark.
    private static let invisible: Set<Unicode.Scalar> = ["\u{AD}", "\u{200B}", "\u{200C}", "\u{200D}", "\u{200E}", "\u{200F}", "\u{2060}", "\u{FEFF}"]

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

/// Finds messages that are written to somebody by name ("message Anna", "email 王芳") or posted
/// ("post a message in Slack"). Only verbs count: "read the email Anna wrote" writes nothing.
enum MessageRecipient {
    struct Use {
        let verb: String
        /// The word reads as a noun ("search emails Anna received"), but that is not certain.
        let doubtful: Bool
        /// The wording around it leaves no other reading: a plural after a read verb, or a name
        /// followed by what that person did.
        var clearNoun = false
    }

    private static let base: Set<String> = ["email", "message", "mail", "text", "dm"]
    private static let doing: Set<String> = ["emailing", "messaging", "mailing", "texting"]
    private static let plural: Set<String> = ["emails", "messages", "mails", "texts", "dms"]
    private static let past: Set<String> = ["emailed", "messaged", "mailed", "texted"]
    static let readLeads: Set<String> = ["read", "reads", "reading", "open", "view", "viewing", "find", "finding", "search", "searching",
                                         "summarize", "get", "fetch", "see", "show", "list", "listing"]
    // Words before which "email" or "text" is certainly a verb, even with a name in lower case.
    private static let verbLeads: Set<String> = ["to", "and", "then", "please", "or", "let", "will", "can", "should", "must", "would", "could",
                                                 "may", "might", "also", "now", "just", "yo", "him", "it", "i", "we", "you", "by", "start", "keep"]
    // What follows the noun: "email address", "message from Anna", "text to speech".
    private static let nounFollowers: Set<String> = ["account", "accounts", "address", "addresses", "alias", "aliases", "api", "app", "apps", "archive", "archives",
        "attachment", "attachments", "bodies", "body", "box", "channel", "channels", "client", "content", "contents", "conversation", "conversations", "count",
        "counts", "data", "details", "digest", "domain", "draft", "drafts", "editor", "extraction", "field", "fields", "file", "files", "filter", "filters",
        "folder", "folders", "format", "header", "headers", "history", "id", "ids", "inbox", "inboxes", "integration", "label", "labels", "link", "links",
        "list", "lists", "log", "logs", "lookup", "marketing", "message", "messages", "metadata", "notification", "notifications", "platform", "preview",
        "provider", "queue", "records", "search", "server", "service", "settings", "signature", "snippet", "snippets", "statistics", "stats", "subject",
        "subjects", "summaries", "summary", "system", "template", "templates", "thread", "threads", "tool", "tools", "trends", "volume",
        "from", "in", "on", "about", "for", "to", "with", "of", "and", "or", "is", "was", "are", "were", "has", "that", "which", "at", "via", "containing",
        "received", "sorted", "by", "within", "between", "since", "before", "after", "where", "when", "as", "if", "but", "not", "i",
        "gmail", "outlook", "slack", "imessage", "whatsapp", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
    // Labels of buttons that can follow the question.
    private static let buttons: Set<String> = ["allow", "always", "deny", "don", "cancel", "see", "hide", "show", "more", "no", "yes"]
    // Chinese nouns after an English "email", and what comes before it when it is a verb.
    private static let chineseNoun = "^(的|列表|地址|内容|附件|标题|正文|主题|账|帐|搜索|记录|里|中|和|或|与|及|设置|草稿|文件|历史|线程|标签|通知|是|有|已|并|，|。)"
    private static let chineseVerbLead = "(帮我|帮你|请|并|然后|再|去|来|要|让|给|可以)$"

    private struct Token {
        let text: String
        let handle: Bool
        var lower: String { text.lowercased() }
        var capital: Bool { handle || text.first?.isUppercase == true }
        var han: Bool { text.unicodeScalars.first?.properties.isIdeographic == true }
    }

    // An address such as anna@example.com is one word; it always names a recipient.
    private static let expression = try? NSRegularExpression(pattern: "[@+]?[\\p{Latin}\\p{M}]+(?:['’][\\p{Latin}]+)*(?:@[\\p{Latin}0-9.-]+)?|[\\p{Han}]+|[0-9]+")

    /// The words of one clause with their capitals. A run of Chinese is one word.
    private static func tokens(_ clause: String) -> [Token] {
        let plain = String(String.UnicodeScalarView(clause.precomposedStringWithCompatibilityMapping.unicodeScalars
            .filter { $0.properties.generalCategory != .format }))
        guard let expression else { return [] }
        let source = plain as NSString
        var out: [Token] = []
        var end = 0
        for match in expression.matches(in: plain, range: NSRange(location: 0, length: source.length)) {
            let word = source.substring(with: match.range)
            // Anything but spaces and quotes separates two words: "Email: Anna" is a label.
            let gap = source.substring(with: NSRange(location: end, length: match.range.location - end))
            if !out.isEmpty, gap.contains(where: { !$0.isWhitespace && !"\"'“”‘’".contains($0) }) {
                out.append(Token(text: "", handle: false))
            }
            end = match.range.location + match.range.length
            let pieces = word.contains("@") ? [word] : camel(word)
            for piece in pieces { out.append(Token(text: piece, handle: word.contains("@") || word.hasPrefix("+"))) }
        }
        return out
    }

    /// "postMessage" is two words, "McDonald" and "EMAIL" are one.
    private static func camel(_ word: String) -> [String] {
        guard word.first?.isLowercase == true, word.contains(where: \.isUppercase) else { return [word] }
        var pieces = [""]
        for character in word {
            if character.isUppercase, pieces.last?.last?.isLowercase == true { pieces.append("") }
            pieces[pieces.count - 1].append(character)
        }
        return pieces
    }

    private static func clauses(_ texts: [String]) -> [[Token]] {
        // A name can sit in its own label, right after "Allow Yo to email".
        var pieces = texts.flatMap { $0.components(separatedBy: .newlines) }
        for (label, next) in zip(texts, texts.dropFirst()) {
            let last = tokens(label).last?.lower ?? ""
            let first = tokens(next).first
            if let first, base.contains(last), first.capital || first.han, !buttons.contains(first.lower), tokens(label).count > 1,
               verbLeads.contains(tokens(label).dropLast().last?.lower ?? "") { pieces.append(label + " " + next) }
        }
        return pieces.flatMap { $0.components(separatedBy: CharacterSet(charactersIn: "!?。！？;；,，、…")) }
            // A dot ends a clause only before a space: "users.messages" and "example.com" go on.
            .flatMap { $0.replacingOccurrences(of: "\\.(\\s|$)", with: "\n", options: .regularExpression).components(separatedBy: "\n") }
            .map(tokens)
    }

    static func uses(_ texts: [String]) -> [Use] {
        clauses(texts).flatMap { clause in
            clause.indices.compactMap { use(at: $0, in: clause) }
        }
    }

    private static func use(at index: Int, in clause: [Token]) -> Use? {
        let verb = clause[index].lower
        let isBase = base.contains(verb), isDoing = doing.contains(verb), isPlural = plural.contains(verb), isPast = past.contains(verb)
        guard isBase || isDoing || isPlural || isPast, index + 1 < clause.count else { return nil }
        var next = clause[index + 1]
        var addressed = false
        if next.lower == "to", index + 2 < clause.count, clause[index + 2].capital || clause[index + 2].han { next = clause[index + 2]; addressed = true }
        guard !next.text.isEmpty, next.text.first?.isNumber != true else { return nil }
        let lead = index > 0 ? clause[index - 1] : nil
        let before = lead?.lower ?? ""
        if lead?.han == true || next.han {
            guard next.han ? next.text.range(of: chineseNoun, options: .regularExpression) == nil : next.capital || isDoing,
                  !nounFollowers.contains(next.lower) else { return nil }
            if let lead, lead.han, lead.text.range(of: chineseVerbLead, options: .regularExpression) == nil { return nil }
        } else if nounFollowers.contains(next.lower) && !next.handle { return nil }
        let atStart = lead == nil || before.isEmpty
        // "access to email Anna" does not exist; "access to email" is about the mailbox.
        let noun = before == "to" && index > 1 && ["access", "connect", "connected", "related", "similar"].contains(clause[index - 2].lower)
        let named = next.capital || next.han
        if isPast { return named ? Use(verb: verb, doubtful: true, clearNoun: ["who", "anyone", "someone"].contains(before)) : nil }
        if readLeads.contains(before) {
            let after = clause.dropFirst(index + 2).first { !$0.capital }?.lower ?? ""
            return named ? Use(verb: verb, doubtful: true, clearNoun: isPlural || ["wrote", "left", "received", "got", "has", "had"].contains(after)) : nil
        }
        if noun || RuntimeApprovalPolicy.nounLeads.contains(before) && lead?.han != true { return nil }
        if isPlural { return named ? Use(verb: verb, doubtful: atStart) : nil }
        if named { return Use(verb: verb, doubtful: false) }
        guard !addressed, atStart || verbLeads.contains(before) || lead?.han == true else { return nil }
        return Use(verb: verb, doubtful: false)
    }

    /// Posting or sharing a message is sending it.
    private static func postsMessage(_ clause: [Token]) -> Bool {
        clause.indices.contains { index in
            guard ["post", "posts", "posting", "share", "shares", "sharing"].contains(clause[index].lower) else { return false }
            if index > 0, RuntimeApprovalPolicy.nounLeads.contains(clause[index - 1].lower) { return false }
            let object = clause.dropFirst(index + 1).prefix(4).map(\.lower).prefix { !["and", "or", "about", "from", ""].contains($0) }
            return object.contains { base.contains($0) && $0 != "text" || plural.contains($0) && $0 != "texts" }
        }
    }

    static func sendTerm(_ texts: [String]) -> String? {
        if let use = uses(texts).first(where: { !$0.doubtful }) { return "\(use.verb) + 收件人" }
        if clauses(texts).contains(where: postsMessage) { return "post/share message" }
        let text = RuntimeApprovalPolicy.searchable(texts)
        return text.range(of: "(发布|分享)[^,.!?;。、]{0,6}(消息|私信)", options: .regularExpression) == nil ? nil : "发布/分享消息"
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
