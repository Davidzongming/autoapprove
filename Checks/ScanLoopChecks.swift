import Foundation

/// The scan loop from reading to pressing, driven step by step with a stand-in for Muse.
@main
struct ScanLoopChecks {
    static var count = 0
    static func check(_ holds: @autoclosure () -> Bool, _ description: String) {
        precondition(holds(), description)
        count += 1
    }

    static let window = PromptWindowIdentity(pid: 1, accessibilityID: 7, cgWindowID: nil)
    static func identity(_ request: String) -> PromptWindowIdentity {
        var identity = window
        identity.cardFingerprint = request
        return identity
    }
    static func card(_ request: String) -> ScanReport.Card {
        .init(key: request, promptID: identity(request), contentKey: "f" + request, method: .accessibility, plan: "计划", request: request, fingerprint: "f" + request, summary: "摘要 " + request)
    }
    static func report(_ found: [String], waiting: [WaitingCard] = [], offWindow: [String] = [], notes: [String] = []) -> ScanReport {
        let present = Set(found + waiting.map(\.requestKey) + offWindow)
        let outcome: ScanReport.Outcome = !found.isEmpty ? .found(found.map(card))
            : present.isEmpty ? .absent("没有待批卡", axConfirmed: true) : .blocked("命中红线")
        return ScanReport(outcome: outcome, emptyWindows: present.isEmpty ? [window] : [],
                          evidence: .init(window: window, presentFingerprints: Set(present.map { "f" + $0 }), redlineCount: waiting.count, complete: true,
                                          requests: CardPresence(window: window, cards: present), waiting: waiting),
                          notes: notes, offWindow: offWindow.map { .init(request: $0, fingerprint: "f" + $0, promptID: identity($0), unique: true) })
    }

    /// The loop with a clock, so that a scenario reads as a list of steps.
    struct Run {
        var loop = ScanLoop()
        var now = 1_000.0
        var idle = 0.0
        var dry = false
        mutating func see(_ report: ScanReport, after seconds: Double = 0.85) -> [ScanLoop.Effect] {
            now += seconds
            let idle = idle
            return loop.handle(report, detectOnly: dry, idle: { idle }, now: now, date: Date(timeIntervalSince1970: now))
        }
        mutating func press(_ request: String, _ outcome: PressOutcome, sent: Bool = true) -> [ScanLoop.Effect] {
            loop.pressed(ScanLoopChecks.card(request), id: 5, outcome: outcome, dispatchedAt: sent ? Date(timeIntervalSince1970: now) : nil, now: now)
        }
    }
    static func logs(_ effects: [ScanLoop.Effect]) -> [String] { effects.compactMap { if case .log(let line) = $0 { line } else { nil } } }
    static func presses(_ effects: [ScanLoop.Effect]) -> Bool { effects.contains { if case .press = $0 { true } else { false } } }

