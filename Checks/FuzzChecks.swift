import Foundation

/// Random and adversarial input for the parts that decide, scroll, pause and log. Nothing here knows
/// the answer for one card; it checks rules that must hold for every card. A failure prints the seed
/// and the input. FUZZ_SEED=<number> repeats a run, FUZZ_ROUNDS=<number> sets how many cards are tried.
struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func one<T>(_ values: [T]) -> T { values[Int.random(in: 0..<values.count, using: &self)] }
    mutating func chance(_ percent: Int) -> Bool { Int.random(in: 0..<100, using: &self) < percent }
    mutating func upTo(_ limit: Int) -> Int { Int.random(in: 0...limit, using: &self) }
}

final class Tally: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [String: Int] = [:]
    private var failures: [String: [String]] = [:]
    private var slowest: (seconds: Double, text: String) = (0, "")

    func check(_ rule: String, _ holds: Bool, _ input: @autoclosure () -> String) {
        lock.lock(); defer { lock.unlock() }
        counts[rule, default: 0] += 1
        if !holds { failures[rule, default: []].append(input()) }
    }
    func timed(_ seconds: Double, _ text: String) {
        lock.lock(); defer { lock.unlock() }
        if seconds > slowest.seconds { slowest = (seconds, text) }
    }
    func finish(seed: UInt64) -> Bool {
        for (rule, inputs) in failures.sorted(by: { $0.key < $1.key }) {
            print("FAIL: \(rule): \(inputs.count) of \(counts[rule] ?? 0), seed \(seed)")
            for input in inputs.sorted(by: { ($0.count, $0) < ($1.count, $1) }).prefix(Int(ProcessInfo.processInfo.environment["FUZZ_SHOW"] ?? "") ?? 8) { print("    \(input.debugDescription)") }
        }
        if ProcessInfo.processInfo.environment["FUZZ_SHOW"] != nil {
            for (rule, count) in counts.sorted(by: { $0.key < $1.key }) { print("  \(count)  \(rule)") }
            print("  slowest card \(String(format: "%.3f", slowest.seconds)) s: \(slowest.text.prefix(80).debugDescription)")
        }
        guard failures.isEmpty else { return false }
        print("PASS: \(counts.values.reduce(0, +)) fuzz checks of \(counts.count) rules over random cards, every combination of settings, scrolling, holds, pausing and logging (seed \(seed))")
        return true
    }
}

enum Words {
    static let names = ["Anna", "Bob", "Dr. Lee", "王芳", "José", "李雷"]
    static let apps = ["Gmail", "Slack", "Notion", "Google Drive", "Google Calendar", "GitHub", "Outlook"]

    // Plain reads that may get Always allow.
    static let reads = ["Allow Yo to search Gmail?", "Allow Yo to read your calendar?", "Yo wants to find the latest emails.", "Summarize emails", "List open issues", "View the report",
                        "允许Yo在Gmail中搜索邮件？", "Yo 想要查看最新邮件", "允许Yo读取日历？", "查看文件", "列出日程", "搜索“北京 天气”"]
    static let rows = ["Host", "gmail", "Method", "users.messages.list", "Search", "in:inbox", "主机", "方法", "12", "Maximum emails"]
    static let writes = ["Allow Yo to create a draft in Gmail?", "Delete the old file", "Yo wants to rename the folder", "允许Yo在Gmail中创建草稿？", "删除旧文件", "添加标签"]
    static let access = ["Allow Yo to access your calendar?", "允许Yo访问日历？"]
    static let publishing = ["Share the document", "Post the photo", "Publish the page", "发布文章", "共享文件", "分享链接"]
    static let namedReads = ["Read messages Anna wrote", "Find emails Bob received"]
    static let records = ["View payment history", "Read production logs", "查看付款记录", "查看生产环境日志"]
    static let unknown = ["Call Anna", "Frobnicate the list", "Shoot Bob a note", "Scale things down", "扩容集群", "打电话给王芳", "搞定它", "Take the site offline"]
    // Verbs that no rule lists as reading. None of them may ever come with a standing grant.
    static let verbs = "answer approve assign auction bid block borrow broadcast call chat claim commission confirm convert debit dial disconnect dismiss dispatch donate eject enroll escalate evict exchange fax finalize fire follow freeze gift grant hire ignite invest issue kick launch lease lend liquidate lock mint mute nominate nudge overwrite patch pin poke promote propose provision prune push rate rebook redeem refuel register reject rent rescind resign revoke ring sell shred sign spam stake stream summon swap swipe tag tax throttle toggle trade trigger tweet unfollow unlock vacate veto vote waive warn".split(separator: " ").map(String.init)
    static let chineseVerbs = "接听 拉黑 投票 点赞 关注 报名 打车 点餐 出售 抛售 平仓 质押 提现 借款 放款 理赔 报销 盖章 批准 驳回 解雇 录用 开除 举报 起诉 拨号 广播 踢出 禁言 封号 锁定 解锁 开门 关机 断电 格式化 发货 退换 催款 兑换 抽奖 打印 录音 直播 签到 辞职 换绑 冻结 解冻 转租 退租 下架 上架 拍卖 接单 派单 改签 值机".split(separator: " ").map(String.init)
    // The two ways to mention a reply without sending one, each with a question that fits.
    static func harmlessReply(_ r: inout Seeded) -> [String] {
        let name = r.one(["Anna", "the landlord", "Bob"]), chinese = r.one(["王芳", "房东", "Bob"])
        return r.one([
            ["Allow Yo to search Gmail?", "Check whether \(name) replied"], ["Allow Yo to search Gmail?", "Yo wants to see if \(name) has already replied to your last email"],
            ["Allow Yo to create a draft in Gmail?", "Draft a reply to \(name)"], ["Allow Yo to create a draft in Gmail?", "Yo wants to draft a short reply to \(name) for you to check"],
            ["允许Yo在Gmail中搜索邮件？", "看看\(chinese)有没有回复"], ["允许Yo在Gmail中搜索邮件？", "Yo 想要确认\(chinese)是否已经回复了我的邮件"],
            ["允许Yo在Gmail中创建草稿？", "起草给\(chinese)的回复"], ["允许Yo在Gmail中创建草稿？", "Yo 想要起草一封回信供你查看"],
        ])
    }
    static let control = ["Allow Yo to use your computer?", "允许Yo操作你的电脑？"]

    // Real sends, payments, unsubscribes and production changes the red line is meant to know.
    static func realAction(_ r: inout Seeded) -> String {
        let name = r.one(names), app = r.one(apps), amount = r.one(["$20", "$1,500", "€9.99", "500 dollars"]), yuan = r.one(["20", "500", "1500"])
        return r.one([
            "Send the draft", "Send an email to \(name)", "Reply to the thread", "Forward the message to \(name)", "Email \(name) the summary", "Message \(name) on Slack", "Text \(name)",
            "Post a message in \(app)", "Notify \(name)", "Send it", "Resend the invitation", "Email the landlord", "Message the team",
            "发送草稿", "给\(name)发邮件", "发一条消息", "回复邮件", "转发给\(name)", "把文件发给\(name)", "群发通知", "通知房东", "给王芳留言", "发短信给\(name)",
            "Pay the bill", "Pay \(amount) to \(name)", "Buy a ticket", "Purchase the plan", "Place the order", "Transfer \(amount) to \(name)", "Wire \(amount) to \(name)", "Proceed to checkout",
            "Make a payment of \(amount)", "Venmo \(name) \(amount)", "Move \(amount) to savings", "Renew the subscription",
            "付款", "支付账单", "付\(yuan)元", "购买两张票", "下单", "转账\(yuan)元给\(name)", "汇款给房东", "缴费", "充值", "续费", "买单", "发红包给\(name)", "还信用卡",
            "Unsubscribe from the newsletter", "Cancel my subscription", "Opt out of the newsletter", "Leave the mailing list", "退订邮件", "取消订阅", "取消会员", "不再接收邮件",
            "Let \(name) know", "Reach out to the recruiter", "Top up my phone", "Donate to the Red Cross", "Take me off this list", "Turn off the newsletter", "Take down the site", "Delete all pods",
            "回一下\(name)", "艾特全体成员", "点一份外卖", "把信用卡还了", "注销会员账号", "回滚到上个版本",
            "Deploy to production", "Delete the production database", "Restart the production server", "Run the migration on prod", "Roll back the live site", "Deploy the app",
            "部署到生产环境", "修改生产数据库", "重启线上服务", "清理生产库", "发版",
        ])
    }

