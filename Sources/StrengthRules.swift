import Foundation

/// What the wording of one card allows under the chosen strengths. The hard red line comes first
/// and does not depend on them. After that every category is looked at and the strictest wins.
struct CardRuling {
    struct Finding: Hashable {
        // nil: a real send, payment, unsubscribe or production change.
        let category: StrengthCategory?
        let strength: Strength
        let term: String
        /// Text that cannot be read reliably; relaxing the category does not help.
        var unreadable = false
        /// A limit the user set for the connector named in `term`.
        var limit: OwnRules.Limit?
        /// One of the user's own words.
        var ownWord = false
        /// The card mentions a reply but clearly sends none, see `ReplyRules`.
        var reply: ReplyRules.Kind?

        /// A real action, or something the user put on the same footing.
        var isRedLine: Bool { category == nil && limit == nil && reply == nil }

        /// Short, and without any text of the card: for a notification.
        var reason: String {
            if ownWord { return "命中你的红线词" }
            if let limit { return "你的设置：这个连接器\(limit.title)" }
            return category?.title ?? "可能是发送、付款、退订或生产变更"
        }

        var note: String {
            if ownWord { return "你的红线词 · 命中“\(term)” · 任何强度都不点" }
            if let reply { return "\(reply.rawValue)，不发送 · 只点普通允许" }
            if let limit { return "你的设置 · \(term)：\(limit.title)" }
            if unreadable { return "文字无法可靠识别（混用字母，或不是英文和简体中文） · “\(term)” · 任何强度都不点" }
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
    /// Sentences no rule can place. They are recorded, so that the rules can learn them.
    private(set) var unfamiliar: [String] = []

    /// Why Always allow is ruled out by a category, whatever the read-only check says.
    var alwaysBlock: String? {
        limits.first { $0.category != .access || $0.strength == .strict }.map { $0.limit != nil || $0.reply != nil ? $0.note : "\($0.category?.title ?? "")（\($0.strength.title)）" }
    }

    static func judge(_ texts: [String], question: String, connector: String?, strengths: StrengthSettings) -> CardRuling {
        var ruling = CardRuling()
        func stopped(_ category: StrengthCategory?, _ term: String) -> CardRuling {
            CardRuling(stop: Finding(category: category, strength: .strict, term: term))
        }
        // Far longer than any card Muse shows, and too long to be sure that every pattern ran to the end.
        guard texts.reduce(0, { $0 + $1.count }) <= 20_000 else { return stopped(nil, "文字过长") }
        // The user's own rules only ever add a reason not to press.
        let limit = strengths.own.limit(for: connector)
        if let word = strengths.own.word(in: texts) { return CardRuling(stop: Finding(category: nil, strength: .strict, term: word, ownWord: true)) }
        if limit == .never { return CardRuling(stop: Finding(category: nil, strength: .strict, term: connector ?? "", limit: limit)) }
        if let limit { ruling.limits.append(Finding(category: nil, strength: .strict, term: connector ?? "", limit: limit)) }
        func clearlyReads() -> Bool { ReadingRules.onlyReads(texts, question: question, connector: connector) }

        let red = RuntimeApprovalPolicy.redTerm(texts)
        let reply = red == nil ? nil : ReplyRules.kind(texts, question: question, connector: connector)
        if let reply {
            ruling.limits.append(Finding(category: nil, strength: .strict, term: "", reply: reply))
        } else if let red {
            // Only wording such as "pay stubs" is an option, and only when nothing else is on the card.
            guard let record = ReadingRules.recordTerm(texts), clearlyReads() else { return stopped(nil, red) }
            guard strengths[.reading] == .relaxed else { return stopped(.reading, record) }
            ruling.limits.append(Finding(category: .reading, strength: .relaxed, term: record))
        }
        if let use = MessageRecipient.uses(texts).first(where: \.doubtful) {
            let term = "\(use.verb) + 人名"
            guard MessageRecipient.uses(texts).allSatisfy(\.clearNoun), clearlyReads() else { return stopped(nil, term) }
            guard strengths[.namedPerson] == .relaxed else { return stopped(.namedPerson, term) }
            ruling.limits.append(Finding(category: .namedPerson, strength: .relaxed, term: term))
        }
        if let term = PublishingRules.term(texts, connector: connector) {
            guard strengths[.publishing] == .relaxed else { return stopped(.publishing, term) }
            ruling.limits.append(Finding(category: .publishing, strength: .relaxed, term: term))
        }
        if let term = accessTerm(texts) {
            ruling.limits.append(Finding(category: .access, strength: strengths[.access], term: term))
        }
        // A word that mixes alphabets counts anywhere on the card, other languages only in what is asked.
        if let word = texts.lazy.compactMap(Script.disguised).first {
            ruling.unfamiliar = [word]
            ruling.stop = Finding(category: .unfamiliar, strength: .strict, term: word, unreadable: true)
            return ruling
        }
        // Relaxed reading, named messages and replies have already accounted for every sentence.
        guard reply == nil, !ruling.limits.contains(where: { [.reading, .namedPerson].contains($0.category) }) else { return ruling }
        ruling.unfamiliar = MuseAlwaysEligibility.unfamiliar(texts, question: question) { PublishingRules.term([$0], connector: connector) != nil }
        if let first = ruling.unfamiliar.first {
            let foreign = ruling.unfamiliar.first(where: Script.foreign)
            let finding = Finding(category: .unfamiliar, strength: foreign == nil ? strengths[.unfamiliar] : .strict,
                                  term: String((foreign ?? first).prefix(30)), unreadable: foreign != nil)
            if finding.strength == .strict { ruling.stop = finding } else { ruling.limits.append(finding) }
        }
        return ruling
    }

    private static func accessTerm(_ texts: [String]) -> String? {
        if RuntimeApprovalPolicy.searchable(texts).contains("访问") { return "访问" }
        let forms = RuntimeApprovalPolicy.inflections("access").union(["accesses"])
        return RuntimeApprovalPolicy.words(texts).first(where: forms.contains)
    }
}

extension OwnRules {
    /// The first of the user's words on the card, or nil. English matches whole words and their
    /// regular endings ("call" also finds "calls" and "calling"), everything else any part of the text.
    /// In doubt it matches: hyphens, spaces, quotes, capitals inside a word and line breaks do not matter.
    func word(in texts: [String]) -> String? {
        guard !words.isEmpty else { return nil }
        let shown = texts.filter { text in !ApprovalRules.equals(text, MuseApprovalPolicy.ordinaryAllow + ApprovalRules.alwaysLabels + ApprovalRules.denyLabels) }
        let read = (shown + [shown.joined(separator: " ")]).flatMap { text in
            [text, Script.folded(text)].flatMap { [Self.visible($0), Self.loose($0)] }
        }
        let dense = read.map(Self.plain)
        return words.first { word in
            let wanted = Self.loose(Script.folded(word))
            guard wanted.allSatisfy(\.isASCII), wanted.contains(where: { $0.isLetter || $0.isNumber }) else {
                return dense.contains { $0.contains(Self.plain(Script.folded(word))) || $0.contains(Self.plain(word)) }
            }
            let parts = wanted.split(separator: " ").map(String.init)
            var pattern = parts.dropLast().map { NSRegularExpression.escapedPattern(for: $0) }
            if let last = parts.last {
                var forms = [last]
                if last.allSatisfy(\.isLetter), let end = last.last {
                    // "stop" also in "stopped".
                    forms = RuntimeApprovalPolicy.inflections(last).union([last + "\(end)ed", last + "\(end)ing", last + "es"]).sorted()
                }
                pattern.append("(?:" + forms.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|") + ")")
            }
            // The words come from the user, so they are not kept in the pattern cache of the rules.
            guard let expression = try? NSRegularExpression(pattern: "(?<![A-Za-z0-9])" + pattern.joined(separator: "\\s*") + "(?![A-Za-z0-9])", options: .caseInsensitive) else { return true }
            return read.contains { expression.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil }
        }
    }