    static func main() {
        // A card is pressed at the second equal sighting, and its disappearance is confirmed.
        var run = Run()
        check(!presses(run.see(report(["A"]))), "One sighting is not enough")
        var effects = run.see(report(["A"]))
        check(effects.last == .press(0), "The second sighting presses, as the last effect")
        check(run.loop.gate.couldPress(identity("A"), now: run.now) == false, "The card is held before anything is sent")
        effects = run.press("A", .sent(choice: "此任务内允许"))
        check(logs(effects).count == 2 && logs(effects)[0].contains("主聊批准动作 #5") && logs(effects)[0].contains("AXPress 返回成功") && logs(effects)[1].contains("累计 1 次"), "A press leaves two log lines")
        check(run.loop.clickCount == 1, "It is counted")
        check(!presses(run.see(report(["A"]))), "A card that is still there is not pressed again at once")
        _ = run.see(report([]))
        check(logs(run.see(report([]))).contains { $0.contains("两次复查未再发现指纹") }, "Two reads without it confirm the press")

        // Dry run logs and never presses.
        run = Run(); run.dry = true
        for _ in 0..<5 { check(!presses(run.see(report(["A", "B"]))), "Dry run presses nothing") }
        check(logs(run.see(report(["A", "B", "C"]), after: 1)).count + logs(run.see(report(["A", "B", "C"]))).count <= 2, "Each card is logged once, not in every scan")

        // The ways a press can end.
        for (outcome, sent, text, state) in [(PressOutcome.unsent("按钮已变"), false, "退避 2 秒", ScanLoop.Effect.state("按钮已变")), (.uncertain("超时"), true, "冷却 600 秒", .state("点击结果不确定，继续扫描其他卡")),
                                             (.pause("权限丢失"), false, "退避", .stop("已暂停：权限丢失"))] {
            run = Run()
            _ = run.see(report(["A"])); _ = run.see(report(["A"]))
            effects = run.press("A", outcome, sent: sent)
            check(logs(effects).contains { $0.contains(text) } && effects.last == state, "A press that ends with \(text)")
            check(run.loop.clickCount == 0, "It does not count as a press")
        }
        run = Run()
        _ = run.see(report(["A"])); _ = run.see(report(["A"]))
        effects = run.loop.recover(card("A"), id: 1, reason: "已暂停", dispatchedAt: nil, cancelled: true, now: run.now)
        check(logs(effects) == ["已暂停；点前动作未发送，不计入重验次数"], "A pause before anything was sent costs no retry")
        _ = run.see(report(["A"]))
        check(run.see(report(["A"])).last == .press(0), "and the card can be pressed right after starting again")

        // Waiting cards: count, one notification, and nothing is pressed.
        run = Run()
        let pay = WaitingCard(requestKey: "P", connector: "Gmail", reason: "红线")
        effects = run.see(report([], waiting: [pay], notes: ["红线"]))
        check(effects.contains(.waiting(count: 1)) && logs(effects).contains("主聊批准：红线") && !presses(effects), "A waiting card is counted and explained")
        check(!run.see(report([], waiting: [pay], notes: ["红线"])).contains { if case .log = $0 { true } else { false } }, "The same scan again logs nothing")
        check(run.see(report([], waiting: [pay]), after: 10).contains { if case .notify = $0 { true } else { false } }, "After ten seconds there is a notification")
        check(run.see(report([])).contains(.waiting(count: 1)) && run.see(report([])).contains(.waiting(count: 0)), "The count returns to zero after two reads")
        _ = run.see(report([], waiting: [pay]))
        check(run.see(ScanReport(outcome: .blocked("读不到窗口"))).contains(.waiting(count: 1)) && run.see(ScanReport(outcome: .blocked("读不到窗口")), after: 61).contains(.waiting(count: 0)), "A window that cannot be read for a minute shows no old number")
        _ = run.see(report([], waiting: [pay]))
        check(run.loop.museGone() == [.waiting(count: 0)], "Nor does a Muse that is not running")

        // Scrolling: only for a card that came later, with the Mac idle, once, and not while another card is about to be retried.
        run = Run(); run.idle = 60
        _ = run.see(report([]))
        effects = run.see(report([], offWindow: ["S"]))
        check(effects.last == .scroll(0), "A new card outside the window is scrolled to")
        check(logs(run.loop.scrolled(report([], offWindow: ["S"]).offWindow[0], sent: true, mayRetry: false, message: "已请求滚动", now: run.now)) == ["主聊批准：卡 fS：已请求滚动"], "The result is logged")
        effects = run.see(report([], offWindow: ["S"]))
        check(effects.last != .scroll(0) && logs(effects).contains { $0.contains("不再滚动") }, "One scroll per card")
        check(logs(run.see(report([], offWindow: ["S"]))).isEmpty, "The reason is logged once")
        run = Run(); run.idle = 5
        _ = run.see(report([]))
        check(run.see(report([], offWindow: ["S"])).last != .scroll(0), "Not while the Mac is in use")
        run = Run(); run.idle = 60; run.dry = true
        _ = run.see(report([]))
        check(run.see(report([], offWindow: ["S"])).last != .scroll(0), "Not in dry run")
        run = Run(); run.idle = 60
        _ = run.see(report([])); _ = run.see(report(["A"])); _ = run.see(report(["A"]))
        _ = run.press("A", .unsent("移动了"), sent: false)
        check(run.see(report(["A"], offWindow: ["S"])).last != .scroll(0), "Not while another card is seconds from its retry")
        run = Run(); run.idle = 60
        _ = run.see(report([])); _ = run.see(report(["S"]))
        run.loop.museRestarted()
        _ = run.see(report([], offWindow: ["S"]))
        check(run.see(report([], offWindow: ["S"])).last != .scroll(0), "After Muse restarts its cards have an unknown age")

        // Starting again explains the situation anew; a lost target stops the run.
        run = Run()
        _ = run.see(report([], waiting: [pay], notes: ["红线"]))
        run.loop.ended(); run.loop.started()
        check(logs(run.see(report([], waiting: [pay], notes: ["红线"]))).contains("主聊批准：红线"), "A new run logs the reason again")
        check(run.see(ScanReport(outcome: .pause("Muse 进程已退出"))) == [.waiting(count: 1), .stop("已暂停：Muse 进程已退出")], "A lost target stops the run and does nothing else")
        _ = run.see(report(["A"]))
        run.loop.spaceChanged()
        check(!presses(run.see(report(["A"]))), "After a change of Space two new sightings are needed")
        print("PASS: \(count) scan loop checks: pressing, retries, waiting cards, scrolling, restarts")
    }
}
