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
    /// The card asks for Computer control and nothing else, and the user lets such cards have Always allow.
    private(set) var screenControl = false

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
        // The switch for Computer control only looks at cards of that connector that nothing else has judged.
        let screen = strengths.allowsScreenAlways && ruling.limits.isEmpty && ScreenControl.isNamed(connector)
        let unclear = screen ? ScreenControl.unclear(texts) : nil
        if screen, unclear == nil {
            ruling.screenControl = true
            return ruling
        }
        ruling.unfamiliar = MuseAlwaysEligibility.unfamiliar(texts, question: question, knownApp: OrdinaryWrites.knows(connector)) { PublishingRules.term([$0], connector: connector) != nil }
        // Not clearly Computer control: an unfamiliar card like any other, which waits by default.
        if let unclear, ruling.unfamiliar.isEmpty { ruling.unfamiliar = [unclear] }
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

/// Recognises a card that asks for Computer control and says nothing more. Only such a card may get
/// Always allow, and only when the user has turned that on. Every sentence has to fit a closed list, which
/// follows the wordings of real cards. A task that is named ("to answer Anna"), any other text and any
/// other connector do not fit.
enum ScreenControl {
    static func isNamed(_ connector: String?) -> Bool { connector.map { OwnRules.plain($0) == OwnRules.plain("Computer control") } == true }

    /// The first text that is not clearly a request for Computer control, or nil when all of it is.
    static func unclear(_ texts: [String]) -> String? {
        var asked = false
        for text in texts {
            // The label of the card itself; "… 的批准请求" about something else is no label of this card.
            if MuseApprovalPolicy.requestLabel(text), isNamed(MuseApprovalPolicy.connectorName([text])) { continue }
            if !MuseApprovalPolicy.requestLabel(text), MuseAlwaysEligibility.isKnownLabel(text) { continue }
            // No request has a colon; `sentences` skips what stands behind "Search:".
            guard text.count <= 400, !text.contains(where: { ":：".contains($0) }), text.unicodeScalars.allSatisfy({ $0.properties.generalCategory != .format || isolates.contains($0.value) }) else { return String(text.prefix(200)) }
            // The name of the Mac can be anything, so it counts only where Muse sets it apart as a name.
            for sentence in MuseAlwaysEligibility.sentences(text.replacingMatches(device, with: "")) where sentence.firstMatch(MuseAlwaysEligibility.shown) == nil {
                guard sentence.firstMatch(english) != nil || sentence.replacingOccurrences(of: " ", with: "").firstMatch(chinese) != nil else { return sentence }
                asked = true
            }
        }
        return asked ? nil : texts.first ?? ""
    }

    private static let isolates: ClosedRange<UInt32> = 0x2066...0x2069
    // 允许Yo继续⁨My Mac⁩ — ⁨Yo wants to use Computer control⁩？
    private static let device = "^\\s*允许[A-Za-z][A-Za-z0-9]{0,19}继续\\s*\\x{2068}[^\\x{2066}-\\x{2069}\\n]{1,60}\\x{2069}\\s*[—–-]\\s*(?=\\x{2068})"

    private static let mac = "(?:the|your|this|a) (?:connected )?(?:computer|mac|desktop|screen|device)(?: device)?"
    private static let job = "(?:the|a) (?:requested|current) (?:computer )?(?:tasks?|actions?|operations?)(?: on (?:" + mac + "|it|screen))?"
    private static let purpose = "(?: to (?:complete|carry out|perform) " + job + "| to operate " + mac + "(?: for " + job + ")?| for " + job + "| on your behalf)?"
    private static let english = "^(?i:(?:(?:allow|let) (?:[a-z][a-z0-9]{0,19}|your assistant) to |(?:[a-z][a-z0-9]{0,19}|your assistant|你的助手) wants to )"
        + "(?:(?:use computer control|perform a computer control action)(?: on " + mac + ")?|(?:use|control|operate|view and control|take control of) " + mac + ")" + purpose + ")$"