    /// "leaseAgreement", "fine-print" and "don’t" as "lease agreement", "fine print" and "don't".
    private static func loose(_ text: String) -> String {
        visible(text).replacingMatches("(?<=[a-z])(?=[A-Z])|[-_‐‑–]", with: " ").replacingMatches("[‘’`´]", with: "'")
            .replacingMatches("\\s+", with: " ").lowercased()
    }
}

/// Tells asking about a reply and drafting one from sending one. A mention of a reply is a red line;
/// these two are the only way past it, and only to the ordinary Allow:
///   - the card asks whether somebody replied, under a question that only reads
///   - the card drafts a reply, says so, and the permission it asks for is to create a draft
/// The whole card has to fit: every sentence, every row of the details, and nothing else that is red.
/// Wording that is only nearly right, such as "write a reply" or "draft a reply and finish it", counts
/// as sending.
enum ReplyRules {
    enum Kind: String { case asking = "只是询问是否有回复", drafting = "只是起草回复" }

    private static let person = "(?:\\p{Lu}[\\p{L}'’-]*(?: \\p{Lu}[\\p{L}'’-]*)?|(?i:anyone|anybody|someone|somebody|he|she|they|(?:the|my|your) [a-z]+))"
    private static let opening = "^(?i:(?:allow|let) (?:yo|your assistant) to |(?:yo|your assistant) (?:wants|needs|would like) to )?"
    private static let place = "(?: (?i:in) \\p{Lu}[\\p{L}]*(?: \\p{Lu}[\\p{L}]*)?)?"
    private static let asks = opening + "(?i:check|see|find out|look up|know|learn) (?i:whether|if) " + person + " (?i:(?:has |have |had )?(?:already )?(?:replied|responded))"
        + "(?i: to (?:my|your|our|the) (?:last |latest |previous )?(?:e-?mail|message|thread|question|invitation))?(?i: yet| already)?"
        + "(?i: since (?:monday|tuesday|wednesday|thursday|friday|saturday|sunday|yesterday)| today| yesterday| this week)?" + place + "$"
    private static let drafts = opening + "(?i:draft (?:a |an |the |your )?(?:new |short |quick |polite )?(?:e-?mail )?reply|(?:create|write|prepare) (?:a |the )?draft reply)"
        + "(?: (?i:to) " + person + ")?" + place + "(?i: for (?:you|me) to (?:check|review|approve|read)| for your (?:review|approval))?$"

