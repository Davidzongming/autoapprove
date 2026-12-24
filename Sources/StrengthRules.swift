import Foundation

/// What the wording of one card allows under the chosen strengths. The hard red line comes first
/// and does not depend on them. After that every category is looked at and the strictest wins.
struct CardRuling {
    struct Finding: Hashable {
        // nil: a real send, payment, unsubscribe or production change.
        let category: StrengthCategory?
        let strength: Strength
        let term: String

        var note: String {
            guard let category else { return "红线 · 命中“\(term)” · 任何强度都不点" }
            let effect = switch (category, strength) {
            case (.access, .strict): "不点始终允许"
            case (.access, .relaxed): "只读时可点始终允许"
            case (_, .strict): "不点"
            case (_, .relaxed): "只点普通允许"
            }
            return "\(category.title)（\(strength.title)） · 命中“\(term)” · \(effect)"
        }
    }

    /// Set when the card must not be pressed at all.
    private(set) var stop: Finding?
    /// Categories found on a card that may be pressed.
    private(set) var limits: [Finding] = []

    /// Why Always allow is ruled out by a category, whatever the read-only check says.
    var alwaysBlock: String? {
        limits.first { $0.category != .access || $0.strength == .strict }.map { "\($0.category?.title ?? "")（\($0.strength.title)）" }
    }

    static func judge(_ texts: [String], question: String, connector: String?, strengths: StrengthSettings) -> CardRuling {
        var ruling = CardRuling()
        func stopped(_ category: StrengthCategory?, _ term: String) -> CardRuling {
            CardRuling(stop: Finding(category: category, strength: .strict, term: term))
        }
        func clearlyReads() -> Bool { ReadingRules.onlyReads(texts, question: question, connector: connector) }

        if let red = RuntimeApprovalPolicy.redTerm(texts) {
            // Only wording such as "pay stubs" is an option, and only when nothing else is on the card.
            guard let record = ReadingRules.recordTerm(texts), clearlyReads() else { return stopped(nil, red) }
            guard strengths[.reading] == .relaxed else { return stopped(.reading, record) }
            ruling.limits.append(Finding(category: .reading, strength: .relaxed, term: record))
        }
        if let use = MessageRecipient.uses(texts).first(where: \.doubtful) {
            let term = "\(use.verb) + 人名"
            guard strengths[.namedPerson] == .relaxed else { return stopped(.namedPerson, term) }
            guard MessageRecipient.uses(texts).allSatisfy(\.clearNoun), clearlyReads() else { return stopped(nil, term) }
            ruling.limits.append(Finding(category: .namedPerson, strength: .relaxed, term: term))
        }
        if let term = PublishingRules.term(texts) {
            guard strengths[.publishing] == .relaxed else { return stopped(.publishing, term) }
            ruling.limits.append(Finding(category: .publishing, strength: .relaxed, term: term))
        }
        if let term = accessTerm(texts) {
            ruling.limits.append(Finding(category: .access, strength: strengths[.access], term: term))
        }
        return ruling
    }

    private static func accessTerm(_ texts: [String]) -> String? {
        if RuntimeApprovalPolicy.searchable(texts).contains("访问") { return "访问" }
        let forms = RuntimeApprovalPolicy.inflections("access").union(["accesses"])
        return RuntimeApprovalPolicy.words(texts).first(where: forms.contains)
    }
}

/// Publishing, posting and sharing. In doubt it counts as publishing.
enum PublishingRules {
    private static let terms = ["发布", "发帖", "发贴", "发推", "发微博", "发朋友圈", "发动态", "发表", "张贴", "刊登", "分享", "共享", "设为公开", "改为公开"]
    // Things that were published or shared before, read rather than published now.
    private static let harmless = "(查看|搜索|读取|列出|访问|浏览|打开|查找|获取|查询)(你的|您的|我的|所有|全部)?(共享|分享)"
        + "(日历|文件夹|云端硬盘|云盘|文件|文档|链接|收件箱|邮箱|表格|相册|记录)(?![^,.!?;。]*(给|到|至))"
        + "|(与|和)(我|你|您)(共享|分享)|(共享|分享)给(我|你|您)|已(共享|分享|发布|发表)|(新|最近|最新|刚|刚刚|所)发布的|发布(日期|时间|会|者|于)"

    private static let publish: Set<String> = ["publish", "publishes", "publishing", "republish", "republishing"]
    private static let postBase: Set<String> = ["post", "repost", "tweet", "retweet", "crosspost"]
    private static let postThird: Set<String> = ["posts", "reposts", "tweets", "retweets"]
    private static let postDoing: Set<String> = ["posting", "reposting", "tweeting", "retweeting"]
    private static let share: Set<String> = ["share", "reshare"]
    // Words before which "post" is a noun, on top of "the", "read" and similar ones.
    private static let postKinds: Set<String> = ["blog", "forum", "instagram", "facebook", "linkedin", "reddit", "twitter", "job", "popular", "top", "old",
                                                 "saved", "pinned", "first", "last", "next"]
    private static let postCompounds: Set<String> = ["office", "offices", "code", "codes", "box", "mortem", "mortems", "card", "cards"]
    private static let objects: Set<String> = ["a", "an", "the", "this", "that", "these", "those", "it", "them", "your", "my", "his", "her", "their", "our",
                                               "to", "some", "all", "every", "new"]

    static func term(_ texts: [String]) -> String? {
        let text = RuntimeApprovalPolicy.withoutCompounds(RuntimeApprovalPolicy.searchable(texts))
            .replacingOccurrences(of: harmless, with: "·", options: .regularExpression)
        if let term = terms.first(where: text.contains) { return term }
        return RuntimeApprovalPolicy.sentences(texts).lazy.compactMap(term(in:)).first
    }

