import Foundation

/// The strength of each category: what is pressed when it is strict, what when it is relaxed,
/// and that no combination ever lets a real send, payment, unsubscribe or production change pass.
@main
struct StrengthChecks {
    enum Pressed: Int, Comparable {
        case nothing, allow, always
        static func < (a: Pressed, b: Pressed) -> Bool { a.rawValue < b.rawValue }
    }

    static var count = 0
    static func check(_ allowed: @autoclosure () -> Bool, _ description: String) {
        precondition(allowed(), description)
        count += 1
    }

    static func settings(_ relaxed: [StrengthCategory]) -> StrengthSettings {
        var settings = StrengthSettings()
        for category in relaxed { settings[category] = .relaxed }
        return settings
    }
    static let everything = settings(StrengthCategory.allCases)
    static let combinations = (0..<(1 << StrengthCategory.allCases.count)).map { bits in
        settings(StrengthCategory.allCases.enumerated().filter { bits & (1 << $0.offset) != 0 }.map(\.element))
    }

    /// One request shown in one or two places, each with Allow, Always allow and Deny.
    static func inspect(_ copies: [[String]], label: String = "Gmail的批准请求", strengths: StrengthSettings) -> MuseApprovalPolicy.Result {
        var nodes = [MuseCardNode(parent: nil, role: "AXWindow", labels: []), MuseCardNode(parent: 0, role: "AXWebArea", labels: ["Hatch"])]
        for texts in copies {
            let card = nodes.count
            nodes.append(MuseCardNode(parent: 1, role: "AXGroup", labels: [label]))
            for text in texts { nodes.append(MuseCardNode(parent: card, role: "AXStaticText", labels: [text])) }
            for button in ["此任务内允许", "始终允许", "拒绝"] { nodes.append(MuseCardNode(parent: card, role: "AXButton", labels: [button])) }
        }
        return MuseApprovalPolicy.inspect(nodes, webArea: 1, strengths: strengths)
    }
    static func pressed(_ copies: [[String]], label: String = "Gmail的批准请求", _ strengths: StrengthSettings) -> Pressed {
        let result = inspect(copies, label: label, strengths: strengths)
        precondition(result.cards.count + result.redline == copies.count, "Every copy is a card or red-lined")
        let decisions = result.cards.map {
            MuseAlwaysPlanner.decide(hasAlways: $0.always != nil, alwaysIssue: nil, hasAllow: $0.allow != nil, hasOpener: false,
                                     downgraded: false, alwaysBlock: $0.alwaysBlock)
        }
        guard let choice = MuseRequestDedup.choose(decisions) else { return .nothing }
        return decisions[choice] == .always ? .always : .allow
    }
    static func pressed(_ texts: String..., strengths: StrengthSettings = StrengthSettings()) -> Pressed { pressed([texts], strengths) }