    private static let chineseMac = "(?:这台|一台|指定的|[您你]?(?:当前|连接|已连接)?的?)(?:电脑|计算机|设备)(?:设备)?"
    private static let chineseControl = "(?:电脑|计算机)控制"
    // 您当前请求的操作, 所需的操作, 当前任务: always some task, never which one.
    private static let chineseJob = "(?:一项|[您你]?(?:当前)?所?(?:请求|要求|需|需要|交办|交代)?的?)(?:电脑|计算机)?(?:操作|任务|请求)"
    private static let chinesePurpose = "(?:[，,]?(?:以|来|并)?(?:执行|完成|处理)" + chineseJob + ")?"
    private static let chinese = "^(?:允许[A-Za-z][A-Za-z0-9]{0,19}|(?:[A-Za-z][A-Za-z0-9]{0,19}|[您你]的助手)(?:想要|需要|想|要))"
        + "(?:(?:控制|操作|使用)" + chineseMac + "|(?:使用|运行|执行|通过)" + chineseControl + "(?:功能|操作)?(?:[来以]?(?:操作|控制)" + chineseMac + ")?)" + chinesePurpose + "$"
}

/// Tells asking about a reply and drafting one from sending one. A mention of a reply is a red line;
/// these two are the only way past it, and only to the ordinary Allow:
///   - the card asks whether somebody replied, under a question that only reads
///   - the card drafts a reply, says so, and the permission it asks for is to create a draft
/// The whole card has to fit: every text, every sentence, every row of the details. Every place in a
/// sentence takes words from a closed list, or one single name. Whatever is only nearly right, such as
/// "write a reply", "draft a reply and finish it" or a first and a last name, counts as sending.
enum ReplyRules {
    enum Kind: String { case asking = "只是询问是否有回复", drafting = "只是起草回复" }

    private static let app = "(?:Gmail|Outlook|Slack|Google Mail)"
    private static let role = "(?:landlord|team|client|customer|boss|manager|teacher|doctor|lawyer|accountant|recruiter|sender|colleague|friend|bank|school)"
    // One name. A second word with a capital could be a verb: "Anna Submit".
    private static let person = "(?:[A-Z][a-zà-ÿ]+|(?i:anyone|anybody|someone|somebody|he|she|they|the " + role + "|my " + role + "|your " + role + "))"
    private static let opening = "^(?:(?:Allow|Let) Yo to |Yo (?:wants|needs|would like) to )?"
    private static let place = "(?: in " + app + ")?"
    private static let asks = opening + "(?i:check|see|find out|look up) (?:whether|if) " + person + " (?:has |have |had )?(?:already )?(?:replied|responded)"
        + "(?: to (?:my|your|the) (?:last |latest )?(?:email|message|thread))?(?: yet| already)?"
        + "(?: since (?:Monday|Tuesday|Wednesday|Thursday|Friday|Saturday|Sunday|yesterday)| today| yesterday| this week)?" + place + "$"
    private static let drafts = opening + "(?:(?i:draft) (?:a |the |your )?(?:short |quick |polite )?(?:email )?reply|(?i:create|write|prepare) a draft reply)"
        + "(?: to " + person + ")?" + place + "(?: for you to (?:check|review|approve|read)| for your (?:review|approval))?$"

    private static let start = "^(?:允许Yo|Yo(?:想要|需要|想))?(?:在" + app + "中)?"
    // A usual role, a name in Latin letters, or a common family name with one or two characters that
    // begin nothing else.
    private static let who = "(?:房东|老板|客户|同事|老师|经理|团队|对方|他们|她们|他|她|妈妈|爸爸|朋友|医生|律师|会计|银行|学校|客服|[A-Z][a-z]+"
        + "|[王李张刘陈杨赵黄周吴徐孙胡朱林郭罗梁宋郑谢韩唐冯董萧曹袁邓许傅沈曾彭吕苏卢蒋蔡贾魏薛叶阎潘杜戴钟汪姜范姚谭廖邹熊陆郝崔邱秦邵孟尹黎乔贺赖龚]"
        + "(?:(?![并后再给把回发催让请要没是否有和与及来去就提交递送处理办完成即刻通知删除取消写传转推寄打付买订改存])\\p{Han}){1,2})"
    private static let asksChinese = start + "(?:查看|看看|看一下|检查|了解|确认|查询)" + who + "(?:有没有|是否|是不是)(?:已经)?(?:回复|回信)(?:了)?(?:[我你您]的?(?:邮件|消息))?$"
    private static let draftsChinese = start + "(?:起草(?:一封|一个|一条)?(?:给" + who + "的)?(?:回复|回信)(?:草稿)?|(?:写|创建|准备)(?:一封|一个)?(?:回复|回信)草稿)(?:供[你您](?:查看|检查|确认|审核|过目))?$"