    private static func term(in tokens: [String]) -> String? {
        for index in tokens.indices {
            let word = tokens[index]
            let before = index > 0 ? tokens[index - 1] : "", next = index + 1 < tokens.count ? tokens[index + 1] : ""
            if publish.contains(word) { return word }
            let noun = RuntimeApprovalPolicy.nounLeads.contains(before) || postKinds.contains(before)
            if postBase.contains(word), !noun, !postCompounds.contains(next) { return word }
            if postDoing.contains(word), !noun { return word }
            // "Yo posts the update" publishes, "search posts" and "posts about housing" do not.
            if postThird.contains(word) || word == "shares", !noun, objects.contains(next) { return word }
            if share.contains(word) || word == "sharing", !noun, before != "market", !["price", "prices"].contains(next) { return word }
            if ["make", "makes", "making", "set"].contains(word), tokens[(index + 1)...].prefix(5).contains("public") { return "\(word) public" }
        }
        return nil
    }
}

/// Decides whether a card clearly only reads about payments or production. Everything that is not
/// recognised here keeps counting as a real action.
enum ReadingRules {
    // A fixed list of records. 账单 and "details" are not on it: 支付账单 pays the bill.
    // What may follow is limited too, because 购买历史书 buys a book.
    private static let chinese = "(?<![并后再请去来])(?:付款|支付|购买|订购|下单|转账|转帐|汇款|打款|缴费|结账|购票)的?(?:记录|历史|明细|凭证|收据|流水|回单)"
        + "(?=$|[\\s,.!?;，。！？；、：:()（）\"“”]|的|和|与|或|中|里|及|邮件|相关)"
        + "|生产(?:环境|服务器|数据库|系统|集群|库)的?(?:日志|监控|指标|告警|状态)"
    private static let english = "(?<!\\b(?:and|then|to|please|or|now|also)\\s)\\b"
        + "(?:payments?[ -](?:history|histories|records?|receipts?|confirmations?|notices?|reminders?|statements?)|pay[ -]?(?:stubs?|slips?)"
        + "|purchase (?:history|histories|receipts?|confirmations?)|production (?:logs|metrics|alerts|errors|dashboards?|reports|status))"
        + "(?=\\s*(?:$|[^\\p{L}\\s]|\\b(?:and|or|from|in|for|of|on|about|by|since|between|last|this|that|which|at|within|over|during)\\b))"
    private static let records = chinese + "|" + english
    // Verbs that do something, on top of the write wording that rules out Always allow.
    private static let actionWords = ["enter", "type", "provide", "complete", "confirm", "process", "approve", "authorize", "authorise", "issue", "finish",
                                      "proceed", "continue", "charge", "refund", "settle", "withdraw", "deposit", "redeem", "deploy", "restart", "reboot",
                                      "roll", "rollback", "release", "trigger", "start", "stop", "kill", "scale", "drop", "truncate", "push", "rotate",
                                      "migrate", "place", "claim", "dispute", "renew", "spend", "donate", "convert", "switch", "turn", "fix", "reset",
                                      "override", "retry", "repeat", "initiate", "launch", "configure", "connect", "close", "give", "hand", "pass", "top"]
    private static let actionTerms = ["填写", "填入", "输入", "提供", "完成", "确认", "处理", "批准", "审批", "扣款", "扣费", "退款", "充值", "提现", "续费", "还款",
                                      "部署", "重启", "回滚", "上线", "下线", "触发", "停止", "启动", "扩容", "缩容", "推送", "迁移", "同步", "重置", "切换", "办理",
                                      "代付", "代缴", "打赏", "捐款", "申请", "重试", "变更", "给", "转交", "交付", "传到"]

    static func recordTerm(_ texts: [String]) -> String? {
        texts.lazy.compactMap { text in text.range(of: records, options: [.regularExpression, .caseInsensitive]).map { text[$0].lowercased() } }.first
    }

    /// True when, without the names of records, nothing on the card is a red line, a write or any
    /// other action, the question asks to read, and every record follows a read verb.
    static func onlyReads(_ texts: [String], question: String, connector: String?) -> Bool {
        let rest = texts.map(withoutRecords)
        guard RuntimeApprovalPolicy.redTerm(rest) == nil, texts.allSatisfy(readsItsRecords),
              MuseAlwaysEligibility.block(rest, question: withoutRecords(question), connector: connector) == nil else { return false }
        // Every card is labelled "Gmail的批准请求"; that word approves nothing.
        let plain = RuntimeApprovalPolicy.searchable(rest).replacingOccurrences(of: "的批准请求", with: " ")
        let forms = Set(actionWords.flatMap(RuntimeApprovalPolicy.inflections))
        return !actionTerms.contains(where: plain.contains) && !RuntimeApprovalPolicy.words(rest).contains(where: forms.contains)
    }

    private static func withoutRecords(_ text: String) -> String {
        text.replacingOccurrences(of: records, with: " · ", options: [.regularExpression, .caseInsensitive])
            // "messages Anna wrote": the verb belongs to the message, not to the request.
            .replacingOccurrences(of: "(\\b(?:emails?|messages?|mails?|texts?)(?:\\s+\\p{Lu}[\\p{L}'’-]*){1,2}\\s+)(?:wrote|left|received|got|has|had)\\b",
                                  with: "$1", options: .regularExpression)
    }

    private static func readsItsRecords(_ text: String) -> Bool {
        text.components(separatedBy: CharacterSet(charactersIn: ".!?;。！？；\n")).allSatisfy { sentence in
            guard let first = sentence.range(of: records, options: [.regularExpression, .caseInsensitive]) else { return true }
            return MuseAlwaysEligibility.reads([String(sentence[..<first.lowerBound])])
        }
    }
}
