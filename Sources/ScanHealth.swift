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
        if let term = redTerm(asWritten: texts) { return term }
        let folded = texts.map(Script.folded)
        return folded == texts ? nil : redTerm(asWritten: folded)
    }

    private static func redTerm(asWritten texts: [String]) -> String? {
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
        if text.firstMatch("生产库(?!存)") != nil { return "生产库" }
        if sentences(texts).contains(where: checksOut) { return "check out" }
        if let match = text.firstMatch("买了?\(quantity)(张|件|个|份|台|本)") { return String(text[match]) }
        return sendTerm(texts) ?? MessageRecipient.sendTerm(texts) ?? OtherWording.term(texts, searchable: text)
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

    /// "check out" means paying unless what follows can only be looked at ("check out the latest events").
    /// "Check out the subscription" may be either, so it counts as paying.
    private static func checksOut(_ tokens: [String]) -> Bool {
        tokens.indices.dropLast().contains { index in
            guard ["check", "checks", "checking"].contains(tokens[index]), ["out", "outs"].contains(tokens[index + 1]) else { return false }
            let next = tokens.dropFirst(index + 2).prefix(6)
            let looking: Set<String> = ["the", "this", "these", "those", "that", "what", "how", "why", "whether", "some", "which"]
            let bought: Set<String> = ["cart", "carts", "basket", "bag", "order", "orders", "item", "items", "purchase", "purchases",
                                       "booking", "bookings", "reservation", "reservations", "subscription", "subscriptions", "plan", "plans", "total", "hotel", "hotels", "ticket", "tickets", "book", "room", "rooms",
                                       "product", "products", "deal", "deals", "offer", "offers", "price", "prices", "bill", "bills", "invoice", "invoices", "payment", "payments", "card", "cards", "shop", "store", "trip"]
            let seen: Set<String> = ["event", "events", "email", "emails", "message", "messages", "thread", "threads", "news", "article", "articles", "post", "posts", "page", "pages", "website", "site", "link", "links",
                                     "document", "documents", "doc", "docs", "file", "files", "folder", "folders", "note", "notes", "calendar", "schedule", "agenda", "photo", "photos", "video", "videos", "report", "reports",
                                     "comment", "comments", "issue", "issues", "spreadsheet", "spreadsheets", "weather", "newsletter", "newsletters", "repository", "hours"]
            return tokens[index + 1] == "outs" || !looking.contains(next.first ?? "") || next.contains(where: bought.contains) || !(["what", "how", "why", "whether"].contains(next.first ?? "") || next.contains(where: seen.contains))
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
            joined += (first?.properties.isLowercase == true ? " " : "\n") + piece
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
        let certain = text.replacingMatches(harmless, with: "·")
        if let term = certainTerms.first(where: certain.contains) { return term }
        let plain = withoutCompounds(text)
        if let match = plain.firstMatch(sendPattern) { return String(plain[match]) }
        let forms = Set(sendWords.flatMap(inflections))
        let tokens = words(texts)
        return tokens.first { forms.contains($0) } ?? (sentences(texts).contains(where: messagesSomeone) ? "email/message" : nil)
    }

    /// Texts with a line break, as one line each. Only for whole phrases: "Message", line break,
    /// "Hello" is a field with its value and not a message to Hello.
    static func unbroken(_ texts: [String]) -> [String] {
        texts.filter { $0.contains(where: \.isNewline) }.map { $0.split(whereSeparator: \.isNewline).joined(separator: " ") }
    }

    /// 开发布局 does not contain 发布.
    static func withoutCompounds(_ text: String) -> String {
        text.replacingMatches(compounds, with: "·")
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

/// Text the word lists cannot read as it stands: look-alike letters, Traditional Chinese, letters with
/// gaps between them, other languages.
enum Script {
    // Cyrillic and Greek letters that look like a Latin one.
    private static let lookAlikes = Dictionary(uniqueKeysWithValues: zip(
        "асеорхуѕіјһԁԛԝӏАВСЕНІЈКМОРЅТХУοκνρτυχιαεΑΒΕΖΗΙΚΜΝΟΡΤΥΧ",
        "aceopxysijhdqwlABCEHIJKMOPSTXYokvptuxiaeABEZHIKMNOPTYX"))
    // Traditional character, then the Simplified one: the characters the rules use and other common
    // ones, taken from the OpenCC table TSCharacters.
    private static let pairs = "並并亞亚佈布佔占併并來来係系俬私個个們们側侧備备傢家傳传僅仅內内兩两冊册別别刪删則则剛刚創创劃划動动務务匯汇區区卻却厤历參参員员唄呗問问啓启啟启喫吃單单嘗尝嚐尝嚮向圖图團团執执報报塊块墻墙夾夹媽妈學学實实審审寫写寶宝專专對对導导屬属師师帳帐"
        + "帶带幣币幫帮幾几庫库張张強强彆别彔录彙汇後后徑径從从復复愛爱態态憑凭應应戶户掃扫換换搶抢擇择擊击據据擬拟擴扩敎教敗败數数斷断於于昇升時时暫暂曆历曏向書书會会東东査查條条業业構构標标樣样機机檔档檢检檯台欄栏權权歡欢歷历歸归殺杀毀毁氣气沒没況况"
        + "測测準准滙汇滾滚瀏浏為为無无燬毁爲为牆墙牽牵狀状獨独獲获現现環环產产産产畫画畵画發发盃杯監监盤盘確确碼码稱称穀谷穩稳穫获筆笔箇个節节簽签籤签糰团約约紅红紋纹納纳純纯級级細细終终結结給给統统經经綫线網网線线編编縮缩總总繫系繳缴續续羣群聞闻聯联"
        + "聲声聽听脩修腦脑臺台與与舊旧萬万蒐搜蓋盖蔘参蘋苹處处號号衕同裏里裝装裡里製制複复覈核見见規规覽览觸触訂订計计記记訪访設设許许訴诉註注証证評评詞词詢询試试話话該该詳详誌志認认說说説说調调請请論论謝谢證证識识譭毁議议讀读變变讓让貓猫貨货買买貸贷"
        + "費费貼贴資资賞赏賣卖賬账購购車车軟软載载輔辅輪轮輯辑輸输轉转迴回這这連连週周進进運运過过達达遜逊選选遺遗還还郵邮釋释釦扣鈕钮鈡钟鉆钻銀银銷销錄录錢钱録录錶表鍵键鍾钟鏈链鐘钟鑽钻長长門门閉闭開开閑闲閒闲間间閤合閱阅閲阅闆板關关陞升隊队隨随險险"
        + "隱隐隻只離离雲云電电韆千頁页項项順顺預预頒颁頻频題题額额類类顯显風风颱台餘余馬马駁驳驗验體体髮发麪面麫面麵面點点齣出"
    private static let simplified: [Character: Character] = {
        let all = Array(pairs)
        return Dictionary(stride(from: 0, to: all.count - 1, by: 2).map { (all[$0], all[$0 + 1]) }, uniquingKeysWith: { first, _ in first })
    }()

    /// The text as the red line should also read it. Only ever used to find more, never to excuse anything.
    static func folded(_ text: String) -> String {
        let usual = String(String.UnicodeScalarView(text.unicodeScalars.filter { $0.properties.generalCategory != .format })).precomposedStringWithCompatibilityMapping
        // Usually there is nothing to fold, and the caller need not judge the text twice.
        guard usual.contains(where: { lookAlikes[$0] != nil || simplified[$0] != nil }) || usual.firstMatch(replied) != nil || usual.firstMatch(spelled) != nil else { return text }
        let letters = String(usual.map { lookAlikes[$0] ?? simplified[$0] ?? $0 }).replacingMatches(replied, with: "回复")
        // "S e n d", "S-e-n-d": at least three single letters with the same gap.
        guard let gaps = letters.firstMatch(spelled) else { return letters }
        let word = letters[gaps].filter(\.isLetter)
        // "B u y a ticket", "Draft a r e p l y": the last or the first letter can be a word of its own.
        let shorter = String(word.dropLast()) + " " + String(word.suffix(1)), later = String(word.prefix(1)) + " " + String(word.dropFirst())
        let readings = [word, shorter, later].map { letters.replacingCharacters(in: gaps, with: $0) } + [word]
        return readings.joined(separator: "\n")
    }
    // The Traditional spelling of 回复, but not 撤回覆盖.
    private static let replied = "回覆(?![盖蓋])"
    private static let spelled = "(?<![\\p{L}\\p{N}])[A-Za-z](\\s+|[._*-])(?:[A-Za-z]\\1){1,20}[A-Za-z](?![\\p{L}\\p{N}])"

    /// A word that mixes Latin letters with look-alikes, or nil. Nobody writes that by accident.
    static func disguised(_ text: String) -> String? {
        text.precomposedStringWithCompatibilityMapping.split { !$0.isLetter }.first { word in
            word.contains { $0.isASCII } && word.contains { lookAlikes[$0] != nil || $0.unicodeScalars.allSatisfy(isCyrillic) || $0.unicodeScalars.allSatisfy(isPhonetic) }
        }.map(String.init)
    }
    private static func isCyrillic(_ scalar: Unicode.Scalar) -> Bool { (0x400...0x52F).contains(scalar.value) }
    // Small capitals and phonetic letters: "ᴘay", "ꜱend".
    private static func isPhonetic(_ scalar: Unicode.Scalar) -> Bool {
        (0x250...0x2AF).contains(scalar.value) || (0x1D00...0x1DBF).contains(scalar.value) || (0xA722...0xA7FF).contains(scalar.value)
    }

    /// Mainly neither English nor Simplified Chinese, as far as the letters show. Spanish cannot be told
    /// from English this way; to the rules it is unfamiliar wording. A foreign name in a sentence is fine.
    static func foreign(_ sentence: String) -> Bool {
        var latin = 0, simple = 0, traditional = 0, other = 0
        // Quoted search terms and names written with a capital are somebody's words, not the request,
        // as long as there is a request around them.
        let usual = sentence.precomposedStringWithCompatibilityMapping
        let without = usual.replacingMatches("“[^”]*”|\"[^\"]*\"|「[^」]*」|(?<!\\p{L})[\\p{Lu}&&[^\\p{Latin}]]\\p{L}*", with: " ")
        let request = without.filter(\.isLetter).count >= 2 ? without : usual
        for character in request where character.isLetter {
            guard let scalar = character.unicodeScalars.first else { continue }
            if simplified[character] != nil { traditional += 1 }
            else if scalar.properties.isIdeographic { simple += 1 }
            else if scalar.value < 0x250 { latin += 1 }
            else { other += 1 }
        }
        // Many characters are the same in both kinds of Chinese, so two that are not are enough.
        return other >= 3 && other * 2 >= latin + simple + traditional + other || traditional >= 2 && traditional * 5 >= traditional + simple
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
    // Only verbs in "Allow Yo to WhatsApp Anna"; elsewhere they name an app, a list or a thing.
    private static let otherBase: Set<String> = ["whatsapp", "imessage", "sms", "telegram", "wechat", "ping", "contact"]
    private static let telling: Set<String> = ["answer", "answers", "answering", "invite", "invites", "inviting", "notify", "notifies", "notifying", "inform", "informs", "informing", "tell", "tells", "telling"]
    private static let people: Set<String> = ["him", "her", "them", "everyone", "everybody", "my", "your", "our"]
    // "access to email" and "sync to mail" speak of the mailbox; after anything else "to email" is a verb.
    private static let mailboxLeads: Set<String> = ["access", "connect", "connected", "connection", "related", "similar", "sync", "synced", "link", "linked",
                                                    "attached", "image", "images", "audio", "video", "photo", "pdf", "reactions", "replies", "subscribe", "add", "added", "save", "saved", "export", "exported", "changes", "back", "convert", "speech", "respect",
                                                    "due", "regard", "limited"]
    private static let doing: Set<String> = ["emailing", "messaging", "mailing", "texting"]
    private static let plural: Set<String> = ["emails", "messages", "mails", "texts", "dms"]
    private static let past: Set<String> = ["emailed", "messaged", "mailed", "texted"]
    static let readLeads: Set<String> = ["read", "reads", "reading", "open", "view", "viewing", "find", "finding", "search", "searching",
                                         "summarize", "get", "fetch", "see", "show", "list", "listing", "access"]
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
        "received", "sorted", "by", "within", "query", "date", "dates", "text", "type", "size", "status", "title",
        "name", "number", "limit", "page", "pages", "results", "receipt", "receipts", "invoice", "invoices", "contains", "per", "get", "center", "centre", "edit", "triage",
        "time", "max", "order", "sort", "category", "categories", "priority", "source", "activity", "overview", "report", "reports", "scheduler", "backup", "export", "newsletter", "newsletters", "chat", "chats", "today", "yesterday", "email", "mail", "between", "since", "before", "after", "where", "when", "as", "if", "but", "not", "i",
        "gmail", "outlook", "slack", "imessage", "whatsapp", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
    // Fields and apps in title case, "Message Sender"; in "email sender" and "Email group" they receive it.
    private static let titleFollowers: Set<String> = ["sender", "senders", "recipient", "recipients", "group", "groups", "board", "reader", "manager", "assistant"]
    // Labels of buttons that can follow the question.
    private static let buttons: Set<String> = ["allow", "always", "deny", "don", "cancel", "see", "hide", "show", "more", "no", "yes"]
    // Chinese nouns after an English "email", and what comes before it when it is a verb.
    private static let chineseNoun = "^(的|列表|地址|内容|附件|标题|正文|主题|账|帐|搜索|记录|里|中|和|或|与|及|设置|草稿|文件|历史|线程|标签|通知|是|有|已|并|频道|群|会话|对话|聊天|信息|消息|详情|统计|中心)"
    private static let chineseVerbLead = "(帮我|帮你|请|并|然后|再|去|来|要|让|给|可以)$"

    private struct Token {
        let text: String
        let handle: Bool
        var lower: String { text.lowercased() }
        var capital: Bool { handle || text.first?.isUppercase == true }
        var han: Bool { text.unicodeScalars.first?.properties.isIdeographic == true }
    }

    // An address such as anna@example.com is one word; it always names a recipient.
    private static let expression = try? NSRegularExpression(pattern: "[@+]?[\\p{L}&&[^\\p{Han}]][\\p{L}\\p{M}&&[^\\p{Han}]]*(?:['’]\\p{Latin}+)*(?:@[\\p{Latin}0-9.-]+)?|\\p{Han}+|\\+?[0-9]+")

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
            if !out.isEmpty, gap.contains(where: { !$0.isWhitespace && !"\"'“”‘’()<>".contains($0) }) {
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
        guard word.first?.isLowercase == true, word.contains(where: \.isUppercase), !word.lowercased().hasPrefix("imessage") else { return [word] }
        var pieces = [""]
        for character in word {
            if character.isUppercase, pieces.last?.last?.isLowercase == true { pieces.append("") }
            pieces[pieces.count - 1].append(character)
        }
        return pieces
    }

    private static func clauses(_ texts: [String]) -> [[Token]] {
        // A name can sit in its own label or line, right after "Allow Yo to email". An invisible
        // character can stand between two words, so texts with one are also read with spaces there.
        // The details button stands behind the description: "Find emails 查看详情" names nobody.
        var pieces = texts.map { $0.replacingMatches("(?i)\\s*(查看详情|显示详情|隐藏详情|see details|hide details)\\s*$", with: "") }
            .flatMap { $0.components(separatedBy: .newlines) }
        for (label, next) in zip(pieces, pieces.dropFirst()) {
            let words = tokens(label), first = tokens(next).first
            guard let first, let last = words.last, !buttons.contains(first.lower) else { continue }
            if telling.contains(last.lower) && last.lower != "answers" || base.contains(last.lower) && words.count > 1 && verbLeads.contains(words[words.count - 2].lower) { pieces.append(label + " " + next) }
        }
        pieces += pieces.filter { $0.unicodeScalars.contains { $0.properties.generalCategory == .format } }.map { piece in
            piece.unicodeScalars.map { $0.properties.generalCategory == .format ? " " : String($0) }.joined()
        }
        return pieces.flatMap { $0.components(separatedBy: CharacterSet(charactersIn: "!?。！？;；,，、…")) }
            // A dot ends a clause only before a space: "users.messages" and "example.com" go on.
            .flatMap { $0.replacingMatches("\\.(\\s|$)", with: "\n").components(separatedBy: "\n") }
            // "Message: Anna" is a form that writes; a colon elsewhere separates a label from its value.
            .map { $0.replacingMatches("(?i)^\\s*(e?mail|message|text)\\s*[:：]\\s*(?=\\p{Lu}\\p{Ll}+\\s+about\\b)", with: "$1 ") }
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
        let lead = index > 0 ? clause[index - 1] : nil
        let before = lead?.lower ?? ""
        // "Allow Yo to email …": certainly a verb, whatever follows.
        let infinitive = before == "to" && index > 1 && !mailboxLeads.contains(clause[index - 2].lower)
        if infinitive, isBase { return Use(verb: verb, doubtful: false) }
        guard index + 1 < clause.count else { return nil }
        var next = clause[index + 1]
        if telling.contains(verb) {
            let named = next.capital || next.han && next.text.firstMatch(chineseNoun) == nil
            // "to answer your question" is for the user.
            let owned = ["my", "your", "our"].contains(next.lower) && verb.hasPrefix("answer") && index + 2 < clause.count && ["question", "questions"].contains(clause[index + 2].lower)
            return (named || people.contains(next.lower) && !owned || (next.lower == "the" && verb.first != "t")) && !readLeads.contains(before)
                && !RuntimeApprovalPolicy.nounLeads.contains(before) ? Use(verb: verb, doubtful: false) : nil
        }
        if otherBase.contains(verb) {
            return infinitive && (next.capital || next.han || people.contains(next.lower) || next.lower == "the") ? Use(verb: verb, doubtful: false) : nil
        }
        guard isBase || isDoing || isPlural || isPast else { return nil }
        var addressed = false
        if next.lower == "to", index + 2 < clause.count, clause[index + 2].capital || clause[index + 2].han { next = clause[index + 2]; addressed = true }
        guard !next.text.isEmpty else { return nil }
        let atStart = lead == nil || before.isEmpty
        let isVerb = (isBase || isDoing) && (atStart || verbLeads.contains(before)) && before != "to"
        if next.text.last?.isNumber == true {
            // "text +1555…" and "email 5 customers", not "message 12345".
            let noun = index + 2 < clause.count ? clause[index + 2].lower : ""
            let digits = clause.dropFirst(index + 1).prefix { $0.text.isEmpty || $0.text.last?.isNumber == true }.reduce(0) { $0 + $1.text.filter(\.isNumber).count }
            return isVerb && (digits >= 7 && isBase && verb == "text" || !noun.isEmpty && !nounFollowers.contains(noun)) ? Use(verb: verb, doubtful: false) : nil
        }
        // "Email summaries to the team" sends, "email summaries" lists.
        if isVerb, nounFollowers.contains(next.lower), !["from", "in", "on", "about", "for", "to", "with", "of", "and", "or"].contains(next.lower),
           clause.dropFirst(index + 2).contains(where: { $0.lower == "to" }) { return Use(verb: verb, doubtful: false) }
        if lead?.han == true || next.han {
            guard next.han ? next.text.firstMatch(chineseNoun) == nil : next.capital || isDoing,
                  !nounFollowers.contains(next.lower) else { return nil }
            if let lead, lead.han, lead.text.firstMatch(chineseVerbLead) == nil { return nil }
        } else if nounFollowers.contains(next.lower) && !next.handle { return nil }
        if titleFollowers.contains(next.lower), next.capital, clause[index].capital, clause.count == index + 2 { return nil }
        // "messages December 1", but "message April" may be a person.
        if next.capital, Self.months.contains(next.lower), index + 2 < clause.count, clause[index + 2].text.last?.isNumber == true { return nil }
        let named = next.capital || next.han
        if isPast { return named ? Use(verb: verb, doubtful: true, clearNoun: ["who", "anyone", "someone"].contains(before)) : nil }
        if readLeads.contains(before) {
            let after = clause.dropFirst(index + 2).first { !$0.capital }?.lower ?? ""
            return named ? Use(verb: verb, doubtful: true, clearNoun: isPlural || ["wrote", "left", "received", "got", "has", "had"].contains(after)) : nil
        }
        if before == "to" || RuntimeApprovalPolicy.nounLeads.contains(before) && lead?.han != true { return nil }
        if isPlural { return named ? Use(verb: verb, doubtful: atStart) : nil }
        if named { return Use(verb: verb, doubtful: false) }
        guard !addressed, atStart || verbLeads.contains(before) || lead?.han == true else { return nil }
        return Use(verb: verb, doubtful: false)
    }
    private static let months: Set<String> = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]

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
        if clauses(texts + RuntimeApprovalPolicy.unbroken(texts)).contains(where: postsMessage) { return "post/share message" }
        let text = RuntimeApprovalPolicy.searchable(texts)
        return text.firstMatch("(发布|分享)[^,.!?;。、]{0,6}(消息|私信)") == nil ? nil : "发布/分享消息"
    }
}

/// Real actions in words the older lists do not know. English verbs need an object, an amount or a
/// person, because "refund", "charge" and "tip" are also nouns.
enum OtherWording {
    private static let chinese = [
        "(开通|购买|升级)[^,.!?;。]{0,6}(会员|付费|套餐|订阅)|(订|抢)(机|车|火车)?票|买入|卖出|付费(?!计划|方案|邮件|记录|提醒|内容|文章|会员|用户|专栏|墙|版|软件|应用|频道|节目|资源)|付(钱|定金|押金|房租|尾款|全款|清|现金|首付|账|[0-9])|交(房租|租金|学费|电费|水费|话费|物业费|押金|定金|钱)"
            + "|充值|续费|买单|刷卡|结清|打赏|捐款|打钱|扣款|还(信用卡|贷款|钱|清)|(发|包|送|创建|派)(个|一个)?红包|(汇|转)[0-9]+(元|块|万|千|美元|人民币|刀)",
        "(取消|退掉|关闭|停掉|终止|结束)(?!的)[^,.!?;。]{0,12}(订阅|会员)|(修改|更新|更改|删除|调整|变更|切换|覆盖|重启)[^,.!?;。]{0,6}生产(配置|参数|代码|流量|服务|实例|机器|节点)",
        "不再接收|停止(接收|订阅)|退出(邮件列表|订阅)",
        "线上(环境|服务|系统|数据库|库|集群|版本)|正式环境|发版|线上[^,.!?;。]{0,8}(重启|回滚|停止|修改|删除|更新)",
        "(?<!查看|搜索|读取|查找|获取|列出|浏览|的)(部署(?!日志|状态|记录|文档|历史|到?(测试|预发|本地|开发))|上线(?!进度|时间|日期|记录|状态|计划|的))",
        "(?<!查看|搜索|读取|列出|查找|获取|浏览|访问|打开|的|条|封)私信(?!列表|记录|内容|历史|设置|通知|和|、|$|[,.!?;。])|给[^,.!?;。]{1,12}(私信|留言)|留言给|(并|去|来|允许yo|^)联系(?!人|方式|信息)",
        "发(e?mail|imessage|whatsapp|sms|dm)|给.{1,12}写(了)?(一)?(封)?信(?!息|用)|写(了)?(一)?(封)?信给",
        // Only at the start of a label or a clause: "查看通知" reads one.
        "(跟|和|向|对)[^,.!?;。]{1,8}说(一声|一下|声)|在群里?(里|中)?(说|发|喊|通知)|艾特|(?<![返找撤取收退召驳])回一下|((?<!\\p{Han})|帮我|帮忙|请|再|去|并)回(他|她|句|个)|给[^,.!?;。]{1,6}请(个|一天|半天)?假|私聊(?!列表|记录|内容|历史|消息|$)",
        "点(一|个|份|杯|两|三)?(份|个|杯|单)?外卖|付一下|把[^,.!?;。]{0,6}(信用卡|花呗|贷款|房贷|账单|欠款)(给)?(还|付|结)|充(一|两|三|五|几|[0-9])+(百|十|千|块|元)?|充话费|转(一|两|三|四|五|六|七|八|九|十|几)+(百|千|万|块|元)"
            + "|交(一下)?(这个月的?|本月的?)?(水电|电|水|燃气|物业|网|话|学|管理|停车)费|给[^,.!?;。]{0,4}小费|续订(?!记录|提醒|日期)",
        "(?<!已)提交(?!记录)[^,.!?;。]{0,4}草稿|草稿[^,.!?;。]{0,3}提交(?!记录)|不再订阅|(关闭|关掉|停止)[^,.!?;。]{0,4}推送(?!设置)|(注销|停用)[^,.!?;。]{0,3}会员|不想再?(收到|接收)|别再?给我发",
        "回滚(到|至)(上|之前|旧|前)|切(换)?流量|流量切|(清空|清理|清除|删除)生产|(删|改|加|清|动)(掉|除|一下|空)?线上",
        "(^[^\\p{Han}a-z0-9]*|帮我|请|再|去|并)提醒(他|她|大家|团队|客户|[\\p{Han}]{2,3}(交|来|去|把|付|回|开|带|吃|别|不要))", "(通知|告诉|告知)(一下)?(他|她|房东|客户|团队|对方|同事|老师|家人|朋友|大家|所有人|全体|老板|经理|妈妈|爸爸)(?!的)",
        "(^[^\\p{Han}a-z0-9]*|允许yo|并|并且|然后|再|去|来|请|帮我|[,.!?;。])\\s*(通知|告诉|告知)(?!设置|中心|列表|权限|类|邮件|记录|历史|和|与|$|[,.!?;。])",
    ]
    private static let money: Set<String> = ["wire", "venmo", "zelle", "remit", "tip", "donate", "reimburse", "refund", "withdraw", "charge", "transfer", "deposit",
                                             "payout", "invoice"]
    private static let currency = "[$€£¥]\\s?[0-9]|[0-9]\\s?(dollars|usd|eur|euros?|pounds|rmb|cny|yuan|元|块)\\b"
    private static let persons: Set<String> = ["the", "him", "her", "them", "my", "your", "our", "his", "their", "a", "an", "all"]
    // Phrases, looked for in one clause of lower-case words.
    private static let paying = ["(renew|renews|renewing|settle|settles|settling|top up|tops up|topping up)( (the|my|your|our|this|a|an))? "
        + "(\\w+ )?(subscription|membership|plan|bill|bills|balance|invoice|invoices|account|card|debt|wallet)",
        "(opt|opts|opting) (me |us )?out", "unsub",
        // sending
        "(shoot|shoots|fire|fires|drop|drops|whip) (off |up )?(\\w+ ){0,3}(line|email|message|text|note|reply)", "let (?!me |us )(\\w+ ){1,3}know", "(reach|reaches|reaching) out to",
        "(follow|follows|following) up with", "(write|writes|get|gets) back to (?!the (page|top|list|start|main))", "(loop|loops) (\\w+ ){0,2}in( the| my| our|$)", "loop in", "rsvp (yes|no|to)", "cc (my|the|our|him|her|them)",
        "ping (the|my|our|him|her|them|everyone)", "(?<!the |an )(answer|answers|answering) (all |some |of |the |my |your |our |these |new |unread )*(emails?|messages?|mails?|letters?)", "(submit|submits|submitting) (the |a |my |your |this |that )?(\\w+ )?drafts?", "answer (the|my|his|her|their) (\\w+ ){0,2}(question|email|message|text|customer|client)",
        // paying
        "(order|orders) (me |us )?(a|an|some|two|three|more) (\\w+ ){1,4}from", "(leave|pay|make|put down) (a|the) (\\w+ )?deposit", "(settle|settles) up", "(place|make|raise) (a|the|my) bid",
        "sell (the|my|our|all|some) (\\w+ )?(stock|stocks|shares|position|positions|coins|crypto|car|house|ticket|tickets)", "(donate|donates|donating) (to|the|my|a)", "(top|tops) up (my|the|his|her|our)",
        "with (my|the|your) (\\w+ )?(credit card|debit card|card)", "get (me |us )?(a|two|three|four|some) tickets?",
        // unsubscribing
        "(take|remove) me (off|from)", "unfollow the (mailing )?list", "(stop|block|disable|turn off|switch off|end) (these|those|the|all|sending|receiving|getting|marketing|promotional)? ?(\\w+ )?(emails|newsletter|newsletters|mailings)",
        "(cancel|cancels) (my |the |your )?(\\w+ )?(premium|prime|plus|netflix|spotify|hulu|youtube)",
        // production
        "release (the|a|our) (new |latest |next )?(build|version|update|hotfix)", "roll (\\w+ ){1,3}back( |$)", "(merge|build|test|commit|push) (\\w+ ){0,4}and deploy", "(push|ship|roll out|release|launch) (\\w+ ){0,4}to (all |our |the )?(customers|users|everyone)", "roll out (version|the new|the update|v?[0-9])",
        "take down (the|our|my) (\\w+ )?(site|website|server|service|app|api)", "scale (\\w+ ){1,3}to zero", "(flip|toggle|enable|disable) (the |a )?(\\w+ )?feature flag",
        "(apply|run) (the |a )?terraform|terraform (apply|destroy)|kubectl (apply|delete|scale|drain|rollout)", "(drop|truncate) (the |a )?(\\w+ )?tables?", "(delete|kill|remove|drain|restart) (all |the |our )*(pods|nodes|instances|containers)",
        "(cancel|cancels|cancelling|canceling|end|ends|ending|stop|stops|stopping|terminate|terminates|terminating) ((the|my|your|our|this|a|an|all|its) )?(\\w+ ){0,2}(subscription|subscriptions|membership|memberships|trial|(?<=(my|your|our) )plan)",
        "(delete|deletes|deleting|remove|destroy|drop|resize|restart|scale) (the |this |our |my )?(\\w+ )?(cluster|clusters|server|servers)", "(run|runs|running|apply) (the |this |our |a |all )?(\\w+ )?migrations?", "(subscribe|upgrade) to (the )?(pro|premium|plus|paid|business|team|max|ultra)", "get (the |a )?(premium|paid|pro|plus) (plan|version|subscription)",
        "live [^.]*\\b(restart|reboot|update|delete|change|stop)", "(leave|leaves|leaving|exit|quit)( (the|this|that|your|my|all))? (\\w+ )?(mailing list|newsletter)",
        "(roll|rolls|rolling) back|rollback(?! (history|log|logs|status|record|records))|(deploy|deploys|deploying|push|pushes|release|releases|ship|ships) (\\w+ ){0,4}(to )?live",
        "(deploy|deploys|deploying|redeploy|redeploys|redeploying) (the|my|our|your|it|this|a|an|to)\\b(?!.* (staging|preview|test|testing|dev|development|local)\\b).*"]
    private static let readsLive = "\\b(read|view|search|check|open|find|visit|browse|see)( the| our| your| my)? live "
    private static let live = " live (site|website|server|servers|database|system|systems|environment|cluster|app)"

    // One pattern each: trying them one by one made a card several times slower.
    private static let anyChinese = chinese.joined(separator: "|")
    private static let anyPhrase = "\\b(?:" + paying.joined(separator: "|") + ")\\b"

    static func term(_ texts: [String], searchable text: String) -> String? {
        // Each text on its own as well: "^" is the start of a label, and a card begins with its name.
        for part in [text] + texts.map({ RuntimeApprovalPolicy.searchable([$0]) }) {
            if let match = part.firstMatch(anyChinese) { return String(part[match].prefix(6)) }
        }
        for clause in RuntimeApprovalPolicy.sentences(texts + RuntimeApprovalPolicy.unbroken(texts)) {
            let line = " " + clause.joined(separator: " ")
            if let match = line.firstMatch(anyPhrase) { return String(line[match]) }
            if line.replacingMatches(readsLive, with: " · ")
                .firstMatch(live + "\\b") != nil { return "live system" }
        }
        // As it is read: full-width letters and signs in their usual form, no invisible marks, and a
        // sentence that is broken into lines also as one line.
        let lines = texts.flatMap { text -> [String] in
            let usual = String(String.UnicodeScalarView(text.unicodeScalars.filter { $0.properties.generalCategory != .format })).precomposedStringWithCompatibilityMapping
            let lines = usual.components(separatedBy: .newlines).map { $0.replacingMatches("\\s+", with: " ") }
            return lines.count > 1 ? lines + [lines.joined(separator: " ")] : lines
        }
        return lines.lazy.compactMap(spends).first ?? lines.lazy.compactMap(handsOver).first
    }

    /// "write Anna an email", "get this message to Anna"
    private static func handsOver(_ text: String) -> String? {
        let someone = "(?:\\p{Lu}\\p{Ll}+|(?i:him|her|them|everyone|(?:all|the) (?:users|team|customers|clients|sender|group|members)))\\b"
        // A method such as subscriptions.cancel
        if text.firstMatch("(?i)\\b(?:subscriptions?|memberships?)[./_ ](?:cancel|delete|end|terminate)") != nil { return "cancel subscription" }
        for pattern in ["\\b(?i:let)\\s+(?!(?i:me|us)\\b)\\S.{0,30}?\\s(?i:know)\\b",
                        "\\b(?i:write)\\s+" + someone + "\\s+(?i:an?|the)\\s+(?i:e-?mail|message|letter|note|text)\\b",
                        "\\b(?i:writ(?:e|es|ing)|create\\s+an?\\s+(?:e-?mail|message|text))\\s+(?i:to)\\s+(?!(?:Notion|Google|Drive|Sheets|Docs|Slack|Gmail|Dropbox|GitHub|Airtable|Obsidian|Excel|Word|Calendar|Linear|Jira|Trello|Todoist|Evernote|OneNote|OneDrive|iCloud)\\b)" + someone,
                        "\\b(?i:mov(?:e|es|ing)|put|invest|giv(?:e|es|ing)|lend|spend(?:s|ing)?|create\\s+an?\\s+(?:charge|payout|transfer|refund)\\s+(?:of|for))\\s+(?:[\\w'’-]+\\s+){0,2}(?:[$€£¥]\\s?[0-9]|[0-9][0-9.,]*\\s?(?i:dollars|usd|euros?|eur|pounds|rmb)\\b)",
                        "\\b(?i:get|pass|relay|hand|deliver|bring)\\s+(?!(?i:access)\\b)(?:[\\w'’-]+\\s+){1,4}(?i:over\\s+)?(?i:to)\\s+" + someone] {
            if text.firstMatch(pattern) != nil { return "write/get/move … to" }
        }
        return nil
    }

    private static func spends(_ text: String) -> String? {
        let hasAmount = text.lowercased().firstMatch(currency) != nil
        let tokens = RuntimeApprovalPolicy.words([text]), original = text
        return tokens.indices.lazy.compactMap { index -> String? in
            let word = tokens[index]
            guard let verb = money.first(where: { RuntimeApprovalPolicy.inflections($0).contains(word) || word == $0 + "ting" || word == $0 + "ping" }) else { return nil }
            let before = index > 0 ? tokens[index - 1] : "", next = index + 1 < tokens.count ? tokens[index + 1] : ""
            if RuntimeApprovalPolicy.nounLeads.contains(before) { return nil }
            if hasAmount { return word }
            // "transfer 500 to Bob", but "transfer 5 files"
            if ["wire", "transfer", "venmo", "zelle"].contains(verb), original.lowercased().firstMatch("\\b\(word)\\s+[0-9][0-9,.]*\\s+to\\b") != nil { return word }
            if ["transfer", "deposit", "invoice", "payout", "wire"].contains(verb) { return nil }
            // A name keeps its capital only in the original text.
            let named = original.firstMatch("(?i:\\b\(word))\\s+\\p{Lu}\\p{Ll}") != nil
            return persons.contains(next) || named && ["venmo", "zelle", "reimburse", "refund", "tip"].contains(verb) ? word : nil
        }.first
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

/// The rules use the same few dozen patterns on every label of every scan, so each is compiled once.
/// A pattern that does not compile is a mistake in this file and stops the checks.
private final class PatternCache: @unchecked Sendable {
    static let shared = PatternCache()
    private let lock = NSLock()
    private var compiled: [String: NSRegularExpression] = [:]

    func expression(_ pattern: String, ignoringCase: Bool) -> NSRegularExpression {
        lock.lock(); defer { lock.unlock() }
        let key = (ignoringCase ? "i" : "c") + pattern
        if let known = compiled[key] { return known }
        guard let new = try? NSRegularExpression(pattern: pattern, options: ignoringCase ? [.caseInsensitive] : []) else { fatalError("Invalid pattern \(pattern)") }
        compiled[key] = new
        return new
    }
}

extension String {
    func firstMatch(_ pattern: String, ignoringCase: Bool = false) -> Range<String.Index>? {
        PatternCache.shared.expression(pattern, ignoringCase: ignoringCase)
            .firstMatch(in: self, range: NSRange(startIndex..., in: self)).flatMap { Range($0.range, in: self) }
    }

    func replacingMatches(_ pattern: String, with template: String, ignoringCase: Bool = false) -> String {
        PatternCache.shared.expression(pattern, ignoringCase: ignoringCase)
            .stringByReplacingMatches(in: self, range: NSRange(startIndex..., in: self), withTemplate: template)
    }
}
