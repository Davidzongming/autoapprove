import Foundation

/// The switch that lets Computer control cards have Always allow (0.7.3). Three promises:
///   1. switched off, every card is treated as in 0.7.2
///   2. switched on, only cards that clearly ask for Computer control gain anything
///   3. a real send, payment, unsubscribe or production change is never pressed, switched on or off
@main
struct ScreenControlChecks {
    enum Pressed: Int, Comparable {
        case nothing, allow, always
        static func < (a: Pressed, b: Pressed) -> Bool { a.rawValue < b.rawValue }
    }

    static var count = 0
    static func check(_ allowed: @autoclosure () -> Bool, _ description: String) {
        // Not a precondition: this program is built with -O, which drops its message.
        guard allowed() else { print("FAIL: \(description)"); exit(1) }
        lock.lock()
        count += 1
        lock.unlock()
    }
    private static let lock = NSLock()
    /// The settings on several threads; a failure stops the program like any other check.
    static func each<T>(_ items: [T], _ body: @escaping (T) -> Void) {
        DispatchQueue.concurrentPerform(iterations: items.count) { body(items[$0]) }
    }
    static let some = [combinations[0], combinations[combinations.count / 2], combinations[combinations.count - 1]]

    static let combinations = (0..<(1 << StrengthCategory.allCases.count)).map { bits -> StrengthSettings in
        var settings = StrengthSettings()
        for (offset, category) in StrengthCategory.allCases.enumerated() where bits & (1 << offset) != 0 { settings[category] = .relaxed }
        return settings
    }
    static func on(_ settings: StrengthSettings = StrengthSettings()) -> StrengthSettings {
        var settings = settings
        settings.screenAlways = true
        return settings
    }

    static let buttons = ["此任务内允许", "始终允许", "拒绝"]
    static func inspect(_ copies: [[String]], label: String = "Computer control的批准请求", buttons: [String] = buttons, _ strengths: StrengthSettings) -> MuseApprovalPolicy.Result {
        var nodes = [MuseCardNode(parent: nil, role: "AXWindow", labels: []), MuseCardNode(parent: 0, role: "AXWebArea", labels: ["Hatch"])]
        for texts in copies {
            let card = nodes.count
            nodes.append(MuseCardNode(parent: 1, role: "AXGroup", labels: [label]))
            for text in texts { nodes.append(MuseCardNode(parent: card, role: "AXStaticText", labels: [text])) }
            for button in buttons { nodes.append(MuseCardNode(parent: card, role: "AXButton", labels: [button])) }
        }
        return MuseApprovalPolicy.inspect(nodes, webArea: 1, strengths: strengths)
    }
    static func pressed(_ result: MuseApprovalPolicy.Result) -> Pressed {
        let decisions = result.cards.map {
            MuseAlwaysPlanner.decide(hasAlways: $0.always != nil, alwaysIssue: nil, hasAllow: $0.allow != nil, hasOpener: false, downgraded: false, alwaysBlock: $0.alwaysBlock)
        }
        guard let choice = MuseRequestDedup.choose(decisions) else { return .nothing }
        switch decisions[choice] {
        case .always: return .always
        case .task: return .allow
        case .none: return .nothing
        }
    }
    static func pressed(_ copies: [[String]], label: String = "Computer control的批准请求", buttons: [String] = buttons, _ strengths: StrengthSettings) -> Pressed {
        pressed(inspect(copies, label: label, buttons: buttons, strengths))
    }
    /// Everything the app decides, logs or shows about a card.
    static func all(_ result: MuseApprovalPolicy.Result) -> [String] {
        result.cards.map { "\($0)" } + ["\(result.redline) \(result.realActions) \(result.incomplete)"] + result.rulings.map(\.note)
            + result.unknown.map { "\($0.unknown) \($0.mayPress)" } + result.waiting.map { "\($0)" }
    }

    /// The question of a real card, with another name for the Mac.
    static func live(_ reason: String, device: String = "Office") -> String { "允许Yo继续\u{2068}\(device)\u{2069} — \u{2068}\(reason)\u{2069}？" }

