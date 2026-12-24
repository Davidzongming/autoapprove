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
        if let term = PublishingRules.term(texts, connector: connector) {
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
    private static let harmless = "(查看|搜索|读取|列出|访问|浏览|打开|查找|获取|查询)(你的|您的|我的|所有|全部)?发布(说明|记录|日志|历史)|(共享|分享|发布|发表)的"
        + "|在(你的|您的|我的)?共享(文件夹|日历|云端硬盘|云盘|邮箱|收件箱|相册)(中|里|内)"
        + "|(查看|搜索|读取|列出|访问|浏览|打开|查找|获取|查询)(你的|您的|我的|所有|全部)?(共享|分享)"
        + "(日历|文件夹|云端硬盘|云盘|文件|文档|链接|收件箱|邮箱|表格|相册|记录)(?![^,.!?;。]*(给|到|至))"
        + "|(与|和)(我|你|您)(共享|分享)|(共享|分享)给(我|你|您)|已(共享|分享|发布|发表)|发布(日期|时间|会|者|于)"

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

    // Names that contain one of the words.
    private static let names = "(?i)\\b(share ?point|share ?file|(washington|new york|huffington|jerusalem|bangkok|denver) post)\\b"

    static func term(_ texts: [String], connector: String?) -> String? {
        let texts = texts.map { text in
            guard let connector, PublishingRules.term(in: RuntimeApprovalPolicy.words([connector]) + ["x"]) != connector.lowercased() else { return text }
            return text.replacingOccurrences(of: connector, with: " · ", options: .caseInsensitive)
        }.map { $0.replacingOccurrences(of: names, with: " · ", options: .regularExpression) }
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
            let earlier = index > 1 ? tokens[index - 2] : ""
            // "this LinkedIn post", "earnings per share"
            let noun = RuntimeApprovalPolicy.nounLeads.contains(before) || postKinds.contains(before) || before == "per"
                || before == "in" && earlier == "linked" || ["this", "that", "a", "an", "each", "every"].contains(earlier) && before != "and"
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

/// Decides whether a card clearly only reads about payments or production, or clearly only reads
/// messages. It knows harmless words, not harmful ones: any other word makes it a real action.
enum ReadingRules {
    private static let end = "(?=$|[\\s,.!?;:。()\"“”、]|的|和|与|或|中|里|及|邮件|相关)"
    // 账单 and "details" are not on the list: 支付账单 pays the bill. 购买历史书 buys a book.
    private static let chinese = "(?<![并后再请去来和与及或])(?:付款|支付|购买|订购|下单|转账|转帐|汇款|打款|缴费|结账|购票|充值|续费|扣款|还款|退款)的?"
        + "(?:记录|历史|明细|凭证|收据|流水|回单)" + end + "|生产(?:环境|服务器|数据库|系统|集群|库)的?(?:日志|监控|指标|告警|状态)" + end
    private static let english = "(?<!\\b(?:and|then|to|please|or|now|also)\\s)\\b"
        + "(?:payments?[ -](?:history|histories|records?|receipts?|confirmations?|notices?|reminders?|statements?)|pay[ -]?(?:stubs?|slips?)"
        + "|purchase (?:history|histories|receipts?|confirmations?)|production (?:logs|metrics|alerts|errors|dashboards?|reports|status))\\b"
    private static let records = chinese + "|" + english
    // "messages Anna wrote", "emails Anna", "who emailed Anna": the name and what that person did.
    private static let named = "\\b(emails?|messages?|mails?|texts?|emailed|messaged|texted)(?:\\s+\\p{Lu}[\\p{L}'’-]*){1,2}\\s+(?:wrote|left|received|got|has|had)\\b"
        + "|\\b(emails|messages|mails|texts|emailed|messaged|texted)\\s+\\p{Lu}[\\p{L}'’-]*"
    // Nouns that are also verbs: "email", "page all users". Harmless only right after one of the words
    // that make them a noun or read them.
    private static let nounOnly: Set<String> = ["email", "mail", "message", "page", "file", "document", "slack"]
    private static let nounBefore: Set<String> = ["the", "a", "an", "my", "your", "this", "that", "any", "last", "latest", "past", "recent", "newest", "in", "from", "of",
                                                  "on", "about", "by", "for", "read", "reads", "reading", "view", "search", "find", "get", "list", "browse", "fetch", "see",
                                                  "summarize", "query", "google", "gmail", "outlook", "slack", "notion"]

    private static let words: Set<String> = [
        "allow", "yo", "your", "assistant", "wants", "want", "would", "like", "to", "needs", "need", "the", "a", "an", "my", "all", "any", "this", "that", "these",
        "read", "reads", "reading", "view", "search", "find", "get", "list", "look", "up", "browse", "fetch", "access", "see", "summarize", "query", "out", "who",
        "from", "in", "for", "of", "on", "about", "by", "since", "between", "at", "within", "over", "during", "and", "or", "with", "last", "past", "latest", "recent",
        "newest", "email", "emails", "mail", "message", "messages", "inbox", "calendar", "account", "accounts", "file", "files", "document", "documents", "folder",
        "page", "sender", "subject", "date", "dates", "amount", "amounts", "total", "month", "months", "week", "weeks", "day", "days", "year", "years", "today",
        "yesterday", "details", "gmail", "outlook", "google", "drive", "notion", "slack", "users", "method", "host", "path", "policy", "connector", "action", "maximum",
        "com", "emailed", "messaged", "texted", "is", "it", "task", "comes", "side", "chat", "approval", "request", "january", "february", "march", "april", "may", "june", "july", "august", "september", "october",
        "november", "december"]
    private static let phrases = "^(?:允许|想要|想|需要|此任务来自旁聊|查看详情|显示详情|隐藏详情|查看|搜索|读取|查找|查询|列出|获取|浏览|访问|收件箱|邮箱|邮件|发件人|信息|日期|金额|时间|主题|标题|内容"
        + "|余额|列表|附件|文件|文档|日历|日程|最新|最近|一封|一份|一条|所有|全部|本月|上个月|上月|今年|去年|今天|昨天|本周|上周|来自|关于|有关|相关|以及|主机|方法|路径|政策"
        + "|你|您|我|在|中|里|的|和|与|及|或|年|月|日)*$"
    private static let tokens = try? NSRegularExpression(pattern: "\\p{L}[\\p{L}\\p{M}]*|[0-9]+|[\\s.,:;!?。…“”\"'’()/、-]+|▣|.", options: [.dotMatchesLineSeparators])

    static func recordTerm(_ texts: [String]) -> String? {
        texts.lazy.map(plain).compactMap { text in text.range(of: records, options: [.regularExpression, .caseInsensitive]).map { text[$0].lowercased() } }.first
    }

    /// True when the question asks to read, every record directly follows a read verb in its clause,
    /// and every other word on the card, in every label, is known to be harmless.
    static func onlyReads(_ texts: [String], question: String, connector: String?) -> Bool {
        let rest = texts.map(withoutRecords)
        // The names stay on for this one: "message Bob" is only seen with the name.
        let unnamed = texts.map(withoutRecordsOnly)
        return RuntimeApprovalPolicy.redTerm(unnamed) == nil && MessageRecipient.uses(unnamed).allSatisfy(\.clearNoun)
            && RuntimeApprovalPolicy.redTerm(rest) == nil && texts.allSatisfy(keepsNouns)
            && MuseAlwaysEligibility.block(rest, question: withoutRecords(question), connector: connector) == nil
            && texts.allSatisfy { isButtonOrLabel($0) || (readsItsRecords($0) && isHarmless($0, connector: connector)) }
    }

    private static func isButtonOrLabel(_ text: String) -> Bool {
        MuseApprovalPolicy.requestLabel(text)
            || ApprovalRules.equals(text, MuseApprovalPolicy.ordinaryAllow + ApprovalRules.alwaysLabels + ApprovalRules.denyLabels + ["更多允许选项"])
    }

    /// Full-width letters read as ASCII and invisible characters are dropped, as for the red line.
    private static func plain(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter { $0.properties.generalCategory != .format })).precomposedStringWithCompatibilityMapping
    }

    private static func withoutRecordsOnly(_ text: String) -> String {
        plain(text).replacingOccurrences(of: records, with: " ▣ ", options: [.regularExpression, .caseInsensitive])
    }

    private static func withoutRecords(_ text: String) -> String {
        withoutRecordsOnly(text).replacingOccurrences(of: named, with: "$1$2", options: .regularExpression)
    }

    private static let breaks = CharacterSet(charactersIn: ".!?;:,。！？；：，、…()（）\n")

    private static func keepsNouns(_ text: String) -> Bool {
        withoutRecordsOnly(text).components(separatedBy: breaks).allSatisfy { clause in
            // Chinese on either side ends an English phrase: "查看付款记录和email".
            let tokens = clause.replacingOccurrences(of: "\\p{Han}+|▣", with: " · ", options: .regularExpression).lowercased().split(whereSeparator: \.isWhitespace)
            return tokens.indices.allSatisfy { index in
                guard nounOnly.contains(String(tokens[index].filter(\.isLetter))) else { return true }
                return index > 0 && nounBefore.contains(String(tokens[index - 1])) || index > 0 && tokens[index - 1] == "·" && index + 1 < tokens.count && tokens[index + 1] == "·"
                    && !clause.contains("和") && !clause.contains("或")
            }
        }
    }

    private static func isHarmless(_ text: String, connector: String?) -> Bool {
        var text = withoutRecords(text)
        if let connector { text = text.replacingOccurrences(of: plain(connector), with: " ", options: .caseInsensitive) }
        // One name after "from": "payment history from PayPal".
        text = text.replacingOccurrences(of: "\\bfrom\\s+\\p{Lu}[\\p{L}]*", with: "from", options: .regularExpression)
        guard let tokens else { return false }
        let source = text as NSString
        return tokens.matches(in: text, range: NSRange(location: 0, length: source.length)).allSatisfy { match in
            let token = source.substring(with: match.range)
            guard token.unicodeScalars.contains(where: { $0.properties.isAlphabetic }) else {
                return token == "▣" || token.allSatisfy { $0.isNumber || $0.isWhitespace || ".,:;!?。…“”\"'’()/、-".contains($0) }
            }
            // "允许Yo在Gmail中": the scripts change without a space.
            return pieces(token).allSatisfy { words.contains($0.lowercased()) || $0.range(of: phrases, options: .regularExpression) != nil }
        }
    }

    private static func pieces(_ token: String) -> [String] {
        var out: [String] = []
        var latin: Bool?
        for character in token {
            let isLatin = character.isASCII
            if isLatin != latin { out.append("") }
            latin = isLatin
            out[out.count - 1].append(character)
        }
        return out
    }

    private static func readsItsRecords(_ text: String) -> Bool {
        plain(text).components(separatedBy: CharacterSet(charactersIn: ".!?;,。！？；，、\n")).allSatisfy { clause in
            guard let first = clause.range(of: records, options: [.regularExpression, .caseInsensitive]) else { return true }
            let before = String(clause[..<first.lowerBound])
            return MuseAlwaysEligibility.reads([before]) || RuntimeApprovalPolicy.words([before]) == ["query"]
        }
    }
}