    // The permission on the card: to create a draft, or to read.
    private static let mayDraft = opening + "(?i:create|write|save) (?:a |an )?(?:new )?(?:email )?drafts?" + place + "$"
    private static let mayDraftChinese = start + "(?:创建|新建|写|保存)(?:一封)?(?:邮件)?草稿$"
    private static let mayRead = "^(?:Allow|Let) Yo to (?:search|read|view|check) (?:" + app + "|(?:my |your )?(?:emails?|messages|mail|inbox)" + place + ")$"
    private static let mayReadChinese = "^允许Yo(?:在" + app + "中)?(?:搜索|查看|读取|查找)(?:邮件|消息|邮箱|收件箱)$"

    // The rows of the details have a list of their own: a name as a whole text, then a value that fits it.
    private static let rowName = "^(?:Host|Method|Path|Policy|主机|方法|路径|政策)$"
    private static let methodStart = "^/?(?:connector\\.)?(?:gmail\\.|outlook\\.|slack\\.)?(?:users\\.)?"
    private static let readMethod = methodStart + "(?:messages|threads|labels|history|drafts)\\.(?:list|get|search)$"
    private static let draftMethod = methodStart + "drafts\\.(?:create|update|get|list)$"
    private static let host = "^(?:gmail|outlook|slack|gmail\\.googleapis\\.com)$"
    private static let address = "^(?:[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}|[A-Z][a-z]+)$"
    private static let operators = "^" + search + "(?: " + search + ")*$"
    private static let search = "(?:from|in|is|newer_than|older_than|after|before|label):(?:[A-Za-z0-9._]+(?:@[A-Za-z0-9.]+)?|[0-9]{4}[-/][0-9]{1,2}[-/][0-9]{1,2})"
    private static let mention = "(?i:repl(?:y|ies|ied|ying)|respon(?:d|ds|ded|ding|se|ses))|回复|回信|回邮件|答复"

    static func kind(_ texts: [String], question: String, connector: String?) -> Kind? {
        guard texts.reduce(0, { $0 + $1.count }) <= MuseAlwaysEligibility.longest, !MuseAlwaysEligibility.isComputerControl(texts),
              // Muse puts isolates around names. Any other invisible mark could glue two words together.
              texts.allSatisfy({ $0.unicodeScalars.allSatisfy { $0.properties.generalCategory != .format || (0x2066...0x2069).contains($0.value) } }),
              connector.map({ $0.firstMatch("^" + app + "$") != nil }) == true else { return nil }
        let asked = sentences(question), kind: Kind
        if !asked.isEmpty, asked.allSatisfy({ isDraft($0) || matches($0, mayDraft, mayDraftChinese) }) { kind = .drafting }
        else if !asked.isEmpty, asked.allSatisfy({ asksAboutReply($0) || matches($0, mayRead, mayReadChinese) }) { kind = .asking }
        else { return nil }

        var mentioned = false, isDraftCard = false, rest: [String] = [], index = 0
        while index < texts.count {
            let text = texts[index].trimmingCharacters(in: .whitespacesAndNewlines), value = index + 1 < texts.count ? texts[index + 1].trimmingCharacters(in: .whitespacesAndNewlines) : nil
            index += 1
            // The request's own label, its buttons, the name of the app.
            if MuseApprovalPolicy.requestLabel(text), MuseApprovalPolicy.connectorName([text]) == connector { continue }
            if text.isEmpty || text == connector || ApprovalRules.equals(text, buttons + MuseAlwaysEligibility.neutral) { continue }
            if text.firstMatch(rowName) != nil {
                guard let value, value.firstMatch(host) != nil || value.firstMatch(kind == .asking ? readMethod : draftMethod) != nil else { return nil }
                if value.firstMatch(draftMethod) != nil { isDraftCard = true }
                index += 1
                continue
            }
            if kind == .asking, text.firstMatch("^(?:Search|Query|搜索)$") != nil {
                guard let value, value.firstMatch(operators) != nil else { return nil }
                index += 1
                continue
            }
            if kind == .drafting, text.firstMatch("^(?:To|Cc|Bcc|收件人|抄送)$") != nil {
                guard let value, value.firstMatch(address) != nil else { return nil }
                isDraftCard = true
                index += 1
                continue
            }
            if kind == .drafting, text.firstMatch("^(?:Subject|Body|主题|正文)$") != nil {
                // What the draft says. It is no instruction, but it is still read for red lines. Only
                // behind a draft method or an address: "Body" without a value could be followed by anything.
                guard let value, isDraftCard else { return nil }
                rest.append(value)
                index += 1
                continue
            }
            for sentence in sentences(text) {
                let isReply = kind == .asking ? asksAboutReply(sentence) : isDraft(sentence)
                guard isReply || (kind == .asking ? matches(sentence, mayRead, mayReadChinese) : matches(sentence, mayDraft, mayDraftChinese)) else { return nil }
                if isReply {
                    mentioned = true
                    // Exactly the one mention that was recognised.
                    guard sentence.replacingMatches(mention, with: "▢").filter({ $0 == "▢" }).count == 1 else { return nil }
                }
                rest.append(sentence.replacingMatches(mention, with: "▢"))
            }
        }
        return mentioned && RuntimeApprovalPolicy.redTerm(rest) == nil && MessageRecipient.uses(rest).isEmpty ? kind : nil
    }

