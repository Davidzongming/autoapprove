import CryptoKit
import Foundation

@main
struct MuseCardsChecks {
    static func main() {
        var count = 0
        func check(_ allowed: @autoclosure () -> Bool, _ description: String) {
            precondition(allowed(), description)
            count += 1
        }

        // Most checks here are about something else than unfamiliar wording, which waits by default.
        var ordinary = StrengthSettings()
        ordinary[.unfamiliar] = .relaxed
        var relaxedAccess = ordinary
        relaxedAccess[.access] = .relaxed
        var nodes: [MuseCardNode] = []
        @discardableResult
        func add(_ parent: Int?, _ role: String, _ label: String = "", expanded: Bool? = nil, hasPopup: Bool = false) -> Int {
            nodes.append(MuseCardNode(parent: parent, role: role, labels: label.isEmpty ? [] : [label], expanded: expanded,
                                      hasPopup: hasPopup))
            return nodes.count - 1
        }
        let window = add(nil, "AXWindow")
        let web = add(window, "AXWebArea", "Hatch")
        let transcript = add(web, "AXGroup", "聊天消息")
        add(transcript, "AXStaticText", "这条历史消息讨论 production、付款和发消息")
        add(transcript, "AXButton", "允许")
        let pane = add(web, "AXGroup", "需要审核")
        let explanation = "Your assistant wants to operate your computer."
        let first = add(pane, "AXGroup", "Computer control的批准请求")
        add(first, "AXStaticText", explanation)
        add(first, "AXButton", "查看详情")
        let footer = add(first, "AXGroup")
        let firstAllow = add(footer, "AXButton", "此任务内允许")
        add(footer, "AXButton", "拒绝")
        let second = add(transcript, "AXGroup", "Approval request for Computer control")
        add(second, "AXStaticText", "Read the name of the active application")
        let secondAllow = add(second, "AXButton", "Allow")
        add(second, "AXButton", "Deny")
        let blocked = add(pane, "AXGroup", "Approval request for Computer control")
        add(blocked, "AXStaticText", "Send message to a recipient")
        add(blocked, "AXButton", "Allow for this task")
        add(blocked, "AXButton", "Deny")
        let history = add(web, "AXGroup", "批准记录")
        let historyRequest = add(history, "AXGroup", "Computer control的批准请求")
        add(historyRequest, "AXStaticText", explanation)
        add(historyRequest, "AXButton", "此任务内允许")
        add(historyRequest, "AXButton", "拒绝")

        let result = MuseApprovalPolicy.inspect(nodes, webArea: web, strengths: ordinary)
        check(result.cards.count == 2, "Two independent approvals in one window must both become candidates")
        check(result.cards.map(\.allow) == [firstAllow, secondAllow], "Only the two own-container action buttons are selected")
        check(result.redline == 1, "Hard block applies to the full content of the individual card")
        check(result.cards[0].fingerprint != result.cards[1].fingerprint, "Independent cards have independent budgets")
        check(!ApprovalRules().hasContext([explanation]), "The captured wording is outside the old context list")
        check(!RuntimeApprovalPolicy.permits(nodes.flatMap(\.labels)), "Ordinary transcript redline words used to block the whole window")
        check(result.cards[0].summary.contains(explanation), "Audit summary retains the actual request description")

        let original = nodes
        let unchanged = result.cards[0].fingerprint
        add(transcript, "AXStaticText", "new chat text outside the card")
        check(MuseApprovalPolicy.inspect(nodes, webArea: web, strengths: ordinary).cards.first?.fingerprint == unchanged, "Other transcript changes do not reset card stability")
        nodes = original
        add(first, "AXStaticText", "Different request scope")
        check(MuseApprovalPolicy.inspect(nodes, webArea: web, strengths: ordinary).cards.first?.fingerprint != unchanged, "Card content replacement forces a new stable pair")
        nodes = original
        add(footer, "AXButton", "Allow for this task")
        let ambiguous = MuseApprovalPolicy.inspect(nodes, webArea: web, strengths: ordinary)
        check(ambiguous.cards.map(\.allow) == [secondAllow] && ambiguous.incomplete == 1,
              "Ambiguity inside one card does not suppress the independent normal card")

        nodes = []
        let shell = add(nil, "AXWindow")
        let page = add(shell, "AXWebArea", "Hatch")
        let a = add(page, "AXGroup", "Approval request for Computer control")
        add(a, "AXStaticText", "Your assistant wants to control your computer")
        let b = add(page, "AXGroup", "Approval request for Computer control")
        add(b, "AXButton", "Allow for this task")
        add(b, "AXButton", "Deny")
        check(MuseApprovalPolicy.inspect(nodes, webArea: page, strengths: ordinary).cards.isEmpty, "A's description never pairs with B's buttons")
        let directAlways = add(a, "AXButton", "Always Allow")
        add(a, "AXButton", "Deny")
        let alwaysOnly = MuseApprovalPolicy.inspect(nodes, webArea: page, strengths: ordinary)
        check(alwaysOnly.cards.count == 1 && alwaysOnly.cards[0].always == directAlways && alwaysOnly.cards[0].allow == nil
            && alwaysOnly.cards[0].container == a, "A card with Always Allow + Deny is valid and records its Always button")

        // Always Allow recognition, ambiguity and red-line precedence.
        check(result.cards.allSatisfy { $0.always == nil && $0.opener == nil }, "Ordinary cards carry no Always button or opener")
        check(result.cards[0].fingerprint == "d3cae13b20b4086cce5adcf3bca0dc8017b1988ab24d4ac5f064f3ea2d9223cd" && result.cards[1].fingerprint == "75c472ce7ff3ca95398f5db7fbf422735a85ed28e988c2d544ecae240e5fc1be",
              "Cards without Always/opener keep their 0.7.1 fingerprints")
        func card(_ question: String? = nil, _ build: (Int) -> Void) -> MuseApprovalPolicy.Result {
            nodes = []
            let w = add(nil, "AXWindow")
            let p = add(w, "AXWebArea", "Hatch")
            let c = add(p, "AXGroup", "Approval request for Computer control")
            add(c, "AXStaticText", question ?? explanation)
            build(c)
            return MuseApprovalPolicy.inspect(nodes, webArea: p, strengths: ordinary)
        }
        let plain = card { c in add(c, "AXButton", "Allow for this task"); add(c, "AXButton", "Deny") }
        for label in ["Always allow", "Always Allow", "始终允许", " always  ALLOW "] {
            let both = card { c in
                add(c, "AXButton", "Allow for this task"); add(c, "AXButton", label); add(c, "AXButton", "Deny")
            }
            check(both.cards.count == 1 && both.cards[0].always != nil && both.cards[0].allow != nil
                && nodes[both.cards[0].always!].labels == [label], "Always + Allow + Deny records both buttons: \(label)")
            check(both.cards[0].fingerprint == plain.cards[0].fingerprint,
                  "An extra Always button does not change the card fingerprint: \(label)")
        }
        for label in ["Always allow for all apps", "Always", "Allow always and everywhere", "始终允许所有应用", "Not always allow"] {
            let broader = card { c in
                add(c, "AXButton", "Allow for this task"); add(c, "AXButton", label); add(c, "AXButton", "Deny")
            }
            check(broader.cards.count == 1 && broader.cards[0].always == nil, "Broader label is not Always Allow: \(label)")
            let alone = card { c in add(c, "AXButton", label); add(c, "AXButton", "Deny") }
            check(alone.cards.isEmpty && alone.incomplete == 1, "Broader label alone never makes a card: \(label)")
        }
        let twoAlways = card { c in
            add(c, "AXButton", "Allow for this task"); add(c, "AXButton", "Always allow")
            add(c, "AXButton", "始终允许"); add(c, "AXButton", "Deny")
        }
        check(twoAlways.cards.isEmpty && twoAlways.incomplete == 1, "Two Always buttons in one card are ambiguous")
        let noDeny = card { c in add(c, "AXButton", "Always allow") }
        check(noDeny.cards.isEmpty && noDeny.incomplete == 1, "Always Allow without Deny is not a card")
        let linkOnly = card { c in add(c, "AXLink", "Always allow"); add(c, "AXButton", "Deny") }
        check(linkOnly.cards.isEmpty, "Only an AXButton can be the direct Always button")
        for text in ["payment", "send message", "production approval", "付款", "发消息", "生产批准"] {
            let red = card { c in
                add(c, "AXStaticText", text); add(c, "AXButton", "Always allow"); add(c, "AXButton", "Deny")
            }
            check(red.cards.isEmpty && red.redline == 1 && red.incomplete == 0,
                  "Red line blocks a card that has an Always button: \(text)")
        }
        let redMenu = card { c in
            add(c, "AXButton", "Allow for this task"); add(c, "AXButton", "Deny")
            let m = add(c, "AXMenu"); let item = add(m, "AXMenuItem", "Always allow"); add(item, "AXStaticText", "send message")
        }
        check(redMenu.cards.isEmpty && redMenu.redline == 1, "Red line still reads text inside an open menu")

        // Dropdown opener detection and fingerprint stability while a menu is open.
        for role in ["AXPopUpButton", "AXMenuButton"] {
            let withOpener = card { c in
                add(c, "AXButton", "Allow for this task"); add(c, role, "More options"); add(c, "AXButton", "Deny")
            }
            check(withOpener.cards.count == 1 && withOpener.cards[0].opener.map { nodes[$0].role } == role
                && withOpener.cards[0].always == nil, "Opener by role: \(role)")
            check(withOpener.cards[0].fingerprint == plain.cards[0].fingerprint, "An opener does not change the fingerprint: \(role)")
        }
        let collapsedCard = card { c in
            add(c, "AXButton", "Allow for this task")
            let o = add(c, "AXButton", "More options", expanded: false, hasPopup: true); add(o, "AXStaticText", "▾")
            add(c, "AXButton", "Deny")
        }
        check(collapsedCard.cards.first?.opener != nil && nodes[collapsedCard.cards[0].opener!].labels == ["More options"],
              "An element whose AXHasPopup is set is an opener")
        let expandedOnly = card { c in
            add(c, "AXButton", "Allow for this task", expanded: false)
            let o = add(c, "AXButton", "More options", expanded: false); add(o, "AXStaticText", "extra wording")
            add(c, "AXButton", "Deny", expanded: false)
        }
        check(expandedOnly.cards.count == 1 && expandedOnly.cards[0].opener == nil,
              "AXExpanded alone never makes a button an opener")
        let sameWithoutExpanded = card { c in
            add(c, "AXButton", "Allow for this task")
            let o = add(c, "AXButton", "More options"); add(o, "AXStaticText", "extra wording")
            add(c, "AXButton", "Deny")
        }
        check(expandedOnly.cards[0].fingerprint == sameWithoutExpanded.cards[0].fingerprint
            && expandedOnly.cards[0].fingerprint != plain.cards[0].fingerprint,
              "Text inside an ordinary button stays in the fingerprint whatever AXExpanded reports")

        // On the real machine every WebKit node reports AXExpanded=false and AXHasPopup=0.
        func webKitLike(_ source: [MuseCardNode]) -> [MuseCardNode] {
            source.map { MuseCardNode(parent: $0.parent, role: $0.role, labels: $0.labels, expanded: false, hasPopup: false) }
        }
        let live = MuseApprovalPolicy.inspect(webKitLike(original), webArea: web, strengths: ordinary)
        check(live.cards.map(\.fingerprint) == result.cards.map(\.fingerprint) && live.cards.map(\.allow) == result.cards.map(\.allow)
            && live.redline == result.redline && live.incomplete == result.incomplete,
              "A tree where every node reports expanded=false gives the 0.7.1 cards and fingerprints")
        check(live.cards.allSatisfy { $0.opener == nil && $0.always == nil }, "Such a tree has no opener and no Always button")
        // The 0.7.1 fingerprint algorithm, restated: SHA-256 of the sorted unique
        // normalized request label, body text, Allow label and Deny label.
        func legacyFingerprint(_ semantic: [String]) -> String {
            let canonical = Array(Set(semantic.map(ApprovalRules.normalize))).sorted()
            return SHA256.hash(data: try! JSONEncoder().encode(canonical)).map { String(format: "%02x", $0) }.joined()
        }
        let legacyPlain = legacyFingerprint(["Approval request for Computer control", explanation, "Allow for this task", "Deny"])
        check(plain.cards[0].fingerprint == legacyPlain, "Plain Allow + Deny card matches the 0.7.1 fingerprint algorithm")
        let plainLive = card { c in
            add(c, "AXButton", "Allow for this task", expanded: false); add(c, "AXButton", "Deny", expanded: false)
        }
        check(MuseApprovalPolicy.inspect(webKitLike(nodes), webArea: 1, strengths: ordinary).cards.first?.fingerprint == legacyPlain
            && plainLive.cards[0].fingerprint == legacyPlain && plainLive.cards[0].opener == nil,
              "The same card with expanded=false on every node still matches the 0.7.1 algorithm")
        for (value, expected) in [(true as Any?, true), (false, false), (1, true), (0, false), ("menu", true), ("listbox", true),
                                  ("", false), ("false", false), (nil, false), (NSNull(), false)] {
            check(MuseApprovalPolicy.truthyPopup(value) == expected, "AXHasPopup value \(String(describing: value)) truthy=\(expected)")
        }
        let openCard = card { c in
            add(c, "AXButton", "Allow for this task")
            let o = add(c, "AXButton", "More options", expanded: true, hasPopup: true); add(o, "AXStaticText", "▴")
            add(c, "AXButton", "Deny")
            let m = add(c, "AXMenu")
            let i1 = add(m, "AXMenuItem", "Always allow"); add(i1, "AXStaticText", "Always allow")
            let i2 = add(m, "AXMenuItem", "Allow once"); add(i2, "AXStaticText", "Allow once")
        }
        check(openCard.cards.count == 1 && openCard.cards[0].fingerprint == collapsedCard.cards[0].fingerprint
            && openCard.cards[0].fingerprint == plain.cards[0].fingerprint, "Opening the menu keeps the fingerprint stable")
        check(openCard.cards[0].always == nil, "A menu item is not a direct Always button")
        let twoOpeners = card { c in
            add(c, "AXButton", "Allow for this task"); add(c, "AXPopUpButton", "A"); add(c, "AXMenuButton", "B")
            add(c, "AXButton", "Deny")
        }
        check(twoOpeners.cards.count == 1 && twoOpeners.cards[0].opener == nil, "More than one opener records none")
        let disclosure = card { c in
            add(c, "AXButton", "See details", expanded: false); add(c, "AXButton", "Allow for this task"); add(c, "AXButton", "Deny")
        }
        check(disclosure.cards.count == 1 && disclosure.cards[0].opener == nil
            && disclosure.cards[0].fingerprint == plain.cards[0].fingerprint, "A details disclosure is not a dropdown opener")
        let plainButton = card { c in add(c, "AXButton", "Allow for this task"); add(c, "AXButton", "Deny"); add(c, "AXButton", "Help") }
        check(plainButton.cards[0].opener == nil, "A button without AXHasPopup is not an opener")
        let popupGroup = card { c in
            add(c, "AXButton", "Allow for this task"); add(c, "AXGroup", "Options", hasPopup: true); add(c, "AXButton", "Deny")
        }
        check(popupGroup.cards[0].opener.map { nodes[$0].role } == "AXGroup", "AXHasPopup marks an opener whatever its role")

        // Fixtures copied from live accessibility dumps taken on 2026-12-13 (device name replaced).
        let isolate = "\u{2068}", pop = "\u{2069}"
        func gmailCard(question: String, description: String?, expandedDetails: Bool = false, service: String = "Gmail",
                       details: [(String, String)] = [("主机", "gmail"), ("方法", "users.messages.list"),
                                                      ("路径", "/users.messages.list"),
                                                      ("政策", "connector.gmail.users.messages.list"),
                                                      ("Action", "Summarize emails"), ("Search", "in:inbox"),
                                                      ("Maximum emails", "1")]) -> (MuseApprovalPolicy.Result, Int) {
            nodes = []
            let w = add(nil, "AXWindow", "Muse", expanded: nil)
            let scroll = add(w, "AXScrollArea", expanded: false)
            let page = add(scroll, "AXWebArea", "Hatch", expanded: false)
            let shell = add(page, "AXGroup", expanded: false)
            let c = add(shell, "AXGroup", "\(service)的批准请求", expanded: false)
            add(c, "AXStaticText", question, expanded: false)
            add(c, "AXButton", (description ?? "") + (expandedDetails ? " 隐藏详情" : " 查看详情"), expanded: expandedDetails)
            if expandedDetails {
                let list = add(c, "AXList", expanded: false)
                for (term, value) in details {
                    let t = add(list, "AXGroup", expanded: false); add(t, "AXStaticText", term, expanded: false)
                    let d = add(list, "AXGroup", expanded: false); add(d, "AXStaticText", value, expanded: false)
                }
            }
            for label in ["此任务内允许", "始终允许", "拒绝"] {
                let g = add(c, "AXGroup", expanded: false); add(g, "AXButton", label, expanded: false)
            }
            return (MuseApprovalPolicy.inspect(nodes, webArea: page, strengths: ordinary), page)
        }
        func planned(_ card: MuseCard) -> MuseAlwaysPlanner.Decision {
            MuseAlwaysPlanner.decide(hasAlways: card.always != nil, alwaysIssue: nil, hasAllow: card.allow != nil,
                                     hasOpener: card.opener != nil, downgraded: false, alwaysBlock: card.alwaysBlock)
        }
        let readQuestion = "允许Yo在\(isolate)Gmail\(pop)中\(isolate)搜索邮件\(pop)？"
        let readDescription = "Yo 想要查看 Gmail 收件箱中最新一封邮件的标题。. 此任务来自旁聊“\(isolate)查看 Gmail 最新邮件标题\(pop)”。"
        let (gmailCollapsed, gmailPage) = gmailCard(question: readQuestion, description: readDescription)
        check(gmailCollapsed.cards.count == 1 && gmailCollapsed.redline == 0 && gmailCollapsed.incomplete == 0,
              "Live Gmail search card (collapsed) is one complete card and not red-lined")
        check(gmailCollapsed.cards[0].always.map { nodes[$0].labels } == ["始终允许"]
            && gmailCollapsed.cards[0].allow.map { nodes[$0].labels } == ["此任务内允许"]
            && gmailCollapsed.cards[0].opener == nil && gmailCollapsed.cards[0].alwaysBlock == nil,
              "Live Gmail search card exposes a direct 始终允许 button, no opener, and is Always-eligible")
        check(planned(gmailCollapsed.cards[0]) == .always, "Live Gmail search card on the main chat plans Always Allow")
        check(nodes[gmailPage].role == "AXWebArea" && MuseApprovalPolicy.isMainChat(URL(string: "https://muse.ai/")!)
            && !MuseApprovalPolicy.isMainChat(URL(string: "https://muse.ai/thread/00000000-0000-4000-8000-000000000000")!),
              "The same card under a /thread/ page is outside the main-chat scope and is never inspected")
        let (gmailExpanded, _) = gmailCard(question: readQuestion, description: readDescription, expandedDetails: true)
        check(gmailExpanded.cards.count == 1 && gmailExpanded.redline == 0 && planned(gmailExpanded.cards[0]) == .always
            && gmailExpanded.cards[0].fingerprint != gmailCollapsed.cards[0].fingerprint,
              "Live Gmail search card with details expanded still plans Always Allow, as new content")
        for expandedDetails in [false, true] {
            let (logged, _) = gmailCard(question: readQuestion, description: readDescription, expandedDetails: expandedDetails)
            let summary = logged.cards[0].summary
            check(summary.contains("收件箱中最新一封邮件的标题") && summary.contains("搜索邮件") && !summary.contains("详情")
                && !summary.contains("始终允许") && summary.count <= 240,
                  "The logged summary carries the task description, without button wording")
        }
        // Write-type variants: red-lined or ordinary Allow, never Always.
        for (question, redlined) in [("允许Yo在Gmail中发邮件？", true), ("允许Yo在Gmail中退订邮件？", true),
                                     ("允许Yo在\(isolate)Gmail\(pop)中\(isolate)发邮件\(pop)？", true),
                                     ("Allow Yo to send email in Gmail?", true), ("Allow Yo to unsubscribe in Gmail?", true),
                                     ("Allow Yo to send an email with Gmail?", true),
                                     ("允许Yo在Gmail中邮件草稿？", false), ("允许Yo在Gmail中管理标签？", false),
                                     ("允许Yo在Gmail中将邮件标记为已读或未读？", false), ("允许Yo在Gmail中删除邮件？", false),
                                     ("Allow Yo to create drafts in Gmail?", false), ("Allow Yo to delete emails in Gmail?", false),
                                     ("Allow Yo to modify labels in Gmail?", false), ("允许Yo在Gmail中后台同步？", false)] {
            let (variant, _) = gmailCard(question: question, description: "Yo 想要处理 Gmail。")
            if redlined {
                check(variant.cards.isEmpty && variant.redline == 1, "Red line blocks the whole card: \(question)")
            } else {
                check(variant.cards.count == 1 && variant.cards[0].always != nil && variant.cards[0].alwaysBlock != nil,
                      "Write-type or unclassified card is not Always-eligible: \(question)")
                if case .task(let note?) = planned(variant.cards[0]) {
                    check(note.contains("不点始终允许"), "It falls back to ordinary Allow with a logged reason: \(question)")
                } else { check(false, "It falls back to ordinary Allow with a logged reason: \(question)") }
            }
        }
        let (readQuestionWriteTask, _) = gmailCard(question: readQuestion, description: "Yo 想要查看最新邮件然后回复对方。")
        check(readQuestionWriteTask.cards.isEmpty && readQuestionWriteTask.redline == 1,
              "A reply in the task description red-lines the card even when the question is read-type")
        let (readQuestionEditTask, _) = gmailCard(question: readQuestion, description: "Yo 想要查看最新邮件然后修改标签。")
        check(readQuestionEditTask.cards[0].alwaysBlock != nil && planned(readQuestionEditTask.cards[0]) != .always,
              "A write verb in the task description blocks Always even when the question is read-type")
        // Sending is a hard red line however the card words it (incident of 2026-12-21:
        // a drafted mail was sent after an ordinary Allow press).
        for question in ["允许Yo在Gmail中发送草稿？", "允许Yo在Gmail中发送电子邮件？", "允许Yo在\(isolate)Gmail\(pop)中\(isolate)发送\(pop)？",
                         "允许Yo在Gmail中回复邮件？", "允许Yo在Gmail中转发邮件？", "允许Yo把草稿发给房东？", "允许Yo在Gmail中寄出这封信？",
                         "Allow Yo to send the draft in Gmail?", "Allow Yo to send this email?", "Allow Yo to send drafts with Gmail?",
                         "Allow Yo to reply to the thread in Gmail?", "Allow Yo to forward the message?", "Sending 3 emails",
                         "Allow Yo to respond to the landlord?"] {
            let (variant, _) = gmailCard(question: question, description: "Yo 想要处理 Gmail。")
            check(variant.cards.isEmpty && variant.redline == 1 && !RuntimeApprovalPolicy.permits([question]),
                  "Any send wording red-lines the whole card: \(question)")
        }
        for (description, details) in [("Yo 想要把写好的草稿发送给房东。", [(String, String)]()),
                                       ("Yo 想要处理 Gmail。", [("方法", "users.drafts.send")]),
                                       ("Yo 想要处理 Gmail。", [("方法", "users.messages.send")]),
                                       ("Yo wants to finish the draft and send it.", [])] {
            let (variant, _) = gmailCard(question: "允许Yo在Gmail中邮件草稿？", description: description,
                                         expandedDetails: !details.isEmpty, details: details)
            check(variant.cards.isEmpty && variant.redline == 1,
                  "A draft card that mentions sending in its description or API method is red-lined: \(description) \(details)")
        }
        let (plainDraft, _) = gmailCard(question: "允许Yo在Gmail中邮件草稿？", description: "Yo 想要为房东起草一封邮件。",
                                        expandedDetails: true, details: [("方法", "users.drafts.create")])
        check(plainDraft.cards.count == 1 && plainDraft.redline == 0 && planned(plainDraft.cards[0]) != .always,
              "A draft card with no send wording still gets the ordinary Allow, never Always")
        for text in ["获取发件人、主题和日期信息", "Read the sender and the subject", "Look up the billing address",
                     "users.messages.list Summarize emails in:inbox", "Yo wants to control your computer"] {
            check(RuntimeApprovalPolicy.permits([text]) && RuntimeApprovalPolicy.sendTerm([text]) == nil,
                  "Not send wording: \(text)")
        }
        let (writeQuestionReadTask, _) = gmailCard(question: "允许Yo在Gmail中邮件草稿？", description: readDescription)
        check(writeQuestionReadTask.cards[0].alwaysBlock != nil && planned(writeQuestionReadTask.cards[0]) != .always,
              "A read-looking task description cannot make 邮件草稿 eligible")
        let (writeMethod, _) = gmailCard(question: readQuestion, description: readDescription, expandedDetails: true,
                                         details: [("方法", "users.messages.batchModify")])
        check(writeMethod.cards[0].alwaysBlock != nil, "A write API method in the details blocks Always")
        typealias Eligible = MuseAlwaysEligibility
        check(Eligible.block(["允许Yo在Gmail中访问草稿？"]) == nil, "访问草稿 is read-type")
        check(Eligible.block(["允许Yo在Gmail中邮件草稿？"]) != nil, "邮件草稿 has no read verb and is not eligible")
        check(Eligible.block(["允许Yo在Gmail中访问邮件？"]) == nil && Eligible.block(["Allow Yo to search Gmail?"]) == nil
            && Eligible.block(["Allow Yo to look up and read emails?"]) == nil, "Read wording in both languages is eligible")
        check(Eligible.block(["Gmail的批准请求", "查看详情", "此任务内允许", "始终允许", "拒绝"]) != nil,
              "Button wording such as 查看详情 does not count as a read verb")
        check(Eligible.block(["Look up the billing address"]) == nil && Eligible.block(["Read the postal address list"]) == nil
            && Eligible.block(["Read the list and add an address"]) != nil && Eligible.block(["Read it, then post a reply"]) != nil,
              "English matching is by word: address is not add and postal is not post")
        check(Eligible.block(["Allow access to mail.google.com?", "访问这个敏感网站"]) != nil, "A sensitive-site grant is never Always")
        // Computer control never gets the standing grant (David's ruling of 2026-12-23).
        for texts in [["Computer control的批准请求", "Yo wants to control your computer？"], ["Approval request for Computer control", explanation],
                      ["Yo wants to use Computer control"], ["Computer control的批准请求"], ["允许Yo控制你的电脑？"], ["允许Yo操作您的电脑？"],
                      ["Yo wants to take control of your computer"], ["Approval request for Computer control", "View the page and read the list"],
                      ["Computer control的批准请求", "查看并搜索网页"]] {
            check(Eligible.block(texts)?.contains("电脑控制") == true, "Computer control is never Always-eligible: \(texts)")
        }
        check(Eligible.block(["Computer control的批准请求", "Yo wants to control your computer and send a message"])?.contains("写入类") == true,
              "Write wording on a computer-control card is still reported as write-type")
        for (question, label) in [("Yo wants to control your computer", "Always allow"), (explanation, "始终允许"),
                                  ("View the page and read the list", "Always Allow")] {
            let both = card(question) { c in
                add(c, "AXButton", "Allow for this task"); add(c, "AXButton", label); add(c, "AXButton", "Deny")
            }
            check(both.cards.count == 1 && both.redline == 0 && both.cards[0].always != nil, "Computer control card is read in full: \(question)")
            if case .task(let note?) = planned(both.cards[0]) {
                check(note.contains("电脑控制") && note.contains("改点普通允许"), "Computer control plans the ordinary Allow and says why: \(question)")
            } else { check(false, "Computer control plans the ordinary Allow and says why: \(question)") }
            let only = card(question) { c in add(c, "AXButton", label); add(c, "AXButton", "Deny") }
            check(only.cards.count == 1 && only.cards[0].allow == nil, "Always-only computer-control card is recognised: \(question)")
            if case .none(let note) = planned(only.cards[0]) {
                check(note.contains("电脑控制") && note.contains("没有普通允许"), "Always-only computer-control card is not pressed: \(question)")
            } else { check(false, "Always-only computer-control card is not pressed: \(question)") }
        }
        check(Eligible.words(["users.messages.batchModify getProfile"]) == ["users", "messages", "batch", "modify", "get", "profile"],
              "API method names are split on dots and camelCase")
        for text in ["SMTPSend draft", "S\u{AD}end draft", "Se\u{200B}nd draft", "Se\u{2060}nd draft", "Ｓｅｎｄ draft",
                     "\u{2068}Yo\u{2069}Send draft"] {
            check(!RuntimeApprovalPolicy.permits([text]), "A send verb is found however it is encoded: \(text.debugDescription)")
        }
        check(Eligible.words(["HTTPServer IDs PDF"]) == ["httpserver", "ids", "pdf", "", "http", "server", "", "i", "ds"],
              "Words after an acronym are added at the end, the original words stay")
        check(RuntimeApprovalPolicy.permits(["Read the APIResponse of GETList in \u{2068}Gmail\u{2069}"]), "Acronyms alone are no red line")
        for (text, allowed) in [("允许Yo在Gmail中搜索邮件？", true), ("Yo wants to use Computer control？", true),
                                ("允许Yo在Gmail中访问标签和筛选条件？", true), ("允许Yo在Gmail中发邮件？", false),
                                ("退订邮件", false), ("发信息给房东", false), ("Unsubscribe from the newsletter", false),
                                ("send mail to the landlord", false), ("users.messages.list Summarize emails in:inbox", true)] {
            check(RuntimeApprovalPolicy.permits([text]) == allowed, "Red line \(allowed ? "permits" : "blocks"): \(text)")
        }
        // Ordinary wording for sending, unsubscribing, paying and production, beyond fixed phrases.
        for text in ["给房东发一封邮件", "发一条消息给房东", "发个短信给妈妈", "发封邮件确认", "发了3封邮件", "把文件发到群里", "把结果发我",
                     "发文件给房东", "公开发一条动态", "让开发发一封邮件", "寄一封信", "回一封邮件", "回邮件给房东",
                     "取消订阅 3 封新闻邮件", "Unsubscribing from 3 newsletters", "Email the landlord", "message them about the lease",
                     "Pay the electricity bill", "paying rent", "buy two tickets", "Purchasing a ticket", "Place the order", "place an order",
                     "transfer money to Bob", "下单", "转账 500 元", "汇款", "缴费", "结账", "买两张票",
                     "部署到生产服务器", "修改生产数据库", "deploy to prod",
                     "productionDatabase", "PRODUCTIONDB", "preproduction and production", "checkoutSession", "Go to checkout",
                     "公开发给所有人", "让开发发送邮件", "并发送给房东", "把开发信息发给客户"] {
            check(!RuntimeApprovalPolicy.permits([text]), "Red line blocks ordinary wording: \(text)")
            let (variant, _) = gmailCard(question: "允许Yo在Gmail中处理邮件？", description: text)
            check(variant.cards.isEmpty && variant.redline == 1, "The whole card is red-lined: \(text)")
        }
        for text in ["开发一个应用", "研发三个项目", "触发一个事件", "返回一条记录", "找回邮件", "撤回消息", "查看发票", "发现一个问题", "发起人",
                     "Check out the latest calendar events", "Read the reproduction steps", "查看开发信息", "读取研发信息汇总",
                     "查看开发给出的摘要", "提高生产力", "sort in order to compare", "Read the email from the landlord", "Read the text message"] {
            check(RuntimeApprovalPolicy.permits([text]), "Not send, payment or production wording: \(text)")
        }
        // 发 can start the next word: 市场调研|发给客户 is not 研发.
        for text in ["把市场调研发给客户", "把操作指引发给客户", "把索引发给客户", "把指引发信给客户", "把报告分开发给三位客户", "把附件拆开发给大家",
                     "把文件打开发给我", "把调研发出去", "触发信息给客户", "批发信息给客户", "把开发信息给客户", "把调研发到群里", "把指引发到群里",
                     "把调研发一封邮件给客户", "把标签发到群里", "把这批发到群里", "开始发一封邮件", "把附件取出发到群里", "并发个短信给妈妈", "写回信"] {
            check(!RuntimeApprovalPolicy.permits([text]), "Sending is found behind another word: \(text)")
        }
        for text in ["查找从北京出发到上海的航班", "搜索上海出发至东京的机票价格", "查看出发到达时间", "搜索出发往北京的高铁", "搜索始发到上海的列车",
                     "查看并发个数", "查看签发个人证件信息", "查看返回信息"] {
            check(RuntimeApprovalPolicy.permits([text]), "Departures and similar words send nothing: \(text)")
        }
        for text in ["Proceed to check out", "Check out your shopping cart", "Click Check out on Amazon", "Check out now", "Check out",
                     "Check out the cart", "Go to check out the order", "Checking out with PayPal", "Click check out the book", "Search flights, then check out", "Check out the shop's opening hours"] {
            check(!RuntimeApprovalPolicy.permits([text]), "Checking out is paying: \(text)")
        }
        check(!RuntimeApprovalPolicy.permits(["Check out", "The shop opens at nine"]), "A checkout button is not joined with the next label")
        check(RuntimeApprovalPolicy.permits(["Check out what is on this week", "Check out the museum's opening hours"]),
              "Checking out something to look at is not paying")
        // "email" is a noun in these, also when the next label starts with "The".
        for texts in [["Allow Yo to read your email?", "The assistant wants to view the newest one."], ["Read your email", "The newest one"],
                      ["Yo wants to find the latest email. The task comes from a side chat."], ["Search for the email the landlord wrote"],
                      ["Summarize the message the landlord left"], ["Read the text the user selected"], ["Find the last email the landlord wrote"]] {
            check(RuntimeApprovalPolicy.permits(texts), "A message that is read is not sent: \(texts)")
        }
        for texts in [["Yo wants to email the landlord"], ["Read the lease, then email the landlord"], ["Open the lease, email the landlord"],
                      ["Let Yo email the landlord"], ["Draft and text her"], ["Then message them"], ["First email the landlord"], ["Text message the landlord"],
                      ["Let her email the landlord"], ["By emailing the landlord"], ["Allow Yo to email", "the landlord"], ["Read the lease", "Email the landlord"]] {
            check(!RuntimeApprovalPolicy.permits(texts), "Writing to someone is sending: \(texts)")
        }
        for text in ["View\u{200B}delete threads", "Gmail\u{200E}delete threads", "View \u{2068}Gmail\u{2069}delete threads"] {
            check(Eligible.block([text])?.contains("写入类") == true, "An invisible character does not hide the next word: \(text.debugDescription)")
        }
        for text in ["pro\u{2063}duction", "View\u{200B}send draft", "pro\u{2068}duction"] {
            check(!RuntimeApprovalPolicy.permits([text]), "Invisible characters are read both ways: \(text.debugDescription)")
        }
        for text in ["Search Gmail for Best Buy receipts", "查看生产库存"] {
            check(RuntimeApprovalPolicy.permits([text]), "A name is not a payment or production term: \(text)")
        }
        for text in ["Best time to buy tickets", "Buy from Best Buy", "清理生产库", "Best Buy checkout"] {
            check(!RuntimeApprovalPolicy.permits([text]), "The real term next to it still counts: \(text)")
        }
        for text in ["View recreation events", "Search files and remarks"] {
            check(Eligible.block([text]) == nil, "re- is not always a prefix: \(text)")
        }
        for text in ["Read the preproduction logs", "Search the preproduction database", "ReproductionProduction"] {
            check(!RuntimeApprovalPolicy.permits([text]), "Only the word reproduction is exempt: \(text)")
        }
        // Writing to a named person is sending, whatever the settings say.
        for text in ["message Anna", "Message Anna about the lease", "Yo wants to email Anna", "Email Anna Smith the report", "text Bob", "Text \u{2068}Bob\u{2069} back",
                     "Read the lease, then message Anna", "Read the thread and message Anna", "mail John's landlord", "Emailing Anna", "Start messaging Bob",
                     "Yo emails Anna every week", "message 王芳", "Email 王芳 the file", "帮我 email 王芳", "然后 message Anna", "message @anna", "email @anna",
                     "email anna@example.com", "message anna", "Yo wants to email anna about it", "email my boss", "text your mom", "message a friend",
                     "email all customers", "Email each tenant", "Please email ÁNGELA", "email Émile", "Message to Anna", "Email \"Anna\"", "EMAIL ANNA",
                     "Email O'Brien", "Let Yo message Anna", "Summarize it and email Anna", "message McDonald", "Then text Mum", "message\u{200B} Anna"] {
            check(!RuntimeApprovalPolicy.permits([text]), "Writing to a person by name is sending: \(text.debugDescription)")
        }
        check(!RuntimeApprovalPolicy.permits(["Allow Yo to email", "Anna", "Allow", "Deny"]), "A name in its own label is still the recipient")
        for texts in [["Read the email Anna wrote"], ["Search your email for Anna"], ["Email address lookup"], ["Email Settings"], ["Message ID"], ["View Message History"],
                      ["Yo wants to search email messages"], ["Allow Yo to read your email?", "Anna wrote it."], ["允许Yo在Mail中搜索Anna的邮件？"],
                      ["查看 email 列表"], ["Allow access to email accounts"], ["Text to speech"], ["Mailing list archive"], ["Allow Yo to read email", "Allow", "Deny"],
                      ["Email", "Calendar"], ["Messages from Anna"], ["The latest message Anna left"], ["Email summaries for today"], ["Email from Anna"],
                      ["Read text files"], ["Find the text Anna highlighted"], ["Gmail message list"], ["users.messages.list"], ["Unread message count"]] {
            check(RuntimeApprovalPolicy.permits(texts), "No message is written here: \(texts)")
        }
        // The verb is certain after "Allow Yo to", also when a noun such as "summary" follows.
        for text in ["Allow Yo to email summary to Anna?", "Email list to Bob", "Allow Yo to email search results to Anna?", "Email summaries to the team",
                     "Allow Yo to email details to Anna?", "Email files to Anna", "Allow Yo to text 13800138000?", "Allow Yo to email 5 customers?",
                     "Allow Yo to WhatsApp Anna?", "Allow Yo to email\n\u{2068}Anna\u{2069}?", "Allow Yo to\u{200B}email Anna?", "Email Анна", "Message (Anna)",
                     "Message <Anna>", "Message: Anna about it", "Yo wants to text +15551234567", "Yo wants to notify Bob", "Notify the landlord", "Tell him about it",
                     "Allow Yo to contact Anna?", "Allow Yo to access the file to email Anna?", "允许Yo私信王芳？", "允许Yo给王芳发 email？", "允许Yo给王芳写信？", "写一封信给王芳", "通知房东", "告诉客户结果"] {
            check(!RuntimeApprovalPolicy.permits([text]), "This reaches somebody: \(text.debugDescription)")
        }
        check(!RuntimeApprovalPolicy.permits(["Allow Yo to email", "anna"]), "A lower-case name in its own label is still the recipient")
        for text in ["Email group", "Message group", "Email manager", "Text sender", "Email recipients", "Read notes and email group", "Read notes, email sender",
                     "Read notes and message group", "允许Yo给王芳私信？", "允许Yo通知王芳？", "允许Yo给王芳留言？", "允许Yo查看并留言给王芳？", "允许Yo查看文件并通知王芳？", "允许Yo搜索并联系房东？",
                     "Allow Yo to write Anna an email?", "Text 555-1234", "Allow Yo to get this message to Anna?", "Get the file to all users"] {
            check(!RuntimeApprovalPolicy.permits([text]), "This reaches somebody too: \(text)")
        }
        // Trigger: these were only recognised as the first text of a card, and a card starts with its label.
        func inspectStrict(_ texts: [String]) -> Int { CardRuling.judge(texts, question: texts[0], connector: "Gmail", strengths: ordinary).stop == nil ? 0 : 1 }
        for text in ["通知王芳", "告诉李雷我到了", "联系房东", "请通知王芳", "并通知王芳"] {
            check(gmailCard(question: readQuestion, description: text).0.redline == 1 && gmailCard(question: text, description: nil).0.redline == 1, "Also in the middle of a card: \(text)")
        }
        // Ordinary ways to send, pay, unsubscribe or change production, from a list written without looking at the rules.
        for text in ["Drop Anna a line about Friday", "Let 王芳 know", "Post a\nmessage in GitHub", "Find emails, LEAVE THE MAILING\nLIST", "Pay\nThe Bill", "Ｒｅａｃｈ ｏｕｔ\nｔｏ ｔｈｅ ｒｅｃｒｕｉｔｅｒ", "Let Dr. Lee know!", "* 回一下王芳", "**回一下 Anna**", "then 回一下 Anna", "“通知王芳", "- 告诉李雷我到了", "Let the landlord know I'm late", "Shoot an email to the team", "Fire off a quick reply", "Reach out to the recruiter", "Ping the group in Slack",
                     "Answer the customer's question", "Follow up with the vendor", "Write back to Anna", "RSVP yes to the party", "Loop in the legal team", "CC my manager on the thread", "Get back to Bob",
                     "跟房东说一声我晚点到", "回一下王芳", "在群里说一下会议改期", "艾特全体成员", "帮我回他一句谢谢", "给老板请个假", "私聊王芳",
                     "Order a pizza from Domino's", "Reserve a table and leave a deposit", "Settle up with Bob on Splitwise", "Place a bid of $300", "Sell the stock", "Donate to the Red Cross",
                     "Top up my phone with $20", "Start a free trial with my card", "Get me two tickets for Friday", "点一份外卖", "付一下这个月的房租", "把信用卡还了", "充一百话费", "给王芳转两百块", "续订爱奇艺",
                     "交一下水电费", "给小费",
                     "Unfollow the mailing list", "Take me off this list", "Remove me from the subscriber list", "Stop these emails", "Turn off the newsletter", "Disable marketing emails", "Cancel Spotify Premium",
                     "注销会员账号", "不想再收到推送",
                     "Push the release to customers", "Merge to main and deploy", "Scale the API to zero", "Flip the feature flag for everyone", "Apply the Terraform plan", "Drop the users table",
                     "Opt me out of promotions", "不再订阅这份周报", "关闭每日推送", "Put $50 on my card", "Invest 200 dollars in the fund", "Invite Anna to the party", "Create a calendar event and invite Anna", "提醒李雷交报告", "Release the new build", "Roll the deployment back", "清空生产缓存", "把流量切到新版本",
                     "Roll out version 2.3", "Take down the site", "Delete all pods in the cluster", "回滚到上个版本", "切流量到新集群", "删掉线上的表"] {
            check(gmailCard(question: readQuestion, description: text).0.redline == 1, "A real action in ordinary words: \(text)")
        }
        for text in ["Let me know the result", "Order the list by date", "Find a line in the file", "Get the ticket details", "Read the answer", "Search for follow-up emails", "View the top stories", "Drop the column from the view",
                     "Disable the filter", "Remove the label from the list", "Take the first item off the list", "Turn off dark mode", "Cancel the reminder", "View the rollout plan", "Apply the filter", "Delete all drafts",
                     "回到首页", "交通费用报告", "查看外卖记录", "转成 PDF", "查看转换结果", "充电记录", "查看版本历史", "说明文档", "查看群聊", "回顾会议"] {
            check(gmailCard(question: readQuestion, description: text).0.redline == 0, "This only sounds like one: \(text)")
        }
        // Trigger: Muse puts 查看详情 behind the description, which read as a person after "emails".
        for text in ["Find the latest emails", "Yo wants to find unread messages", "Summarize emails", "Search texts"] {
            for detail in [" 查看详情", " See details", " 隐藏详情"] {
                check(RuntimeApprovalPolicy.permits([text + detail]) && inspectStrict([readQuestion, text + detail]) == 0, "The details button is no name: \(text)\(detail)")
            }
        }
        // Found by FuzzChecks: Chinese names after "notify", full-width and wrapped amounts, a line break before the name.
        for text in ["Notify 王芳", "Inform 李雷 about it", "Notify\u{A0}王芳", "Notify\n王芳", "Notify\nAnna", "Yo wants to tell 王芳 about it"] {
            check(!RuntimeApprovalPolicy.permits([text]), "This tells somebody: \(text.debugDescription)")
        }
        for text in ["Ｗｉｒｅ ＄２０ ｔｏ Ｊｏｓé", "Transfer ＄20 to 王芳", "Move \u{2068}$1,500\u{2069} to savings", "Mo\u{200B}ve $20 to savings", "Wire\n$20 to Bob", "Ｇｉｖｅ Ｂｏｂ ＄２０", "Wire\u{A0}500\u{A0}to Bob"] {
            check(!RuntimeApprovalPolicy.permits([text]), "This moves money: \(text.debugDescription)")
        }
        check(RuntimeApprovalPolicy.permits(["Message\nHello there", "Email\nAnna Smith", "Notify 设置", "Move 5 files to Archive"]), "A field with its value sends nothing")
        for text in ["允许Yo开通付费会员？", "Allow Yo to transfer 500 to Bob?", "Allow Yo to subscribe to Pro?", "Allow Yo to get the premium plan?", "允许Yo查看航班并订票？", "允许Yo查看并买入股票？",
                     "Allow Yo to view the invoice and wire 500 to Bob?", "Allow Yo to view the live site and restart it?", "允许Yo查看线上日志并重启？", "Allow Yo to read emails and unsub?"] {
            check(!RuntimeApprovalPolicy.permits([text]), "A payment, unsubscribe or production change: \(text)")
        }
        // Always allow needs one plain read. Anything after "and", a comma or "to" must be known.
        for text in ["Allow Yo to read the thread and ping Anna?", "Allow Yo to find Anna and WhatsApp Anna?", "Allow Yo to look up Anna and message on Slack?",
                     "Allow Yo to read notes and email about dinner to Anna?", "Allow Yo to view plans and upgrade?", "Allow Yo to view logs and restart the server?",
                     "Allow Yo to view pods and terminate them?", "Allow Yo to find newsletters and get off the list?", "Allow Yo to search flights and frobnicate them?",
                     "Allow Yo to search flights, frobnicate them", "Allow Yo to frobnicate the list?", "Allow Yo to get the gold status?", "Allow Yo to view logs?\nRestart the server",
                     "允许Yo查看日志并搞定它？", "允许Yo查看日志，搞定它？", "允许Yo把列出的文件搞定？", "允许Yo查看日志然后重启？", "Allow Yo to list files & nuke them?"] {
            for card in [gmailCard(question: text, description: "x").0, gmailCard(question: readQuestion, description: text).0] {
                check(card.cards.allSatisfy { $0.alwaysBlock != nil }, "More than one plain read never gets Always allow: \(text)")
            }
        }
        for text in ["Allow Yo to search emails and attachments in Gmail?", "Allow Yo to list events from December 1 to 5?", "Yo wants to find emails related to the trip.",
                     "Allow Yo to view files, folders and comments?", "Allow Yo to get your calendar events?", "Yo wants to find and read the latest emails.",
                     "允许Yo搜索并读取邮件？", "允许Yo查看邮件和附件？", "允许Yo从Drive中读取文件？", "允许Yo列出日程、会议和提醒？"] {
            for card in [gmailCard(question: text, description: nil).0, gmailCard(question: readQuestion, description: text).0] {
                check(card.cards.count == 1 && card.cards[0].alwaysBlock == nil, "A plain read keeps Always allow: \(text) \(card.cards.first?.alwaysBlock ?? "blocked")")
            }
        }
        // Trigger: only the wording after "and" was looked at, so an action in a sentence of its own passed.
        for text in ["Call Anna", "Slack Anna the total", "Shoot Anna an email", "Give Bob 500 from savings", "Scale the cluster down", "Take the site offline", "打电话给王芳", "传给王芳",
                     "给王芳打500", "杀掉进程", "扩容集群", "Allow Yo to read the thread. Shoot Anna an email.", "允许Yo缴纳物业费后查看收据？", "允许Yo发钱后查看余额？", "允许Yo杀掉进程后查看日志？",
                     "允许Yo扩容集群后查看状态？", "允许Yo格式化硬盘后查看结果？", "允许Yo查看账单后转500给王芳？", "允许Yo查看账单后还款？", "允许Yo查看线上日志后杀掉进程？", "允许Yo查看文件和呼叫王芳？",
                     "允许Yo查看文件、呼叫王芳？", "允许Yo查看文件同时呼叫王芳？", "允许Yo查看文件来呼叫王芳？", "允许Yo查看文件（呼叫王芳）？", "Allow Yo to read the thread by calling Anna?",
                     "Allow Yo to read the thread (call Anna)?", "Allow Yo to read the thread while calling Anna?", "Allow Yo to read the thread - call Anna?", "Allow Yo to look up Anna and in Slack answer her?",
                     "Allow Yo to look up pods and by 5 scale them?", "Allow Yo to find the garage and open it?", "Allow Yo to get tickets from the list?", "Allow Yo to get the server list down?",
                     "允许Yo获取一张票？", "允许Yo获取Pro套餐？", "Allow Yo to list my couch on eBay?", "Allow Yo to search flights and check in?", "Allow Yo to find Anna and Call Bob?",
                     "Allow Yo to search Gmail and Slack Anna?", "Allow Yo to fetch Anna a taxi?", "允许Yo查找王芳打电话？", String(repeating: "Read the list. ", count: 400)] {
            for card in [gmailCard(question: text, description: "x").0, gmailCard(question: readQuestion, description: text).0] {
                check(card.cards.allSatisfy { $0.alwaysBlock != nil }, "Every sentence must be a plain read: \(text.prefix(80))")
            }
        }
        // Trigger: no joining word at all. After a known object only words that continue it may follow.
        for text in ["允许Yo查看列表下架？", "允许Yo查看文件上架？", "允许Yo查看列表中止？", "允许Yo查看日程上线？", "允许Yo查看页面下线？", "允许Yo查看列表发货？", "允许Yo查看文件打印？", "允许Yo查看日程直播？", "允许Yo查看邮件举报王芳？", "允许Yo查看数据冻结账户？", "Allow Yo to read the page execute it?", "Allow Yo to view the file fax it to Bob?",
                     "Allow Yo to list the events rent a car?", "Allow Yo to read emails ban Anna?"] {
            for card in [gmailCard(question: text, description: nil).0, gmailCard(question: readQuestion, description: text).0] {
                check(card.cards.allSatisfy { $0.alwaysBlock != nil }, "Something stands behind the object: \(text)")
            }
        }
        for text in ["允许Yo查看邮件列表？", "允许Yo查看日程安排？", "允许Yo读取文件内容？", "允许Yo查看文件夹里的文件？", "允许Yo查看文件上的批注？", "允许Yo查看列表下面的内容？", "允许Yo查看日历中的会议？", "允许Yo查看邮件是否已读？", "允许Yo查看联系人信息？", "允许Yo查看页面标题？",
                     "允许Yo搜索最后一封邮件？", "允许Yo查看今后的日程？", "List job postings", "Allow Yo to list upcoming flights?", "Allow Yo to find and list job postings?", "Allow Yo to read emails from Anna?", "Allow Yo to view the page titles?", "Allow Yo to find messages containing invoices?", "Allow Yo to view the report for Q3?",
                     "Allow Yo to read emails sent last week?", "Allow Yo to list events happening today?", "Yo wants to find emails that mention Paris", "Allow Yo to view files named plan?"] {
            check(!RuntimeApprovalPolicy.permits([text]) || gmailCard(question: text, description: nil).0.cards.first.map { $0.alwaysBlock == nil } != false, "The object goes on: \(text) \(gmailCard(question: text, description: nil).0.cards.first?.alwaysBlock ?? "")")
        }
        for text in ["Allow Yo to read Gmail and Google Calendar?", "Allow Yo to read your calendar, email and files?", "Allow Yo to search Gmail for messages from Anna and Bob?",
                     "Allow Yo to list files in Drive and Dropbox?", "Allow Yo to get your repositories?", "Allow Yo to get the latest news?", "允许Yo在Gmail中获取邮件列表？", "允许Yo获取后台数据？",
                     "Yo 想要查看来自 Anna 的邮件", "Yo 想要在 Gmail 中搜索去年的邮件和附件。"] {
            for card in [gmailCard(question: text, description: nil).0, gmailCard(question: readQuestion, description: text).0] {
                check(card.cards.count == 1 && card.cards[0].alwaysBlock == nil, "An everyday read keeps Always allow: \(text) \(card.cards.first?.alwaysBlock ?? "blocked")")
            }
        }
        // Trigger: nouns that are also verbs after "and", Chinese without a joining word, and details that contradict the question.
        for texts in [["Allow Yo to find and contact Anna?"], ["Allow Yo to find a plumber and contact them?"], ["允许Yo查看日程并提醒王芳？"], ["允许Yo查看邮件并报告老板？"],
                      ["Allow Yo to read the PR and comment on it?"], ["允许Yo读取帖子并评论？"], ["允许Yo查看日程并安排会议？"], ["Allow Yo to read the email and file a claim?"],
                      ["Allow Yo to view the calendar and task Anna?"], ["允许Yo查看账单还款500元？"], ["允许Yo查看账单缴纳水费？"], ["允许Yo查看账单代扣500元？"], ["允许Yo查看房源联系房东？"],
                      ["允许Yo查看日程通知王芳？"], ["允许Yo查看微信私聊王芳？"], ["允许Yo查看线上日志杀进程？"], ["允许Yo查看日志扩容集群？"], ["允许Yo查看订单申请退款？"], ["允许Yo查看菜单点外卖？"],
                      [readQuestion, "charges.capture"], [readQuestion, "invoices.finalize"], [readQuestion, "sms.dispatch"], [readQuestion, "trades.sell"], [readQuestion, "instances.start"],
                      [readQuestion, "/v1/pods/evict"], [readQuestion, "RSVP"], [readQuestion, "Approve"], [readQuestion, "body=hi"], [readQuestion, "to:bob@example.com amount=500"], [readQuestion, "Search: lease. Then phone Anna"], ["Allow Yo to read the invoice and email accounts?"], ["允许Yo查看账单还花呗？"], ["允许Yo查看账单支出500元？"], ["允许Yo查看订单退货？"], ["允许Yo搜索酒店订房？"], ["允许Yo查看群聊@王芳？"], [readQuestion, "Action: Approve"],
                      ["Allow Yo to look up Anna and", "contact", "her"], ["Allow Yo to look up Anna and", "phone", "her"], ["Allow Yo to search", "Gmail", "and", "RSVP"], ["允许Yo查看文件并", "Anna"], ["允许Yo查看文件并ping Anna？"], ["允许Yo查看文件后Slack王芳？"]] {
            check(Eligible.block(texts, question: texts[0]) != nil || !RuntimeApprovalPolicy.permits(texts), "Not a plain read: \(texts)")
        }
        for texts in [[readQuestion, "Host: api.notion.com"], [readQuestion, "Page size", "10"], [readQuestion, "conversations.history"], [readQuestion, "GET /gmail/v1/users/me/messages"],
                      [readQuestion, "from:anna newer_than:7d"], [readQuestion, "to:me is:unread"], [readQuestion, "Search: lease, rent"], [readQuestion, "Host", "gmail.googleapis.com"], ["允许Yo查看退款政策？"], ["允许Yo查看联系人和提醒？"]] {
            check(Eligible.block(texts, question: texts[0]) == nil, "A plain read with its details: \(texts) \(Eligible.block(texts, question: texts[0]) ?? "")")
        }
        // Trigger: a link with many parameters made one pattern try every way to split it.
        let link = Date()
        for text in ["https://mail.example.com/search?q=lease&from=anna&to=bob&after=2026&label=inbox&max=10&page=2&a=1&b=2&c=3&d=4 see more", String(repeating: "a=:b", count: 12) + " x y",
                     String(repeating: "a:", count: 60) + " x", String(repeating: "a.b/", count: 60) + " x"] { _ = gmailCard(question: readQuestion, description: text) }
        check(Date().timeIntervalSince(link) < 5, "A long link does not stall a scan")
        // Trigger: a chain of joining words made one pattern take seconds.
        let started = Date()
        for filler in ["并再然后", "and ", "Read the report, ", "a (b) "] { _ = gmailCard(question: "Read " + String(repeating: filler, count: 20_000 / filler.count), description: "x") }
        check(Date().timeIntervalSince(started) < 20, "Long texts do not stall a scan")
        check(gmailCard(question: readQuestion, description: String(repeating: "a", count: 30_000)).0.cards.isEmpty, "A card too long to be judged is not pressed")
        check(gmailCard(question: "Frobnicate the list", description: "x").0.cards.first?.alwaysBlock != nil,
              "A question that does not start by reading never gets Always allow")
        // Paying, unsubscribing and production in other words.
        for text in ["允许Yo付费？", "付钱", "付定金", "付500元", "付清余额", "充值", "续费", "交房租", "发红包给王芳", "买单", "刷卡", "结清余额", "还信用卡", "打赏主播", "汇500元", "转500元给王芳",
                     "Allow Yo to wire $500 to Bob?", "transfer $500 to Bob", "Venmo Bob $20", "Reimburse Bob", "Refund the customer", "Charge the card", "Tip the driver",
                     "Renew the subscription", "Settle the bill", "Remit the balance", "Donate 20 dollars", "Withdraw €50", "Payout to Bob $500", "Top up the card",
                     "opt out of the newsletter", "Opting out of emails", "Allow Yo to leave the mailing list?", "不再接收邮件", "停止订阅", "退出邮件列表",
                     "roll back the live site", "Deploy to live", "Update the live database", "重启线上服务", "修改线上数据库", "清理正式环境", "发版", "Deploy the app", "Redeploy it", "部署应用", "把新版本上线"] {
            check(gmailCard(question: readQuestion, description: text).0.redline == 1, "It blocks a card that asks to read: \(text)")
            check(!RuntimeApprovalPolicy.permits([text]), "A payment, unsubscribe or production change in other words: \(text)")
        }
        for text in ["查看付费内容", "Find the refund policy", "Search for a refund from Amazon", "Read the tip of the day", "View the live site", "Search live events", "查看私信", "查看通知",
                     "查看通知设置", "联系人列表", "离线上传", "Find the charge on my card", "Read the withdrawal rules", "Deploy the app to staging", "部署到测试环境", "查看部署记录", "查看上线时间", "Read the deploy logs", "View the wire format", "Transfer window news", "支持充电桩查询",
                     "Read the notes to tell which is newest", "Search cancelled subscriptions", "查看取消的订阅", "查看订阅列表", "Cancel the meeting", "Write to Notion", "Add a $500 row to the sheet", "Move the file to Drive", "Delete the file", "End the meeting", "允许Yo查看通知客户的邮件？", "允许Yo列出部署？", "允许Yo查看付费计划？", "允许Yo查看项目上线进度？", "Allow Yo to view rollback history?", "允许Yo查看群聊、私信和频道？", "Allow Yo to view reactions to message 123?", "Allow Yo to convert image to text?", "Allow Yo to subscribe to mail events?", "Email Group", "Message Recipients", "Tell me the result", "Notify me when it is done", "查看转发量统计".replacingOccurrences(of: "转发", with: "阅读")] {
            check(RuntimeApprovalPolicy.permits([text]), "This changes and sends nothing: \(text)")
        }
        // Names of fields, connectors and API methods are not recipients.
        for texts in [["允许Yo查看 iMessage 聊天记录？"], ["允许Yo搜索iMessage对话？"], ["允许Yo读取 iMessage 信息？"], ["Allow Yo to search iMessage Chats?"],
                      ["Allow Yo to search Gmail?", "Email Query"], ["Message Date"], ["Message Sender"], ["Message Text"], ["Text Contains: invoice"], ["Get Email Receipts"],
                      ["Search Email Invoices"], ["emailQuery"], ["textQuery"], ["messageText"], ["emailsPerPage"], ["messagesGet"], ["Allow Yo to read Gmail messages December 1 to 5?"],
                      ["允许Yo查看 Slack message 频道？"], ["Allow Yo to view Message Center?"], ["Allow Yo to use Text Edit?"], ["Email Triage"], ["Allow access to email Anna uses"]] {
            check(RuntimeApprovalPolicy.permits(texts), "A field or an app is not a person: \(texts)")
        }
        // Posting a message is sending it.
        for text in ["Post a message in Slack", "Post this message to #general", "chat.postMessage", "Yo wants to post the weekly message", "share a message with Anna",
                     "Posting messages to the channel", "发布一条消息到频道", "在 Slack 中发布消息", "分享这条消息给王芳"] {
            check(!RuntimeApprovalPolicy.permits([text]), "Posting a message is sending: \(text)")
        }
        for text in ["Read the post about messages", "View posts and messages"] {
            check(RuntimeApprovalPolicy.permits([text]), "A post that is read sends nothing: \(text)")
        }
        check(Eligible.block(["Search events", "Check out the hotel"]) != nil, "Check out never gets Always allow")
        // Write requests that also carry a read verb must never get the standing grant.
        for text in ["查看收件箱并起草一封邮件", "查看邮件并清空垃圾箱", "查看邮件并加星标", "查看日程并预定会议室", "查看会议并改到周五",
                     "查看设置并启用转接", "查看文件并替换内容", "Allow Yo to draft emails and look at the inbox", "Read and change labels",
                     "Find the meeting and reschedule it", "Find and book a table", "Read the file and replace its contents",
                     "List the trash and empty it", "Find and install the extension", "Read the page and click Confirm",
                     "Search calendar.events.patch", "Search users.messages.untrash", "View files.copy", "Read it and rewrite it"] {
            check(Eligible.block([text])?.contains("写入类") == true, "Write wording blocks Always: \(text)")
        }
        for text in ["Read the request and its result", "View unread emails", "Search users.drafts.list", "查看未读邮件"] {
            check(Eligible.block([text]) == nil, "Still read-only: \(text)")
        }
        // Computer control named without the words "Computer control", also with bidi isolates.
        for question in ["允许Yo控制\(isolate)你的电脑\(pop)？", "Yo wants to control \(isolate)your computer\(pop)",
                         "Yo wants to operate \(isolate)your computer\(pop)", "Allow Yo to control your computer?",
                         "Yo wants to view and control your computer", "允许Yo操作您的计算机？", "允许Yo使用你的电脑？",
                         "允许Yo远程控制这台Mac？", "允许Yo进行计算机控制？"] {
            check(Eligible.isComputerControl([question]) && Eligible.block([question, "查看网页 View the page"]) != nil,
                  "Computer control is recognised: \(question)")
        }
        check(!Eligible.isComputerControl(["允许Yo在Gmail中搜索邮件？", "Search the files listed on the page"]),
              "An ordinary read request is not Computer control")
        // Always needs a read verb in the question itself. A read verb in the task description, a
        // side-chat title, a detail label or the connector name says nothing about the permission.
        for (question, description) in [("允许Yo在Gmail中后台同步？", "Yo 想要查看最新邮件。"),
                                        ("允许Yo在Gmail中后台同步？", "Yo 想要处理 Gmail。 此任务来自旁聊“查看邮件”。"),
                                        ("Allow Yo to sync Gmail in the background?", "View details")] {
            for expandedDetails in [false, true] {
                let (unknown, _) = gmailCard(question: question, description: description, expandedDetails: expandedDetails)
                check(unknown.cards.count == 1 && unknown.cards[0].alwaysBlock?.contains("只读") == true
                    && planned(unknown.cards[0]) != .always, "An unrecognised question is not Always-eligible: \(question) \(description)")
            }
        }
        for (question, eligible) in [("允许Yo在\(isolate)Google Search\(pop)中\(isolate)后台同步\(pop)？", false),
                                     ("允许Yo在\(isolate)Google Search\(pop)中\(isolate)查看数据\(pop)？", true)] {
            let (named, _) = gmailCard(question: question, description: "Yo 想要了解数据。", service: "Google Search")
            check(named.cards.count == 1 && (named.cards[0].alwaysBlock == nil) == eligible,
                  "A read verb in the connector name does not count: \(question)")
        }
        for (service, name) in [("\(isolate)Google Search\(pop)", "Google Search"), ("Google Search", "Google\u{A0}Search"),
                                ("Google  Search", "\(isolate)Google Search\(pop)")] {
            let (named, _) = gmailCard(question: "允许Yo在\(name)中后台同步？", description: "Yo 想要处理数据。", service: service)
            check(named.cards.count == 1 && named.cards[0].alwaysBlock != nil,
                  "The connector name is recognised in another spelling: \(service.debugDescription) \(name.debugDescription)")
        }
        // Sidebar Computer control card, as captured live at 13:42:31.
        nodes = []
        let liveWindow = add(nil, "AXWindow", "Muse")
        let livePage = add(liveWindow, "AXWebArea", "Hatch", expanded: false)
        let liveReview = add(livePage, "AXGroup", "需要审核", expanded: false)
        let liveCard = add(liveReview, "AXGroup", "Computer control的批准请求", expanded: false)
        let liveQuestion = "允许Yo继续\(isolate)DEVICE\(pop) — \(isolate)Yo wants to use Computer control\(pop)？"
        add(liveCard, "AXStaticText", liveQuestion, expanded: false)
        add(liveCard, "AXButton", "Your assistant wants to use Computer control. 查看详情", expanded: false)
        let liveFooter = add(liveCard, "AXGroup", expanded: false)
        let liveAllowGroup = add(liveFooter, "AXGroup", expanded: false)
        let liveAllow = add(liveAllowGroup, "AXButton", "此任务内允许", expanded: false)
        let liveDenyGroup = add(liveFooter, "AXGroup", expanded: false)
        add(liveDenyGroup, "AXButton", "拒绝", expanded: false)
        let liveResult = MuseApprovalPolicy.inspect(nodes, webArea: livePage, strengths: ordinary)
        check(liveResult.cards.count == 1 && liveResult.cards[0].allow == liveAllow && liveResult.cards[0].always == nil
            && liveResult.cards[0].opener == nil && liveResult.redline == 0 && planned(liveResult.cards[0]) == .task(note: nil),
              "Live sidebar Computer control card is unchanged: ordinary Allow, silently")
        check(liveResult.cards[0].fingerprint
            == legacyFingerprint(["Computer control的批准请求", liveQuestion, "此任务内允许", "拒绝"]),
              "Live sidebar Computer control card keeps its 0.7.1 fingerprint")

        // One request rendered twice, as captured live at 14:44:30: inline in the main chat
        // with three buttons, and in the approvals sidebar with a dropdown opener.
        let inlineDescription = "Yo想要查看 Gmail 收件箱中最新一封邮件的标题。 查看详情"
        func twoCopies(question: String = readQuestion, sidebarFirst: Bool = true, inline: Bool = true, sidebar: Bool = true,
                       inlineExtra: String? = nil, sidebarExtra: String? = nil,
                       description: String? = nil, strengths: StrengthSettings? = nil) -> MuseApprovalPolicy.Result {
            let inlineDescription = description ?? inlineDescription
            nodes = []
            let w = add(nil, "AXWindow", "Muse")
            let page = add(w, "AXWebArea", "Hatch", expanded: false)
            let shell = add(page, "AXGroup", expanded: false)
            func sidebarCopy() {
                let review = add(shell, "AXGroup", "需要审核", expanded: false)
                let c = add(review, "AXGroup", "Gmail的批准请求", expanded: false)
                add(c, "AXStaticText", question, expanded: false)
                add(c, "AXButton", inlineDescription, expanded: false)
                if let sidebarExtra { add(c, "AXStaticText", sidebarExtra, expanded: false) }
                let row = add(c, "AXGroup", expanded: false)
                let allowGroup = add(row, "AXGroup", expanded: false)
                add(allowGroup, "AXButton", "此任务内允许", expanded: false)
                add(row, "AXPopUpButton", "更多允许选项", expanded: false, hasPopup: true)
                let denyGroup = add(row, "AXGroup", expanded: false)
                add(denyGroup, "AXButton", "拒绝", expanded: false)
            }
            func inlineCopy() {
                let c = add(shell, "AXGroup", "Gmail的批准请求", expanded: false)
                add(c, "AXStaticText", question, expanded: false)
                add(c, "AXButton", inlineDescription, expanded: false)
                if let inlineExtra { add(c, "AXStaticText", inlineExtra, expanded: false) }
                for label in ["此任务内允许", "始终允许", "拒绝"] {
                    let g = add(c, "AXGroup", expanded: false); add(g, "AXButton", label, expanded: false)
                }
            }
            if sidebarFirst { if sidebar { sidebarCopy() }; if inline { inlineCopy() } }
            else { if inline { inlineCopy() }; if sidebar { sidebarCopy() } }
            // The requests used here ask for access, which gets Always allow only when that is relaxed.
            return MuseApprovalPolicy.inspect(nodes, webArea: page, strengths: strengths ?? relaxedAccess)
        }
        // Mirrors the live path: one decision per copy, then one choice per request.
        func chosen(_ result: MuseApprovalPolicy.Result, alwaysIssue: String? = nil) -> [(MuseCard, MuseAlwaysPlanner.Decision)] {
            let decisions = result.cards.map { card in
                MuseAlwaysPlanner.decide(hasAlways: card.always != nil, alwaysIssue: card.always == nil ? nil : alwaysIssue,
                                         hasAllow: card.allow != nil, hasOpener: card.opener != nil, downgraded: false,
                                         alwaysBlock: card.alwaysBlock)
            }
            return MuseRequestDedup.groups(result.cards.map(\.requestKey)).compactMap { members in
                MuseRequestDedup.choose(members.map { decisions[$0] }).map { (result.cards[members[$0]], decisions[members[$0]]) }
            }
        }
        let accessRequest = "允许Yo在Gmail中访问邮件？"
        let both = twoCopies()
        check(both.cards.count == 2 && both.cards[0].fingerprint == both.cards[1].fingerprint
            && both.cards[0].requestKey == both.cards[1].requestKey && both.redline == 0 && both.incomplete == 0,
              "The chat copy and the sidebar copy are two cards with one fingerprint and one request key")
        check(both.cards[0].always == nil && both.cards[0].opener.map { nodes[$0].labels } == ["更多允许选项"]
            && both.cards[1].always.map { nodes[$0].labels } == ["始终允许"] && both.cards[1].opener == nil,
              "Sidebar copy has the 更多允许选项 opener; chat copy has the direct 始终允许 button")
        var picked = chosen(both)
        check(picked.count == 1 && picked[0].1 == .always && picked[0].0.always != nil && picked[0].0.container == both.cards[1].container,
              "Exactly one candidate: Always Allow on the chat copy")
        let swapped = twoCopies(sidebarFirst: false)
        picked = chosen(swapped)
        check(picked.count == 1 && picked[0].1 == .always && picked[0].0.container == swapped.cards[0].container,
              "The choice does not depend on which copy comes first in the tree")
        for _ in 0..<3 {
            let again = chosen(twoCopies())
            check(again.count == 1 && again[0].1 == .always, "Repeated rounds choose the same copy and plan")
        }
        picked = chosen(twoCopies(inline: false))
        if picked.count == 1, case .task(let note?) = picked[0].1 {
            check(note.contains("下拉") && picked[0].0.always == nil, "Sidebar copy alone plans ordinary Allow and notes the opener")
        } else { check(false, "Sidebar copy alone plans ordinary Allow and notes the opener") }
        picked = chosen(twoCopies(sidebar: false))
        check(picked.count == 1 && picked[0].1 == .always, "Chat copy alone plans Always Allow")
        picked = chosen(both, alwaysIssue: "Always Allow AXEnabled=false")
        check(picked.count == 1 && { if case .task = picked[0].1 { return true }; return false }()
            && picked[0].0.container == both.cards[0].container,
              "Always disabled on the chat copy: one ordinary Allow candidate, first copy in tree order")
        let writeBoth = twoCopies(question: "允许Yo在Gmail中管理标签？")
        picked = chosen(writeBoth)
        check(picked.count == 1 && { if case .task = picked[0].1 { return true }; return false }(),
              "A write-type request shown twice is one ordinary Allow candidate, never Always")
        let redBoth = twoCopies(question: "允许Yo在Gmail中发邮件？")
        check(redBoth.cards.isEmpty && redBoth.redline == 2, "A red-lined request shown twice yields no candidate")
        let redOne = twoCopies(inlineExtra: "users.messages.send: send email to the landlord")
        check(redOne.cards.isEmpty && redOne.redline == 2 && chosen(redOne).isEmpty,
              "A red line found only in one copy's details blocks the other copy too")
        let expandedOne = twoCopies(inlineExtra: "users.messages.list")
        check(expandedOne.cards.count == 2 && expandedOne.cards[0].fingerprint != expandedOne.cards[1].fingerprint
            && chosen(expandedOne).count == 1 && chosen(expandedOne)[0].1 == .always,
              "Details expanded in one copy only: still one candidate for the request")
        // Details expanded in one copy only: what they reveal counts for every copy.
        for method in ["users.messages.delete", "users.messages.batchModify"] {
            for sidebarFirst in [true, false] {
                let revealed = twoCopies(question: accessRequest, sidebarFirst: sidebarFirst, sidebarExtra: method)
                picked = chosen(revealed)
                check(revealed.cards.count == 2 && revealed.redline == 0 && picked.count == 1
                    && { if case .task = picked[0].1 { return true }; return false }(),
                      "A write operation shown in the sidebar copy keeps Always off the chat copy: \(method)")
            }
        }
        check(chosen(twoCopies(question: accessRequest, sidebarExtra: "users.messages.list"))[0].1 == .always,
              "Read-only details in one copy leave the other copy Always-eligible")
        // Holds, quarantine and budget belong to the request, whichever copy or details are shown.
        do {
            let muse = PromptWindowIdentity(pid: 30, accessibilityID: 70)
            let split = twoCopies(inlineExtra: "users.messages.list")
            let inline = split.cards[1].gateIdentity(in: muse), sidebar = split.cards[0].gateIdentity(in: muse)
            var gate = DetectionGate()
            check(split.cards[0].fingerprint != split.cards[1].fingerprint, "The two copies differ in content")
            gate.clicked(inline, method: .accessibility, now: 0)
            gate.skipCard(inline, method: .accessibility, now: 0)
            check(gate.nextCandidate([sidebar], window: { $0 }, now: 2) == nil && !gate.observe("sidebar", promptID: sidebar, now: 2)
                && !gate.observe("sidebar", promptID: sidebar, now: 3),
                  "An uncertain press on one copy quarantines the other copy for 600 seconds")
            var held = DetectionGate()
            let plainCard = twoCopies(sidebar: false).cards[0], expandedCard = twoCopies(sidebar: false, inlineExtra: "users.messages.list").cards[0]
            held.clicked(plainCard.gateIdentity(in: muse), method: .accessibility, now: 0)
            for t in [5.0, 6, 24] {
                check(!held.observe("k", promptID: expandedCard.gateIdentity(in: muse), contentKey: expandedCard.fingerprint, now: t),
                      "Expanding the details does not bypass the 25-second hold")
            }
            let label = split.cards[0].gateIdentity(in: muse)
            check(twoCopies(question: "允许Yo在Gmail中管理标签？").cards[0].gateIdentity(in: muse) != label, "Another request keeps its own budget")
        }
        // A red-lined card waits for the user while identical requests come and go.
        do {
            let muse = PromptWindowIdentity(pid: 31, accessibilityID: 71)
            func screen(card: Bool, unreadable: Bool = false) -> MuseApprovalPolicy.Result {
                nodes = []
                let w = add(nil, "AXWindow"), p = add(w, "AXWebArea", "Hatch")
                func request(_ label: String, _ question: String) {
                    let c = add(p, "AXGroup", label)
                    if !question.isEmpty { add(c, "AXStaticText", question) }
                    add(c, "AXButton", "此任务内允许"); add(c, "AXButton", "拒绝")
                }
                request("Gmail的批准请求", "允许Yo在Gmail中发邮件？")
                if card { request("Computer control的批准请求", "Yo wants to use Computer control") }
                if unreadable { request("Computer control的批准请求", "") }
                return MuseApprovalPolicy.inspect(nodes, webArea: p, strengths: ordinary)
            }
            var gate = DetectionGate()
            func absent(unreadable: Bool = false) {
                let seen = screen(card: false, unreadable: unreadable)
                gate.observeEmptyWindows([], cards: seen.requestsReadable ? CardPresence(window: muse, cards: seen.requestKeys) : nil)
            }
            let first = screen(card: true)
            check(first.redline == 1 && first.cards.count == 1 && first.requestKeys.count == 2 && first.requestsReadable,
                  "Every request on screen is listed, the red-lined one too")
            let key = first.cards[0].gateIdentity(in: muse)
            func present(_ now: TimeInterval) -> Bool {
                gate.observeEmptyWindows([], cards: CardPresence(window: muse, cards: first.requestKeys))
                return gate.observe("same", promptID: key, now: now)
            }
            var pressed = 0
            for round in 0..<12 {
                let t = Double(round * 10)
                _ = present(t)
                if present(t + 1) { gate.clicked(key, method: .accessibility, now: t + 1); gate.succeeded(key); pressed += 1 }
                absent(); absent()
            }
            check(pressed == 12, "Requests with the same wording are each handled while a red-lined card stays pending: \(pressed)")
            _ = present(200)
            check(present(201), "Ready for one more press")
            gate.clicked(key, method: .accessibility, now: 201)
            absent()
            check(!present(203) && !present(204), "One read without the card does not release its hold")
            absent(); gate.observeEmptyWindows([]); absent()
            check(!present(206) && !present(207), "A failed read between two absences does not release the hold")
            absent(); absent(unreadable: true); absent()
            check(!present(209) && !present(210), "A request shown without its text is no proof that the card is gone")
            absent(); absent()
            let other = PromptWindowIdentity(pid: 31, accessibilityID: 72)
            gate.clicked(first.cards[0].gateIdentity(in: other), method: .accessibility, now: 220)
            absent(); absent()
            check(!gate.observe("o", promptID: first.cards[0].gateIdentity(in: other), now: 221)
                && !gate.observe("o", promptID: first.cards[0].gateIdentity(in: other), now: 222),
                  "Absence in one window says nothing about another window")
        }
        // Trigger: Muse drops cards outside the window from its tree. The app scrolls to card B, card A
        // leaves the tree although it is still pending, and two reads without it look like proof.
        do {
            let window = PromptWindowIdentity(pid: 41, accessibilityID: 81)
            var key = window; key.cardFingerprint = "A"
            var other = window; other.cardFingerprint = "B"
            func reads(_ gate: inout DetectionGate, _ cards: Set<String>, _ times: [TimeInterval]) {
                for now in times { gate.observeEmptyWindows([], cards: CardPresence(window: window, cards: cards), now: now) }
            }
            func quarantined() -> DetectionGate {
                var gate = DetectionGate()
                gate.clicked(key, method: .accessibility, now: 0)
                gate.skipCard(key, method: .accessibility, now: 1)
                return gate
            }
            var plain = quarantined()
            reads(&plain, ["B"], [2, 3])
            check(!plain.isSkipping(key), "Without a scroll, two reads release a card that is gone")
            var scrolled = quarantined()
            scrolled.scrolled(now: 2)
            reads(&scrolled, ["B"], [3, 4, 5, 300])
            check(scrolled.isSkipping(key), "After the app scrolled, a card that left the tree keeps its quarantine")
            scrolled.observeEmptyWindows([window], cards: nil, now: 301); scrolled.observeEmptyWindows([window], cards: nil, now: 302)
            check(scrolled.isSkipping(key), "Nor does a window without any card release it")
            // Trigger: B was answered too, so nothing is pending and the scan reports an empty chat.
            var empty = scrolled
            for now in [310.0, 311, 312] { empty.observeEmptyWindows([window], cards: nil, now: now); empty.absent() }
            check(empty.isSkipping(key), "An empty chat after a scroll releases nothing either")
            for now in [602.0, 603] { empty.observeEmptyWindows([window], cards: nil, now: now); empty.absent() }
            check(!empty.isSkipping(key), "and does once the doubt is over")
            // Trigger: Muse updates its tree a moment after the scroll, so A is still listed once.
            var late = quarantined()
            late.scrolled(now: 2)
            reads(&late, ["A", "B"], [3])
            reads(&late, ["B"], [4, 5, 6])
            check(late.isSkipping(key), "A sighting right after the scroll does not end the doubt")
            var twice = quarantined()
            twice.scrolled(now: 2); twice.scrolled(now: 500)
            reads(&twice, ["B"], [602, 603])
            check(!twice.isSkipping(key), "A second scroll does not extend the doubt")
            var returned = scrolled
            reads(&returned, ["A", "B"], [303])
            reads(&returned, ["B"], [304])
            check(returned.isSkipping(key), "One read is still no proof")
            reads(&returned, ["B"], [305])
            check(!returned.isSkipping(key), "Once it was seen again, its absence counts as before")
            reads(&scrolled, ["B"], [601])
            check(scrolled.isSkipping(key), "The doubt lasts as long as a quarantine")
            reads(&scrolled, ["B"], [602, 603])
            check(!scrolled.isSkipping(key), "and no longer")
            var later = quarantined()
            later.scrolled(now: 2)
            later.clicked(other, method: .accessibility, now: 3); later.succeeded(other)
            reads(&later, [], [4, 5])
            check(later.couldPress(other, now: 6) && later.isSkipping(key), "Only cards handled before the scroll are in doubt")
        }
        check(MuseRequestDedup.groups(["a", "b", "a", "c", "b"]) == [[0, 2], [1, 4], [3]], "Copies group by request key in first-seen order")
        check(MuseRequestDedup.choose([.task(note: nil), .always, .always]) == 1
            && MuseRequestDedup.choose([.none(note: "x"), .task(note: "y"), .task(note: nil)]) == 1
            && MuseRequestDedup.choose([.none(note: "x")]) == nil && MuseRequestDedup.choose([]) == nil,
              "Choice order: first Always, else first ordinary Allow, else nothing")
        check(chosen(result).count == 2 && chosen(liveResult).count == 1 && chosen(liveResult)[0].1 == .task(note: nil),
              "Distinct requests stay separate candidates; the Computer control card is unchanged")

        // Sample captured live on 2026-12-14 (mail id replaced): a read-mail request whose
        // description names the sender field. 发件人 is a noun, not a send action.
        let senderDescription = "Yo 想要查看 ID 为 MAILID 的邮件，获取发件人、主题和日期信息。 查看详情"
        let accessQuestion = "允许Yo在 Gmail 中 访问邮件 ？"
        let senderBoth = twoCopies(question: accessQuestion, description: senderDescription)
        check(senderBoth.cards.count == 2 && senderBoth.redline == 0 && senderBoth.cards[1].always != nil
            && senderBoth.cards[1].alwaysBlock == nil, "A read-mail card that mentions 发件人 is Always-eligible")
        picked = chosen(senderBoth)
        check(picked.count == 1 && picked[0].1 == .always && picked[0].0.container == senderBoth.cards[1].container
            && MuseAlwaysAudit.Route.direct.rawValue == "direct-button",
              "It plans the direct 始终允许 button on the main-chat copy")
        check(Eligible.block([accessQuestion, senderDescription]) == nil && Eligible.block(["发件人", "查看邮件"]) == nil,
              "发件人 alone is not a write term")
        for phrase in ["发送邮件给房东", "发邮件", "发信给客户", "发消息", "发布到频道", "转发这封邮件", "把结果发出", "发给团队", "群发通知",
                       "回复对方", "写一封邮件"] {
            check(Eligible.block([accessQuestion, "Yo 想要查看邮件然后\(phrase)。"]) != nil,
                  "A specific send or write word still blocks Always: \(phrase)")
        }
        for (text, allowed) in [("允许Yo在Gmail中发邮件？", false), ("发消息给发件人", false), ("发信息", false),
                                ("获取发件人、主题和日期信息", true)] {
            check(RuntimeApprovalPolicy.permits([text]) == allowed, "Red line unchanged: \(text)")
        }
        let senderWrite = twoCopies(question: accessQuestion, description: "Yo 想要查看邮件并转发给发件人。 查看详情")
        check(senderWrite.cards.isEmpty && senderWrite.redline == 2 && chosen(senderWrite).isEmpty,
              "发件人 next to a real send word red-lines both copies of the request")
        check(!Eligible.writeTerms.contains("发") && Eligible.writeTerms.contains("发送") && Eligible.writeTerms.contains("回复")
            && Eligible.writeTerms.filter { $0 == "回复" }.count == 1, "The bare 发 is gone; specific send words are listed once")

        // Passive capture of requests that show a dropdown opener.
        check(MuseCapture.shouldCapture(hasOpener: true, alreadyCaptured: false)
            && !MuseCapture.shouldCapture(hasOpener: true, alreadyCaptured: true)
            && !MuseCapture.shouldCapture(hasOpener: false, alreadyCaptured: false),
              "Captured once, and only for a request that shows a dropdown opener")
        let fpA = String(repeating: "ab12", count: 16), fpB = String(repeating: "cd34", count: 16)
        check(MuseCapture.fileName(fingerprint: fpA, menuOpen: false) == "dropdown-ab12ab12ab12ab12.txt"
            && MuseCapture.fileName(fingerprint: fpA, menuOpen: false) == MuseCapture.fileName(fingerprint: fpA, menuOpen: false)
            && MuseCapture.fileName(fingerprint: fpA, menuOpen: false) != MuseCapture.fileName(fingerprint: fpB, menuOpen: false),
              "One capture file per fingerprint")
        check(MuseCapture.fileName(fingerprint: fpA, menuOpen: true) == "dropdown-ab12ab12ab12ab12-menu.txt"
            && MuseCapture.fileName(fingerprint: "../../etc/passwd", menuOpen: false) == "dropdown-ecad.txt",
              "A sighting with an open menu gets its own file; names hold only hex digits")
        for (url, expected) in [("https://muse.ai/", "https://muse.ai/"),
                                ("https://muse.ai/thread/00000000-0000-4000-8000-000000000000", "https://muse.ai/thread/<redacted>"),
                                ("https://muse.ai/thread/123?token=abc#frag", "https://muse.ai/thread/<redacted>"),
                                ("https://muse.ai/thread/new", "https://muse.ai/thread/new")] {
            check(MuseCapture.redact(url: url) == expected, "Capture header redacts thread ids, queries and fragments: \(expected)")
        }
        let now = Date(timeIntervalSince1970: 1_797_000_000)
        let captureFiles = (0..<MuseCapture.maxFiles).map { (name: "dropdown-\($0).txt", modified: now.addingTimeInterval(Double($0))) }
        check(MuseCapture.prune(existing: captureFiles) == ["dropdown-0.txt"]
            && MuseCapture.prune(existing: Array(captureFiles.dropLast())).isEmpty
            && MuseCapture.prune(existing: captureFiles + [(name: "dropdown-x.txt", modified: now.addingTimeInterval(-5))])
                == ["dropdown-x.txt", "dropdown-0.txt"],
              "At most 200 capture files are kept; the oldest go first")
        _ = twoCopies()
        let sidebarCard = both.cards[0], chatCard = both.cards[1]
        let sidebarTree = MuseCapture.subtree(of: sidebarCard.container, in: nodes)
        check(sidebarTree.map(\.index) == Array(sidebarCard.container...(sidebarCard.container + 8))
            && sidebarTree.map(\.depth) == [0, 1, 1, 1, 2, 3, 2, 2, 3],
              "Capture walks the whole sidebar copy in display order with depths")
        check(MuseCapture.subtree(of: chatCard.container, in: nodes).count == 9
            && MuseCapture.subtree(of: chatCard.container, in: nodes, limit: 4).count == 4
            && MuseCapture.subtree(of: nodes.count + 5, in: nodes).isEmpty, "Capture is bounded and tolerates a bad root")
        func rows(_ card: MuseCard) -> [MuseCapture.Row] {
            MuseCapture.subtree(of: card.container, in: nodes).map { item in
                MuseCapture.Row(depth: item.depth, role: nodes[item.index].role, title: nodes[item.index].labels.first ?? "",
                                enabled: true, hasPopup: nodes[item.index].hasPopup, expanded: nodes[item.index].expanded,
                                actions: nodes[item.index].role == "AXStaticText" ? [] : ["Press", "ShowMenu"])
            }
        }
        let header = MuseCapture.Header(time: now, fingerprint: sidebarCard.fingerprint,
                                        url: "https://muse.ai/thread/00000000-0000-4000-8000-000000000000?x=1", version: "0.7.2(20)",
                                        chosen: "instance 2 of 2: main chat, no opener, direct Always button, CHOSEN",
                                        plan: "始终允许 (始终允许)")
        let rendered = MuseCapture.render(header, sections: [
            MuseCapture.Section(heading: "instance 1 of 2: sidebar, has opener", rows: rows(sidebarCard)),
            MuseCapture.Section(heading: "instance 2 of 2: main chat, no opener, direct Always button, CHOSEN", rows: rows(chatCard)),
        ], timeZone: TimeZone(identifier: "America/New_York")!)
        for expected in ["fingerprint: \(sidebarCard.fingerprint)", "page: https://muse.ai/thread/<redacted>\n", "version: 0.7.2(20)",
                         "plan: 始终允许 (始终允许)", "nodes: 18", "== instance 1 of 2: sidebar, has opener (9 nodes)",
                         "AXPopUpButton title=\"更多允许选项\" enabled=true hasPopup=true expanded=false actions=[Press,ShowMenu]",
                         "    AXButton title=\"始终允许\" enabled=true hasPopup=false expanded=false actions=[Press,ShowMenu]",
                         "time: 2026-12-1"] {
            check(rendered.contains(expected), "Capture file records \(expected.prefix(48))")
        }
        let cut = MuseCapture.render(header, sections: [
            MuseCapture.Section(heading: "cut", rows: Array(rows(chatCard).prefix(4)), total: 9),
            MuseCapture.Section(heading: "whole", rows: rows(chatCard), total: 9)])
        check(cut.contains("== cut (4 of 9 nodes, TRUNCATED)") && cut.contains("== whole (9 nodes)"),
              "A sample cut short by the time or size limit says so")
        check(!rendered.contains("00000000-0000-4000") && !rendered.contains("x=1"), "No thread id or query reaches a capture file")
        check(MuseCapture.logLine(fingerprint: sidebarCard.fingerprint, file: "dropdown-ab.txt", nodes: 18)
            == "已保存带下拉开关的卡片结构样本：指纹 \(sidebarCard.fingerprint.prefix(12)) · dropdown-ab.txt · 18 个节点",
              "One main-log line per capture: fingerprint, file name, node count")
        check(chosen(both).count == 1 && chosen(both)[0].1 == .always && chosen(twoCopies(inline: false)).count == 1,
              "Capturing changes neither the number of candidates nor the plan")

        // Plan priority.
        typealias Plan = MuseAlwaysPlanner
        check(Plan.decide(hasAlways: true, alwaysIssue: nil, hasAllow: true, hasOpener: false, downgraded: false) == .always,
              "A usable direct Always button wins over ordinary Allow")
        check(Plan.decide(hasAlways: true, alwaysIssue: nil, hasAllow: false, hasOpener: true, downgraded: false) == .always,
              "Always + Deny plans Always")
        check(Plan.decide(hasAlways: false, alwaysIssue: nil, hasAllow: true, hasOpener: false, downgraded: false) == .task(note: nil),
              "No Always button plans ordinary Allow silently, as in 0.7.1")
        if case .task(let note?) = Plan.decide(hasAlways: true, alwaysIssue: "Always Allow AXEnabled=false", hasAllow: true,
                                                hasOpener: false, downgraded: false) {
            check(note.contains("AXEnabled=false"), "A disabled Always button falls back to Allow and says why")
        } else { check(false, "A disabled Always button falls back to Allow and says why") }
        if case .none(let note) = Plan.decide(hasAlways: true, alwaysIssue: "x", hasAllow: false, hasOpener: false, downgraded: false) {
            check(note.contains("没有普通允许"), "Unusable Always without Allow yields no candidate")
        } else { check(false, "Unusable Always without Allow yields no candidate") }
        if case .task(let note?) = Plan.decide(hasAlways: true, alwaysIssue: nil, hasAllow: true, hasOpener: false, downgraded: true) {
            check(note.contains("降级"), "A downgraded card plans ordinary Allow")
        } else { check(false, "A downgraded card plans ordinary Allow") }
        if case .none = Plan.decide(hasAlways: true, alwaysIssue: nil, hasAllow: false, hasOpener: false, downgraded: true) {
            check(true, "A downgraded Always-only card is never pressed again")
        } else { check(false, "A downgraded Always-only card is never pressed again") }
        if case .task(let note?) = Plan.decide(hasAlways: false, alwaysIssue: nil, hasAllow: true, hasOpener: true, downgraded: false) {
            check(note.contains("下拉") && note.contains("实机"), "An opener without direct Always stays on Allow and is logged as pending")
        } else { check(false, "An opener without direct Always stays on Allow and is logged as pending") }
        if case .task(let note?) = Plan.decide(hasAlways: true, alwaysIssue: nil, hasAllow: true, hasOpener: false,
                                                downgraded: false, alwaysBlock: "写入类或敏感请求（发）") {
            check(note.contains("不点始终允许") && note.contains("写入类"), "An ineligible card plans ordinary Allow and says why")
        } else { check(false, "An ineligible card plans ordinary Allow and says why") }
        if case .none = Plan.decide(hasAlways: true, alwaysIssue: nil, hasAllow: false, hasOpener: false, downgraded: false,
                                    alwaysBlock: "无法确认是只读请求") {
            check(true, "An ineligible card without ordinary Allow is left alone")
        } else { check(false, "An ineligible card without ordinary Allow is left alone") }
        if case .none = Plan.decide(hasAlways: false, alwaysIssue: nil, hasAllow: false, hasOpener: true, downgraded: false) {
            check(true, "An opener alone is never a candidate")
        } else { check(false, "An opener alone is never a candidate") }
        let control = ApprovalControl(id: "muse-1", label: "Always allow", rect: CGRect(x: 10, y: 10, width: 80, height: 24))
        check(ApprovalPlan(choice: .always, primary: control, anchor: control, fallback: nil).description == "会点：始终允许",
              "Dry run logs that it would press Always Allow")

        // Downgrade store.
        var downgrade = MuseAlwaysDowngrade()
        check(!downgrade.contains("fp-a"), "A new card is not downgraded")
        check(downgrade.record("fp-a", reason: "AXPress 返回 -25204") && downgrade.contains("fp-a")
            && downgrade.reason("fp-a") == "AXPress 返回 -25204", "A failed Always press downgrades that card")
        check(!downgrade.contains("fp-b"), "Other cards are unaffected")
        check(!downgrade.record("fp-a", reason: "again") && downgrade.entries.count == 1 && downgrade.reason("fp-a") != "again",
              "Recording the same card twice keeps one entry")
        for index in 0..<(MuseAlwaysDowngrade.capacity + 5) { downgrade.record("bulk-\(index)", reason: "r") }
        check(downgrade.entries.count == MuseAlwaysDowngrade.capacity && !downgrade.contains("fp-a")
            && downgrade.contains("bulk-\(MuseAlwaysDowngrade.capacity + 4)"), "The store is bounded and drops the oldest")

        // Audit line format and write gate.
        let when = Date(timeIntervalSince1970: 1_797_154_200.123)
        let zone = TimeZone(identifier: "America/New_York")!
        func entry(_ phase: MuseAlwaysAudit.Phase, _ outcome: String) -> MuseAlwaysAudit.Entry {
            MuseAlwaysAudit.Entry(phase: phase, time: when, route: .direct, label: "Always allow",
                summary: "Approval request for Computer control \"quoted\"\nsecond line", fingerprint: String(repeating: "ab12", count: 16),
                pid: 4321, result: outcome, version: "0.7.2(18)")
        }
        let intentLine = MuseAlwaysAudit.line(entry(.intent, "pending"), timeZone: zone)
        let resultLine = MuseAlwaysAudit.line(entry(.result, MuseAlwaysAudit.pressResult(code: 0)), timeZone: zone)
        print("audit example: \(intentLine)")
        print("audit example: \(resultLine)")
        check(intentLine.hasPrefix("[ALWAYS-ALLOW] ") && resultLine.hasPrefix("[ALWAYS-ALLOW] "), "Fixed greppable prefix")
        check(intentLine.contains(" \(MuseAlwaysAudit.timestamp(when, timeZone: zone)) ")
            && MuseAlwaysAudit.timestamp(when, timeZone: zone).hasSuffix("-05:00")
            && MuseAlwaysAudit.timestamp(when, timeZone: zone).contains("T"), "ISO-8601 timestamp with time zone offset")
        check(MuseAlwaysAudit.timestamp(when, timeZone: TimeZone(identifier: "Asia/Shanghai")!).hasSuffix("+08:00"),
              "Timestamp follows the supplied time zone")
        check(intentLine.contains("phase=intent") && intentLine.contains("axpress=pending"), "Intent line is marked pending")
        check(resultLine.contains("phase=result") && resultLine.contains("axpress=0(success)"), "Result line carries the AXPress code")
        check(MuseAlwaysAudit.pressResult(code: -25204) == "-25204(failed)", "A failed press code is recorded as failed")
        for field in ["route=direct-button", "label=\"Always allow\"", "pid=4321", "fp=ab12ab12ab12 ", "version=0.7.2(18)",
                      "card=\"Approval request for Computer control 'quoted' second line\""] {
            check(intentLine.contains(field) && resultLine.contains(field), "Audit line records \(field)")
        }
        check(!intentLine.contains("\n") && intentLine.filter({ $0 == "\"" }).count == 4, "Audit line is one line with safe quoting")
        let dropdownEntry = MuseAlwaysAudit.Entry(phase: .intent, time: when, route: .dropdown, label: "始终允许", summary: "s",
            fingerprint: "ff", pid: 1, result: "pending", version: "v")
        check(MuseAlwaysAudit.line(dropdownEntry, timeZone: zone).contains("route=dropdown label=\"始终允许\""),
              "Dropdown route and Chinese label are recorded")
        check(MuseAlwaysAudit.mayPress(intentWritten: true) && !MuseAlwaysAudit.mayPress(intentWritten: false),
              "No audit record, no Always press")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("muse-always-audit-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let auditFile = RuntimeLog(url: folder.appendingPathComponent(MuseAlwaysAudit.fileName))
        func write(_ log: RuntimeLog, _ line: String) -> Bool { (try? log.append(line)) != nil }
        check(write(auditFile, intentLine) && write(auditFile, resultLine), "Audit lines can be appended to a dedicated file")
        let stored = (try? String(contentsOf: auditFile.url, encoding: .utf8)) ?? ""
        check(stored == intentLine + "\n" + resultLine + "\n", "The audit file is append-only, one line per record")
        check(MuseAlwaysAudit.fileName == "AutoApprove-always-allow.log", "Dedicated audit file name")
        let blockedFile = RuntimeLog(url: auditFile.url.appendingPathComponent("nested/audit.log"))
        check(!write(blockedFile, intentLine) && !MuseAlwaysAudit.mayPress(intentWritten: write(blockedFile, intentLine)),
              "An unwritable audit file reports failure and blocks the press")

        // Offline dropdown sequence with fake closures.
        final class Fake {
            var calls: [String] = []
            var reads: [MuseMenuRead] = []
            var precheckFailsAt: Int?
            var prechecks = 0
            var opener = true, always = true, collapse = true, allow = true, audit = true, hasAllow = true
            func operations() -> MuseDropdownOperations {
                MuseDropdownOperations(
                    precheck: { self.prechecks += 1; return self.precheckFailsAt != self.prechecks },
                    pressOpener: { self.calls.append("opener"); return self.opener },
                    readMenu: { self.reads.isEmpty ? .closed : self.reads.removeFirst() },
                    auditIntent: { self.calls.append("audit:\($0)"); return self.audit },
                    pressAlways: { self.calls.append("always:\($0)"); return self.always },
                    collapse: { self.calls.append("collapse"); return self.collapse },
                    pressAllow: hasAllow ? { self.calls.append("allow"); return self.allow } : nil)
            }
        }
        let menu = MuseMenuRead.open([.init(label: "Allow once", pressable: true), .init(label: "Always allow", pressable: true)])
        let noAlways = MuseMenuRead.open([.init(label: "Allow once", pressable: true), .init(label: "Ask every time", pressable: true)])
        func fake(_ reads: [MuseMenuRead], _ tune: (Fake) -> Void = { _ in }) -> (Fake, MuseDropdownWorkflow.Report) {
            let f = Fake(); f.reads = reads; tune(f)
            return (f, MuseDropdownWorkflow.run(f.operations()))
        }
        var (f, r) = fake([menu, menu])
        check(r.outcome == .always(label: "Always allow") && f.calls == ["opener", "audit:Always allow", "always:1"],
              "Stable menu with one Always item: audit, then one press")
        (f, r) = fake([.closed, menu, noAlways, menu, menu])
        check(r.outcome == .always(label: "Always allow") && f.calls.last == "always:1",
              "The menu must be read identically twice in a row")
        (f, r) = fake([], { $0.precheckFailsAt = 1 })
        check(r.outcome == .unsent("展开前复核未通过，未发送动作") && f.calls.isEmpty, "Failed pre-check presses nothing")
        (f, r) = fake([menu, menu], { $0.opener = false })
        check({ if case .skip = r.outcome { return true }; return false }() && f.calls == ["opener"],
              "Unconfirmed opener press skips the card without further presses")
        (f, r) = fake([menu, menu], { $0.precheckFailsAt = 2 })
        check({ if case .skip = r.outcome { return true }; return false }() && f.calls == ["opener"],
              "A failed re-check after opening presses nothing more")
        (f, r) = fake([noAlways, noAlways, .closed, .closed])
        check(r.outcome == .task && f.calls == ["opener", "collapse", "allow"], "No Always item: collapse, confirm closed, press Allow")
        (f, r) = fake([noAlways, noAlways, .closed, noAlways, .closed, noAlways, .closed, noAlways, .closed, noAlways])
        check({ if case .skip = r.outcome { return true }; return false }() && f.calls == ["opener", "collapse"],
              "Unconfirmed collapse skips the card and never presses Allow")
        (f, r) = fake([noAlways, noAlways, .closed, .closed], { $0.collapse = false })
        check({ if case .skip = r.outcome { return true }; return false }() && !f.calls.contains("allow"),
              "A failed collapse press never presses Allow")
        (f, r) = fake([noAlways, noAlways, .closed, .closed], { $0.hasAllow = false })
        check({ if case .skip = r.outcome { return true }; return false }() && f.calls == ["opener", "collapse"],
              "No independent Allow button: collapse and skip")
        let twoItems = MuseMenuRead.open([.init(label: "Always allow", pressable: true), .init(label: "始终允许", pressable: true)])
        (f, r) = fake([twoItems, twoItems, .closed, .closed])
        check(r.outcome == .task && !f.calls.contains { $0.hasPrefix("always") }, "Two Always items are ambiguous: fall back to Allow")
        let broadItem = MuseMenuRead.open([.init(label: "Always allow for all apps", pressable: true)])
        (f, r) = fake([broadItem, broadItem, .closed, .closed])
        check(r.outcome == .task && !f.calls.contains { $0.hasPrefix("always") }, "A broader menu label is not Always Allow")
        let disabledItem = MuseMenuRead.open([.init(label: "Always allow", pressable: false)])
        (f, r) = fake([disabledItem, disabledItem, .closed, .closed])
        check(r.outcome == .task && !f.calls.contains { $0.hasPrefix("always") }, "A disabled Always item falls back to Allow")
        (f, r) = fake([menu, menu, .closed, .closed], { $0.audit = false })
        check(r.outcome == .task && f.calls == ["opener", "audit:Always allow", "collapse", "allow"],
              "Audit failure in the dropdown: no Always press, fall back to Allow")
        (f, r) = fake([menu, menu], { $0.always = false })
        check({ if case .skip = r.outcome { return true }; return false }() && f.calls.filter { $0.hasPrefix("always") }.count == 1
            && !f.calls.contains("allow"), "A failed Always item press is not repeated and not followed by Allow")
        (f, r) = fake([])
        check(r.outcome == .skip("菜单未出现，已跳过") && f.calls == ["opener"], "A menu that never appears is not collapsed blindly")
        (f, r) = fake([.unreadable, .unreadable, .unreadable, .unreadable, .unreadable, .unreadable, .unreadable, .unreadable,
                       .closed, .closed])
        check(r.outcome == .skip("菜单未稳定，已收起并跳过") && f.calls == ["opener", "collapse"],
              "An unreadable menu is collapsed and the card skipped")
        (f, r) = fake([menu, noAlways, menu, noAlways, menu, noAlways, menu, noAlways, .closed, .closed])
        check({ if case .skip = r.outcome { return true }; return false }() && !f.calls.contains { $0.hasPrefix("always") }
            && !f.calls.contains("allow"), "A menu that keeps changing is never acted on")
        nodes = original

        for text in ["payment", "send message", "production approval", "付款", "发消息", "生产批准"] {
            nodes = original
            add(first, "AXStaticText", text)
            let strict = MuseApprovalPolicy.inspect(nodes, webArea: web, strengths: ordinary)
            check(strict.cards.map(\.allow) == [secondAllow] && strict.redline == 2,
                  "Existing redline remains hard blocked: \(text)")
        }
        check(MuseApprovalPolicy.isMainChat(URL(string: "https://muse.ai/")!), "Verified origin and main path")
        for other in ["https://muse.ai/thread/new", "https://muse.ai/thread/123", "https://muse.ai.example.com/",
                      "http://muse.ai/", "https://other.example/"] {
            check(!MuseApprovalPolicy.isMainChat(URL(string: other)!), "No candidate outside Muse main route: \(other)")
        }
        check(MuseOwnership.accepts(descendsFromWindow: true, sameProcess: true, reportedOwner: .application),
            "Observed AXApplication fallback is compatible with positive window-subtree proof")
        check(!MuseOwnership.accepts(descendsFromWindow: false, sameProcess: true, reportedOwner: .application),
            "Same app or PID alone cannot establish ownership")
        check(!MuseOwnership.accepts(descendsFromWindow: true, sameProcess: true, reportedOwner: .other),
            "Contradictory second-window ownership fails closed")
        check(!MuseOwnership.accepts(descendsFromWindow: true, sameProcess: false, reportedOwner: .unavailable),
            "Child from a different process cannot be pressed")

        check(MuseOwnership.diagnostic(attribute: "AXWindow", role: "AXWindow", subrole: "AXStandardWindow", pid: 20, equalsExpected: false)
            == "AXWindow=AXWindow/AXStandardWindow pid=20 等于预期窗口=false"
            && MuseOwnership.diagnostic(attribute: "AXTopLevelUIElement", role: nil, subrole: nil, pid: nil, equalsExpected: nil)
            == "AXTopLevelUIElement=不可读"
            && MuseOwnership.diagnostic(attribute: "AXWindow", role: nil, subrole: nil, pid: 20, equalsExpected: false)
            == "AXWindow=角色不可读 pid=20 等于预期窗口=false",
              "Ownership diagnostics name role, subrole, pid and equality, and carry no titles")
        check(!MuseOwnership.accepts(descendsFromWindow: true, sameProcess: true, reportedOwner: .other)
            && MuseOwnership.accepts(descendsFromWindow: true, sameProcess: true, reportedOwner: .expectedWindow)
            && MuseOwnership.accepts(descendsFromWindow: true, sameProcess: true, reportedOwner: .unavailable),
              "Adding diagnostics does not change the ownership decision")
        // Dead owner reference, as read live on 2026-12-14: the control's AXWindow was an object of the
        // Muse process whose role read failed with kAXErrorInvalidUIElement, while the control itself
        // sat inside the freshly verified window subtree.
        typealias Own = MuseOwnership
        check(Own.classify(equalsExpected: false, isApplication: false, roleReadInvalidElement: true, ownerInSameProcess: true) == .invalid,
              "A destroyed owner object of the same process is classified as invalid")
        check(Own.accepts(descendsFromWindow: true, sameProcess: true, reportedOwner: .invalid),
              "An invalid owner is accepted when the control is in the verified subtree and in the Muse process")
        check(!Own.accepts(descendsFromWindow: false, sameProcess: true, reportedOwner: .invalid)
            && !Own.accepts(descendsFromWindow: true, sameProcess: false, reportedOwner: .invalid),
              "An invalid owner never replaces the subtree proof or the process check")
        check(Own.classify(equalsExpected: false, isApplication: false, roleReadInvalidElement: false, ownerInSameProcess: true) == .other
            && !Own.accepts(descendsFromWindow: true, sameProcess: true, reportedOwner: .other),
              "A readable different window, a timeout or any other error is still refused")
        check(Own.classify(equalsExpected: false, isApplication: false, roleReadInvalidElement: true, ownerInSameProcess: false) == .other,
              "An invalid owner from another process is refused")
        check(Own.classify(equalsExpected: true, isApplication: false, roleReadInvalidElement: true, ownerInSameProcess: false) == .expectedWindow
            && Own.classify(equalsExpected: false, isApplication: true, roleReadInvalidElement: false, ownerInSameProcess: true) == .application
            && Own.classify(equalsExpected: false, isApplication: true, roleReadInvalidElement: false, ownerInSameProcess: false) == .other,
              "Existing classifications are unchanged")
        check(Own.invalidNote == "所属窗口引用已失效，按读不到处理", "Taking this path leaves a distinct log note")
        let root = PromptWindowIdentity(pid: 20, accessibilityID: 62)
        var firstKey = root
        firstKey.cardFingerprint = result.cards[0].fingerprint
        var secondKey = root
        secondKey.cardFingerprint = result.cards[1].fingerprint
        var gate = DetectionGate()
        for attempt in 0...5 {
            let t = Double(attempt * 28)
            check(!gate.observe("one", promptID: firstKey, contentKey: unchanged, now: t),
                  "Every real attempt starts with a single non-authorizing observation")
            check(gate.observe("one", promptID: firstKey, contentKey: unchanged, now: t + 1), "The second stable read is ready")
            gate.clicked(firstKey, method: .accessibility, now: t + 1)
            gate.succeeded(firstKey)
        }
        var limit = 0
        check(!gate.observe("one", promptID: firstKey, contentKey: unchanged, now: 170, onReclickLimit: { limit += 1 })
            && limit == 1, "First plus five hard limit, logged once")
        check(!gate.observe("one", promptID: firstKey, contentKey: unchanged, now: 771),
              "Cooldown recheck cannot return credits to the same card")
        check(!gate.observe("two", promptID: secondKey, now: 772) && gate.observe("two", promptID: secondKey, now: 773),
              "A second request in the same native window keeps a separate click budget")
        gate.clicked(secondKey, method: .accessibility, now: 773)
        let backoff = gate.preflightFailed(secondKey, method: .accessibility, now: 774)
        check(backoff.contains("2 秒") && !gate.observe("two", promptID: secondKey, now: 775),
              "Definitely unsent clicks retain existing finite backoff")
        check(!gate.observe("two", promptID: secondKey, now: 776) && gate.observe("two", promptID: secondKey, now: 777),
              "Retry still requires two new stable observations")
        gate.observeEmptyWindows([root]); gate.observeEmptyWindows([])
        check(!gate.observe("one", promptID: firstKey, now: 778), "An AX observation gap does not reset a capped card")
        gate.observeEmptyWindows([root]); gate.observeEmptyWindows([root])
        check(!gate.observe("one", promptID: firstKey, now: 779) && gate.observe("one", promptID: firstKey, now: 780),
              "Two verified empty observations release the card budget")

        let permit = RunPermit()
        check(permit.inputDispatchTime == nil && permit.authorizeInput() && permit.inputDispatchTime != nil,
              "Audit can distinguish actual dispatch from planned input")
        var evidence = MuseActionEvidence(id: 4, prompt: firstKey, fingerprint: unchanged, sentAt: Date())
        check(!evidence.observe(window: root, present: []), "One absent frame is not verified removal")
        evidence.interrupt()
        check(!evidence.observe(window: root, present: []), "Missing frame gap invalidates the removal streak")
        check(!evidence.observe(window: root, present: [unchanged]), "Present card cannot be recorded as dismissed")
        check(!evidence.observe(window: root, present: []) && evidence.observe(window: root, present: []),
              "Two complete same-window absence frames can be audited")
        do {
            let muse = PromptWindowIdentity(pid: 33, accessibilityID: 73)
            let pressedCard = twoCopies(sidebar: false).cards[0]
            var refused = MuseAlwaysDowngrade()
            refused.record(pressedCard, reason: "AXPress 返回 -25204")
            check(refused.contains(twoCopies(sidebar: false, inlineExtra: "users.messages.list").cards[0]),
                  "A failed Always press still counts after the details are opened")
            let expanded = twoCopies(sidebar: false, inlineExtra: "users.messages.list")
            var pressed = MuseActionEvidence(id: 5, prompt: pressedCard.gateIdentity(in: muse), fingerprint: pressedCard.fingerprint, sentAt: Date())
            func look(_ result: MuseApprovalPolicy.Result) -> Bool {
                pressed.observe(window: muse, present: Set(result.cards.map(\.fingerprint)), requests: result.requestKeys)
            }
            check(!look(expanded) && !look(expanded), "Expanding the details of a pressed card is not logged as its disappearance")
            let gone = twoCopies(inline: false, sidebar: false)
            check(!look(gone) && look(gone), "Its real disappearance is")
        }
        // Trigger: the sidebar copy wraps the names in bidi isolates and the main chat copy does not.
        do {
            func keys(_ question: String) -> Set<String> {
                gmailCard(question: question, description: "Yo 想要查看邮件。").0.requestKeys
            }
            let plain = keys("允许Yo在Gmail中搜索邮件？"), wrapped = keys("允许Yo在\u{2068}Gmail\u{2069}中\u{2068}搜索邮件\u{2069}？")
            check(plain.count == 1 && plain == wrapped, "Isolates do not turn two copies into two requests")
            check(plain != keys("允许Yo在Gmail中查看日历？"), "Different questions stay different requests")
        }
        // Scrolling an off-window card into view (build 23).
        func decide(_ policy: MuseScrollPolicy, _ fingerprint: String = "new", unique: Bool = true, detectOnly: Bool = false,
                    couldPress: Bool = true, idle: TimeInterval = 60, now: TimeInterval = 20) -> MuseScrollPolicy.Decision {
            policy.decide(request: fingerprint, unique: unique, detectOnly: detectOnly, couldPress: couldPress, idle: idle, now: now)
        }
        func refused(_ decision: MuseScrollPolicy.Decision) -> Bool { if case .refuse = decision { return true }; return false }
        func waits(_ decision: MuseScrollPolicy.Decision) -> Bool { if case .wait = decision { return true }; return false }
        var scroll = MuseScrollPolicy()
        check(refused(decide(scroll)), "Nothing is scrolled before a complete read")
        scroll.observe(present: ["old"], now: 0)
        scroll.observe(present: ["old", "new"], now: 10)
        check(refused(decide(scroll, "old")), "A card already there when scanning started has an unknown age and is left alone")
        check(decide(scroll) == .scroll, "A card that arrived during this run may be scrolled when the Mac is idle")
        check(waits(decide(scroll, idle: 0)) && waits(decide(scroll, idle: 29.9)), "Nothing is scrolled while the Mac is in use")
        check(decide(scroll, idle: MuseScrollPolicy.idleSeconds) == .scroll, "The idle limit itself is enough")
        check(refused(decide(scroll, detectOnly: true)), "Recognise-only mode never scrolls")
        check(refused(decide(scroll, unique: false)), "Cards with the same content are ambiguous and are not scrolled")
        check(decide(scroll, now: 10 + MuseScrollPolicy.maxAge) == .scroll && refused(decide(scroll, now: 11 + MuseScrollPolicy.maxAge)),
              "A card first seen too long ago counts as left over")
        do {
            // Trigger: a card on hold, in quarantine, backing off or out of presses moves out of the window.
            let id = PromptWindowIdentity(pid: 5, accessibilityID: 6, cardFingerprint: "new")
            var held = DetectionGate()
            check(held.couldPress(id, now: 0), "An untouched card could be pressed")
            held.clicked(id, method: .accessibility, now: 0); held.succeeded(id)
            check(!held.couldPress(id, now: 25) && held.couldPress(id, now: 26), "Not during the hold after a press")
            held.skipCard(id, method: .accessibility, now: 30)
            check(!held.couldPress(id, now: 629) && held.couldPress(id, now: 630), "Not in quarantine")
            var backing = DetectionGate()
            backing.clicked(id, method: .accessibility, now: 0)
            _ = backing.preflightFailed(id, method: .accessibility, now: 0)
            check(!backing.couldPress(id, now: 1.9) && backing.couldPress(id, now: 2), "Not while backing off")
            var spent = DetectionGate()
            for press in 0..<6 {
                let start = Double(press * 30)
                _ = spent.observe("a", promptID: id, now: start); _ = spent.observe("a", promptID: id, now: start + 1)
                spent.clicked(id, method: .accessibility, now: start + 1); spent.succeeded(id)
            }
            check(!spent.couldPress(id, now: 200) && !spent.couldPress(id, now: 5_000), "Never once all six presses are used")
            check(waits(decide(scroll, couldPress: false)), "Such a card is not scrolled")
            // Trigger: card A is in the window on a retry wait of 2 s while card B is outside it.
            var soon = DetectionGate()
            check(!soon.retriesSoon(id, now: 0), "An untouched card is not in a retry wait")
            for (failure, delay) in [2.0, 5, 15, 600].enumerated() {
                let start = Double(failure * 100)
                soon.clicked(id, method: .accessibility, now: start)
                _ = soon.preflightFailed(id, method: .accessibility, now: start)
                check(soon.retriesSoon(id, now: start + 1) == (delay < 600), "Only a short retry wait keeps other cards from being scrolled to \(delay)")
                check(!soon.retriesSoon(id, now: start + delay), "The wait ends \(delay)")
            }
            soon.skipCard(id, method: .accessibility, now: 1_000)
            check(!soon.retriesSoon(id, now: 1_001) && !spent.retriesSoon(id, now: 200), "Quarantine and a spent budget do not count as soon")
            var both = DetectionGate()
            both.clicked(id, method: .accessibility, now: 0)
            _ = both.preflightFailed(id, method: .accessibility, now: 0)
            both.skipCard(id, method: .accessibility, now: 0.5)
            check(!both.retriesSoon(id, now: 1), "Quarantine wins over a retry wait")
        }
        scroll.willScroll("new")
        check(refused(decide(scroll)), "One card is scrolled at most once, whatever the scroll returned")
        scroll.observe(present: [], now: 21)
        scroll.observe(present: [], now: 22)
        scroll.observe(present: ["new"], now: 23)
        check(refused(decide(scroll, now: 24)), "Leaving and returning to the tree does not earn a second scroll")
        scroll.restart()
        scroll.observe(present: [], now: 30)
        scroll.observe(present: ["new", "other"], now: 31)
        check(refused(decide(scroll, now: 32)), "Pausing and starting again does not earn a second scroll")
        check(decide(scroll, "other", now: 32) == .scroll, "One used-up card does not block another")
        scroll.pressed("new")
        scroll.observe(present: [], now: 40)
        scroll.observe(present: ["new"], now: 41)
        check(refused(decide(scroll, now: 42)), "One missed read after a press does not make the card new")
        scroll.observe(present: [], now: 43)
        scroll.observe(present: ["new"], now: 44)
        scroll.observe(present: [], now: 45)
        check(refused(decide(scroll, now: 46)), "Missed reads only count in a row")
        scroll.observe(present: [], now: 46)
        scroll.observe(present: ["new"], now: 47)
        check(decide(scroll, now: 48) == .scroll, "After a press and two complete reads without it, a card with the same text is new")
        // Trigger: Computer control cards share one question. One was scrolled and then answered by the user.
        scroll.willScroll("new")
        scroll.observe(present: [], now: 50)
        scroll.observe(present: [], now: 51)
        scroll.observe(present: ["new"], now: 51 + MuseScrollPolicy.forgetAfter - 1)
        check(refused(decide(scroll, now: 651)), "A short absence does not earn a second scroll")
        scroll.observe(present: [], now: 700)
        scroll.observe(present: [], now: 701)
        scroll.restart()
        scroll.observe(present: [], now: 1290)
        scroll.observe(present: ["new"], now: 1301)
        check(refused(decide(scroll, now: 1302)), "Time during a pause does not count as absence")
        scroll.observe(present: [], now: 1310)
        scroll.observe(present: [], now: 1311)
        scroll.observe(present: ["new"], now: 1311 + MuseScrollPolicy.forgetAfter)
        check(decide(scroll, now: 1912) == .scroll, "A used-up scroll does not disable scrolling for good")
        // Trigger: the user touches the mouse between the decision and the scroll.
        for attempt in 1...MuseScrollPolicy.maxUnsent {
            check(decide(scroll, now: 1912) == .scroll, "A scroll that was never sent is given back \(attempt)")
            scroll.willScroll("new")
            scroll.notSent("new")
        }
        if case .refuse(let reason) = decide(scroll, now: 1912) {
            check(reason.contains("未能发送"), "Attempts that never send anything end, and the reason says so")
        } else { check(false, "Attempts that never send anything end") }
        // Trigger: the user answers that card; hours later another card asks the same question.
        scroll.observe(present: [], now: 1920)
        check(refused(decide(scroll, now: 1920)), "One missed read does not give the attempts back")
        scroll.observe(present: [], now: 1921)
        scroll.observe(present: ["new"], now: 1922)
        check(decide(scroll, now: 1923) == .scroll, "The next card does not inherit attempts that sent nothing")
        scroll.willScroll("new"); scroll.notSent("new")
        scroll.observe(present: [], now: 1930); scroll.observe(present: [], now: 1931)
        scroll.observe(present: ["new"], now: 1932)
        for _ in 1..<MuseScrollPolicy.maxUnsent { scroll.willScroll("new"); scroll.notSent("new") }
        check(decide(scroll, now: 1933) == .scroll, "Its count starts from zero")
        scroll.willScroll("new")
        scroll.observe(present: [], now: 1940); scroll.observe(present: [], now: 1941)
        scroll.observe(present: ["new"], now: 1942)
        check(refused(decide(scroll, now: 1943)), "A scroll that was sent after failed attempts is not forgotten early")
        if case .refuse(let reason) = decide(scroll, "unread", now: 1912) {
            check(!reason.contains("已存在"), "A card that has not been read completely is not called left over")
        }
        var restarted = MuseScrollPolicy()
        restarted.observe(present: [], now: 0)
        restarted.observe(present: ["new"], now: 1)
        restarted.restart()
        restarted.observe(present: ["new"], now: 2)
        check(refused(decide(restarted, now: 3)), "A card that outlived a pause has an unknown age")
        func scrollFixture(sidebar: Int, chat: Int, text: String = "Read the name of the active application") -> (MuseApprovalPolicy.Result, [MuseCardNode]) {
            nodes = []
            let window = add(nil, "AXWindow"), web = add(window, "AXWebArea", "Hatch")
            for (place, number) in [(add(web, "AXGroup", "聊天消息"), chat), (add(web, "AXGroup", "需要审核"), sidebar)] {
                for _ in 0..<number {
                    let card = add(place, "AXGroup", "Computer control的批准请求")
                    add(card, "AXStaticText", text)
                    add(card, "AXButton", "此任务内允许")
                    add(card, "AXButton", "拒绝")
                }
            }
            return (MuseApprovalPolicy.inspect(nodes, webArea: web, strengths: ordinary), nodes)
        }
        func chosenPlace(_ fixture: (MuseApprovalPolicy.Result, [MuseCardNode])) -> String? {
            guard let id = fixture.0.cards.first?.requestKey,
                  let copy = MuseScrollPolicy.copy(of: id, cards: fixture.0.cards, nodes: fixture.1) else { return nil }
            return MuseApprovalPolicy.inSidebar(copy.container, nodes: fixture.1) ? "sidebar" : "chat"
        }
        check(chosenPlace(scrollFixture(sidebar: 0, chat: 1)) == "chat", "A card only in the chat is scrolled there")
        check(chosenPlace(scrollFixture(sidebar: 1, chat: 1)) == "sidebar", "A request shown twice is scrolled in the sidebar, not in the chat")
        nodes = []
        do {
            let window = add(nil, "AXWindow"), web = add(window, "AXWebArea", "Hatch")
            let chat = add(web, "AXGroup", "Computer control的批准请求"), side = add(add(web, "AXGroup", "需要审核"), "AXGroup", "Computer control的批准请求")
            for (card, label) in [(chat, "此任务内允许"), (side, "始终允许")] {
                add(card, "AXStaticText", "Read the name of the active application"); add(card, "AXButton", label); add(card, "AXButton", "拒绝")
            }
            check(chosenPlace((MuseApprovalPolicy.inspect(nodes, webArea: web, strengths: ordinary), nodes)) == "chat", "Only a copy with an ordinary Allow is scrolled to")
        }
        check(chosenPlace(scrollFixture(sidebar: 0, chat: 2)) == nil && chosenPlace(scrollFixture(sidebar: 2, chat: 1)) == nil,
              "Two same-text cards in one place are ambiguous")
        let redScroll = scrollFixture(sidebar: 1, chat: 1, text: "Send the draft").0
        check(redScroll.cards.isEmpty && redScroll.redline == 2, "A red-lined card is never offered for scrolling or pressing")
        do {
            // Trigger: a card that was there when scanning started gets its details opened, then moves out of the window.
            let closed = twoCopies(sidebar: false), opened = twoCopies(sidebar: false, inlineExtra: "users.messages.list")
            check(closed.cards[0].fingerprint != opened.cards[0].fingerprint, "Opening details changes the fingerprint")
            var policy = MuseScrollPolicy()
            for time in 0..<4 { policy.observe(present: (time < 2 ? closed : opened).requestKeys, now: Double(time)) }
            check(refused(decide(policy, opened.cards[0].requestKey)), "A left-over card does not look new after its details are opened")
            // Trigger: a card is scrolled once and then its details are opened.
            var once = MuseScrollPolicy()
            once.observe(present: [], now: 0)
            once.observe(present: closed.requestKeys, now: 1)
            check(decide(once, closed.cards[0].requestKey) == .scroll, "A new request may be scrolled")
            once.willScroll(closed.cards[0].requestKey)
            for time in 2..<5 { once.observe(present: opened.requestKeys, now: Double(time)) }
            check(refused(decide(once, opened.cards[0].requestKey)), "Opening details does not earn a second scroll")
            // Trigger: AXPress reports success but the card stays, and then it moves out of the window again.
            policy.pressed(opened.cards[0].requestKey)
            once.pressed(closed.cards[0].requestKey)
            policy.observe(present: closed.requestKeys, now: 6)
            once.observe(present: closed.requestKeys, now: 6)
            check(refused(decide(policy, closed.cards[0].requestKey)) && refused(decide(once, closed.cards[0].requestKey)),
                  "A pressed card that is still there is not a new card")
            // One copy red-lined blocks the other, so neither is offered.
            let mixed = twoCopies(sidebarExtra: "Send the draft")
            check(mixed.cards.isEmpty && mixed.redline > 0, "A red line on one copy leaves nothing to scroll")
        }
        // Trigger: 最后 ("last") was exempt from the joining words, and so was "and finally do …".
        for text in ["允许Yo查看集群最后关机？", "允许Yo查看账单最后结掉？", "允许Yo搜索酒店最后订一间？", "允许Yo查看菜单最后点餐？", "允许Yo查看简历最后录用王芳？", "允许Yo查看列表今后发货？", "允许Yo查看列表最后一键关机？"] {
            check(Eligible.block([text], question: text) != nil, "Finally doing something is more than a read: \(text)")
        }
        for text in ["允许Yo查看最后3封邮件？", "允许Yo查看今后一周的日程？", "允许Yo读取最后的消息？", "允许Yo搜索与租约相关的邮件？", "Yo 想要搜索与租约有关的邮件，以便回答你的问题。", "Find the latest email from Anna to answer your question"] {
            check(Eligible.block([text], question: text) == nil && Eligible.unfamiliar([text], question: text).isEmpty, "An everyday read: \(text) \(Eligible.block([text], question: text) ?? "")")
        }
        // Trigger: "Description" was taken for the name of a typed value and hid the task behind it.
        for name in ["Description", "Summary", "Notes", "描述", "备注"] {
            check(!Eligible.unfamiliar([readQuestion, name, "Reboot the server"], question: readQuestion).isEmpty, "The description is judged: \(name)")
        }
        check(Eligible.unfamiliar([readQuestion, "Search", "lease renewal", "正文", "明天见"], question: readQuestion).isEmpty, "A search value is not")
        // A foreign name or a quoted search term does not make a sentence unreadable.
        for text in ["Read emails from Дмитрий Иванович", "搜索“договор аренды”"] {
            check(CardRuling.judge([text], question: text, connector: "Gmail", strengths: ordinary).stop == nil, "Readable: \(text)")
        }
        // A verdict is remembered for the same text and settings, and only for those.
        do {
            func press(_ text: String, _ strengths: StrengthSettings) -> Int {
                MuseApprovalPolicy.inspect([MuseCardNode(parent: nil, role: "AXWindow", labels: []), MuseCardNode(parent: 0, role: "AXWebArea", labels: ["Hatch"]),
                                            MuseCardNode(parent: 1, role: "AXGroup", labels: ["Gmail的批准请求"]), MuseCardNode(parent: 2, role: "AXStaticText", labels: [text]),
                                            MuseCardNode(parent: 2, role: "AXButton", labels: ["此任务内允许"]), MuseCardNode(parent: 2, role: "AXButton", labels: ["拒绝"])], webArea: 1, strengths: strengths).cards.count
            }
            for _ in 0..<3 {
                check(press("Allow Yo to call Anna?", ordinary) == 1 && press("Allow Yo to call Anna?", StrengthSettings()) == 0 && press("Allow Yo to pay Anna?", ordinary) == 0, "Settings and text are never mixed up")
            }
            for number in 0..<200 { check(press("Allow Yo to \(number % 2 == 0 ? "view" : "pay") invoice \(number)?", ordinary) == (number % 2 == 0 ? 1 : 0), "also with many cards") }
        }
        // Look-alike letters, Traditional Chinese and gaps between letters hide nothing from the red line.
        for text in ["Ѕend the draft", "Sеnd the draft", "рау the bill", "S e n d the draft", "S  e  n  d  the  draft", "B u y a ticket", "M o v \u{2068}e\u{2069} €9.99 to savings", "P a y I will", "S\u{3000}e\u{3000}n\u{3000}d it", "S-e-n-d the draft", "P a y the bill", "ΡΑΥ the bill", "發送草稿給王芳", "支付帳單", "轉發給客戶", "退訂郵件", "取消訂閱", "部署到生產環境"] {
            check(!RuntimeApprovalPolicy.permits([text]) && !RuntimeApprovalPolicy.permits([readQuestion, text]), "Read as it looks: \(text)")
        }
        for text in ["Options a b c d", "Plan A - B - C", "Seite über Köln", "Read the page for Müller", "查看陳先生的文件", "読む", "Find emails from Анна", "Δt and μm values"] {
            check(RuntimeApprovalPolicy.permits([text]) && Script.disguised(text) == nil, "Nothing hidden here: \(text)")
        }
        // Mixed alphabets and other languages are left alone, also when unfamiliar wording is relaxed.
        for texts in [[readQuestion, "Frоb the list"], [readQuestion, "ꜰrob the list"], [readQuestion, "下書きを確認する"], [readQuestion, "메일을 확인하기"], [readQuestion, "Проверить почту"], [readQuestion, "查看這個郵件"],
                      ["允許Yo搜尋郵件？"]] {
            var all = StrengthSettings()
            for category in StrengthCategory.allCases { all[category] = .relaxed }
            let ruling = CardRuling.judge(texts, question: texts[0], connector: "Gmail", strengths: all)
            check(ruling.stop?.unreadable == true && ruling.stop?.category == .unfamiliar && !ruling.unfamiliar.isEmpty && ruling.stop?.note.contains("任何强度都不点") == true, "Left alone and recorded: \(texts)")
        }
        for texts in [[readQuestion, "Find emails from Анна Петрова"], ["Allow Yo to search the web?", "Search", "下書きを確認する"], ["允许Yo查看陳麗的邮件附件？"], ["Allow Yo to read the page about Köln?"]] {
            check(CardRuling.judge(texts, question: texts[0], connector: "Gmail", strengths: StrengthSettings()).stop?.unreadable != true, "A foreign name or a typed value is fine: \(texts)")
        }

        // Cards that wait for the user: a count and one notification each, without the text of the card.
        do {
            let strict = StrengthSettings()
            func waiting(_ texts: [String], label: String = "Gmail的批准请求") -> [WaitingCard] {
                var tree = [MuseCardNode(parent: nil, role: "AXWindow", labels: []), MuseCardNode(parent: 0, role: "AXWebArea", labels: ["Hatch"]), MuseCardNode(parent: 1, role: "AXGroup", labels: [label])]
                tree += texts.map { MuseCardNode(parent: 2, role: "AXStaticText", labels: [$0]) } + ["此任务内允许", "拒绝"].map { MuseCardNode(parent: 2, role: "AXButton", labels: [$0]) }
                return MuseApprovalPolicy.inspect(tree, webArea: 1, strengths: strict).waiting
            }
            check(waiting([readQuestion]).isEmpty, "A card that gets pressed does not wait")
            check(waiting([readQuestion, "Pay the bill"]).map(\.isRedLine) == [true] && waiting([readQuestion, "Call Anna"]).map(\.reason) == ["措辞未识别"]
                && waiting(["Share the file"]).map(\.reason) == ["发布与张贴"] && waiting(["Share the file"]).map(\.connector) == ["Gmail"], "The reason and the connector are known")
            let pay = waiting([readQuestion, "Pay Bob $20 for the secret gift"])[0], call = waiting(["Allow Yo to call Anna?"], label: "Slack的批准请求")[0]
            var notice = WaitingNotice()
            check(notice.observe([pay], now: 0) == nil && notice.count == 1 && WaitingNotice.badge(notice.count) == " 1", "A card counts at once and is announced a little later")
            check(notice.observe([pay], now: 9) == nil, "The user may be answering it")
            let message = notice.observe([pay], now: 10)
            check(message?.title == "Gmail 的请求在等你" && message?.body.contains("付款") == true, "After ten seconds there is one notification")
            check(["Bob", "20", "gift"].allSatisfy { message.map { $0.title + $0.body }?.contains($0) == false }, "It does not repeat the text of the card")
            check(notice.observe([pay], now: 60) == nil && notice.observe([pay], now: 4_000) == nil, "One notification per card")
            check(notice.observe([pay, call], now: 4_001) == nil && notice.observe([pay, call], now: 4_011)?.title == "Slack 的请求在等你" && WaitingNotice.badge(notice.count) == " 2", "A second card has its own")
            check(notice.observe([], now: 4_012) == nil && notice.count == 2, "One read without it does not make a card gone")
            check(notice.observe([], now: 4_013) == nil && notice.count == 0 && WaitingNotice.badge(notice.count).isEmpty, "Two complete reads do, as everywhere else")
            check(notice.observe([pay], now: 4_100) == nil && notice.observe([pay], now: 4_110) != nil, "A card that comes back is a new one")
            var busy = WaitingNotice()
            _ = busy.observe([pay], now: 0); _ = busy.observe([pay], now: 10)
            _ = busy.observe([pay, call], now: 11)
            check(busy.observe([pay, call], now: 25) == nil && busy.observe([pay, call], now: 40)?.title == "Slack 的请求在等你", "At most one notification in half a minute, and none is lost")
            var gone = WaitingNotice()
            _ = gone.observe([pay], now: 0)
            check(gone.observe([], now: 12) == nil && gone.observe([], now: 100) == nil, "A card answered in time is never announced")
            // Trigger: another request with the same question right after the first one was never announced.
            func same(_ text: String) -> [WaitingCard] { waiting([readQuestion, text]) }
            var second = WaitingNotice()
            _ = second.observe(same("Phone Anna"), now: 0); _ = second.observe(same("Phone Anna"), now: 10)
            _ = second.observe(same("Phone Bob"), now: 15)
            check(second.observe(same("Phone Bob"), now: 41) != nil, "Another text is another request")
            _ = second.observe([], now: 50); _ = second.observe([], now: 51)
            _ = second.observe(same("Phone Bob"), now: 80)
            check(second.observe(same("Phone Bob"), now: 90) != nil, "The same text again, after it was gone, is a new request")
            var left = WaitingNotice()
            _ = left.observe([pay], now: 0)
            check(left.unread(now: 30) == 1 && left.unread(now: 61) == 0, "Without a complete read for a minute nothing is known")
            check(twoCopies(inlineExtra: "Phone Anna", sidebarExtra: "Phone Anna", strengths: strict).waiting.count == 1 && twoCopies(inlineExtra: "Phone Anna", sidebarExtra: "Pay Bob", strengths: strict).waiting.map(\.isRedLine) == [true],
                  "The copy in the sidebar is the same request")
            let many = (0..<5).map { WaitingCard(requestKey: "\($0)", connector: "App\($0)", reason: "访问请求") }
            check(WaitingNotice.message(many).title == "5 个请求在等你" && WaitingNotice.message(many).body.components(separatedBy: "\n").count == 4, "Several cards share one short notification")
            check(WaitingNotice.message([WaitingCard(requestKey: "", connector: "a\nb", reason: "")]).title == "a b 的请求在等你", "A name cannot break the line")
        }
        // Found by FuzzChecks: the Unicode line separator broke one log entry into two lines.
        check(!gmailCard(question: readQuestion, description: "a\u{2028}b\u{85}c").0.cards[0].summary.contains { $0.isNewline }, "A card summary is one line")
        check(RuntimeLog.oneLine("a\u{2028}b\nc\r\nd\u{85}e") == "a b c d e", "A log entry is one line")
        check(MuseScrollPolicy.scrollAction == "AXScrollToVisible", "The only extra action is the scroll request")

        // Wording no rule knows: the card keeps its ordinary Allow, and its full text is kept for review.
        do {
            func unknown(_ question: String, _ description: String? = nil) -> (MuseApprovalPolicy.Result, UnknownCard?) {
                let result = gmailCard(question: question, description: description).0
                return (result, result.unknown.first)
            }
            for (question, description, term) in [(readQuestion, "Call Anna", "Call Anna"), ("允许Yo扩容集群？", nil, "允许Yo扩容集群"), ("Allow Yo to frobnicate the list?", nil, "Allow Yo to frobnicate the list"),
                                                  ("Allow Yo to view logs and restart the app?", nil, "Allow Yo to view logs and restart the app"),
                                                  ("Allow Yo to create a draft in Gmail?", "Create a draft. Phone Anna.", "Phone Anna"),
                                                  ("Allow Yo to create a draft and phone Anna?", nil, "Allow Yo to create a draft and phone Anna")] as [(String, String?, String)] {
                let (result, card) = unknown(question, description)
                check(result.cards.count == 1 && result.cards[0].allow != nil && result.cards[0].alwaysBlock != nil, "Unknown wording still gets the ordinary Allow, never Always allow: \(question)")
                check(result.unknown.count == 1 && card?.unknown == [term] && card?.connector == "Gmail" && card?.question == question && card?.mayPress == "allow",
                      "and is marked for review: \(question) \(card?.unknown ?? [])")
                check(card?.texts.contains(question) == true && description.map { text in card?.texts.contains { $0.contains(text) } == true } != false, "with the full text")
            }
            for (question, description) in [(readQuestion, nil), (readQuestion, "Yo 想要查看最新邮件"), ("Allow Yo to create a draft in Gmail?", nil), ("允许Yo在Gmail中删除草稿？", nil),
                                            ("允许Yo在Gmail中访问邮件？", nil), ("允许Yo操作你的电脑？", nil)] as [(String, String?)] {
                check(unknown(question, description).0.unknown.isEmpty, "Wording a rule knows is not recorded: \(question) \(unknown(question, description).1?.unknown ?? [])")
            }
            // A known word must not hide the rest of the sentence or the card.
            for (question, description, term) in [("Allow Yo to create a calendar event and surprise Anna?", nil, "surprise Anna"), ("Allow Yo to create an invoice and issue it to Acme?", nil, "issue it"),
                                                  ("Allow Yo to update the ticket and escalate it to Bob?", nil, "escalate"), ("Allow Yo to create a draft and fire it off?", nil, "fire it off"),
                                                  ("允许Yo修改预订并补差价？", nil, "补差价"), ("允许Yo添加王芳到群聊并打招呼？", nil, "打招呼"), (readQuestion, "deployments.create", "deployments.create"),
                                                  (readQuestion, "Delete the old drafts", "Delete the old drafts"), ("Allow Yo to use your computer to arrange dinner?", nil, "arrange dinner"),
                                                  ("Allow Yo to use your computer?", "Click Confirm in the bank app", "Click Confirm"), ("允许Yo操作你的电脑？", "在微信里回王芳说好的", "回王芳"),
                                                  ("Allow Yo to use Chrome to book the flight?", nil, "book the flight")] as [(String, String?, String)] {
                let found = unknown(question, description).1
                check(found?.unknown.contains { $0.contains(term) } == true, "A known word does not hide the rest: \(question) \(description ?? "") \(found?.unknown ?? [])")
            }
            // Rows, times and typed values are no actions.
            func rows(_ texts: [String]) -> [String] { Eligible.unfamiliar([readQuestion] + texts, question: readQuestion) }
            check(rows(["To", "bob@example.com", "Search", "lease renewal", "Message ID", "18f", "Time zone", "Europe/Berlin time", "Calendar ID", "风险", "刚刚", "2 minutes ago", "just now", "等待批准", "Title", "Lunch with Bob",
                        "Location", "Cafe near the park", "正文", "明天见"]).isEmpty, "Rows of the details are not recorded: \(rows(["Search", "lease renewal", "Message ID", "18f", "Time zone", "Europe/Berlin time", "Calendar ID", "风险", "刚刚", "2 minutes ago", "just now", "等待批准", "Title", "Lunch with Bob", "Location", "Cafe near the park", "正文", "明天见"]))")
            check(rows(["Action", "Call Anna"]) == ["Call Anna"] && rows(["操作", "呼叫王芳"]) == ["呼叫王芳"], "but the action row is")
            check(unknown("允许Yo创建和编辑文件？").0.unknown.isEmpty && unknown("Allow Yo to create and edit files?").0.unknown.isEmpty && unknown("Allow Yo to add events and reminders?").0.unknown.isEmpty,
                  "Two ordinary writes are known wording")
            for (question, description) in [("Allow Yo to send email in Gmail?", "Call Anna"), ("Share the file", "Call Anna")] {
                check(unknown(question, description).0.unknown.isEmpty, "A card that is not pressed is not recorded: \(question)")
            }
            let copies = twoCopies(sidebar: true, inlineExtra: "Call Anna")
            check(copies.unknown.count == 1 && copies.unknown[0].unknown == ["Call Anna"], "Two copies of one request are one record")
            check(twoCopies(inlineExtra: "Phone Anna", sidebarExtra: "Phone Bob").unknown.map(\.unknown) == [["Phone Bob"], ["Phone Anna"]], "Two requests with the same question stay two records")
            check(twoCopies(inlineExtra: "Call Anna", sidebarExtra: "Send the draft").unknown.isEmpty, "A red line on one copy leaves nothing to record")

            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("unknown-cards-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: folder) }
            let file = folder.appendingPathComponent(UnknownCardStore.fileName)
            func lines() -> [UnknownCard] {
                ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").compactMap { try? UnknownCardStore.decoder.decode(UnknownCard.self, from: Data($0.utf8)) }
            }
            var card = UnknownCard(connector: "Gmail", question: "允许Yo\u{2068}呼叫\u{2069}？", unknown: ["呼叫 \"5\""], texts: ["允许Yo\u{2068}呼叫\u{2069}？", "line one\nline 5 / two"], mayPress: "allow")
            let store = UnknownCardStore(url: file)
            check(store.record(card, app: "0.7.2(24)", time: Date(timeIntervalSince1970: 0)) == .saved, "A new card is saved")
            check(store.record(card, app: "0.7.2(24)", time: Date()) == .known, "The same card is saved once, not in every scan")
            check(lines().count == 1 && lines()[0].texts == card.texts && lines()[0].unknown == card.unknown && lines()[0].app == "0.7.2(24)", "Line breaks and invisible characters survive")
            check((try? FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int) == 0o600, "Only the user can read the file")
            card.texts[1] = "2 minutes ago"
            card.unknown[0] = "呼叫 \"7\""
            check(store.record(card, app: "", time: Date()) == .known, "Other numbers or known text are not new wording")
            card.unknown[0] = "Something else"
            check(store.record(card, app: "", time: Date()) == .saved && lines().count == 2, "Different wording is")
            check(UnknownCardStore(url: file).record(card, app: "", time: Date()) == .known, "After a restart it is still known")
            try? FileManager.default.removeItem(at: file)
            check(store.record(card, app: "", time: Date()) == .saved && lines().count == 1, "After the user deletes the file it is saved again")
            let small = UnknownCardStore(url: file, limit: 10)
            card.unknown[0] = "And another"
            check(small.record(card, app: "", time: Date()) == .full && small.record(card, app: "", time: Date()) == .known && lines().count == 1, "A full file is reported once and left as it is")
            try? FileManager.default.removeItem(at: file)
            check(small.record(card, app: "", time: Date()) == .saved, "and used again once there is room")
            // A file damaged by hand or by a full disk, readable by others.
            var damaged = try! Data(contentsOf: file)
            damaged.append(contentsOf: [0xFF, 0x0A]); damaged.append(Data("{\"a".utf8) + [0xFF] + Data("pp\":\"\"}\n".utf8)); damaged.append(Data("{\"cut".utf8))
            try! damaged.write(to: file)
            try! FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
            let reopened = UnknownCardStore(url: file)
            check(reopened.record(card, app: "", time: Date()) == .known, "A damaged line does not hide the others")
            card.unknown[0] = "After the damage"
            check(reopened.record(card, app: "", time: Date()) == .saved, "A new card is saved behind it")
            check(String(decoding: try! Data(contentsOf: file), as: UTF8.self).split(separator: "\n").last.map { $0.contains("After the damage") && $0.hasPrefix("{\"app") } == true, "on a line of its own")
            check((try? FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int) == 0o600, "and the file is private again")
            let link = folder.appendingPathComponent("link.jsonl")
            try! FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
            if case .failed = UnknownCardStore(url: link).record(card, app: "", time: Date()) {} else { check(false, "Only a regular file is read or written") }
            let blocked = UnknownCardStore(url: file.appendingPathComponent("no/folder"))
            if case .failed = blocked.record(card, app: "", time: Date()) {} else { check(false, "A failed write is reported") }
            check(blocked.record(card, app: "", time: Date()) == .known && blocked.record(card, app: "", time: Date() + 120) == .known, "once, not in every scan")
            let repaired = folder.appendingPathComponent("later"), later = UnknownCardStore(url: repaired.appendingPathComponent("cards.jsonl"))
            try! Data().write(to: repaired)
            if case .failed = later.record(card, app: "", time: Date()) {} else { check(false, "A file in place of the folder is a failure") }
            try! FileManager.default.removeItem(at: repaired)
            check(later.record(card, app: "", time: Date() + 120) == .saved, "A repaired folder is used after a minute")
        }

        print("PASS: \(count) Muse main-view card, redline, Always Allow, audit, dropdown, recovery and action-evidence checks")
    }
}