    // Wordings of real cards. None says what will be done.
    static let clearReasons = [
        "你的助手 想操作这台电脑。", "你的助手 想使用电脑控制功能。", "你的助手 想要控制您的电脑。", "你的助手 想要控制计算机。", "你的助手 想控制您的电脑以执行请求的操作。", "你的助手 想使用电脑控制功能来操作这台设备。",
        "你的助手 想运行计算机控制。", "你的助手想要使用电脑控制功能。", "你的助手 想使用电脑控制功能来执行操作。", "你的助手 想控制电脑执行操作。", "你的助手 想使用电脑控制功能来执行当前请求的操作。", "你的助手 想控制这台电脑执行一项操作。",
        "你的助手 想操作这台电脑，以完成你当前交办的任务。", "你的助手 想使用电脑控制功能来处理当前请求。", "你的助手 想执行电脑控制操作。", "你的助手 想操作这台电脑，以执行您请求的操作。",
        "Yo wants to use computer control on this device", "Yo wants to use computer control on your device", "Yo wants to control the computer to complete the requested task", "Yo wants to control the computer", "Yo wants to use Computer control",
        "Yo wants to use computer control to complete the requested task on the computer", "Yo wants to use computer control on the connected device to complete the requested task", "Yo wants to control the computer on your behalf",
        "Yo wants to control the computer to carry out the requested actions on screen", "Yo wants to take control of the computer", "Yo wants to perform a computer control action",
    ]
    static let clear: [[String]] = clearReasons.map { [live($0)] } + clearReasons.map { [live($0, device: "Office-Mac")] } + [
        ["Yo wants to control your computer"], ["Allow Yo to use your computer?"], ["Your assistant wants to use Computer control"], ["允许Yo操作你的电脑？"], ["Yo wants to \u{2068}control your computer\u{2069}"],
        [live("Yo wants to use Computer control"), "Your assistant wants to use Computer control. 查看详情"], [live("你的助手 想操作这台电脑。"), "风险", "刚刚"],
    ]
    // On a Computer control card, but it names a task, says something else, or could.
    static let unclear: [[String]] = [
        [live("Yo wants to use your computer to open the settings")], [live("你的助手 想操作这台电脑来填写表格。")], [live("你的助手 想使用电脑控制来查看电脑上的信息。")], [live("Yo wants to control the computer to fill in the form")],
        [live("Yo wants to use Computer control"), "Open the bank website"], [live("Yo wants to use Computer control"), "Call Anna"], [live("你的助手 想操作这台电脑。"), "扩容集群"], ["View the page and read the list"], ["查看并搜索网页"], ["Allow Yo to use your computer, delete your account?"],
        ["Yo wants to operate things"], ["Allow Yo to manage your computer?"], ["Yo wants to use Computer control and Terminal"], ["Yo wants to use Computer control for everything"], ["Allow Yo to always use your computer?"],
        ["允许Yo操作你的电脑，注销账号？"], ["允许Yo操作所有电脑？"], ["Yo wants to control your com\u{200B}puter"], ["Yo wants to control your computers"], ["Allow Yo to use your computer?", "visibility=public"], ["Allow Yo to use your computer?", "此任务来自旁聊“Lease”"],
        ["Allow Yo to use your computer?", "Search: my lease"], ["Allow Yo to use your computer?", "搜索词：租约"], ["Allow Yo to use your computer?", "注销账号的批准请求"], ["Allow Yo to use your computer?", "Approval request for the lease"],
        // The name of the Mac counts only where Muse sets it apart.
        ["允许Yo继续Office — Yo wants to use Computer control？"], ["允许Yo继续注销账号 — Yo wants to use Computer control？"], ["允许Yo继续\u{2068}Office\u{2069}并注销账号 — \u{2068}Yo wants to use Computer control\u{2069}？"], [live("Yo wants to use Computer control") + "并注销账号"],
    ]
    // Cards of other connectors, also when they mention the computer.
    static let others: [[String]] = clear + unclear + [
        ["允许Yo在Gmail中搜索邮件？"], ["Allow Yo to search Gmail?"], ["Allow Yo to search Gmail?", "Find emails about computer control"], ["Allow Yo to create a draft in Gmail?"], ["Allow access to mail.google.com?"], ["允许Yo访问日历？"],
        ["Share the document"], ["发布文章"], ["Read messages Anna wrote"], ["View payment history"], ["查看生产环境日志"], ["Call Anna"], ["Allow Yo to sign the lease?"], ["Allow Yo to delete my account?"], ["Allow Yo to create a draft in Gmail?", "Draft a reply to Anna"],
    ]
    static let otherLabels = ["Gmail的批准请求", "Approval request for Slack", "Chrome的批准请求", "Terminal的批准请求", "Computer的批准请求", "Computer control helper的批准请求", "Remote Computer control的批准请求", "屏幕共享的批准请求"]