    private static let buttons = MuseApprovalPolicy.ordinaryAllow + ApprovalRules.alwaysLabels + ApprovalRules.denyLabels + ["更多允许选项"]

    private static func asksAboutReply(_ sentence: String) -> Bool { matches(sentence, asks, asksChinese) }
    private static func isDraft(_ sentence: String) -> Bool { matches(sentence, drafts, draftsChinese) }

    private static func matches(_ sentence: String, _ english: String, _ chinese: String) -> Bool {
        sentence.firstMatch(english) != nil || sentence.replacingOccurrences(of: " ", with: "").firstMatch(chinese) != nil
    }

    /// Letter widths are left as they are, so that full-width writing does not fit any form.
    private static func sentences(_ text: String) -> [String] {
        let usual = String(String.UnicodeScalarView(text.unicodeScalars.filter { $0.properties.generalCategory != .format }))
        return MuseAlwaysEligibility.neutral.reduce(usual) { $0.replacingOccurrences(of: " " + $1, with: "\n") }
            .replacingMatches("[.?](?=\\s|$)|[？。]", with: "\n").components(separatedBy: .newlines)
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }.filter { !$0.isEmpty }
    }
}

/// The writes that count as ordinary: a known verb with an object where little can go wrong, such as a
/// draft, a label, a file or a calendar event, in an app where the words mean just that. The verb alone
/// says nothing: "delete the draft" is harmless, "delete my account" is not. Everything outside these
/// lists is unfamiliar wording. This only ever takes presses away; what the other rules stop stays stopped.
enum OrdinaryWrites {
    /// "Delete the file" means something else in a terminal or a bank.
    static func knows(_ connector: String?) -> Bool {
        connector?.firstMatch("^(?i:(?:Microsoft |Apple |Google )?(?:Gmail|Mail|Outlook|Calendar|Drive|Docs|Sheets|Slides|Tasks|Keep|Reminders|Notes)|OneDrive|Dropbox|Notion|Todoist)$|^(?:Google ?)?(?:日历|云端硬盘|文档|表格|提醒事项|备忘录|邮件)$") != nil
    }

    private static let one = "(?:an?|the|this|that|1|one)\\s+(?:(?:new|old|empty|blank|existing|recent|latest|unread|single|gmail|outlook|notion|google|calendar)\\s+){0,2}"
    private static let number = "(?:[0-9]{1,2}|one|two|three|four|five|six|seven|eight|nine|ten)"
    private static let kind = "(?:(?:new|old|older|empty|blank|short|quick|existing|recent|latest|unread|single|google|gmail|outlook|notion|drive)\\s+){0,3}"
    private static let which = "(?:(?:an?|the|this|that|these|those|my|your|another|some|" + number + ")\\s+){0,2}" + kind
    private static let app = "(?:Google\\s+)?(?:Gmail|Outlook|Notion|Drive|OneDrive|Dropbox|Docs|Sheets|Calendar)"
    // One free word: "budget spreadsheet", "dentist appointment". It is read for actions like the rest.
    private static let free = "(?:(?!(?:shared|public|live|web|password|everything|security|admin|access|token|key|customer|landing|home|everyone|account|contract|lease|legal|system|config)\\b)[a-z]{2,20}\\s+)?"