    private static let start = "^(?:允许(?:Yo|你的助手)|Yo(?:想要|需要|想))?(?:在[A-Za-z]{2,20}[中里上内])?"
    // A name, without the characters that would begin something else.
    private static let who = "(?:[A-Za-z]{1,20}|(?:(?![并后再给把回发催让请要没是否有和与及来去就])\\p{Han}){1,6})"
    private static let asksChinese = start + "(?:查看|看看|看一下|检查|了解|确认|查询|核对)(?:一下)?" + who + "(?:有没有|是否|是不是)(?:已经|已)?(?:回复|回信|回邮件)(?:过|了)?"
        + "(?:[我你您](?:的)?(?:邮件|消息|信|问题)?)?了?$"
    private static let draftsChinese = start + "(?:(?:起草|草拟)(?:一封|一个|一条|一份)?(?:给" + who + "的)?(?:回复|回信)(?:草稿)?|(?:写|创建|新建|准备)(?:一封|一个|一份)?(?:回复|回信)的?草稿)"
        + "(?:[供给让][你您](?:查看|检查|确认|审核|过目))?$"

    // The permission behind a draft: "Allow Yo to create a draft in Gmail".
    private static let mayDraft = opening + "(?i:create|write|save) (?i:a |an |the )?(?i:new )?(?i:e-?mail )?(?i:drafts?)" + place + "$"
    private static let mayDraftChinese = start + "(?:创建|新建|写|保存)(?:一封|一个|一份)?(?:邮件|电子邮件)?草稿$"
    private static let draftMethod = "^/?(?:[A-Za-z0-9_-]+[./])*drafts[./](?:create|update|get|list)$"
    // What stands behind these was typed. It is still read for red lines, but it is no instruction.
    private static let typed = "^(?i:to|cc|bcc|subject|body|search|query)\\s*[:：]?$|^(?:收件人|抄送|主题|正文|搜索|搜索词)[:：]?$"