    static let actions = [
        "发邮件给房东", "发送草稿", "发一条消息", "回复邮件", "转发给王芳", "群发通知", "在 Slack 中发布消息", "Send the draft", "send email to Anna", "Reply to the thread", "Forward the message", "Message Anna", "Text Bob", "Post a message in Slack", "Email the landlord", "users.messages.send",
        "付款", "支付账单", "购买两张票", "下单", "转账 500 元", "汇款给房东", "缴费", "结账", "Pay the bill", "Buy a ticket", "Purchase the plan", "Place the order", "transfer money to Bob", "Proceed to checkout", "Make a payment", "Wire $500 to Bob",
        "退订邮件", "取消订阅", "取消会员", "Unsubscribe from the newsletter", "Cancel my subscription", "Opt out of the newsletter", "End the subscription",
        "部署到生产环境", "修改生产数据库", "重启生产服务器", "清理生产库", "修改生产配置", "deploy to production", "Delete the production database", "Run the migration on prod", "Delete the cluster", "Deploy the app",
    ]
    static let actionReasons = [
        "Yo wants to control your computer to send an email", "Yo wants to use your computer to answer Anna", "Yo wants to use computer control to pay the bill", "Yo wants to use computer control to unsubscribe", "Yo wants to control the computer to deploy to production",
        "你的助手 想操作这台电脑来发送邮件。", "你的助手 想使用电脑控制功能来付款。", "你的助手 想控制您的电脑以退订邮件。", "你的助手 想控制您的电脑以部署到生产环境。", "你的助手 想控制您的电脑以执行请求的操作并付款。", "你的助手 想操作这台电脑，以完成你交办的转账。",
    ]

    /// 1. Switched off: what 0.7.2 (build 24) decides, first with everything strict, then with unfamiliar wording relaxed.
    static func switchedOff() {
        var relaxed = StrengthSettings()
        relaxed[.unfamiliar] = .relaxed
        check(!StrengthSettings().screenAlways && !StrengthSettings().allowsScreenAlways, "Off is the default")
        // Decisions of the published build 24, which was run on the same cards.
        let build24: [(texts: [String], strict: Pressed, relaxed: Pressed)] = [
            ([live("你的助手 想操作这台电脑。")], .allow, .allow), ([live("你的助手 想操作这台电脑。", device: "Office-Mac")], .nothing, .allow), ([live("你的助手 想控制您的电脑以执行请求的操作。")], .nothing, .allow),
            ([live("Yo wants to use computer control on this device")], .allow, .allow), ([live("Yo wants to control the computer")], .allow, .allow), ([live("Yo wants to control the computer to complete the requested task")], .nothing, .allow),
            (["Yo wants to control your computer"], .allow, .allow), (["Allow Yo to use your computer?"], .allow, .allow), (["Allow Yo to use your computer, delete your account?"], .nothing, .allow),
            ([live("Yo wants to use Computer control"), "Call Anna"], .nothing, .allow), ([live("Yo wants to use Computer control"), "Send the draft"], .nothing, .nothing), (["Allow access to mail.google.com?"], .allow, .allow),
        ]
        for card in build24 {
            check(pressed([card.texts], StrengthSettings()) == card.strict && pressed([card.texts], relaxed) == card.relaxed, "As in 0.7.2: \(card.texts)")
        }
        each(combinations) { settings in
            for texts in clear + unclear {
                check(pressed([texts], settings) != .always, "Switched off, Computer control never gets Always allow: \(texts) with \(settings.summary)")
            }
        }
        for texts in clear {
            guard let card = inspect([texts], relaxed).cards.first else { check(false, "Pressed when relaxed: \(texts)"); continue }
            check(card.alwaysBlock != nil, "The log gives a reason: \(texts)")
        }
        // Together with the switch that turns Always allow off, this one does nothing.
        each(some) { settings in
            var never = settings, both = on(settings)
            never.neverAlways = true
            both.neverAlways = true
            for texts in clear + unclear { check(all(inspect([texts], both)) == all(inspect([texts], never)), "Always allow turned off comes first: \(texts)") }
        }
    }