    // Objects by what is done to them. Deleting takes less, and one at a time.
    private static let papers = "(?:files?|documents?|docs?|spreadsheets?|sheets?|slides|presentations?|notes?|attachments?)"
    private static let small = "(?:(?:email )?drafts?|labels?|rows?|columns?|cells?|(?:calendar )?events?|reminders?|tasks?|to-?dos?)"
    private static let made = "(?:" + small + "|" + papers + "|folders?|(?:notion )?pages?|(?:reading|shopping|grocery|packing|to-do|wish) list)"
    private static let mail = "(?:emails?|messages?|threads?|newsletters?|conversations?)"
    private static let whichMail = "(?:all\\s+|[0-9]{1,4}\\s+)?" + which

    // What may stand behind the object.
    private static let quoted = "[\"“][^\"“”]{1,60}[\"”]"
    private static let fileName = "[\\p{L}0-9_-]{1,40}\\.(?:txt|md|pdf|docx?|xlsx?|csv|pptx?|png|jpe?g)"
    private static let name = "(?:(?:called|named|titled)\\s+)?" + quoted + "|(?:called|named|titled)\\s+(?-i:\\p{Lu}\\p{Ll}+)|" + fileName
    private static let newName = "to\\s+(?:" + quoted + "|" + fileName + "|(?-i:\\p{Lu}\\p{Ll}+))"
    private static let inPlace = "(?:in|on|to|into|from)\\s+(?:(?:the|my|your|an?|this)\\s+)?(?:" + app + "|inbox|archive|drafts?|document|doc|spreadsheet|sheet|event|calendar|to-do list)"
    // Mail may get any label and go to any folder but the ones where it gets lost.
    private static let labelName = "(?:[\"“](?![^\"“”]*\\b" + lost + ")[^\"“”]{1,60}[\"”]|(?!" + lost + ")(?-i:\\p{Lu}\\p{Ll}+))"
    private static let lost = "(?i:Junk|Spam|Trash|Garbage|Rubbish|Recycle|Hidden|Deleted|Bin|Outbox|Sent|Send|Public|Shared|Blocked|Auto|Forward|Inbox)"
    private static let mailFolder = "(?:to|into|in|from)\\s+(?:(?:the|my|your)\\s+)?" + labelName + "\\s+(?:folder|label)"
    private static let sender = "from\\s+(?-i:\\p{Lu}\\p{Ll}+)"
    private static let moment = "(?:(?:for|on|at|by|every|next|this)\\s+){0,2}(?:today|tomorrow|tonight|noon|midnight|week|month|morning|afternoon|evening"
        + "|(?:mon|tues|wednes|thurs|fri|satur|sun)day|(?:january|february|march|april|may|june|july|august|september|october|november|december)(?:\\s+[0-9]{1,2})?|[0-9]{1,2}(?::[0-9]{2})?(?:\\s*[ap]m)?)"
        + "|(?:from|to|until)\\s+[0-9]{1,2}(?::[0-9]{2})?(?:\\s*[ap]m)?"
    private static let onlyMoment = "^(?i:" + moment + ")$"
    private static let onMail = "(?:to|from|on)\\s+" + which + mail
    private static let state = "(?:un)?read|important|starred|done|completed?"
    // "a draft to Anna about lunch": what it says, in one or two plain words.
    private static let person = "(?:to|for)\\s+(?:(?-i:\\p{Lu}\\p{Ll}+)|you|(?:the|my|your)\\s+(?:landlord|team|client|customer|boss|manager|teacher|doctor|lawyer|accountant|colleague|friend|bank|school))"
    private static let word = "(?!(?:to|with|it|them|him|her|us|via|by|using|all|every(?:one|body|thing)|any(?:one|body)|public|internet|account|password|contract|lease)\\b)[\\p{L}0-9'’-]+"
    private static let topic = "(?:about|for|regarding)\\s+(?:(?:the|an?|my|your|our)\\s+)?" + word + "(?:\\s+" + word + ")?"