    static func kind(_ texts: [String], question: String, connector: String?) -> Kind? {
        guard texts.reduce(0, { $0 + $1.count }) <= MuseAlwaysEligibility.longest, !MuseAlwaysEligibility.isComputerControl(texts),
              texts.allSatisfy({ Script.disguised($0) == nil }) else { return nil }
        let asked = sentences(question)
        guard !asked.isEmpty else { return nil }
        let kind: Kind
        if asked.allSatisfy({ isDraft($0) || matches($0, mayDraft, mayDraftChinese) }) { kind = .drafting }
        else if asked.allSatisfy({ asksAboutReply($0) || onlyReads($0) }) { kind = .asking }
        else { return nil }

        var mentioned = false, value = false
        for text in texts {
            if value { value = false; continue }
            if MuseApprovalPolicy.requestLabel(text) || ApprovalRules.equals(text, buttons) { continue }
            for sentence in sentences(text) {
                if sentence.firstMatch(typed) != nil { value = true; continue }
                if sentence == connector || sentence.firstMatch(MuseAlwaysEligibility.shown) != nil { continue }
                let row = sentence.replacingMatches(MuseAlwaysEligibility.rowName, with: "")
                switch kind {
                case .asking:
                    if asksAboutReply(sentence) { mentioned = true }
                    else if row.firstMatch(MuseAlwaysEligibility.row) == nil, !onlyReads(sentence) { return nil }
                case .drafting:
                    if isDraft(sentence) { mentioned = true }
                    else if row.firstMatch(MuseAlwaysEligibility.row) == nil, row.firstMatch(draftMethod) == nil, !matches(sentence, mayDraft, mayDraftChinese) { return nil }
                }
            }
        }
        // With the reply itself taken out, nothing red may be left anywhere, typed values included.
        let rest = texts.map { text in
            sentences(text).map { asksAboutReply($0) || isDraft($0) ? $0.replacingMatches("(?i:reply|replied|responded)|回复|回信|回邮件", with: "▢") : $0 }.joined(separator: "\n")
        }
        return mentioned && RuntimeApprovalPolicy.redTerm(rest) == nil && MessageRecipient.uses(rest).isEmpty ? kind : nil
    }

    private static let buttons = MuseApprovalPolicy.ordinaryAllow + ApprovalRules.alwaysLabels + ApprovalRules.denyLabels + ["更多允许选项"]

    private static func asksAboutReply(_ sentence: String) -> Bool { matches(sentence, asks, asksChinese) }
    private static func isDraft(_ sentence: String) -> Bool { matches(sentence, drafts, draftsChinese) }
    /// A read plain enough for Always allow.
    private static func onlyReads(_ sentence: String) -> Bool { MuseAlwaysEligibility.block([sentence], question: sentence) == nil }

    private static func matches(_ sentence: String, _ english: String, _ chinese: String) -> Bool {
        sentence.firstMatch(english) != nil || sentence.replacingOccurrences(of: " ", with: "").firstMatch(chinese) != nil
    }

    private static func sentences(_ text: String) -> [String] {
        let usual = String(String.UnicodeScalarView(text.unicodeScalars.filter { $0.properties.generalCategory != .format })).precomposedStringWithCompatibilityMapping
        return MuseAlwaysEligibility.neutral.reduce(usual) { $0.replacingOccurrences(of: $1, with: "\n") }
            .replacingMatches("[.](?=\\s|$)|[!?。…]", with: "\n").components(separatedBy: .newlines)
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }.filter { !$0.isEmpty }
    }
}

/// Publishing, posting and sharing. In doubt it counts as publishing.
enum PublishingRules {
    private static let terms = ["发布", "发帖", "发贴", "发推", "发微博", "发朋友圈", "发动态", "发表", "张贴", "刊登", "分享", "共享", "设为公开", "改为公开"]
    // Things that were published or shared before, read rather than published now.
    private static let harmless = "(查看|搜索|读取|列出|访问|浏览|打开|查找|获取|查询)(你的|您的|我的|所有|全部)?发布(说明|记录|日志|历史)"
        + "|(查看|搜索|读取|列出|访问|浏览|打开|查找|获取|查询)[^,.!?;。、并再]{0,10}(共享|分享|发布|发表)的"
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