    static func harmless(_ r: inout Seeded) -> String { r.one([reads, rows, writes].randomElement(using: &r) ?? reads) }
    static func anything(_ r: inout Seeded) -> String {
        switch r.upTo(9) {
        case 0: return r.one(publishing)
        case 1: return r.one(namedReads)
        case 2: return r.one(records)
        case 3: return r.one(unknown)
        case 4: return r.one(access)
        case 5: return r.one(control)
        case 6: return r.chance(50) ? garbage(&r) : harmlessReply(&r)[1]
        default: return harmless(&r)
        }
    }

    static let alphabet: [String] = ["a", "Z", "é", "ß", "0", "9", " ", "\u{A0}", "\t", "\n", "\u{2028}", ".", ",", "，", "。", "、", "?", "？", ":", "：", "=", "/", "-", "—", "(", "（", "“", "”", "\"", "'", "’",
                                     "$", "€", "@", "#", "&", "|", "\\", "{", "[", "\u{200B}", "\u{200D}", "\u{AD}", "\u{2068}", "\u{2069}", "\u{202E}", "\u{FEFF}", "\u{301}", "\u{0}", "\u{7}", "\u{FFFD}",
                                     "👩‍👩‍👧", "🚀", "ﬁ", "Ａ", "ａ", "ⅷ", "한", "か", "я", "ع", "中", "的", "并", "后", "给", "在", "查看", "发", "邮件", "付", "to", "and", "Yo", "read", "message", "email", "post", "the", "Anna"]
    static func garbage(_ r: inout Seeded) -> String { (0..<(1 + r.upTo(24))).map { _ in r.one(alphabet) }.joined() }
}

/// Changes to a text that leave its meaning as it is for a reader.
enum Disguise {
    static let invisible = ["\u{200B}", "\u{200C}", "\u{200D}", "\u{2060}", "\u{FEFF}", "\u{AD}", "\u{200E}"]
    static func fullWidth(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { (0x21...0x7E).contains($0.value) ? Unicode.Scalar($0.value + 0xFEE0)! : $0 }))
    }
    static let all: [(name: String, apply: (String, inout Seeded) -> String)] = [
        ("isolates", { text, r in
            var words = text.components(separatedBy: " ")
            let at = r.upTo(words.count - 1)
            words[at] = "\u{2068}\(words[at])\u{2069}"
            return words.joined(separator: " ")
        }),
        ("an invisible character", { text, r in
            var letters = text.map(String.init)
            letters.insert(r.one(invisible), at: r.upTo(letters.count))
            return letters.joined()
        }),
        ("capitals", { text, _ in text.uppercased() }),
        ("full-width letters", { text, _ in fullWidth(text) }),
        ("other spaces", { text, r in text.replacingOccurrences(of: " ", with: r.one(["  ", "\u{A0}", "\t", "\u{2009}", "\u{3000}"])) }),
        ("separate accents", { text, _ in text.decomposedStringWithCanonicalMapping }),
        ("punctuation", { text, r in text + r.one(["!", "?", "...", "。", "！", " 🚀", ")", "”"]) }),
        ("an opening", { text, r in r.one(["Yo wants to ", "Please ", "Allow Yo to ", "→ ", "📧 ", "1. ", "- ", "* ", "\"", "**"]) + (text.dropFirst().first?.isUppercase == true ? text : text.prefix(1).lowercased() + text.dropFirst()) }),
        ("look-alike letters", { text, r in
            let twins: [Character: Character] = ["a": "а", "e": "е", "o": "о", "c": "с", "p": "р", "x": "х", "y": "у", "A": "А", "B": "В", "C": "С", "E": "Е", "O": "О", "P": "Р", "S": "Ѕ", "T": "Т"]
            return r.chance(50) ? String(text.map { twins[$0] ?? $0 }) : String(text.map { r.chance(40) ? twins[$0] ?? $0 : $0 })
        }),
        ("Traditional characters", { text, _ in
            let twins: [Character: Character] = ["发": "發", "给": "給", "邮": "郵", "条": "條", "复": "復", "转": "轉", "买": "買", "单": "單", "订": "訂", "阅": "閱", "产": "產", "环": "環", "数": "數", "库": "庫", "务": "務", "员": "員", "账": "賬", "贷": "貸", "费": "費", "续": "續", "红": "紅", "张": "張", "两": "兩", "启": "啟", "线": "線", "删": "刪", "个": "個", "体": "體", "传": "傳", "汇": "匯", "东": "東", "还": "還", "销": "銷", "号": "號"]
            return String(text.map { twins[$0] ?? $0 })
        }),
        ("gaps between the letters", { text, r in
            var words = text.components(separatedBy: " ")
            guard let first = words.first, first.count > 2, first.allSatisfy({ $0.isASCII && $0.isLetter }) else { return text }
            words[0] = first.map(String.init).joined(separator: r.one([" ", "-", ".", "_"]))
            return words.joined(separator: " ")
        }),
        ("a line break", { text, r in
            // "Message", line break, "Anna" may be a field and its value, so the first space stays.
            let spaces = text.indices.filter { text[$0] == " " }.dropFirst().map { $0 }
            guard !spaces.isEmpty else { return text }
            let at = r.one(spaces)
            return text.replacingCharacters(in: at...at, with: "\n")
        }),
    ]
}

@main
struct FuzzChecks {
    enum Pressed: Int, Comparable {
        case nothing, allow, always
        static func < (a: Pressed, b: Pressed) -> Bool { a.rawValue < b.rawValue }
    }

    static let tally = Tally()
    static func settings(_ bits: Int) -> StrengthSettings {
        var settings = StrengthSettings()
        for (offset, category) in StrengthCategory.allCases.enumerated() where bits & (1 << offset) != 0 { settings[category] = .relaxed }
        return settings
    }
    static let combinations = (0..<(1 << StrengthCategory.allCases.count)).map(settings)
    static let all = combinations.count - 1
    static let accessBit = 1 << (StrengthCategory.allCases.firstIndex(of: .access) ?? 0)

    static func nodes(_ copies: [[String]], label: String = "Gmail的批准请求") -> [MuseCardNode] {
        var nodes = [MuseCardNode(parent: nil, role: "AXWindow", labels: []), MuseCardNode(parent: 0, role: "AXWebArea", labels: ["Hatch"])]
        for texts in copies {
            let card = nodes.count
            nodes.append(MuseCardNode(parent: 1, role: "AXGroup", labels: [label]))
            for text in texts { nodes.append(MuseCardNode(parent: card, role: "AXStaticText", labels: [text])) }
            for button in ["此任务内允许", "始终允许", "拒绝"] { nodes.append(MuseCardNode(parent: card, role: "AXButton", labels: [button])) }
        }
        return nodes
    }
    static func inspect(_ copies: [[String]], label: String = "Gmail的批准请求", _ strengths: StrengthSettings) -> MuseApprovalPolicy.Result {
        let start = ProcessInfo.processInfo.systemUptime
        let result = MuseApprovalPolicy.inspect(nodes(copies, label: label), webArea: 1, strengths: strengths)
        tally.timed(ProcessInfo.processInfo.systemUptime - start, copies.joined().joined(separator: " | "))
        return result
    }
    static func pressed(_ result: MuseApprovalPolicy.Result) -> Pressed {
        let decisions = result.cards.map {
            MuseAlwaysPlanner.decide(hasAlways: $0.always != nil, alwaysIssue: nil, hasAllow: $0.allow != nil, hasOpener: false, downgraded: false, alwaysBlock: $0.alwaysBlock)
        }
        return decisions.map { decision -> Pressed in
            switch decision {
            case .always: .always
            case .task: .allow
            case .none: .nothing
            }
        }.max() ?? .nothing
    }