    // "Submit" and the like are looked for in the whole object, so these must not count.
    private static let nouns = "(?i:\\b(?:drafts?|copy|archive|starred|important|notes?)\\b)|归档|(?:邮件)?草稿|星标|标记为"

    private static let forms: [(verb: String, object: String)] = {
        let place = "(?:\\s+(?:" + inPlace + "|" + moment + "))*", named = "(?:\\s+(?:" + name + "|" + inPlace + "|" + moment + "))*", about = "(?:\\s+" + topic + ")?"
        let list = "(?:reading|shopping|grocery|packing|to-do|wish) list"
        return [
            ("create|creating|add|adding|insert|save|saving|copy|copying|write", which + made + named + about + place),
            ("create|creating|copy|copying|save|saving", which + free + "(?:" + papers + "|folder|page)" + named + about),
            ("create|creating|add|adding", which + free + "(?:event|appointment|reminder|task)" + place + about + place),
            ("make|making", "an?\\s+copy\\s+of\\s+" + which + free + papers + place),
            ("add|adding", word + "(?:\\s+" + word + ")?\\s+to\\s+(?:the|my|your)\\s+" + list),
            ("create|creating|save|saving|write", which + "(?:email )?drafts?" + place + "\\s+" + person + about),
            ("draft|drafting", which + "(?:emails?|messages?|documents?|notes?)" + place + "(?:\\s+" + person + ")?" + about),
            ("set|make", which + "(?:reminders?|drafts?)" + place + about + place),
            ("edit|editing|update|updating|modify|modifying|organi[sz]e", which + made + "(?:\\s+" + fileName + ")?" + place),
            ("move|moving", which + made + place),
            ("rename|renaming", which + made + "(?:\\s+(?:" + quoted + "|" + fileName + "))?(?:\\s+" + newName + ")?" + place),
            ("delete|deleting|remove|removing", one + "(?:(?:email )?draft|label|note|row|column|(?:calendar )?event|reminder|task|to-?do|file)" + place),
            ("delete|deleting|remove|removing", which + "drafts" + place),
            ("add|adding|remove|removing|apply|modify|modifying", which + "labels?(?:\\s+" + labelName + ")?\\s+" + onMail + place),
            ("archive|archiving", whichMail + mail + "(?:\\s+" + sender + ")?" + place),
            ("label|star|organi[sz]e|move|moving", which + mail + "(?:\\s+" + sender + ")?(?:" + place + "|\\s+" + mailFolder + ")(?:\\s+as\\s+" + labelName + ")?"),
            ("mark|marking", whichMail + "(?:" + mail + "|tasks?|to-?dos?|reminders?)(?:\\s+" + sender + ")?" + place + "\\s+as\\s+(?:" + state + ")"),
        ]
    }()
    private static let verbs = "^(?i:" + forms.map(\.verb).joined(separator: "|") + ")(?=\\s|$)"
    // Verb, a line break, object: put together once, because every sentence is tried against each.
    private static let shapes = forms.map { "^(?i:(?:" + $0.verb + ")\\n(?:" + $0.object + "))$" }
    private static let more = "^(?i:(?:the|my|your|some)\\s+)?(?i:" + made + "|" + mail + "|photos?|pictures?|links?|albums?|posts?|articles?)$"
        + "|^(?:文件夹?|文档|表格|照片|图片|链接|相册|帖子|文章|页面|笔记|日历|日程)$"