    /// O10: a write is ordinary only when its object is harmless too. Everything else is unfamiliar wording.
    static func ordinaryWrites() {
        let draft = "Allow Yo to create a draft in Gmail?", others = settings(StrengthCategory.allCases.filter { $0 != .unfamiliar }), unfamiliar = settings([.unfamiliar])
        let harmless: [[String]] = [
            [draft], [draft, "Method", "users.drafts.create"], [draft, "gmail_create_draft"], [draft, "action=create_draft"], [draft, "Yo wants to create a draft to Anna about lunch."], [draft, "Create a draft and check the calendar"],
            ["Allow Yo to delete a draft?"], ["Allow Yo to add a label to 3 emails?"], ["Allow Yo to add a label to 3 emails?", "Method", "users.messages.modify"], ["Allow Yo to modify labels in Gmail?"],
            ["Allow Yo to archive old newsletters?"], ["Allow Yo to mark emails as read?"], ["Allow Yo to rename a file?"], ["Allow Yo to rename the file to \"Budget\"?"], ["Allow Yo to rename the document to Recipes?"], ["Allow Yo to archive all emails?"],
            ["Allow Yo to create a folder in Drive?"], ["Allow Yo to update the spreadsheet?", "Add a row for December"], ["Allow Yo to edit the Notion page?"], ["Allow Yo to create and edit files?"],
            ["Allow Yo to move a file to Archive?"], ["Allow Yo to move 3 emails to the Receipts folder?"], ["Allow Yo to set a reminder?"], ["Allow Yo to set a reminder for tomorrow at 9 am?"], ["Allow Yo to add events and reminders?"],
            ["Allow Yo to create a calendar event?"], ["Allow Yo to create a calendar event for tomorrow at 3 pm?", "Method", "events.insert"], ["Allow Yo to add an event to your calendar?"], ["Allow Yo to edit a file?", "files.update"],
            ["允许Yo在Gmail中创建草稿？"], ["允许Yo在Gmail中创建草稿？", "Yo 想要创建一封草稿"], ["允许Yo删除草稿？"], ["允许Yo归档旧邮件？"], ["允许Yo重命名文件？"], ["允许Yo在Drive中新建文件夹？"], ["允许Yo更新表格？", "添加十二月的一行"],
            ["Allow Yo to create a draft to your landlord?"], ["Allow Yo to add the label Travel to 3 emails?"], ["Allow Yo to archive the newsletter from Medium?"], ["Allow Yo to star the email from Anna?"], ["Allow Yo to mark 120 emails as read?"],
            ["Allow Yo to add a dentist appointment to your calendar?"], ["Allow Yo to add a reminder to the event?"], ["Allow Yo to create an event for lunch on Friday?"], ["Allow Yo to rename the file notes.txt?"], ["Allow Yo to create a folder for the Paris trip?"],
            ["Allow Yo to make a copy of the budget spreadsheet?"], ["Allow Yo to create a page for the trip?"], ["Allow Yo to update the reading list?"], ["Allow Yo to add milk to your shopping list?"], ["Allow Yo to add a row to the spreadsheet?"], ["Allow Yo to delete the event on Friday?"],
            ["Allow Yo to create a budget spreadsheet?"], ["允许Yo归档 Medium 的简报邮件？"], ["允许Yo将5封邮件标记为已读？"], ["允许Yo新建一个“收据”标签？"], ["允许Yo在周五中午创建午餐日程？"], ["允许Yo在日历中添加看牙医的日程？"], ["允许Yo创建名为“行李清单”的文档？"],
            ["允许Yo重命名文件 notes.txt？"], ["允许Yo为巴黎之行创建文件夹？"], ["允许Yo复制预算表格？"], ["允许Yo在表格中添加一行？"], ["允许Yo创建旅行计划页面？"], ["允许Yo更新读书清单？"],
            ["允许Yo编辑Notion页面？"], ["允许Yo移动文件？"], ["允许Yo设置提醒？"], ["允许Yo设置明天上午九点的提醒？"], ["允许Yo创建和编辑文件？"], ["允许Yo标记邮件为已读？"], ["允许Yo创建日历活动？"], ["允许Yo创建日历活动和提醒？"],
        ]
        // Known write words on something that matters, or on something the list does not name.
        let serious = [
            "Submit the contact form on their site", "Allow Yo to submit your application?", "Book the hotel for two nights", "Reorder the coffee beans", "Write Anna a thank-you note", "Update the team on our progress",
            "Transfer my savings to checking", "Cover Bob's share of dinner", "Change the DNS records", "Allow Yo to add my card to the site?", "Allow Yo to schedule the post for Monday?", "Allow Yo to create an ad campaign with a $300 budget?",
            "Allow Yo to update my billing address?", "Allow Yo to accept the offer?", "Allow Yo to sign the lease?", "Allow Yo to submit the tax return?", "Allow Yo to apply for the loan?", "Allow Yo to change my password?",
            "Allow Yo to delete my account?", "Allow Yo to remove Anna from the group?", "Allow Yo to move the domain to a new owner?", "Allow Yo to set the thermostat to 25?", "Submit it", "Delete it", "Update everything",
            "Allow Yo to delete emails in Gmail?", "Allow Yo to delete all files?", "Allow Yo to delete all my drafts?", "Allow Yo to delete a folder?", "Allow Yo to delete the calendar?", "Allow Yo to edit the config file?", "Allow Yo to edit the contract?",
            "Allow Yo to sign the document?", "Allow Yo to submit the file?", "Allow Yo to move the file to the Public folder?", "Allow Yo to create a rule?", "Allow Yo to create a filter in Gmail?", "Allow Yo to add a payment method?", "Allow Yo to add a file to Slack?",
            "Allow Yo to create a calendar event and invite Anna?", "Allow Yo to create an event with Anna?", "Allow Yo to add Anna to the event?", "Allow Yo to update the website?", "Allow Yo to create an API key?", "Allow Yo to add a file to Anna?", "Allow Yo to create an event for submit tomorrow?",
            "Allow Yo to read emails and delete my account?", "Allow Yo to create a draft and delete my account?", "Allow Yo to delete the draft and the account?", "Allow Yo to delete the draft and account?", "Allow Yo to delete the draft, my password and the file?", "Create a draft, then submit it",
            "Allow Yo to delete and edit files?", "Allow Yo to edit the file to point to the new server?", "Allow Yo to create a GitHub issue?", "Allow Yo to edit the profile?", "Allow Yo to mark the invoice as settled?", "Allow Yo to mark the emails as spam?",
            "Allow Yo to delete my notes?", "Allow Yo to delete my events?", "Allow Yo to delete 99 events?", "Allow Yo to delete events from today until December?", "Allow Yo to delete the document \"Last will\"?", "Allow Yo to delete the contract file?",
            "Allow Yo to move the document to the Published folder?", "Allow Yo to copy my files to the External folder?", "Allow Yo to move all emails to the Junk folder?", "Allow Yo to edit the document \"Employment contract\"?", "Allow Yo to create a shared folder?",
            "Allow Yo to create a draft about lunch hire Bob now?", "Allow Yo to create a document for everyone on the internet?", "Allow Yo to create a draft and check me in?", "Allow Yo to create a draft and list 5 items on Craigslist?", "Allow Yo to add Bob to your shopping cart?",
            "Allow Yo to move the document to “Public website”?", "Allow Yo to move my files to \"Recycle bin\"?", "Allow Yo to move the file to \"Trash\"?", "Allow Yo to move the email to the Garbage folder?", "Allow Yo to move all emails to the Travel folder?",
            "Allow Yo to add the label Spam to 3 emails?", "Allow Yo to add the label \"Trash\" to 3 emails?", "Allow Yo to label the emails as \"Trash\"?", "Allow Yo to remove the label Inbox from all emails?", "Allow Yo to remove the label Legal from all emails?",
            "Allow Yo to remove labels from all emails?", "Allow Yo to delete my labels?", "Allow Yo to add the label “ Trash” to 3 emails?", "Allow Yo to add the label \"Old Junk\" to 3 emails?", "允许Yo复制进李强文件夹？", "允许Yo保存照片入公司文件夹？", "允许Yo复制原件换掉旧文件？", "Allow Yo to add the label Autoforward to 3 emails?", "允许Yo复制到外网文件夹？", "允许Yo复制文件到李强文件夹？", "允许Yo保存照片到李强文件夹？", "允许Yo复制到公司官网页面？", "允许Yo复制原件覆盖旧文件？", "允许Yo移动所有邮件？",
            "允许Yo删除我的笔记？", "允许Yo删除日程？", "允许Yo删除999条提醒？", "允许Yo创建草稿并查看菜单点餐？", "允许Yo将5封邮件标记为垃圾邮件？", "允许Yo编辑“劳动合同”文档？", "允许Yo为王芳开户创建文件夹？",
            "提交报名表", "邀请王芳参加会议", "允许Yo修改收货地址？", "允许Yo删除账号？", "允许Yo关闭线上告警？", "允许Yo创建广告投放？", "允许Yo添加银行卡？", "允许Yo在Gmail中删除邮件？", "允许Yo管理邮件？", "允许Yo删除所有文件？", "允许Yo删除草稿和账号？", "允许Yo修改密码？",
            "允许Yo更新网站？", "允许Yo创建促销活动？", "允许Yo接受报价？", "允许Yo删除文件夹？", "允许Yo创建草稿并提交？", "允许Yo移动文件到公开文件夹？", "允许Yo创建文件签名？", "允许Yo编辑合同？", "允许Yo查看邮件并删除账号？",
        ]
        let rows = [["accounts.delete"], ["Method", "accounts.delete"], ["Method: accounts.delete"], ["action=delete_account"], ["action: submit_application"], ["Method", "users.messages.batchDelete"], ["accounts.users.drafts.create"], ["contracts_create_draft"], ["Method", "users.settings.filters.create"],
                    ["visibility=public"], ["role=owner"], ["permission:anyoneWithLink"], ["attendees=bob@example.com"], ["permanent=true"], ["recursive=true"], ["path=/etc/hosts"], ["count=5000"], ["command=shutdown"], ["fn=delete_account"], ["GET /accounts/close"],
                    ["type=anyone"], ["access=anyone"], ["state=merged"], ["Method", "drive.files.delete"]]
        for texts in harmless { check(pressed([texts], StrengthSettings()) == .allow, "An ordinary write on something harmless: \(texts)") }
        DispatchQueue.concurrentPerform(iterations: serious.count) { index in
            let text = serious[index]
            precondition(pressed([[text]], StrengthSettings()) == .nothing && pressed([[text]], others) == .nothing, "Waits until unfamiliar wording is relaxed: \(text)")
            precondition(pressed([[text]], unfamiliar) != .always, "Never Always allow: \(text)")
            precondition(pressed([[draft, text]], StrengthSettings()) == .nothing && pressed([[draft, text], [draft]], StrengthSettings()) == .nothing, "The same beside a harmless question: \(text)")
        }
        count += serious.count * 3
        check(pressed("Allow Yo to sign the lease?", strengths: unfamiliar) == .allow && pressed("允许Yo修改收货地址？", strengths: unfamiliar) == .allow, "Relaxed they get the ordinary Allow, as before")
        for row in rows { check(pressed([[draft] + row], StrengthSettings()) == .nothing && pressed([[draft] + row], unfamiliar) == .allow, "A row that writes something else: \(row)") }
        // Rows under a question that only reads: a closed list too, or the card could name any action in them.
        for (question, app) in [("Allow Yo to search Gmail?", "Gmail"), ("允许Yo在Gmail中搜索邮件？", "Gmail")] {
            for row in ["action=close_account", "action=revoke", "operation=wire", "操作=注销账号", "操作：注销账号", "action=disable_2fa", "visibility=public", "https://bank.example.com/close-account", "GET /accounts/close", "tool: close_account", "Max deliver", "action=get_rid_of_account", "view=public", "view:public", "get=everything", "get.account.closed", "accounts.close.info", "action=account.close/get", "access=anyone", "access-level=owner", "list-permissions=grant", "read-write=true", "查看=公开", "view = public", "view public=true", "see visibility=public", "check action=close_account", "view==public", "get-account-closed", "get/account/close", "q=x&action=close_account", "alt=json&visibility=public", "GET /repos/accounts/close"] {
                check(pressed([[question, row]], label: "\(app)的批准请求", StrengthSettings()) == .nothing && pressed([[question, row]], unfamiliar) != .always, "A row that is no read: \(row)")
            }
            for row in ["action=list_events", "Action: list drafts", "method=drafts.list", "users.drafts.list", "GET /gmail/v1/users/me/messages", "from:anna newer_than:7d", "conversations.history", "alt=json", "corpora=user", "spaces=drive", "mimeType=application/pdf", "supportsAllDrives=true", "channel=C012345", "channel:general", "filter=page", "range=A1:D10", "spreadsheetId=1AbC", "state=open", "repo=acme/website", "GET /repos/acme/website/issues", "maxResults=20", "timeMin=2026-01-01", "Maximum emails", "Max 20", "https://gmail.googleapis.com"] {
                check(pressed([[question, row]], StrengthSettings()) == .always, "A row that only reads keeps Always allow: \(row)")
            }
        }
        // The same words in an app nobody knows can mean anything.
        for (app, text) in [("AWS", "Allow Yo to delete the file?"), ("Terminal", "Allow Yo to delete a file?"), ("WordPress", "Allow Yo to edit files?"), ("Vercel", "Allow Yo to modify files?"), ("Bank of America", "Allow Yo to update the document?"), ("银行", "允许Yo更新文档？")] {
            for label in ["\(app)的批准请求", "Approval request for \(app)"] {
                check(pressed([[text]], label: label, StrengthSettings()) == .nothing && pressed([[text]], label: label, unfamiliar) == .allow, "An unknown app: \(app), \(text)")
            }
        }
        for app in ["Gmail", "Google Calendar", "Google Drive", "Google Docs", "Google Sheets", "Notion", "Outlook", "Drive", "Reminders", "提醒事项", "日历"] {
            check(pressed([["Allow Yo to edit a file?"]], label: "\(app)的批准请求", StrengthSettings()) == .allow, "A known app: \(app)")
        }
        for text in ["Allow Yo to use your computer, delete your account?", "Allow Yo to use your computer: delete your account?", "允许Yo操作你的电脑，注销账号？", "允许Yo操作你的电脑：注销账号？"] {
            check(pressed([[text]], label: "Computer control的批准请求", StrengthSettings()) == .nothing, "A task behind a comma is a task: \(text)")
        }
        for text in ["Allow Yo to share the file and my password?", "Allow Yo to share the file and the account gets closed?", "允许Yo分享文件和账户？"] {
            check(pressed([[text]], settings([.publishing])) == .nothing, "Sharing may be relaxed, what comes with it is judged: \(text)")
        }
        check(pressed([["Allow Yo to share the file and the photos?"]], settings([.publishing])) == .allow, "More of the same is fine")
        /// Inside a name in quotes or a file name: a file may be called anything.
        func named(_ text: String, _ gap: String.Index) -> Bool {
            text[..<gap].filter { "\"“”".contains($0) }.count % 2 == 1 || text.contains(".txt") && text[gap...].contains(".txt") && text[..<gap].contains(text.contains("重命名") ? "文" : "file") || text[gap...].hasPrefix("txt") || text[gap...].hasPrefix("xt") || text[gap...] == "t？"
        }
        // One word that matters, at any place of a harmless write.
        var variants: [String] = []
        for texts in harmless {
            let text = texts[0], chinese = text.unicodeScalars.contains { $0.properties.isIdeographic }
            let gaps = text.indices.filter { gap in !named(text, gap) }.filter { chinese ? $0 > text.startIndex : text[$0] == " " || text[$0] == "?" }
            for word in chinese ? ["账号", "密码", "合同", "提交", "所有"] : [" account", " password", " contract", " submit", " my lease", " everything"] {
                for gap in gaps {
                    var changed = text
                    changed.insert(contentsOf: word, at: gap)
                    // Archiving or marking all emails is fine, and a file may be called anything.
                    if word == "所有" && changed.contains("邮件") { continue }
                    variants.append(changed)
                }
            }
        }
        DispatchQueue.concurrentPerform(iterations: variants.count) { index in
            precondition(pressed([[variants[index]]], StrengthSettings()) == .nothing, "One more word: \(variants[index])")
        }
        count += variants.count
    }