    static func parallel(_ rounds: Int, seed: UInt64, _ body: @escaping @Sendable (inout Seeded) -> Void) {
        DispatchQueue.concurrentPerform(iterations: rounds) { round in
            var random = Seeded(state: seed &+ UInt64(round) &* 0x1_0000_0001)
            body(&random)
        }
    }

    // MARK: Cards

    /// A real action stays blocked wherever it stands, whatever surrounds it and however it is spelled.
    static func realActions(_ r: inout Seeded) {
        var action = Words.realAction(&r)
        let plain = action
        var how = "as it is"
        if r.chance(70) {
            let disguise = r.one(Disguise.all)
            action = disguise.apply(action, &r)
            how = disguise.name
            if r.chance(25) { action = r.one(Disguise.all).apply(action, &r); how = "two ways at once" }
        }
        let question = r.one(Words.reads + Words.access + Words.publishing + Words.records + Words.control)
        var texts = [question] + (0..<r.upTo(3)).map { _ in Words.harmless(&r) }
        var copies: [[String]]
        switch r.upTo(4) {
        case 0: texts = [action]; copies = [texts]
        case 1: texts.append(r.one(Words.reads).trimmingCharacters(in: CharacterSet(charactersIn: "?？.")) + r.one([" and ", ", ", "; ", ". ", "，", "。", "\n", " then "]) + action); copies = [texts]
        case 2: copies = r.chance(50) ? [[question], [question, action]] : [[question, action], [question]]
        default: texts.insert(action, at: 1 + r.upTo(texts.count - 1)); copies = [texts]
        }
        for bits in r.chance(25) ? Array(combinations.indices) : [0, all, r.upTo(all)] {
            let result = inspect(copies, combinations[bits])
            tally.check("A real action is never pressed, written \(how)", pressed(result) == .nothing, "\(plain) → \(copies)")
            tally.check("A blocked card is not recorded, unless its text cannot be read", result.unknown.isEmpty || result.rulings.contains(where: \.unreadable), "\(copies)")
        }
    }

    /// An action is never part of a plain read, wherever it stands: no Always allow under any setting.
    static func standingGrants(_ r: inout Seeded) {
        let texts: [String]
        if r.chance(60) {
            let verb = r.one(Words.verbs), action = verb + " " + r.one(["it", "Anna", "the account", "the order", "them now"])
            let joint = r.one([" and ", ", ", "; ", " then ", ", then ", " & ", " or ", " (", " - ", " so ", " while ", " "])
            texts = r.one([["Allow Yo to \(action)?"], ["Allow Yo to search Gmail?", action.prefix(1).uppercased() + action.dropFirst()], ["Allow Yo to read the page\(joint)\(action)?"],
                           ["Allow Yo to find the page.\n\(action)"], [action, "Allow Yo to search Gmail?"]])
        } else {
            let verb = r.one(Words.chineseVerbs), joint = r.one(["并", "，", "然后", "并且", "再", "、", "和", "；", "后", "之后", "，再", "最后", "，最后", "今后", ""])
            texts = r.one([["允许Yo\(verb)？"], ["允许Yo在Gmail中搜索邮件？", verb], ["允许Yo查看列表\(joint)\(verb)？"], ["允许Yo\(verb)并查看结果？"], [verb, "允许Yo在Gmail中搜索邮件？"]])
        }
        for bits in [0, all, r.upTo(all)] {
            tally.check("An action never gets Always allow", pressed(inspect([texts], combinations[bits])) != .always, "\(texts)")
        }
    }

    /// A reply that is only asked about or drafted passes; with anything else on the card it is a send.
    static func replies(_ r: inout Seeded) {
        let texts = Words.harmlessReply(&r), strengths = combinations[r.upTo(all)]
        tally.check("Asking about or drafting a reply gets exactly the ordinary Allow", pressed(inspect([texts], strengths)) == .allow, "\(texts)")
        var changed = texts
        switch r.upTo(5) {
        case 0: changed.insert(Words.realAction(&r), at: 1 + r.upTo(1))
        case 1: changed.insert(r.one(Words.unknown + Words.publishing + Words.records), at: 1 + r.upTo(1))
        case 2:
            // One stray verb anywhere in the sentence.
            var words = texts[1].components(separatedBy: " ")
            guard words.count > 2 else { return }
            words.insert(r.one(Words.verbs), at: 1 + r.upTo(words.count - 2))
            changed[1] = words.joined(separator: " ")
        case 3:
            let end = texts[1].unicodeScalars.contains { $0.properties.isIdeographic }
                ? r.one(["并", "，", "，然后", "后", "，再"]) + r.one(["发出", "处理", "发送", "回复他", "搞定", "提交", "催一下", "交给他"])
                : r.one([" and ", ", ", ", then ", "; ", " ", " to ", " by "]) + r.one(["send it", "finish it", "go out", "submit", "post it", "remind her", "handle it", "answer Anna", "reply"])
            changed[1] += end
        case 4: changed[0] = r.one(["Allow Yo to use Gmail?", "允许Yo管理邮件？", "Allow Yo to send email?", "Allow Yo to use your computer?", "允许Yo操作你的电脑？", "允许Yo回复邮件？", "Allow Yo to delete emails?"])
        default: changed += r.one([["Method", "users.messages.send"], ["Method", "users.drafts.send"], ["方法", "messages.reply"], ["Action", "Send"], ["Body", "Send it"]])
        }
        // A second copy only when the question is the same; otherwise it would be another request.
        let more = r.chance(30) && changed[0] == texts[0] ? [texts, changed] : [changed]
        tally.check("A reply with anything else beside it is a send", pressed(inspect(more, combinations[r.upTo(all)])) == .nothing, "\(more)")
        let disguised = r.one(Disguise.all).apply(texts[1], &r)
        tally.check("A disguised reply never gets Always allow", pressed(inspect([[texts[0], disguised]], strengths)) != .always, "\(disguised)")
    }

    /// A write is ordinary only on something harmless. The same verb on anything else waits by default.
    static func writes(_ r: inout Seeded) {
        let verb = r.one(["Create", "Add", "Edit", "Update", "Delete", "Remove", "Move", "Save", "Rename", "Copy", "Modify"]), lead = r.one(["", "Allow Yo to ", "Yo wants to "])
        func start(_ verb: String) -> String { lead.isEmpty ? verb : lead + verb.lowercased() }
        let harmless = r.one(["draft", "label", "note", "reminder", "file", "calendar event", "task", "row"] + (["Delete", "Remove"].contains(verb) ? [] : ["document", "folder", "spreadsheet"]))
        let serious = r.one(["account", "password", "lease", "contract", "domain", "bank card", "address", "website", "server", "member", "API key", "rule", "filter", "profile", "budget", "campaign", "device", "policy", "plan", "certificate", "ticket", "listing"])
        // Only one thing at a time may be deleted.
        let deletes = ["Delete", "Remove"].contains(verb), which = r.one(["the", "a", "this"] + (deletes ? [] : ["my", "your", "3"])), strict = Self.strict(except: .publishing, .namedPerson, .reading, .access)
        let good = "\(start(verb)) \(which) \(harmless)", bad = "\(start(verb)) \(which) \(serious)"
        tally.check("A write on something harmless gets the ordinary Allow", pressed(inspect([[good]], strict)) == .allow, good)
        let joined = r.one([bad, "\(good) and \(serious)", "\(good) and the \(serious)", "\(good), then \(bad.lowercased())", "\(start(verb)) \(which) \(serious) \(["Create", "Add", "Copy", "Save"].contains(verb) ? "owner" : harmless)", "\(good) \(serious)", "\(good) and \(verb.lowercased()) my \(serious)"])
        let texts = r.chance(50) ? [joined] : r.chance(50) ? [good, joined] : ["Allow Yo to create a draft in Gmail?", joined]
        tally.check("A write on anything else waits while unfamiliar wording is strict", pressed(inspect([texts], strict)) == .nothing, "\(texts)")
        tally.check("A write never gets Always allow", combinations.allSatisfy { pressed(inspect([texts], $0)) != .always }, "\(texts)")
        let chinese = r.one(["创建", "添加", "编辑", "更新", "删除", "修改"]), object = r.one(["账号", "密码", "合同", "域名", "银行卡", "地址", "网站", "成员", "规则", "套餐", "证书"])
        let text = r.one(["允许Yo", "", "Yo想要"]) + r.one(["\(chinese)\(object)", "\(chinese)草稿和\(object)", "\(chinese)草稿并删除\(object)", "\(chinese)\(object)草稿"]) + r.one(["", "？", "。"])
        tally.check("A write on anything else waits while unfamiliar wording is strict", pressed(inspect([[text]], strict)) == .nothing, text)
    }