    // 创建草稿, 添加十二月的一行, 移动文件到归档. Spaces do not count.
    private static let chineseNumber = "[0-9一二两三四五六七八九十]{1,3}"
    private static let chineseWhen = "(?:(?:" + chineseNumber + "月(?:" + chineseNumber + "[日号])?|今天|明天|后天|本周|下周[一二三四五六日天]?|周[一二三四五六日天]|早上|上午|中午|下午|晚上|" + chineseNumber + "[点时](?:半|" + chineseNumber + "分)?|[0-9]{1,2}:[0-9]{2})+的?)?"
    private static let chineseWhich = chineseWhen + "(?:在?(?:Gmail|Outlook|Notion|Drive|GoogleDrive)[中里]?的?)?(?:" + chineseNumber + "[封个份条张项页]|这[封个份条张]|该|你的|您的|我的)?(?:新的?|旧的?|空白?的?)?"
    private static let chineseName = "(?:(?:名为|叫做|标题为)?[“\"「][^”\"」“]{1,40}[”\"」]的?)?"
    private static let chineseFree = "(?:(?!.{0,6}(?:[到给至向往外进入换]|覆盖|官网|公开|共享|账|密码|合同|协议|网站|所有|全部))\\p{Han}{1,6}?)?"
    private static let chinesePapers = "(?:文件夹?|文档|(?:电子)?表格|幻灯片|附件|笔记|备忘录|(?:Notion)?页面)"
    private static let chineseSmall = "(?:(?:邮件)?草稿|标签|日历活动|日历事件|日程|提醒|待办(?:事项)?|任务|" + chineseNumber + "?[行列])"
    private static let chineseMade = "(?:" + chineseSmall + "|" + chinesePapers + "|(?:读书|阅读|购物|待办|行李|愿望)清单)"
    private static let chinesePlace = "(?:到(?:Google)?(?:Drive|Notion|云端硬盘|日历|归档|收件箱|草稿箱|文档|表格)[中里]?)?"
    private static let chineseMail = "(?:所有|全部|[0-9]{1,4}封)?" + chineseWhich + "(?:来自)?(?:[A-Z][A-Za-z]{1,20}的?)?(?:简报|通知)?邮件"
    private static let chineseState = "(?:标记?|设)[为成](?:已读|未读|重要|星标|已完成)"
    private static let chineseForms: [(verb: String, object: String)] = [
        ("创建|新建|添加|复制|保存|重命名|移动", chineseWhich + chineseName + chineseMade + "(?:[\\p{L}0-9_-]{1,40}\\.(?:txt|md|pdf|docx?|xlsx?|csv|pptx?|png|jpe?g))?" + chinesePlace),
        ("编辑|修改|更新|整理", chineseWhich + chineseMade + chinesePlace),
        ("创建|新建|复制|保存", chineseWhich + chineseFree + chinesePapers),
        ("创建|新建|添加", chineseWhich + "(?:午餐|晚餐|早餐|看?牙医|看医生|体检|生日|健身|旅行|出差)的?(?:日程|提醒|日历活动|日历事件)"),
        ("起草|撰写", chineseWhich + "(?:邮件|文档|笔记|(?:邮件)?草稿)"),
        ("写", chineseWhich + "(?:邮件)?草稿"),
        ("设置", chineseWhich + "提醒"),
        ("删除|移除", chineseWhich + "(?:(?:邮件)?草稿|标签)"),
        ("删除|移除", "(?:一|这|该)[个份条张项]?(?:日历活动|日历事件|日程|提醒|待办(?:事项)?|任务|笔记|备忘录|行|列|文件(?!夹))"),
        ("归档", chineseMail + chinesePlace),
        ("整理|移动", "(?!所有|全部|[0-9]{3})" + chineseMail + chinesePlace),
        ("标记", chineseMail + "[为成](?:已读|未读|重要|星标|已完成)|" + chineseWhich + "(?:任务|待办(?:事项)?)[为成]已完成"),
        ("将", chineseMail + chineseState),
    ]
    private static let chineseVerbs = "^(?:" + chineseForms.map(\.verb).joined(separator: "|") + ")"
    private static let chineseShapes = chineseForms.map { "^(?:" + $0.verb + ")\\n(?:" + $0.object + ")$" }
    private static let chineseSubject = "^(?:是否)?(?:允许)?(?:Yo|你的助手)?(?:想要|需要|想)?(?:在(?:Gmail|Outlook|Notion|GoogleDrive|Drive|Google日历|日历|云端硬盘|邮箱|表格|文档)[中里上内]?)?"
    // 在周五中午创建, 为巴黎之行创建
    private static let chineseLead = "^在" + chineseWhen + "(?=(?:创建|新建|添加|设置))|^为\\p{Han}{1,3}(?:之行|旅行|会议|项目|生日)(?=(?:创建|新建)(?:文件夹|文档|表格|笔记|页面|清单)$)"