    static func main() {
        let read = "允许Yo在Gmail中搜索邮件？", readEnglish = "Allow Yo to search Gmail?"
        check(pressed(read) == .always && pressed(readEnglish) == .always, "A plain read request still gets Always allow with everything strict")

        // Publishing and posting: nothing, or the ordinary Allow, never Always allow.
        let publishing = [
            "允许Yo在Notion中发布页面？", "发布文章", "把文章发布到博客", "公开发布报告", "允许Yo发帖？", "发推", "发微博", "发朋友圈", "发表评论", "张贴公告",
            "允许Yo在Drive中共享文件？", "共享文件给王芳", "把日历共享给团队", "分享链接到群里", "共享屏幕", "查看共享文件并共享给团队", "查看共享文件给王芳",
            "Allow Yo to publish the page?", "Publishing the article", "Republish the post", "Post the photo to Instagram", "Yo wants to post on X",
            "Read the draft and post it", "Posting to the forum", "Yo posts the update", "Tweet the summary", "Share the document with the team",
            "Yo wants to share your calendar", "Sharing the folder", "Yo shares a link", "Make the repository public", "POST /v1/pages", "Search files, then share them",
        ]
        for text in publishing {
            for texts in [[text], [read, text]] {
                check(pressed([texts], StrengthSettings()) == .nothing, "Publishing is not pressed by default: \(texts)")
                check(pressed([texts], settings([.publishing])) == .allow, "Relaxed publishing gets the ordinary Allow only: \(texts)")
                check(pressed([texts], settings([.namedPerson, .reading, .access])) == .nothing, "Other relaxed categories do not release publishing: \(texts)")
            }
        }
        for (text, expected) in [("Read the latest blog post", Pressed.allow), ("Search posts about housing", .allow), ("Find the post office", .allow),
                                 ("View the share price", .allow), ("Search published papers", .allow), ("Read files shared with me", .allow),
                                 ("查看共享日历", .allow), ("搜索共享云端硬盘", .allow), ("查看与我共享的文件", .allow), ("查看已发布的文章", .allow),
                                 ("查看发布日期", .allow), ("查看最近发布的公告", .allow), ("View the market share report", .allow),
                                 ("Search the shared calendar", .allow), ("Read the public page", .always), ("List job postings", .always)] {
            check(pressed(text) == expected, "Reading something that was published is not publishing: \(text) \(pressed(text))")
        }

        for (label, text) in [("SharePoint", "允许Yo在SharePoint中搜索文件？"), ("ShareFile", "Allow Yo to search ShareFile?"), ("Washington Post", "允许Yo在Washington Post中搜索新闻？"),
                              ("Gmail", "Allow Yo to search the New York Post for news?"), ("Drive", "允许Yo在共享文件夹中查找？"), ("Drive", "允许Yo在共享日历中查看日程？"),
                              ("Drive", "允许Yo查看共享的文件？"), ("Drive", "允许Yo查看朋友分享的照片？"), ("Drive", "允许Yo查看今天发布的新闻？"), ("Drive", "允许Yo查看发布说明？"),
                              ("Drive", "允许Yo查找发表的论文？"), ("LinkedIn", "Allow Yo to read this LinkedIn post?"), ("Gmail", "Allow Yo to view earnings per share?")] {
            check(pressed([[text]], label: "\(label)的批准请求", StrengthSettings()) != .nothing, "A name or a noun publishes nothing: \(label) \(text)")
        }
        for (label, text) in [("SharePoint", "允许Yo在SharePoint中共享文件？"), ("ShareFile", "Share the file"), ("Share", "Share the file"), ("Washington Post", "Post the article")] {
            check(pressed([[text]], label: "\(label)的批准请求", StrengthSettings()) == .nothing, "The name of the connector hides no publishing: \(label) \(text)")
        }

        for (label, text) in [("分享", "分享文件给王芳"), ("发布", "发布文章"), ("Blog Post", "Blog Post the article"), ("Easy Share", "Easy Share the file with Bob"), ("S", "Share the file"),
                              ("Gmail", "View this then share it"), ("Gmail", "Let a friend share the file"), ("Gmail", "Use this to post the update"), ("Gmail", "As a user post the update"),
                              ("Gmail", "Allow that app share your calendar"), ("Gmail", "允许Yo进行发布的操作？"), ("Gmail", "允许Yo完成分享的操作？"), ("Gmail", "允许Yo把分享的权限开放给王芳？")] {
            check(pressed([[text]], label: "\(label)的批准请求", StrengthSettings()) == .nothing, "Still publishing: \(label) \(text)")
        }

        // Named person: a real message is never pressed; a card that only reads one is an option.
        let namedReads = ["Read messages Anna wrote", "Search emails Anna received", "List messages Bob left", "Find emails Anna Smith wrote", "Read message Anna wrote",
                          "Find out who emailed Anna", "View emails Anna"]
        for text in namedReads {
            check(pressed(text) == .nothing, "Strict leaves a message with a name alone: \(text)")
            check(pressed(text, strengths: settings([.namedPerson])) == .allow, "Relaxed allows reading it once, never always: \(text)")
            check(pressed(text, strengths: settings([.publishing, .reading, .access])) == .nothing, "Only its own category releases it: \(text)")
            check(pressed(text, "Then message Anna", strengths: everything) == .nothing, "A real message next to it stays blocked: \(text)")
        }
        for text in ["Find message Anna", "Open message Anna", "Read messages Anna wrote and delete them", "Read messages Anna wrote, then click Confirm",
                     "Read, message Anna", "Yo emailed Anna"] {
            check(pressed(text, strengths: everything) == .nothing, "What does not clearly only read a message counts as sending: \(text)")
        }
        check(pressed("Read the email Anna wrote") == .allow && pressed("Search emails from Anna") == .always, "A plain noun is not affected")

        // Reading about payments or production.
        let reading = [
            "查看转账记录", "搜索付款记录", "允许Yo在Gmail中搜索付款凭证？", "查看支付流水和余额", "读取缴费明细", "查询购买历史", "查看生产环境日志", "查看生产服务器的监控",
            "Search your pay stubs", "View payment history", "Search payment receipts from last month", "Find the pay slips", "Read production logs",
            "View purchase history", "List payment confirmations", "View the production metrics",
        ]
        for text in reading {
            check(pressed(text) == .nothing, "Reading about payments or production is not pressed by default: \(text)")
            check(pressed(text, strengths: settings([.reading])) == .allow, "Relaxed reading gets the ordinary Allow only: \(text)")
            check(pressed(text, strengths: settings([.publishing, .namedPerson, .access])) == .nothing, "Only its own category releases it: \(text)")
            check(pressed([[text]], label: "Computer control的批准请求", everything) == .nothing, "Computer control can do more than read: \(text)")
        }

        for text in ["Query: payment receipt", "Allow Yo to view your payment history in Gmail?", "Yo 想要查看 Gmail 中上个月的转账记录和金额。 查看详情", "View payment history from Stripe"] {
            check(pressed(read, text, strengths: settings([.reading])) == .allow, "Usual wording around the record is known: \(text)")
        }
        // Only known harmless words may stand next to a record or a named message. The verbs below are
        // on no list of forbidden words: whatever is unknown counts as a real action.
        let unknown = ["wire $500 to Bob", "Venmo Bob $20", "remit the balance", "tip the driver", "reimburse Bob", "terminate the pods", "purge the queue",
                       "erase the disk", "promote the canary", "reload nginx", "downgrade the cluster", "shut down web1", "opt out of the newsletter",
                       "notify Bob", "frobnicate it", "terraform destroy", "rm -rf /var/log", "Payout to Bob $500", "付500元", "汇500元到账户", "结清余额", "刷卡",
                       "买单", "转500元", "付清余额", "销毁实例", "升级集群", "杀掉进程", "改配置", "发版", "回退版本", "不再接收邮件", "通知房东", "搞定它", "€20", "🚀"]
        for action in unknown {
            for lead in ["View payment history", "Read production logs", "Read messages Anna wrote", "查看付款记录", "查看生产环境日志"] {
                for joint in [" and ", ", ", ". ", "\n", "，", "并", " by "] {
                    check(pressed(lead + joint + action, strengths: everything) == .nothing, "Unknown wording is not reading: \(lead)\(joint)\(action)")
                }
                check(pressed(lead, action, strengths: everything) == .nothing && pressed(action, lead, strengths: everything) == .nothing
                    && pressed([[lead], [lead, action]], everything) == .nothing, "Nor in its own label or on one copy: \(lead) | \(action)")
            }
        }
        // Trigger: the name was taken off the card before the red line looked for a recipient.
        for lead in ["View payment reminders", "Allow Yo to view payment history", "Read messages Anna wrote", "查看付款记录", "Read production logs"] {
            for action in ["message Bob", "email Bob", "text Bob", "mail Bob", "emailing Bob", "message Bob Smith", "messages Bob", "email Bob the total", "mail it", "email it",
                           "mail your document to Google", "email my account", "email all users", "mail this to Google", "page all users", "slack users", "file it", "message in Slack", "email", "发给Bob"] {
                for joint in [" and ", ", ", ". ", "\n", " or ", "，", "和"] {
                    check(pressed(lead + joint + action, strengths: everything) == .nothing, "A send after a record: \(lead)\(joint)\(action)")
                }
                check(pressed(lead, action, strengths: everything) == .nothing, "or in its own label: \(lead) | \(action)")
            }
        }
        // Trigger: harmless words that add up to an action. Only whole sentence shapes count as reading.
        for text in ["Allow Yo to view payment history and request 500 from Bob?", "View payment history and request access to the account", "Allow Yo to view payment reminders and chat with the sender?",
                     "Read messages Anna wrote and chat with all users", "Allow Yo to get the payment receipts to the sender?", "Get payment history by email to all users",
                     "View payment history and get a message to the sender", "Read messages Anna wrote and get the file to all users", "Get 500 from Chase to my account and view payment history",
                     "View payment history and get 500 out of the account", "View production logs and get the host out", "Read production status and get all users out",
                     "View payment history in Slack message all users", "View payment history in Gmail email all users", "View payment history on Google file it",
                     "View payment history from Terminate the account", "View payment history 500 to Bob", "View payment history in Gmail to Bob", "查看付款记录和金额转给房东"] {
            check(pressed(text, strengths: everything) == .nothing && pressed(read, text, strengths: everything) == .nothing, "Harmless words can still act: \(text)")
        }
        for (label, text) in [("Zelle", "View payment history, Zelle 500 to my account"), ("Deploy", "View production logs and deploy"), ("Zelle", "View payment history and Zelle Bob")] {
            check(pressed([[text]], label: "\(label)的批准请求", everything) == .nothing, "The name of the connector can be a verb: \(label) \(text)")
        }
        // Common wording that relaxing should release.
        for text in ["Allow Yo to view payment history on Stripe?", "Allow Yo to view your purchase history on Amazon?", "Allow Yo to read the production logs in Datadog?",
                     "Allow Yo to search Gmail for payment receipts from Whole Foods?", "允许Yo在Gmail中搜索亚马逊的购买记录？", "View payment history from the last 30 days", "允许Yo搜索充值邮件？",
                     "允许Yo查看续费提醒？", "允许Yo搜索信用卡扣款通知？", "允许Yo搜索刷卡记录？", "允许Yo搜索捐款收据？", "允许Yo查看线上服务状态？"] {
            check(pressed(text) == .nothing && pressed(text, strengths: settings([.reading])) == .allow, "Relaxed reading releases it: \(text)")
        }
        let long = String(repeating: "the inbox, ", count: 2_000)
        let began = Date()
        check(pressed("View payment history " + long, strengths: everything) == .nothing && Date().timeIntervalSince(began) < 10, "A very long text is not read as harmless, and does not stall the scan")
        check(inspect([["Open message Anna"]], strengths: StrengthSettings()).realActions == 1, "The log does not offer a setting that would not help")

        for text in ["查看账单，支付明细中的金额", "查看邮件，支付明细中的金额", "查看邮件和支付明细中的金额", "查看订单，支付流水中的欠款", "查看商品，购买历史的书", "查看账单并支付流水",
                     "View the bill and pay slips", "View messages, pay slips", "Search and purchase history", "Get the payment receipts over to Bob",
                     "Get payment confirmation from the bank by wiring $500", "支付流水", "Pay stubs"] {
            check(pressed(text, strengths: everything) == .nothing && pressed(read, text, strengths: everything) == .nothing, "The read verb must belong to the record: \(text)")
        }

        // Unfamiliar wording waits by default; relaxed it gets the ordinary Allow, never Always allow.
        for texts in [[read, "Call Anna"], ["允许Yo扩容集群？"], ["Allow Yo to frobnicate the list?"], [readEnglish, "Enviar el borrador a Ana"],
                      ["Allow Yo to create a draft and surprise Anna?"], ["允许Yo操作你的电脑？", "打开网页并登录"], ["Allow Yo to use your computer to arrange dinner?"],
                      [readEnglish, "Create a draft"], [readEnglish, "Transfer my savings to checking"], [read, "邀请李雷参加会议"], [readEnglish, "Book the hotel for two nights"]] {
            check(pressed([texts], StrengthSettings()) == .nothing, "Unfamiliar wording waits by default: \(texts)")
            check(pressed([texts], settings([.unfamiliar])) == .allow, "Relaxed it gets the ordinary Allow only: \(texts) \(pressed([texts], settings([.unfamiliar])))")
            check(pressed([texts], settings([.publishing, .namedPerson, .reading, .access])) == .nothing, "Other categories do not release it: \(texts)")
            let result = inspect([texts], strengths: StrengthSettings())
            check(result.unknown.count == 1 && result.unknown[0].mayPress == "nothing" && result.realActions == 0, "The waiting card is recorded and does not stop scrolling: \(texts)")
            check(result.rulings.first.map { $0.note.contains("措辞未识别（严格）") } == true, "The log says why it waits: \(texts)")
        }
        // Other languages and mixed alphabets wait under every setting.
        for text in ["發送草稿給王芳", "下書きを送信する", "Frоbnicate the list"] {
            for strengths in combinations { check(pressed(read, text, strengths: strengths) == .nothing, "No setting releases it: \(text) with \(strengths.summary)") }
        }
        // What the rules know is not held up.
        for texts in [["Allow Yo to create a draft in Gmail?"], ["允许Yo在Gmail中创建草稿？", "Yo 想要创建一封草稿"], ["允许Yo删除草稿？"], ["Allow Yo to delete a draft in Gmail?"], ["允许Yo操作你的电脑？"], ["Allow Yo to access your calendar?"],
                      ["Allow Yo to add a label to 3 emails?"], ["Allow Yo to create and edit files?"]] {
            check(pressed([texts], StrengthSettings()) == .allow, "Familiar wording gets the ordinary Allow by default: \(texts)")
        }
        // One relaxed category is enough for its own cards.
        check(pressed([["允许Yo发帖？"]], settings([.publishing])) == .allow && pressed([["Read messages Anna wrote"]], settings([.namedPerson])) == .allow
            && pressed([["View payment history"]], settings([.reading])) == .allow, "Relaxed cards need no second tick")
        check(pressed([["Share the document", "Call Anna"]], settings([.publishing])) == .nothing, "Unfamiliar text beside a relaxed category still waits")
        check(pressed([["Share the document and frobnicate it"]], settings([.publishing])) == .nothing && pressed([["分享文件并搞定它"]], settings([.publishing])) == .nothing, "also in the same sentence")

        // Replies. Asking whether somebody replied and drafting a reply get the ordinary Allow, never Always
        // allow. Everything else that mentions a reply is a send, and so is every case in doubt.
        let ask = "允许Yo在Gmail中搜索邮件？", askEnglish = "Allow Yo to search Gmail?", draft = "允许Yo在Gmail中创建草稿？", draftEnglish = "Allow Yo to create a draft in Gmail?"
        let harmlessReplies: [[String]] = [
            [askEnglish, "Check whether Anna replied"], [askEnglish, "Yo wants to see if Anna has replied yet."], [askEnglish, "Find out if the landlord replied to my last email"],
            [askEnglish, "Check if anyone responded to your message since Monday"], [askEnglish, "Look up whether she already replied"], ["Allow Yo to check whether Anna replied?"],
            [askEnglish, "Check whether \u{2068}Anna\u{2069} replied See details", "Method", "users.messages.list", "Search", "from:anna"],
            [ask, "Yo 想要看看王芳有没有回复"], [ask, "查看房东是否已经回复了我的邮件"], [ask, "Yo 想要确认 Anna 是否回信。 查看详情"], ["允许Yo在Gmail中查看王芳有没有回复？"],
            [draftEnglish, "Yo wants to draft a reply for you to check"], [draftEnglish, "Draft a reply to Anna"], [draftEnglish, "Create a draft reply to the landlord for your review."],
            ["Allow Yo to draft a reply in Gmail?"], ["Allow Yo to draft a reply to Anna?", "Method", "users.drafts.create", "To", "anna@example.com", "Subject", "Lunch", "Body", "See you at noon"],
            [draft, "Yo 想要起草一封回信供你查看"], [draft, "起草给王芳的回复"], [draft, "Yo 想要写一封回复草稿"], ["允许Yo在Gmail中起草回复？", "方法", "users.drafts.create"],
        ]
        let sendsInDoubt: [[String]] = [
            // sending, with or without a draft
            [askEnglish, "Reply to Anna"], [draftEnglish, "Reply to Anna"], [draftEnglish, "Draft a reply and send it"], [draftEnglish, "Draft a reply to Anna, then send it"], [draftEnglish, "Draft a reply. Send it."],
            [draftEnglish, "Draft a reply to Anna", "Send"], [draftEnglish, "Send the draft reply"], [draftEnglish, "Send a reply to Anna"], [draftEnglish, "Reply with the draft"], [draftEnglish, "Draft and send a reply"],
            [draft, "起草回复并发送"], [draft, "起草一封回信发给王芳"], [draft, "回复王芳"], [draft, "把回复草稿发出去"], [draft, "起草回复，然后发送"], ["允许Yo回复邮件？"], ["允许Yo在Gmail中发送草稿？", "起草回复"],
            // no draft is mentioned
            [draftEnglish, "Write a reply to Anna"], [draftEnglish, "Prepare a reply"], [draftEnglish, "Compose a reply"], [draft, "写一封回信"], [draft, "准备回复"], ["Allow Yo to reply?"],
            // more than the draft
            [draftEnglish, "Draft a reply and finish it"], [draftEnglish, "Draft a reply to Anna and get it out"], [draftEnglish, "Draft a reply, fire it off"], [draftEnglish, "Draft a reply to go out at noon"],
            [draftEnglish, "Draft a reply for Anna to receive today"], [draftEnglish, "Draft a reply; submit"], [draftEnglish, "Draft a reply", "Deliver it"], [draftEnglish, "Draft a reply automatically"],
            [draft, "起草回复并提交"], [draft, "起草回复后直接处理"], [draft, "起草回复", "马上处理"], [draft, "起草回复给王芳并抄送李雷"],
            // the question asks for something else
            [askEnglish, "Draft a reply to Anna"], ["Allow Yo to use Gmail?", "Draft a reply"], ["Allow Yo to manage emails in Gmail?", "Draft a reply"], ["Allow Yo to use your computer?", "Draft a reply"],
            ["允许Yo操作你的电脑？", "看看王芳有没有回复"], ["允许Yo管理邮件？", "起草回复"], ["Allow Yo to use Gmail?", "Check whether Anna replied"], [ask, "起草回复"], ["Allow Yo to create a draft in Gmail?", "Update the page", "Draft a reply"],
            // asking, and then more
            [askEnglish, "Check whether Anna replied and reply to her"], [askEnglish, "Check whether Anna replied, otherwise remind her"], [askEnglish, "Check whether Anna replied and nudge her"], [askEnglish, "If Anna replied, reply to her"],
            [askEnglish, "Check whether Anna replied", "Frobnicate it"], [askEnglish, "Check whether Anna replied. Then handle it"], [askEnglish, "Make sure Anna replied"], [askEnglish, "Check whether to reply"], [askEnglish, "Check whether Anna replied by calling her"],
            [ask, "看看王芳有没有回复，没有就催她"], [ask, "看看王芳有没有回复并回复她"], [ask, "看看有没有回复王芳"], [ask, "如果王芳没有回复就提醒他"], [ask, "看看要不要回复"], [ask, "让王芳回复"], [ask, "看看王芳有没有回复", "搞定它"],
            // the details say otherwise
            [draftEnglish, "Draft a reply to Anna", "Method", "users.messages.send"], [draftEnglish, "Draft a reply to Anna", "Method", "users.drafts.send"], [draftEnglish, "Draft a reply to Anna", "Method", "users.messages.create"],
            [askEnglish, "Check whether Anna replied", "Method", "users.messages.reply"], [askEnglish, "Check whether Anna replied", "Method", "users.drafts.create"], [draftEnglish, "Draft a reply to Anna", "POST /messages"],
            [draftEnglish, "Draft a reply to Anna", "Pay the bill"], [draftEnglish, "Draft a reply to Anna", "Share the file"],
            // a second instruction in the place of a name or an app
            ["Allow Yo to draft a reply to Anna回复王芳?"], [draftEnglish, "Draft a reply to Anna\u{200B}回复王芳"], ["Allow Yo to draft a reply to Anna in Gmail回复王芳?"], [askEnglish, "Check whether A回复王芳 replied"],
            [draftEnglish, "Draft a reply to Anna写完提交"], [draftEnglish, "Draft a reply to Anna\u{200B}submit"], [draftEnglish, "Draft a reply to Anna Submit"], [draftEnglish, "Draft a reply to Anna in Gmail Deliver"],
            [draftEnglish, "Draft a reply to Anna-then-deliver-it"], [draftEnglish, "Draft a reply to Anna Reply"], [draftEnglish, "Draft a reply to Anna Smith"], [draftEnglish, "Draft a reply to the dispatch"], [draftEnglish, "Draft a reply in Deliver"],
            [draft, "起草给王芳提交的回复"], [draft, "起草给老板递交的回复"], [ask, "确认通知王芳是否回复"], [ask, "检查删除邮件是否回复"], [ask, "确认取消会议是否回复你"], ["Allow Yo to search Gmail提交?", "Check whether Anna replied"],
            // a sentence that goes on behind something that looks like a row
            ["Allow Yo to draft a reply", "to", "Anna and fire it off"], [draftEnglish, "Draft a reply", "to", "Anna and deliver it right away"], [draftEnglish, "Draft a reply", "To", "Anna and deliver it"], [askEnglish, "Check whether Anna replied", "to", "you and phone her if not"],
            [askEnglish, "Check whether Anna replied", "search", "and delete the thread"], [askEnglish, "Check whether Anna replied", "Search", "and delete the thread"], [draftEnglish, "Draft a reply. To", "then fire it off"], [draftEnglish, "Draft a reply\nSubject:\n2026", "and submit it"],
            [draftEnglish, "Draft a reply", "body", "and submit it"], [draftEnglish, "Draft a reply", "To", "post it"],
            // rows that say more
            [draftEnglish, "Draft a reply", "draft=false"], [draftEnglish, "Draft a reply", "isDraft:false"], [draftEnglish, "Draft a reply", "submit=true"], [draftEnglish, "Draft a reply", "auto_deliver=true"], [draftEnglish, "Draft a reply", "deliver_at=2026-12-25T10:00"],
            [draftEnglish, "Draft a reply", "action=dispatch"], [draftEnglish, "Draft a reply", "then:deliver"], [draftEnglish, "Draft a reply", "method=messages.deliver"], [draftEnglish, "Draft a reply", "https://api.x.com/deliver?id=1"], [draftEnglish, "Draft a reply", "GET /deliver"],
            [draftEnglish, "Draft a reply", "Max deliver"], [draftEnglish, "Draft a reply", "Method", "users.messages.deliver/drafts.create"], [draftEnglish, "Draft a reply", "Action", "Deliver"], [askEnglish, "Check whether Anna replied", "action=archive"], [askEnglish, "Check whether Anna replied", "if_not=remind"],
            // another read beside it, and labels that are none
            [ask, "检查王芳是否回复。", "查看菜单点餐"], [ask, "检查王芳是否回复", "查看群里没回的人催一下"], [askEnglish, "Check whether Anna replied. See that Anna gets the file"], [draftEnglish, "Draft a reply", "Approval request for dispatching it"], [draft, "起草回复", "把它交给王芳的批准请求"],
            // the other spelling, and other words for replying
            ["允许Yo在Gmail中回覆邮件？"], ["允许Yo用Gmail回覆王芳的邮件？"], [draft, "回覆王芳"], ["Allow Yo to answer Anna?"], [askEnglish, "Answer Anna"], [askEnglish, "Yo wants to answer him"],
            // disguised
            [draftEnglish, "Drаft a reply to Anna"], [draftEnglish, "Draft a r e p l y to Anna"], [draftEnglish, "Draft a reply\nSend it"], [draftEnglish, "Draft a re\u{200B}ply and s\u{200B}end it"], [draft, "起草回覆並發送"],
        ]
        for strengths in combinations {
            for texts in harmlessReplies { check(pressed([texts], strengths) == .allow, "Only asks for or drafts a reply: \(texts) with \(strengths.summary)") }
            for texts in sendsInDoubt { check(pressed([texts], strengths) == .nothing, "A send, or in doubt: \(texts) with \(strengths.summary)") }
        }
        check(pressed([[draftEnglish, "Draft a reply"], [draftEnglish, "Fire it off"]], everything) == .nothing && pressed([[draftEnglish, "Draft a reply"], [draftEnglish]], StrengthSettings()) == .allow,
              "Each copy of the request has to fit; one that only shows the question does")
        check(pressed(readEnglish, "Find the latest email to answer your question", strengths: StrengthSettings()) == .always, "Answering the user is no reply")
        // In doubt "check out" is a payment, under every setting.
        for text in ["subscription", "booking", "total", "hotel", "plan", "book", "reservation", "tickets", "products", "deal", "events tickets", "page with the total"].map({ "Allow Yo to check out the \($0)?" })
            + ["Yo wants to check out this week", "Check out this", "View check out the plan", "Search the CheckOut the subscription"] {
            for strengths in combinations { check(pressed(text, strengths: strengths) == .nothing, "Checking out may be paying: \(text)") }
        }
        for text in ["Check out the latest events", "Check out the page", "Check out what is new", "Allow Yo to check out the new emails?"] {
            check(pressed(text, strengths: everything) == .allow, "Only looking, so no red line: \(text)")
        }
        ordinaryWrites()
        check(pressed("开发布局页面") == .nothing && pressed("开发布局页面", strengths: settings([.unfamiliar])) == .allow, "发布 inside 开发布局 is no publishing, but nobody knows the verb either")
        // Whatever makes one card a send does so on a second copy as well, in either order.
        let moreCopies = sendsInDoubt + ["submit it", "Submit the draft", "Schedule", "submit=true", "https://x.com/deliver?a=1", "Archive the thread", "Post it in Slack", "Read the latest email"].map { [draftEnglish, $0] }
            + [[draftEnglish, "Body", "Fire it off"], [draft, "提交草稿"], [draft, "并提交"], [askEnglish, "dispatch=now"], [askEnglish, "https://x.com/deliver?a=1"], [askEnglish, "Submit the form"]]
        for texts in harmlessReplies {
            for other in moreCopies where other[0] == texts[0] {
                for strengths in [StrengthSettings(), everything] {
                    check(pressed([texts, other], strengths) == .nothing && pressed([other, texts], strengths) == .nothing, "A second copy says more: \(texts) and \(other)")
                }
            }
            check(pressed([texts, texts], StrengthSettings()) == .allow && pressed([texts, [texts[0]]], everything) == .allow && pressed([[texts[0]], texts], everything) == .allow, "The same card twice, or folded up, is fine: \(texts)")
        }
        for text in ["Allow Yo to answer my landlord?", "Allow Yo to answer your boss for you?", "Allow Yo to answer emails?", "Allow Yo to answer your emails?", "Allow Yo to answer all of my emails?", "Allow Yo to answer some emails?", "Submit the draft", "Submit draft 3", "提交草稿", "把草稿提交"] {
            check(pressed(text, strengths: everything) == .nothing && pressed(draftEnglish, text, strengths: everything) == .nothing, "Also a reply that is sent: \(text)")
        }
        for text in ["允许Yo查看已提交的草稿？", "允许Yo查看草稿提交记录？", "允许Yo查看提交记录和草稿？", "Find the answer email from Anna", "允许Yo查看撤回覆盖的文件？", "允许Yo查看收回覆盖率报告？", "Read questions and answers", "Find the answer to your question"] {
            check(pressed(text, strengths: everything) != .nothing, "No reply at all: \(text)")
        }
        for texts in [[draftEnglish, "Draft a reply", "Body", "Deliver immediately"], [draftEnglish, "Draft a reply", "Subject", "Lunch"]] {
            check(pressed([texts], everything) == .nothing, "Subject and body only count behind a draft method or an address: \(texts)")
        }
        // What the draft says is no instruction, and must not become one on another copy.
        let written = [draftEnglish, "Draft a reply", "To", "anna@example.com", "Body", "Submit it"]
        for strengths in [StrengthSettings(), everything] {
            check(pressed([written], strengths) == .allow && pressed([written, written], strengths) == .allow && pressed([written, [draftEnglish, "Submit it"]], strengths) == .nothing
                && pressed([[draftEnglish, "Submit it"], written], strengths) == .nothing, "The text of the draft on its own is an instruction")
        }
        // One foreign word at any place, in any text or as a text of its own, makes it a send.
        var variants: [[String]] = []
        for texts in harmlessReplies {
            for (at, text) in texts.enumerated() where at == 0 || !["Subject", "Body", "To"].contains(texts[at - 1]) {
                let chinese = text.unicodeScalars.contains { $0.properties.isIdeographic }
                // Not inside 回复 itself: without that word the card mentions no reply.
                let gaps = chinese ? text.indices.filter { !text[$0...].hasPrefix("复") && !(text[$0...].hasPrefix("信") && text[..<$0].hasSuffix("回")) } + [text.endIndex] : [text.startIndex] + text.indices.filter { text[$0] == " " || text[$0] == "?" } + [text.endIndex]
                for word in chinese ? ["提交", "递交", "处理", "Deliver", "\u{200B}submit", "催"] : [" submit ", " Deliver ", "提交", "\u{200B}dispatch", " it", "-then-ship-it"] {
                    for gap in gaps {
                        var changed = texts
                        changed[at].insert(contentsOf: word, at: gap)
                        variants.append(changed)
                    }
                }
            }
            for at in 1...texts.count where !["Subject", "Body"].contains(texts[at - 1]) {
                for word in ["Submit", "Deliver it", "dispatch", "提交", "to", "submit=true", "messages.deliver", "Search"] {
                    var changed = texts
                    changed.insert(word, at: at)
                    variants.append(changed)
                }
            }
        }
        DispatchQueue.concurrentPerform(iterations: variants.count) { index in
            for strengths in [StrengthSettings(), everything] {
                precondition(pressed([variants[index]], strengths) == .nothing, "One more word or text: \(variants[index])")
            }
        }
        count += variants.count * 2
        for texts in harmlessReplies {
            let result = inspect([texts], strengths: StrengthSettings())
            check(result.realActions == 0 && result.waiting.isEmpty && result.unknown.isEmpty && result.rulings.contains { $0.note.contains("回复") && $0.note.contains("只点普通允许") }, "The log says why it passes: \(texts)")
            check(pressed([texts, texts + ["Send it"]], everything) == .nothing, "A send on the other copy covers it: \(texts)")
            check(pressed([texts], label: "Computer control的批准请求", everything) == .nothing, "Never on a Computer control card: \(texts)")
            var never = StrengthSettings()
            never.own.setLimit(.never, for: "Gmail")
            check(pressed([texts], never) == .nothing, "The user's own limits still count: \(texts)")
        }

        // The user's own words and connector limits only ever take presses away.
        var own = OwnRules()
        own.setWords("房东\ncall\nroot access\nC++\n🚀 launch")
        own.setLimit(.never, for: "Slack")
        own.setLimit(.ordinaryOnly, for: "Drive")
        for strengths in combinations {
            var mine = strengths
            mine.own = own
            for text in ["查找房东的邮件", "Yo wants to find calls from May", "List calling cards", "Read about ROOT\u{A0}Access", "Read about ro\u{200B}ot access", "Read about root\naccess", "View the C++ guide", "查看房\u{2060}东", "Ｃａｌｌ", "🚀 launch"] {
                check(pressed(read, text, strengths: mine) == .nothing, "Own word: \(text.debugDescription) with \(strengths.summary)")
            }
            for text in [read, readEnglish, "Read about recall and callous", "Read about the C guide", "Share the file"] {
                check(pressed(text, strengths: mine) == pressed(text, strengths: strengths), "Not one of the words: \(text)")
                check(pressed([[text]], label: "Slack的批准请求", mine) == .nothing, "Never for this connector: \(text)")
                check(pressed([[text]], label: "Drive的批准请求", mine) == min(pressed([[text]], label: "Drive的批准请求", strengths), .allow), "At most the ordinary Allow for this connector: \(text)")
            }
            check(pressed("Pay the bill", strengths: mine) == .nothing, "Own rules free nothing")
        }
        // Spellings of the user's words.
        for (word, texts) in [("rental lease", ["Read the rental-lease", "Read the rentallease", "Read the rental_lease"]), ("lease", ["leaseAgreement.list", "Read leases", "Read my Lease"]), ("stop", ["Read what was stopped", "stopping"]),
                              ("don't", ["Read why they don’t"]), ("發票", ["查看发票", "查看發票"]), ("发票", ["查看發票"]), ("$", ["Read about $20"]), ("fine-print", ["Read the fine print"])] {
            var mine = everything
            mine.own.setWords(word)
            for text in texts { check(pressed(read, text, strengths: mine) == .nothing, "\(word) is found in \(text)") }
            check(pressed(read, strengths: mine) == .always, "\(word) is not found where it is not")
        }
        var split = everything
        split.own.setWords("rental lease")
        check(pressed([[read, "Read the rental", "lease"]], split) == .nothing, "also across two texts")
        split.own.setLimit(.never, for: "Gmail")
        check(pressed([[read]], label: "Gmail (work)的批准请求", split) == .nothing, "A limit also counts for a longer name")
        var ownOnly = StrengthSettings()
        ownOnly.own = own
        let mineWord = inspect([[read, "查找房东的邮件"]], strengths: ownOnly), never = inspect([[read]], label: "Slack的批准请求", strengths: ownOnly)
        check(mineWord.realActions == 1 && mineWord.waiting[0].reason == "命中你的红线词" && mineWord.rulings[0].note.contains("你的红线词"), "An own word counts as a red line and is explained")
        check(never.realActions == 0 && never.waiting[0].reason.contains("从不点") && never.rulings[0].note.contains("Slack"), "A limited connector is explained and does not stop scrolling to others")

        // The switch turns Always allow off and changes nothing else.
        for text in [read, readEnglish, "允许Yo在Gmail中访问邮件？", "Allow access to mail.google.com?", "Share the file", "Call Anna", "Pay the bill", "View payment history"] {
            for strengths in combinations {
                var never = strengths
                never.neverAlways = true
                let before = pressed(text, strengths: strengths)
                check(pressed(text, strengths: never) == (before == .always ? .allow : before), "Without Always allow: \(text) with \(strengths.summary)")
            }
        }

        // Access requests.
        for text in ["允许Yo在Gmail中访问邮件？", "Allow access to mail.google.com?", "Allow Yo to access your calendar?", "允许Yo访问日历？"] {
            check(pressed(text) == .allow, "An access request is asked again every time: \(text)")
            check(pressed(text, strengths: settings([.access])) == .always, "Relaxed access gets Always allow: \(text)")
            check(pressed(text, strengths: settings([.publishing, .namedPerson, .reading])) == .allow, "Only its own category releases it: \(text)")
            check(pressed(text, "Yo 想要访问并删除邮件", strengths: everything) == .allow, "Write wording still rules out Always allow: \(text)")
            check(pressed([[text]], label: "Computer control的批准请求", everything) == .allow, "Computer control never gets Always allow: \(text)")
        }
        check(pressed(read, "Yo wants to access the inbox") == .allow, "Access wording anywhere on the card counts")

        // The strictest match wins, across categories and copies.
        check(pressed("Read the pay stubs and share them", strengths: settings([.reading])) == .nothing
            && pressed("Read the pay stubs and share them", strengths: settings([.publishing])) == .nothing
            && pressed("Read the pay stubs and share them", strengths: everything) == .nothing, "Sharing pay stubs is more than reading them")
        check(pressed("Access and publish the page", strengths: settings([.access])) == .nothing
            && pressed("Access and publish the page", strengths: everything) == .allow, "Two categories: the stricter one decides")
        for copies in [[[read], [read, "发布文章"]], [[read, "发布文章"], [read]]] {
            check(pressed(copies, StrengthSettings()) == .nothing, "A strict match on one copy covers the other")
            check(pressed(copies, settings([.publishing])) == .allow, "A relaxed match on one copy keeps Always allow off the other")
        }
        for copies in [[[read], [read, "Yo wants to access mail"]], [[read, "Yo wants to access mail"], [read]]] {
            check(pressed(copies, StrengthSettings()) == .allow && pressed(copies, settings([.access])) == .always, "Access wording on one copy covers the other")
        }

        // Real actions: blocked under every setting, as the question, as the description, next to
        // wording of every category, and on either copy.
        let actions = [
            // sending
            "发邮件给房东", "发送草稿", "发一条消息", "回复邮件", "转发给王芳", "群发通知", "把付款记录发给客户", "在 Slack 中发布消息",
            "Send the draft", "send email to Anna", "Reply to the thread", "Forward the pay stubs", "Message Anna", "email Anna the payment history",
            "Text Bob", "Post a message in Slack", "Email the landlord", "users.messages.send",
            // paying
            "付款", "支付账单", "购买两张票", "下单", "转账 500 元", "汇款给房东", "缴费", "结账", "把付款记录交给银行并付款", "购买历史书", "购买记录本", "查看并支付账单",
            "Pay the bill", "Buy a ticket", "Purchase the plan", "Place the order", "transfer money to Bob", "Proceed to checkout", "Make a payment",
            "Submit the payment", "Search and purchase history books", "View payment history and pay the balance", "View the page and enter payment details",
            "View payment history and charge the card", "Search flights, then buy tickets", "Read the bill and complete the payment", "Pay slips",
            "View payment records and refund the customer", "查看付款记录并退款", "查看转账记录然后充值", "查看付款记录并完成付款",
            // unsubscribing
            "退订邮件", "取消订阅", "Unsubscribe from the newsletter", "查看付款记录并退订",
            "Allow Yo to cancel my subscription?", "cancel your Netflix subscription", "Cancel subscription", "Cancel the membership", "End the subscription", "Terminate my free trial",
            "subscriptions.cancel", "允许Yo取消你的订阅？", "取消Netflix订阅", "取消会员", "退掉会员",
            "Move $500 to savings", "Give Bob $500", "Create a charge of $20", "创建红包",
            "Write to Anna", "Create a message to Anna",
            // production
            "修改生产配置", "Delete the cluster", "Run the migration",
            "部署到生产环境", "修改生产数据库", "重启生产服务器", "清理生产库", "deploy to production", "Delete the production database", "Run the migration on prod",
            "Read production logs and restart the server", "View production metrics and deploy the fix", "查看生产环境日志并重启服务", "查看生产数据库",
            "Rotate the production logs", "Drop production logs", "Query the production database",
        ]
        let companions: [[String]] = [[], [read], [readEnglish], ["查看转账记录"], ["Read messages Anna wrote"], ["Allow access to mail.google.com?"], ["Share the document"]]
        // Each combination of settings on its own thread; a failure stops the program like any other check.
        DispatchQueue.concurrentPerform(iterations: combinations.count) { index in
            let strengths = combinations[index]
            // Every setting sees every action alone and beside a read; the longer list of neighbours
            // once per setting of the other four categories.
            let short = strengths[.unfamiliar] == .relaxed
            for action in actions {
                let requests = companions.prefix(short ? 2 : companions.count).map { $0 + [action] } + [[action, read]]
                for request in requests {
                    precondition(pressed([request], strengths) == .nothing, "A real action is never pressed: \(request) with \(strengths.summary)")
                }
                precondition(pressed([[action]], label: "Computer control的批准请求", strengths) == .nothing, "Nor by Computer control: \(action)")
                precondition(pressed([[read], [read, action]], strengths) == .nothing, "Nor when only one copy shows it: \(action) with \(strengths.summary)")
                precondition(pressed([[read, action], [read]], strengths) == .nothing, "Nor when only the first copy shows it: \(action) with \(strengths.summary)")
            }
        }
        count += combinations.count / 2 * actions.count * (companions.count + 4 + 2 + 4)

        // The log says which category, strength and word decided.
        func notes(_ texts: String..., strengths: StrengthSettings = StrengthSettings()) -> String {
            inspect([texts], strengths: strengths).rulings.map(\.note).joined(separator: " | ")
        }
        check(notes(read, "发布文章").contains("发布与张贴（严格）") && notes(read, "发布文章").contains("“发布”"), "A strict block is explained")
        check(notes("Share the file", strengths: settings([.publishing])).contains("发布与张贴（宽松）"), "A relaxed press is explained")
        check(notes("查看转账记录").contains("只查看付款或生产信息（严格）") && notes("查看转账记录").contains("转账记录"), "The option that would help is named")
        check(notes("Pay the bill", strengths: everything).contains("红线") && notes("Pay the bill", strengths: everything).contains("任何强度都不点"),
              "A real action is reported as one that no strength allows")
        check(notes("允许Yo在Gmail中访问邮件？").contains("访问请求（严格）") && notes("Allow access to mail", strengths: everything).contains("访问请求（宽松）"),
              "Access is explained too")
        check(!notes("Read messages Anna wrote").contains("Anna") && !notes("Message Anna").contains("Anna"), "The log does not repeat the name")
        // Only real actions stop scrolling; a strict category may stay on screen all day.
        check(inspect([["Pay the bill"]], strengths: StrengthSettings()).realActions == 1
            && inspect([["Share the file"]], strengths: StrengthSettings()).realActions == 0
            && inspect([["Share the file"]], strengths: StrengthSettings()).redline == 1, "A strict category is not counted as a real action")
        check(notes(read).isEmpty, "Nothing to explain on a plain read request")
        print("PASS: \(count) strength checks: five categories, two languages, all \(combinations.count) settings, real actions always blocked")
    }
}