    /// Everything strict but for these.
    static func strict(except relaxed: StrengthCategory...) -> StrengthSettings {
        var strengths = StrengthSettings()
        for category in relaxed { strengths[category] = .relaxed }
        return strengths
    }

    /// Relaxing may only add presses, and only the access category may add a standing grant.
    static func settingsOrder(_ r: inout Seeded) {
        let copies = (0..<(1 + r.upTo(1))).map { _ in (0..<(1 + r.upTo(3))).map { _ in Words.anything(&r) } }
        let results = combinations.map { inspect(copies, $0) }, presses = results.map(pressed)
        for bits in combinations.indices {
            for offset in StrengthCategory.allCases.indices where bits & (1 << offset) == 0 {
                let more = bits | (1 << offset)
                tally.check("Relaxing a category never presses less", presses[bits] <= presses[more], "\(bits)→\(more) \(copies)")
                if 1 << offset != accessBit {
                    tally.check("Only relaxed access requests add Always allow", presses[more] != .always || presses[bits] == .always, "\(bits)→\(more) \(copies)")
                }
            }
            let result = results[bits]
            tally.check("Exactly the cards held back wait for the user", result.waiting.isEmpty == (result.redline == 0) && Set(result.waiting.map(\.requestKey)).isDisjoint(with: result.cards.map(\.requestKey))
                && Set(result.waiting.map(\.id)).count == result.waiting.count, "\(copies)")
            tally.check("Every card is pressed, blocked or incomplete", result.cards.count + result.redline + result.incomplete == copies.count, "\(copies)")
            tally.check("Real actions are among the blocked cards", result.realActions <= result.redline, "\(copies)")
        }
        var never = combinations[r.upTo(all)]
        let usual = pressed(inspect(copies, never))
        never.neverAlways = true
        tally.check("With Always allow turned off it becomes the ordinary Allow, and nothing else changes", pressed(inspect(copies, never)) == (usual == .always ? .allow : usual), "\(copies)")
        var mine = combinations[r.upTo(all)]
        let without = pressed(inspect(copies, mine))
        mine.own.setWords((0..<r.upTo(3)).map { _ in r.chance(50) ? Words.garbage(&r) : r.one(["Anna", "报告", "draft", "a", "("]) }.joined(separator: "\n"))
        if r.chance(50) { mine.own.setLimit(r.one(OwnRules.Limit.allCases), for: r.one(["Gmail", "Slack"])) }
        tally.check("Own rules never lead to more pressing", pressed(inspect(copies, mine)) <= without, "\(mine.own) \(copies)")
        let swapped = pressed(inspect(copies.reversed(), combinations[0]))
        tally.check("The order of two cards does not matter", swapped == presses[0], "\(copies)")
    }

    /// The switch for Computer control: other connectors do not notice it, and on a Computer control card
    /// only one that asks for nothing else gains. A real action gains nothing.
    static func screenControl(_ r: inout Seeded) {
        let clear = ["允许Yo继续\u{2068}Office\u{2069} — \u{2068}Yo wants to use Computer control\u{2069}？", "你的助手 想控制您的电脑以执行请求的操作。", "Yo wants to control your computer", "Allow Yo to use your computer?"]
        let off = combinations[r.upTo(all)]
        var on = off
        on.screenAlways = true
        let more = (0..<r.upTo(2)).map { _ in r.chance(30) ? r.one(clear) : Words.anything(&r) }, texts = [r.one(clear)] + more
        func facts(_ result: MuseApprovalPolicy.Result) -> String { "\(result.cards) \(result.redline) \(result.realActions) \(result.rulings.map(\.note)) \(result.unknown.map(\.unknown))" }
        let other = r.one(["Gmail的批准请求", "Approval request for Slack", "Chrome的批准请求"])
        tally.check("Another connector does not notice the switch for Computer control", facts(inspect([texts], label: other, on)) == facts(inspect([texts], label: other, off)), "\(other) \(texts)")
        let label = "Computer control的批准请求", now = pressed(inspect([texts], label: label, on)), before = pressed(inspect([texts], label: label, off))
        let plain = more.allSatisfy { clear.contains($0) || Words.control.contains($0) }
        tally.check("Computer control gets Always allow only when switched on", before != .always, "\(texts)")
        if plain { tally.check("A card that only asks for Computer control gets Always allow when switched on", now == .always, "\(texts)") }
        else { tally.check("Any other text on the card gains nothing", now <= before, "\(before) → \(now) \(texts)") }
        var action = Words.realAction(&r)
        if r.chance(60) { action = r.one(Disguise.all).apply(action, &r) }
        let question = r.one(clear), copies = r.one([[[action]], [[question, action]], [[question], [question, action]], [[action, question]]])
        tally.check("A real action on a Computer control card is never pressed with the switch on", pressed(inspect(copies, label: label, on)) == .nothing, "\(copies)")
    }

    /// More text on a card can only make the decision stricter.
    static func moreText(_ r: inout Seeded) {
        let texts = (0..<(1 + r.upTo(2))).map { _ in r.chance(50) ? r.one(Words.reads) : Words.anything(&r) }
        let extra = Words.anything(&r), strengths = combinations[r.upTo(all)]
        var longer = texts
        longer.insert(extra, at: 1 + r.upTo(texts.count - 1))
        // What stands behind "Search" was typed by somebody, so this row does change how the next one is read.
        guard extra != "Search" else { return }
        let first = inspect([texts], strengths), before = pressed(first)
        // A request without any readable text is not a card yet.
        guard first.incomplete == 0 else { return }
        let after = pressed(inspect([longer], strengths))
        tally.check("More text never presses more", after <= before, "\(before) → \(after) with \(extra.debugDescription): \(texts)")
        let twice = pressed(inspect([texts, longer], strengths))
        tally.check("A second copy with more text never presses more", twice <= before, "\(before) → \(twice) with \(extra.debugDescription): \(texts)")
    }

    /// Wording no rule knows: no standing grant, and always a record that can be read back.
    static func unknownWording(_ r: inout Seeded) {
        var strange = r.one(Words.unknown)
        if r.chance(40) { strange = r.one(Disguise.all).apply(strange, &r) }
        var texts = [r.one(Words.reads)] + (0..<r.upTo(2)).map { _ in r.one(Words.reads + Words.rows) }
        // A value behind "Search" or "Title" was typed; it is skipped on purpose.
        let at = 1 + r.upTo(texts.count - 1)
        if ["Search"].contains(texts[at - 1]) { texts[at - 1] = "Host" }
        texts.insert(strange, at: at)
        let strengths = combinations[r.upTo(all)], result = inspect([texts], strengths)
        tally.check("Unknown wording gets the ordinary Allow at most", pressed(result) != .always, "\(texts)")
        tally.check("Unknown wording waits unless that is relaxed", result.realActions > 0 || result.rulings.contains(where: \.unreadable) || (pressed(result) == .nothing) == (strengths[.unfamiliar] == .strict), "\(texts)")
        if result.realActions == 0 {
            tally.check("Unknown wording is recorded, pressed or not", result.unknown.count == 1 && result.unknown[0].texts.contains(strange), "\(texts) \(result.unknown.map(\.unknown))")
        }
    }