    // users.drafts.create, gmail_create_draft: the names Muse shows behind "Method".
    private static let methodStart = "^/?(?:(?:connector|gmail|outlook|notion|drive|calendar|google|docs|sheets|users|me|v[1-4])[./_]){0,4}"
    private static let methodObject = "(?:drafts?|labels?|files?|folders?|documents?|docs?|events?|spreadsheets?|values|sheets?|notes?|tasks?|reminders?)"
    private static let methodVerb = "(?:create|insert|update|patch|copy|append|batchUpdate|modify|move|rename)"
    private static let methodSmall = "(?:drafts?|labels?|events?|notes?|tasks?|reminders?)"
    private static let method = "(?i)" + methodStart + "(?:" + methodObject + "[./]" + methodVerb + "|" + methodSmall + "[./](?:delete|remove)|(?:messages|threads)[./](?:modify|batchModify)"
        + "|" + methodVerb + "[_-]" + methodObject + "|delete[_-]" + methodSmall + ")$"

    // "Create a draft and check the calendar"
    private static let thenRead = "^(?i:(?:check|read|view|search|find|list|look at)\\s+(?:(?:the|my|your|latest|recent|unread)\\s+){0,3}(?:emails?|messages|mail|inbox|gmail|drafts?|labels|files?|documents?|notes?|calendar|events?|tasks?|reminders?|spreadsheets?|pages?))$"
        + "|^(?:查看|读取|搜索|查找|检查)(?:最新|最近|未读|你|您|我|的)*(?:邮件|消息|收件箱|草稿|标签|文件|文档|笔记|日历|日程|任务|提醒|表格|页面)$"

    /// Whether every part of a sentence is an ordinary write, more of its object, or a plain read.
    /// `continues`: the parts stand beside something already judged, such as "share the file".
    static func fit(_ pieces: [String], continues: Bool = false) -> Bool {
        guard !pieces.isEmpty else { return false }
        // "create and edit files": a verb waits for the object that follows.
        var waiting: [String] = [], verb: String?, isChinese = false
        for (index, piece) in pieces.enumerated() {
            var dense = piece.replacingOccurrences(of: " ", with: "").replacingMatches(chineseSubject, with: "")
            if index == 0 {
                if piece.firstMatch(method) != nil { return pieces.count == 1 }
                if let lead = dense.firstMatch(chineseLead), !acts(String(dense[lead])) { dense.removeSubrange(lead) }
            }
            let english = piece.firstMatch(verbs), chinese = english == nil ? dense.firstMatch(chineseVerbs) : nil
            if english != nil || chinese != nil {
                isChinese = chinese != nil
                let object: String
                if let english {
                    waiting.append(String(piece[english]))
                    object = String(piece[english.upperBound...]).trimmingCharacters(in: .whitespaces)
                } else {
                    waiting.append(String(dense[chinese!]))
                    object = String(dense[chinese!.upperBound...])
                }
                if object.isEmpty { continue }
                guard waiting.allSatisfy({ matches($0, object, isChinese ? chineseShapes : shapes) }) else { return false }
                verb = waiting.last
                waiting = []
            } else if !waiting.isEmpty {
                return false
            } else if piece.firstMatch(thenRead) != nil || verb == nil && index == 0 && MuseAlwaysEligibility.isRead(piece) {
                continue
            } else if let verb {
                // "events and reminders", "3 pm - 4 pm"
                guard isChinese ? matches(verb, dense, chineseShapes) : matches(verb, piece, shapes) || piece.firstMatch(onlyMoment) != nil else { return false }
            } else if !(continues && piece.firstMatch(more) != nil) {
                return false
            }
        }
        return waiting.isEmpty
    }

    private static func matches(_ verb: String, _ object: String, _ shapes: [String]) -> Bool {
        let both = verb + "\n" + object
        return !acts(object) && shapes.contains { both.firstMatch($0) != nil }
    }

    /// Whether the words behind the verb name another action. What stands in quotes is a name.
    private static func acts(_ object: String) -> Bool {
        let rest = object.replacingMatches(quoted + "|" + nouns, with: " ")
        return MuseAlwaysEligibility.writes([rest]) != nil || MuseAlwaysEligibility.extra(rest) != nil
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