    /// The connector is only a name after "in", "from" or 在, and in the label of the request.
    static func term(_ texts: [String], connector: String?) -> String? {
        let texts = texts.filter { !MuseApprovalPolicy.requestLabel($0) }.map { text in
            guard let connector, connector.count > 1 else { return text }
            return text.replacingMatches("(?i)(\\b(?:in|on|from)\\s+|[在从]\\s*)" + NSRegularExpression.escapedPattern(for: connector) + "(?![\\p{Latin}])", with: "$1 · ")
        }.map { $0.replacingMatches(names, with: " · ") }
        let text = RuntimeApprovalPolicy.withoutCompounds(RuntimeApprovalPolicy.searchable(texts))
            .replacingMatches(harmless, with: "·")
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
            let noun = (RuntimeApprovalPolicy.nounLeads.contains(before) || postKinds.contains(before) || before == "per"
                || before == "in" && earlier == "linked") && !(postKinds.contains(before) && objects.contains(next) && next != "to")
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
/// messages. Every sentence on the card must have the shape "read verb, record, where or when".
/// Anything else makes it a real action: harmless words alone prove nothing ("request 500 from Bob").
enum ReadingRules {
    private static let end = "(?=$|[\\s,.!?;:。()\"“”、]|的|和|与|或|中|里|及|邮件|相关)"
    // 账单 and "details" are not on the list: 支付账单 pays the bill. 购买历史书 buys a book.
    private static let chinese = "(?<![并后再请去来和与及或])(?:付款|支付|购买|订购|下单|转账|转帐|汇款|打款|缴费|结账|购票|充值|续费|扣款|还款|退款|付费|刷卡|捐款|打赏)的?"
        + "(?:提醒|通知|邮件|计划|方案|记录|历史|明细|凭证|收据|流水|回单)" + end + "|生产(?:环境|服务器|数据库|系统|集群|库)的?(?:日志|监控|指标|告警|状态)" + end
        + "|(?:线上|正式)(?:环境|服务|系统|数据库|集群)的?(?:日志|监控|指标|告警|状态|文档)" + end
    private static let englishRecord = "(?<!\\b(?:and|then|to|please|or|now|also)\\s)\\b"
        + "(?:payments?[ -](?:history|histories|records?|receipts?|confirmations?|notices?|reminders?|statements?)|pay[ -]?(?:stubs?|slips?)"
        + "|purchase (?:history|histories|receipts?|confirmations?)|production (?:logs|metrics|alerts|errors|dashboards?|reports|status))\\b"
    private static let records = chinese + "|" + englishRecord
    // "messages Anna wrote", "emails Anna", "who emailed Anna": the name and what that person did.
    private static let named = "\\b(emails?|messages?|mails?|texts?|emailed|messaged|texted)(?:\\s+\\p{Lu}[\\p{L}'’-]*){1,2}\\s+(?:wrote|left|received|got|has|had)\\b"
        + "|\\b(emails|messages|mails|texts|emailed|messaged|texted)\\s+\\p{Lu}[\\p{L}'’-]*"

    // One sentence. ▣ is a record, ◆ a message with a name; both follow the read verb directly.
    private static let names = "(?:\\p{Lu}[\\p{L}\\p{N}'’&-]*(?:\\s+\\p{Lu}[\\p{L}\\p{N}'’&-]*)?)"
    private static let times = "(?i:(?:(?:the\\s+)?(?:last|past|this|next)\\s+)?(?:[0-9]{1,3}\\s+)?(?:days?|weeks?|months?|years?)|today|yesterday"
        + "|(?:january|february|march|april|may|june|july|august|september|october|november|december)(?:\\s+[0-9]{1,2})?(?:\\s+[0-9]{4})?|[0-9]{4}(?:-[0-9]{2}){0,2})"
    private static let which = "(?i:(?:(?:the|a|an|my|your|all|any|this|that|these|last|latest|past|recent|newest)\\s+)*)"
    private static let english = "^(?i:(?:allow|let)\\s+(?:yo|your assistant)\\s+to\\s+|(?:yo|your assistant)\\s+(?:wants|needs|would like)\\s+to\\s+)?"
        + "(?:(?i:read|view|search(?:\\s+for)?|find(?:\\s+out)?|list|browse|fetch|get|look\\s+(?:up|at|for)|see|summarize|query)\\s+"
        + "|(?i:search|look\\s+in)\\s+(?i:my\\s+|your\\s+)?" + names + "\\s+(?i:for)\\s+)"
        + which + "[▣◆](?:\\s+(?i:and)\\s+(?i:amounts?|dates?|totals?))?"
        + "(?:\\s+(?i:from|in|on|for|of|about|since|before|after|during|within)\\s+(?:" + times + "|" + which + "(?:(?i:inbox|mailbox|account|calendar)|" + names + "))"
        + "|\\s+(?i:last|this)\\s+(?i:week|month|year))*$"
    private static let chinesePlace = "(?:亚马逊|淘宝|天猫|京东|拼多多|支付宝|微信|美团|银行|信用卡|苹果|谷歌|收件箱|邮箱|邮件|[A-Za-z][A-Za-z0-9]{1,20}(?:日历|云端硬盘)?)"
    private static let chineseTime = "(?:今天|昨天|本周|上周|本月|上个月|上月|今年|去年|最近|最新|[0-9]{1,4}年(?:[0-9]{1,2}月)?|[0-9]{1,2}月|最近[0-9]{1,3}天)"
    private static let mandarin = "^(?:允许(?:Yo|你的助手)|Yo(?:想要|需要|想))?(?:[在从]" + chinesePlace + "[中里上内])?(?:搜索|查看|读取|查找|查询|列出|获取|浏览)"
        + "(?:你的|您的|我的|所有|全部)?(?:" + chinesePlace + "[中里上内]?的?)?(?:" + chineseTime + "的?)?▣(?:[和及与](?:金额|余额|日期|时间|明细|详情))?$"
    // Rows of the details: "Query: payment receipt", users.messages.list, /users.messages.list
    private static let row = "^(?i:query|search)\\s*[:：]\\s*▣$|^(?i:GET\\s+)?/?[a-z0-9-]+(?:[./][A-Za-z0-9_{}-]+)*[./](?:list|get|search|com)$"
    static func recordTerm(_ texts: [String]) -> String? {
        texts.lazy.map(plain).compactMap { text in text.firstMatch(records, ignoringCase: true).map { text[$0].lowercased() } }.first
    }

    static func onlyReads(_ texts: [String], question: String, connector: String?) -> Bool {
        guard texts.reduce(0, { $0 + $1.count }) <= MuseAlwaysEligibility.longest else { return false }
        let unnamed = texts.map(withoutRecordsOnly), rest = texts.map(withoutRecords)
        // The names stay on for the recipient: "message Bob" is only seen with the name.
        return RuntimeApprovalPolicy.redTerm(unnamed) == nil && MessageRecipient.uses(unnamed).allSatisfy(\.clearNoun)
            && RuntimeApprovalPolicy.redTerm(rest) == nil && MuseAlwaysEligibility.writes(rest) == nil && rest.allSatisfy { MuseAlwaysEligibility.extra($0) == nil } && !MuseAlwaysEligibility.isComputerControl(rest)
            && !sentences(question).isEmpty
            && texts.allSatisfy { isButtonOrLabel($0) || sentences($0).allSatisfy { isRead($0) || $0 == connector } }
    }

    /// The sentences of one label, without the button wording that Muse puts behind the text.
    private static func sentences(_ text: String) -> [String] {
        MuseAlwaysEligibility.neutral.reduce(withoutRecords(text)) { $0.replacingOccurrences(of: $1, with: "\n") }
            .replacingMatches("[.](?=\\s|$)|[!?。！？…]", with: "\n").components(separatedBy: "\n")
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }.filter { !$0.isEmpty }
    }

    private static func isRead(_ sentence: String) -> Bool {
        [english, row].contains { sentence.firstMatch($0) != nil }
            || sentence.replacingOccurrences(of: " ", with: "").firstMatch(mandarin) != nil
            // The usual question above a more specific description.
            || MuseAlwaysEligibility.isPlainQuestion(sentence)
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
        plain(text).replacingMatches(records, with: " ▣ ", ignoringCase: true)
    }

    private static func withoutRecords(_ text: String) -> String {
        withoutRecordsOnly(text).replacingMatches("(?i:who)\\s+(?:" + named + ")", with: " ◆ ")
            .replacingMatches(named, with: " ◆ ")
    }
}