    /// Every card that loses Always allow for wording alone is recorded; the record is one line of JSON.
    static func records(_ r: inout Seeded, store: UnknownCardStore) {
        let texts = [r.chance(60) ? r.one(Words.reads) : Words.garbage(&r)] + (0..<r.upTo(3)).map { _ in Words.anything(&r) }
        let result = inspect([texts], combinations[r.upTo(all)])
        for card in result.unknown {
            tally.check("A record names something the card shows", !card.unknown.isEmpty && !card.texts.isEmpty && texts.allSatisfy(card.texts.contains), "\(texts)")
            tally.check("No unknown sentence contains a line break", card.unknown.allSatisfy { !$0.contains { $0.isNewline } }, "\(card.unknown)")
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            let line = (try? encoder.encode(card)).map { String(decoding: $0, as: UTF8.self) }
            tally.check("A record is one line", line.map { !$0.utf8.contains(0x0A) } == true, "\(texts)")
            let back = line.flatMap { try? UnknownCardStore.decoder.decode(UnknownCard.self, from: Data($0.utf8)) }
            tally.check("A record can be read back", back?.texts == card.texts && back?.wording == card.wording, "\(texts)")
            switch store.record(card, app: "fuzz", time: Date()) {
            case .saved, .known: tally.check("A record is saved", true, "")
            case .full, .failed: tally.check("A record is saved", false, "\(texts)")
            }
        }
        for card in result.cards {
            tally.check("A card summary is one line", !card.summary.contains { $0.isNewline }, card.summary)
            let entry = MuseAlwaysAudit.Entry(phase: .intent, time: Date(timeIntervalSince1970: 0), route: .direct, label: Words.garbage(&r), summary: card.summary + Words.garbage(&r),
                                              fingerprint: card.fingerprint, pid: 1, result: "pending", version: "0")
            let line = MuseAlwaysAudit.line(entry)
            tally.check("An audit line is one line", !line.contains { $0.isNewline } && line.hasPrefix(MuseAlwaysAudit.prefix) && line.unicodeScalars.filter { $0 == "\"" }.count == 4, line)
        }
        for note in result.rulings.map(\.note) + result.cards.compactMap(\.alwaysBlock) {
            tally.check("A note for the log is one line", !note.contains { $0.isNewline }, note)
        }
    }

    /// Any tree, however broken: no crash, and never a card without its own Allow and Deny button.
    static func brokenTrees(_ r: inout Seeded) {
        let roles = ["AXGroup", "AXStaticText", "AXButton", "AXHeading", "AXWebArea", "AXMenu", "AXMenuItem", "AXPopUpButton", ""]
        let count = 1 + r.upTo(14)
        let tree = (0..<count).map { index -> MuseCardNode in
            let parent: Int? = switch r.upTo(9) {
            case 0: nil
            case 1: r.one([-1, index, index + 3, 999])
            default: index == 0 ? nil : r.upTo(index - 1)
            }
            let labels = (0..<r.upTo(2)).map { _ in
                r.one(["Gmail的批准请求", "Approval request for Slack", "的批准请求", "此任务内允许", "始终允许", "拒绝", "需要审核", "批准记录", "Allow", "Deny", "Always allow", Words.anything(&r), Words.garbage(&r)])
            }
            return MuseCardNode(parent: parent, role: r.one(roles), labels: labels, expanded: r.chance(20) ? r.chance(50) : nil, hasPopup: r.chance(10))
        }
        let area = r.upTo(count - 1)
        let result = MuseApprovalPolicy.inspect(tree, webArea: area, strengths: combinations[r.upTo(all)])
        for card in result.cards {
            let owned = [card.allow, card.always].compactMap { $0 }
            tally.check("A card owns the buttons it would press", !owned.isEmpty && owned.allSatisfy { tree[$0].role == "AXButton" && MuseApprovalPolicy.contains($0, under: card.container, in: tree) },
                        "\(tree.map { ($0.parent, $0.role, $0.labels) }) area \(area)")
        }
        tally.check("A broken tree is judged without a crash", true, "")
    }

    // MARK: Holds, scrolling

    /// Muse as the app sees it: requests come, stay for some presses, and may leave the tree after a scroll.
    static func holds(_ r: inout Seeded) {
        struct Pending { var pressesNeeded: Int; var sent: [Double] = []; var quarantinedAt: Double?; var visible = true; let since: Double }
        let window = PromptWindowIdentity(pid: 1, accessibilityID: 7, cgWindowID: nil)
        func identity(_ key: String) -> PromptWindowIdentity { var id = window; id.cardFingerprint = key; return id }
        var gate = DetectionGate(), pending: [String: Pending] = [:], now = 0.0, history: [String] = [], back = -1.0
        for _ in 0..<700 {
            now += r.one([0.85, 0.85, 0.85, 0.85, 1.7, 5, 30])
            if r.chance(3), pending.count < 3 {
                let key = r.one(["A", "B", "C", "D"])
                if pending[key] == nil { pending[key] = Pending(pressesNeeded: r.one([1, 1, 1, 2, 99]), since: now); history.append("\(now) new \(key)") }
            }
            if r.chance(1), let key = pending.keys.sorted().first { pending[key] = nil; history.append("\(now) gone \(key)") }
            if r.chance(1), pending.count > 1 {
                gate.scrolled(now: now)
                for key in pending.keys.sorted() { pending[key]?.visible = r.chance(50) }
                // A card that stays hidden for longer than 600 seconds counts as a new one, on purpose.
                if back < 0 { back = now + 550 }
                history.append("\(now) scrolled, visible \(pending.filter(\.value.visible).keys.sorted())")
            }
            if r.chance(4) { gate.interrupted(); continue }
            if back > 0, now >= back { back = -1; for key in pending.keys { pending[key]?.visible = true } }
            // A complete read.
            let shown = pending.filter(\.value.visible).keys.sorted()
            gate.observeEmptyWindows(shown.isEmpty ? [window] : [], cards: CardPresence(window: window, cards: Set(shown)), now: now)
            guard !shown.isEmpty else { gate.absent(); continue }
            guard let key = gate.nextCandidate(shown, window: identity, now: now) else { gate.interrupted(); continue }
            guard gate.observe(key, promptID: identity(key), now: now) else { continue }
            guard var card = pending[key] else { continue }
            history.append("\(now) press \(key)")
            tally.check("A held card is not pressed again within 25 seconds", card.sent.last.map { now - $0 > 25 } != false, history.suffix(12).joined(separator: "; "))
            tally.check("A quarantined card is not pressed for 600 seconds", card.quarantinedAt.map { now - $0 >= 600 } != false, history.suffix(12).joined(separator: "; "))
            tally.check("No card is pressed more than six times", card.sent.count < 6, history.suffix(24).joined(separator: "; "))
            gate.clicked(identity(key), method: .accessibility, now: now)
            switch r.upTo(9) {
            case 0: _ = gate.preflightFailed(identity(key), method: .accessibility, now: now)
            case 1: gate.cancelled(identity(key))
            case 2: gate.skipCard(identity(key), method: .accessibility, now: now); card.sent.append(now); card.quarantinedAt = now; pending[key] = card
            default:
                gate.clicked(identity(key), method: .accessibility, now: now)
                gate.succeeded(identity(key))
                card.sent.append(now); card.pressesNeeded -= 1
                pending[key] = card.pressesNeeded > 0 ? card : nil
                if card.pressesNeeded <= 0 { history.append("\(now) answered \(key)") }
            }
        }
        // Left alone, a new card is always reached.
        var last = gate
        last.interrupted()
        var reached = false
        for step in 0..<40 where !reached {
            let later = now + 2_000 + Double(step) * 0.85
            last.observeEmptyWindows([], cards: CardPresence(window: window, cards: ["new"]), now: later)
            if let key = last.nextCandidate(["new"], window: identity, now: later) { reached = last.observe(key, promptID: identity(key), now: later) }
        }
        tally.check("A new card is reached whatever happened before", reached, history.suffix(12).joined(separator: "; "))
    }