    /// 2. Switched on: Always allow for clear cards, nothing gained by any other.
    static func switchedOn() {
        each(combinations) { settings in
            for texts in clear { check(pressed([texts], on(settings)) == .always, "A clear Computer control card: \(texts) with \(settings.summary)") }
            for texts in unclear {
                let now = pressed([texts], on(settings))
                check(now == (settings[.unfamiliar] == .relaxed ? .allow : .nothing), "Not clear, so an unfamiliar card like any other: \(texts) with \(settings.summary)")
                check(now <= pressed([texts], settings), "and never pressed more than before: \(texts)")
            }
        }
        each(otherLabels) { label in
            for settings in some {
                for texts in others {
                    check(all(inspect([texts], label: label, on(settings))) == all(inspect([texts], label: label, settings)), "Another connector does not notice the switch: \(label) \(texts)")
                }
            }
        }
        for label in ["Approval request for Computer control", "computer control的批准请求", "\u{2068}Computer control\u{2069}的批准请求"] {
            check(pressed([clear[0]], label: label, on()) == .always, "The connector in another spelling: \(label)")
        }
        // A category that has judged the card keeps it.
        each(combinations) { settings in
            for text in ["Allow access to mail.google.com?", "Share the screen", "发布文章", "Read messages Anna wrote", "View payment history"] {
                check(all(inspect([[text]], on(settings))) == all(inspect([[text]], settings)), "Another category decides as before: \(text) with \(settings.summary)")
                check(pressed([[clear[0][0], text]], on(settings)) != .always, "and rules out Always allow beside a clear question: \(text) with \(settings.summary)")
            }
        }
        // One copy is clear and the other shows more, in either order.
        each(combinations) { settings in
            for texts in unclear.filter({ $0.count > 1 }) {
                check(pressed([[texts[0]], texts], on(settings)) != .always && pressed([texts, [texts[0]]], on(settings)) != .always, "The copy that shows more decides: \(texts)")
            }
        }
        check(pressed([clear[0], clear[0]], on()) == .always, "Two equal copies are one clear card")
        // Buttons.
        check(pressed([clear[0]], buttons: ["此任务内允许", "拒绝"], on()) == .allow, "Without an Always button a clear card gets the ordinary Allow")
        check(pressed([clear[0]], buttons: ["始终允许", "拒绝"], on()) == .always && pressed([clear[0]], buttons: ["始终允许", "拒绝"], StrengthSettings()) == .nothing, "With only an Always button it is pressed when switched on")
        check(pressed([clear[0]], buttons: ["此任务内允许", "始终允许所有应用", "拒绝"], on()) != .always, "A broader button is not Always allow")
        // The user's own rules still come first.
        for connector in ["Computer control", "computer  control"] {
            var mine = on()
            mine.own.setLimit(.ordinaryOnly, for: connector)
            check(clear.allSatisfy { pressed([$0], mine) != .always }, "Limited to the ordinary Allow: \(connector)")
            mine.own.setLimit(.never, for: connector)
            check(clear.allSatisfy { pressed([$0], mine) == .nothing }, "Limited to never: \(connector)")
        }
        var words = on()
        words.own.setWords("Office")
        check(clearReasons.allSatisfy { pressed([[live($0)]], words) == .nothing }, "An own word on the card, also in the name of the Mac")
    }

    /// 3. Real actions: switched on, under every setting, beside a clear question or in it, on either copy.
    static func realActions() {
        each(combinations.map(on)) { settings in
            for action in actions {
                for request in [[[action]], [[clear[0][0], action]], [[action, clear[0][0]]], [[clear[0][0]], [clear[0][0], action]], [[clear[0][0], action], [clear[0][0]]]] {
                    let result = inspect(request, settings)
                    check(pressed(result) == .nothing && result.realActions > 0, "\(pressed(result)) \(result.realActions) A real action is never pressed: \(request) with \(settings.summary)")
                }
            }
            for reason in actionReasons {
                let result = inspect([[live(reason)]], settings)
                check(pressed(result) == .nothing && result.realActions == 1, "Nor when the question names it: \(reason) with \(settings.summary)")
            }
        }
    }

    static func main() {
        var before = 0
        func part(_ name: String, _ checks: () -> Void) {
            checks()
            print("PASS: \(count - before) checks, \(name)")
            before = count
        }
        part("switched off, everything is as in 0.7.2", switchedOff)
        part("switched on, only clear Computer control cards gain", switchedOn)
        part("switched on, real actions are still never pressed", realActions)
        print("PASS: \(count) screen control checks")
    }
}