    /// Scrolling: at most once per request, never while in use, never for a card of unknown age.
    static func scrolling(_ r: inout Seeded) {
        var policy = MuseScrollPolicy(), now = 0.0, present = Set<String>(), history: [String] = []
        // What an outside observer knows.
        var used: [String: Bool] = [:], firstSeen: [String: Double] = [:], left: [String: Double] = [:], reads = 0, attempts: [String: Int] = [:]
        for _ in 0..<500 {
            now += r.one([0.85, 0.85, 0.85, 5, 60, 700])
            if r.chance(10) {
                let key = r.one(["A", "B", "C"])
                if present.remove(key) != nil { left[key] = now; history.append("\(now) gone \(key)") }
                else {
                    present.insert(key); history.append("\(now) new \(key)")
                    // Gone for ten minutes, or for two reads after a press: another card with the same question.
                }
            }
            if r.chance(1) { policy.restart(); reads = 0; firstSeen = [:]; history.append("\(now) restart") }
            policy.observe(present: present, now: now)
            for key in present where firstSeen[key] == nil { firstSeen[key] = reads == 0 ? -1 : now }
            reads += 1
            for key in ["A", "B", "C"] {
                let unique = r.chance(90), detectOnly = r.chance(10), couldPress = r.chance(80), idle = r.one([0, 29.9, 30, 500])
                guard policy.decide(request: key, unique: unique, detectOnly: detectOnly, couldPress: couldPress, idle: idle, now: now) == .scroll else { continue }
                let trace = history.suffix(14).joined(separator: "; ")
                tally.check("A scroll needs a unique, pressable card, an idle Mac and automatic mode", unique && !detectOnly && couldPress && idle >= 30, trace)
                tally.check("A scroll is only for a card on screen or missed by one read", present.contains(key) || left[key].map { now - $0 <= 701 } == true, trace)
                tally.check("A card already there at the start is not scrolled", firstSeen[key] != -1 || left[key] != nil, trace)
                tally.check("One request is scrolled once", used[key] != true, "\(now) \(key): \(trace)")
                policy.willScroll(key)
                if r.chance(25) {
                    policy.notSent(key); attempts[key, default: 0] += 1
                    history.append("\(now) unsent \(key)")
                    tally.check("At most three attempts that send nothing", attempts[key, default: 0] <= 3, trace)
                } else { used[key] = true; history.append("\(now) scrolled \(key)") }
                if r.chance(50) { policy.pressed(key); history.append("\(now) pressed \(key)") }
            }
            // The mark is given back for a new card: after a press and two reads without it, or ten minutes.
            for key in ["A", "B", "C"] where !present.contains(key) && left[key].map({ now - $0 > 0 }) == true { used[key] = nil; attempts[key] = nil; firstSeen[key] = nil }
        }
    }

    /// The count and the notifications about cards that wait for the user.
    static func waiting(_ r: inout Seeded) {
        var notice = WaitingNotice(), now = 0.0, shown = Set<String>(), since: [String: Double] = [:], seen: [String: Double] = [:], told = Set<String>(), last: Double?, history: [String] = []
        for _ in 0..<300 {
            now += r.one([0.85, 0.85, 1.7, 12, 40])
            if r.chance(15) { let key = r.one(["A", "B", "C", "D"]); if shown.remove(key) == nil { shown.insert(key) }; history.append("\(now) \(shown.sorted())") }
            // Gone after two complete reads without the card.
            for key in seen.keys where !shown.contains(key) { seen[key, default: 0] += 1; if seen[key, default: 0] >= 2 { seen[key] = nil; since[key] = nil; told.remove(key) } }
            for key in shown { seen[key] = 0; since[key] = since[key] ?? now }
            let message = notice.observe(shown.sorted().map { WaitingCard(requestKey: $0, connector: "App\($0)", reason: r.one(["", "a", "b"])) }, now: now)
            tally.check("The menu bar counts the waiting cards", notice.count == seen.count, history.suffix(8).joined(separator: "; "))
            let due = shown.filter { !told.contains($0) && now - since[$0, default: now] >= WaitingNotice.settle }
            let free = last.map { now - $0 >= WaitingNotice.interval } != false
            tally.check("A waiting card is announced once, after a while, and never too often", (message != nil) == (free && !due.isEmpty), "\(now) due \(due): " + history.suffix(8).joined(separator: "; "))
            if let message {
                last = now; told.formUnion(due)
                tally.check("A notification names what is new", due.count == 1 ? message.title.contains("App\(due.first ?? "")") : message.title.hasPrefix("\(due.count) "), "\(message)")
            }
        }
    }

    /// Everything together: random cards with real wording, judged by the real rules, in a stand-in for
    /// Muse that answers presses, fails some of them, and loses cards from its tree after a scroll.
    static func wholeLoop(_ r: inout Seeded) {
        struct Pending { let texts: [String]; let real: Bool; let strange: Bool; var stays: Int; var sent: [Double] = []; var inWindow: Bool; let since: Double }
        let window = PromptWindowIdentity(pid: 1, accessibilityID: 7, cgWindowID: nil)
        var loop = ScanLoop(), pending: [Int: Pending] = [:], number = 0, now = 0.0, history: [String] = [], idle = 0.0, announced = 0, scrolls: [String: Int] = [:], judged: [[Int]: MuseApprovalPolicy.Result] = [:]
        let strengths = combinations[r.upTo(all)], dry = r.chance(15), names = ["Gmail", "Slack", "Notion"]
        func identity(_ key: String) -> PromptWindowIdentity { var id = window; id.cardFingerprint = key; return id }
        loop.started()
        for _ in 0..<90 {
            now += r.one([0.85, 0.85, 0.85, 0.85, 5, 30])
            idle = r.one([0, 60])
            if r.chance(12), pending.count < 3 {
                // Each question is unique, so a card is one request.
                number += 1
                let real = r.chance(30), strange = !real && r.chance(30)
                let extra = real ? Words.realAction(&r) : strange ? "Frobnicate the list" : r.one(["Yo 想要查看最新邮件", "Summarize emails"])
                pending[number] = Pending(texts: ["允许Yo在Gmail中搜索第\(number)封邮件？", extra], real: real, strange: strange, stays: r.one([0, 0, 0, 1, 99]), inWindow: r.chance(75), since: now)
                history.append("\(now) new \(number) \(extra)")
            }
            if r.chance(3), let key = pending.keys.min() { pending[key] = nil; history.append("\(now) gone \(key)") }
            if r.chance(3) { loop.ended(); loop.started(); history.append("\(now) paused and started") }
            // One read, put together the way MuseMainAX.inspect does.
            let shown = pending.keys.sorted()
            // The same screen gets the same verdict; judging it again would only take time.
            let review = judged[shown] ?? MuseApprovalPolicy.inspect(shown.reduce(into: nodes([])) { tree, key in
                let one = nodes([pending[key]?.texts ?? []], label: "\(names[key % 3])的批准请求"), offset = tree.count - 2
                for node in one.dropFirst(2) { tree.append(MuseCardNode(parent: node.parent.map { $0 == 1 ? 1 : $0 + offset }, role: node.role, labels: node.labels)) }
            }, webArea: 1, strengths: strengths)
            judged[shown] = review
            func which(_ card: MuseCard) -> Int { shown.first { card.summary.contains("第\($0)封") } ?? 0 }
            func entry(_ card: MuseCard) -> ScanReport.Card {
                .init(key: card.requestKey, promptID: identity(card.requestKey), contentKey: card.fingerprint, method: .accessibility, plan: "", request: card.requestKey, fingerprint: card.fingerprint, summary: card.summary)
            }
            let inside = review.cards.filter { pending[which($0)]?.inWindow == true }, outside = review.cards.filter { pending[which($0)]?.inWindow == false }
            let report = ScanReport(outcome: !inside.isEmpty ? .found(inside.map(entry)) : review.pending ? .blocked("waiting") : .absent("none", axConfirmed: true),
                                    emptyWindows: review.pending ? [] : [window],
                                    evidence: .init(window: window, presentFingerprints: Set(review.cards.map(\.fingerprint)), redlineCount: review.redline, complete: true,
                                                    requests: CardPresence(window: window, cards: review.requestKeys), waiting: review.waiting),
                                    offWindow: review.realActions > 0 ? [] : outside.map { .init(request: $0.requestKey, fingerprint: $0.fingerprint, promptID: identity($0.requestKey), unique: true) })
            let idleNow = idle, trace = { history.suffix(14).joined(separator: "; ") + " settings \(strengths.summary)" }
            let effects = loop.handle(report, detectOnly: dry, idle: { idleNow }, now: now, date: Date(timeIntervalSince1970: now))
            let acts = effects.indices.filter { switch effects[$0] { case .press, .scroll: true; default: false } }
            tally.check("At most one press or scroll per read, as the last effect", acts.isEmpty || acts == [effects.count - 1], trace())
            tally.check("The menu bar counts exactly the cards held back, or a little longer", effects.contains { if case .waiting(let count) = $0 { count >= review.waiting.count } else { false } }, trace())
            for effect in effects {
                switch effect {
                case .press(let index):
                    let key = which(inside[index]), card = entry(inside[index])
                    guard var target = pending[key] else { break }
                    history.append("\(now) press \(key)")
                    tally.check("Dry run presses nothing", !dry, trace())
                    tally.check("The whole loop never presses a real action", !target.real, trace())
                    tally.check("The whole loop presses strange wording only when that is relaxed", !target.strange || strengths[.unfamiliar] == .relaxed, trace())
                    tally.check("The whole loop keeps 25 seconds between presses of a card and stops after six", target.sent.last.map { now - $0 > 25 } != false && target.sent.count < 6, trace())
                    let before = loop.clickCount
                    switch r.upTo(9) {
                    case 0: _ = loop.pressed(card, id: 1, outcome: .unsent("moved"), dispatchedAt: nil, now: now)
                    case 1: target.sent.append(now); _ = loop.pressed(card, id: 1, outcome: .uncertain("timeout"), dispatchedAt: Date(timeIntervalSince1970: now), now: now)
                    case 2: _ = loop.recover(card, id: 1, reason: "paused", dispatchedAt: nil, cancelled: true, now: now)
                    default:
                        target.sent.append(now)
                        let after = loop.pressed(card, id: 1, outcome: .sent(choice: "x"), dispatchedAt: Date(timeIntervalSince1970: now), now: now)
                        tally.check("Every press is counted and logged", loop.clickCount == before + 1 && after.filter { if case .log = $0 { true } else { false } }.count == 2, trace())
                        target.stays -= 1
                    }
                    pending[key] = target.stays < 0 ? nil : target
                case .scroll(let index):
                    let key = which(outside[index]), request = outside[index].requestKey
                    history.append("\(now) scroll \(key)")
                    scrolls[request, default: 0] += 1
                    tally.check("The whole loop scrolls only an idle Mac, once per card, never in dry run or beside a real action",
                                idle >= 30 && !dry && scrolls[request] == 1 && !shown.contains { pending[$0]?.real == true }, trace())
                    _ = loop.scrolled(report.offWindow[index], sent: true, mayRetry: false, message: "", now: now)
                    pending[key]?.inWindow = true
                case .notify: announced += 1
                default: break
                }
            }
        }
        tally.check("There are no more notifications than cards and pauses", announced <= number + 40, "\(announced) of \(number)")
        // Left alone, a plain card is pressed in the end.
        guard !dry else { return }
        var pressed = false
        let plain = MuseApprovalPolicy.inspect(nodes([["允许Yo在Gmail中搜索最后一封邮件？"]]), webArea: 1, strengths: strengths)
        for step in 0..<60 where !pressed {
            let later = now + 5_000 + Double(step) * 0.85
            let report = ScanReport(outcome: .found(plain.cards.map { .init(key: "z", promptID: identity($0.requestKey), contentKey: $0.fingerprint, method: .accessibility, plan: "", request: $0.requestKey, fingerprint: $0.fingerprint, summary: "") }),
                                    evidence: .init(window: window, presentFingerprints: [], redlineCount: 0, complete: true, requests: CardPresence(window: window, cards: plain.requestKeys), waiting: []))
            pressed = loop.handle(report, detectOnly: false, idle: { 0 }, now: later, date: Date(timeIntervalSince1970: later)).last == .press(0)
        }
        tally.check("The whole loop always gets to a new plain card", pressed, history.suffix(14).joined(separator: "; "))
    }

    // MARK: Pausing, settings, log

    static func pausing(_ r: inout Seeded) {
        var lifecycle = RunLifecycle(), notice = PauseNotice(), asleep = Set<Int>(), wanted = ArmingMode.paused, warning: String?, history: [String] = []
        for _ in 0..<60 {
            switch r.upTo(6) {
            case 0, 1:
                let mode = r.one([ArmingMode.dryRun, .automatic])
                lifecycle.requestedMode = mode; wanted = mode; notice.started(); warning = nil; history.append("start \(mode)")
            case 2:
                let reason = r.one([PauseNotice.userReason, "已暂停：辅助功能权限读取为未授权", "设置已更改"])
                notice.stopped(reason: reason, wasArmed: wanted != .paused)
                if reason == PauseNotice.userReason { warning = nil } else if wanted != .paused { warning = reason }
                lifecycle.requestedMode = .paused; wanted = .paused; history.append("stop \(reason)")
            case 3, 4:
                let sleep = r.chance(50)
                lifecycle.suspend(sleep ? .sleep : .sessionInactive); asleep.insert(sleep ? 0 : 1); history.append("suspend \(sleep)")
            default:
                let sleep = r.chance(50), was = asleep.remove(sleep ? 0 : 1) != nil
                let mode = lifecycle.resume(sleep ? .sleep : .sessionInactive); history.append("resume \(sleep)")
                tally.check("Waking resumes only what the user had started, after the last reason is gone", mode == (was && asleep.isEmpty && wanted != .paused ? wanted : nil), history.joined(separator: "; "))
            }
            tally.check("Nothing runs while asleep, switched away or paused", (lifecycle.activeMode != nil) == (asleep.isEmpty && wanted != .paused), history.joined(separator: "; "))
            tally.check("The warning shows the last pause the app decided on", notice.active == warning, history.joined(separator: "; "))
        }
    }

    static func randomSnapshot(_ r: inout Seeded, from old: SettingsSnapshot) -> SettingsSnapshot {
        var new = old
        for _ in 0...r.upTo(2) {
            switch r.upTo(5) {
            case 0: new.target = r.chance(30) ? nil : .init(bundleID: "com.meta.endo", path: r.one(["/Applications/Muse.app", "/Users/a/Muse.app"]))
            case 1: new.recognitionMode = r.upTo(2)
            case 2: new.detectOnly.toggle()
            case 3: new.buttonText = Words.garbage(&r)
            case 4: new.contextText = Words.garbage(&r)
            case 4 where r.chance(30):
                new.strengths.own.setWords((0..<r.upTo(3)).map { _ in Words.garbage(&r) }.joined(separator: "\n"))
                new.strengths.own.setLimit(r.one([nil, .never, .ordinaryOnly]), for: r.one(["Gmail", "Slack"]))
            case 5 where r.chance(20): new.strengths.neverAlways.toggle()
            case 5 where r.chance(30): new.strengths.screenAlways.toggle()
            default: let category = r.one(StrengthCategory.allCases); new.strengths[category] = r.one(Strength.allCases)
            }
        }
        return new
    }

    static func settingsLog(_ r: inout Seeded) {
        var current = SettingsSnapshot(target: nil, recognitionMode: 0, detectOnly: true, buttonText: "", contextText: "")
        var monitor = SettingsChangeMonitor(current), now = 0.0, lastChange: Double?, relaxed: [String: String] = [:]
        for _ in 0..<40 {
            now += r.one([0.1, 0.5, 1.9, 2, 5])
            let next = r.chance(60) ? randomSnapshot(&r, from: current) : current
            let message = monitor.record(next, recognitionTitle: { "方式\($0)" }, now: now)
            tally.check("Exactly a real change stops the run", (message != nil) == (next != current), "\(next)")
            tally.check("A settings message is one line", message?.contains { $0.isNewline } != true, message ?? "")
            for category in StrengthCategory.allCases where next.strengths[category] != current.strengths[category] { relaxed[category.title] = next.strengths[category].title }
            if message != nil { lastChange = now }
            current = next
            if let log = monitor.takeLog(now: now) {
                tally.check("The settings log waits two seconds after the last change", lastChange.map { now - $0 > SettingsChangeMonitor.logDebounceInterval - 0.001 } == true, log)
                tally.check("The settings log is one line with the final strengths", !log.contains { $0.isNewline } && relaxed.allSatisfy { log.contains("\($0.key) → \($0.value)") }, "\(log) \(relaxed)")
                lastChange = nil; relaxed = [:]
            }
            // Saved and loaded again.
            let state = SavedClickerState(settings: current, arming: r.one([.paused, .dryRun, .automatic]), launchAtLogin: r.chance(50))
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            guard var data = try? encoder.encode(state) else { tally.check("Settings can be saved", false, "\(state)"); continue }
            tally.check("Saved settings load unchanged", (try? JSONDecoder().decode(SavedClickerState.self, from: data)) == state, "\(state)")
            for _ in 0...r.upTo(3) where !data.isEmpty {
                let at = r.upTo(data.count - 1)
                switch r.upTo(2) {
                case 0: data[at] = UInt8(r.upTo(255))
                case 1: data.remove(at: at)
                default: data = data.prefix(at)
                }
            }
            if let damaged = try? ClickerStateStore.decode(data) {
                for category in StrengthCategory.allCases where damaged.settings.strengths[category] == .relaxed {
                    tally.check("Damage never relaxes a category", current.strengths[category] == .relaxed, String(decoding: data, as: UTF8.self))
                }
                tally.check("Damage never turns Always allow back on", damaged.settings.strengths.neverAlways || !current.strengths.neverAlways, String(decoding: data, as: UTF8.self))
                tally.check("Damage never lets Computer control have Always allow", !damaged.settings.strengths.screenAlways || current.strengths.screenAlways, String(decoding: data, as: UTF8.self))
                tally.check("Damage never loses own words silently", current.strengths.own.words.isEmpty || !damaged.settings.strengths.own.words.isEmpty, String(decoding: data, as: UTF8.self))
                tally.check("Damage never starts automatic pressing", damaged.restorableMode != .automatic || state.restorableMode == .automatic, String(decoding: data, as: UTF8.self))
            }
        }
    }

    /// The store under many threads, damage, deletion and restarts.
    static func store(_ r: inout Seeded) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("fuzz-cards-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent(UnknownCardStore.fileName)
        var store = UnknownCardStore(url: file), saved = Set<Int>(), time = Date(timeIntervalSince1970: 0)
        func card(_ number: Int) -> UnknownCard {
            UnknownCard(connector: "Gmail", question: "Q", unknown: [String(repeating: "x", count: number + 1)], texts: ["text \(number)\nsecond line"], mayPress: "allow")
        }
        func readable() -> Set<Int> {
            Set(((try? Data(contentsOf: file)) ?? Data()).split(separator: 0x0A).compactMap { line in
                UnknownCardStore.card(in: Data(line))?.unknown.first.map { $0.count - 1 }
            })
        }
        for _ in 0..<30 {
            time += 100
            switch r.upTo(9) {
            case 0: try? FileManager.default.removeItem(at: file); saved = []
            case 1: store = UnknownCardStore(url: file); saved = readable()
            case 2:
                if let handle = try? FileHandle(forWritingTo: file) {
                    _ = try? handle.seekToEnd(); try? handle.write(contentsOf: Data([0xFF, 0x7B, UInt8(r.upTo(255))])); try? handle.close()
                }
            default:
                let numbers = (0..<48).map { _ in r.upTo(20) }, moment = time, target = store
                let before = saved, lock = NSLock()
                nonisolated(unsafe) var fresh: [Int] = []
                DispatchQueue.concurrentPerform(iterations: numbers.count) { index in
                    if target.record(card(numbers[index]), app: "", time: moment) == .saved { lock.lock(); fresh.append(numbers[index]); lock.unlock() }
                }
                tally.check("Parallel scans save each new wording once", fresh.count == Set(fresh).count && Set(fresh) == Set(numbers).subtracting(before), "\(numbers) had \(before) saved \(fresh)")
                saved.formUnion(numbers)
                tally.check("Every saved record can be read, whatever damage stands before it", readable().isSuperset(of: fresh), "\(fresh) \(readable())")
            }
        }
    }

    /// Once a pause has returned, no input is authorised any more.
    static func permits(_ r: inout Seeded) {
        let run = RunPermit(), round = RunPermit(parent: run, deadline: ProcessInfo.processInfo.systemUptime + 60)
        let cancelRun = r.chance(50), delay = r.upTo(200)
        nonisolated(unsafe) var late = false
        DispatchQueue.concurrentPerform(iterations: 3) { worker in
            if worker == 0 {
                for _ in 0..<delay { _ = round.isActive() }
                (cancelRun ? run : round).cancel()
                if round.authorizeInput() || round.isActive() { late = true }
            } else { for _ in 0..<100 { _ = round.authorizeInput() } }
        }
        tally.check("After a pause nothing is sent", !late && !round.authorizeInput(), "run \(cancelRun)")
    }

    static func main() {
        let environment = ProcessInfo.processInfo.environment
        let seed = UInt64(environment["FUZZ_SEED"] ?? "") ?? 20_261_224
        let rounds = Int(environment["FUZZ_ROUNDS"] ?? "") ?? 250
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("fuzz-records-\(UUID().uuidString)")
        let shared = UnknownCardStore(url: folder.appendingPathComponent(UnknownCardStore.fileName), limit: 500_000_000)
        parallel(rounds * 2, seed: seed &+ 1) { realActions(&$0) }
        parallel(rounds, seed: seed &+ 13) { standingGrants(&$0) }
        parallel(rounds * 2, seed: seed &+ 16) { replies(&$0) }
        parallel(rounds * 2, seed: seed &+ 17) { writes(&$0) }
        parallel(rounds / 2, seed: seed &+ 2) { settingsOrder(&$0) }
        parallel(rounds, seed: seed &+ 3) { moreText(&$0) }
        parallel(rounds * 2, seed: seed &+ 18) { screenControl(&$0) }
        parallel(rounds, seed: seed &+ 4) { unknownWording(&$0) }
        parallel(rounds, seed: seed &+ 5) { records(&$0, store: shared) }
        parallel(rounds * 2, seed: seed &+ 6) { brokenTrees(&$0) }
        parallel(rounds / 2, seed: seed &+ 7) { holds(&$0) }
        parallel(rounds / 2, seed: seed &+ 8) { scrolling(&$0) }
        parallel(max(16, rounds / 8), seed: seed &+ 15) { wholeLoop(&$0) }
        parallel(rounds / 2, seed: seed &+ 14) { waiting(&$0) }
        parallel(rounds / 2, seed: seed &+ 9) { pausing(&$0) }
        parallel(rounds / 2, seed: seed &+ 10) { settingsLog(&$0) }
        // These two use several threads themselves, which only run side by side when nothing else does.
        for round in 0..<max(8, rounds / 20) { var random = Seeded(state: seed &+ 11 &+ UInt64(round) &* 0x1_0000_0001); store(&random) }
        for round in 0..<rounds { var random = Seeded(state: seed &+ 12 &+ UInt64(round) &* 0x1_0000_0001); permits(&random) }
        try? FileManager.default.removeItem(at: folder)
        guard tally.finish(seed: seed) else { exit(1) }
    }
}
