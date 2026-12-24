import Foundation

/// What one read of Muse found, without any live Accessibility object, so that the loop below can
/// be tested without a Mac.
struct ScanReport {
    enum Outcome { case found([Card]), absent(String, axConfirmed: Bool), blocked(String), pause(String) }

    /// A card with a checked plan. Its position in the list names the live candidate.
    struct Card {
        let key: String
        let promptID: PromptWindowIdentity
        let contentKey: String
        let method: DetectionMethod
        let plan: String
        let request: String
        let fingerprint: String
        let summary: String
    }

    /// A checked card whose button lies outside the window.
    struct OffWindow {
        let request: String
        let fingerprint: String
        let promptID: PromptWindowIdentity
        let unique: Bool
        var tag: String { "主聊批准：卡 \(fingerprint.prefix(12))" }
    }

    struct Evidence {
        let window: PromptWindowIdentity
        let presentFingerprints: Set<String>
        let redlineCount: Int
        let complete: Bool
        // Requests on screen; nil when the list could not be read in full.
        let requests: CardPresence?
        let waiting: [WaitingCard]
        var connectors: Set<String> = []
    }

    var outcome: Outcome
    var emptyWindows: [PromptWindowIdentity] = []
    var evidence: Evidence? = nil
    var discovery: String? = nil
    var notes: [String] = []
    var offWindow: [OffWindow] = []
}

/// How a press ended.
enum PressOutcome {
    case sent(choice: String)
    // Nothing was sent.
    case unsent(String)
    // Something may have been sent.
    case uncertain(String)
    case pause(String)
}

/// Joins reading, holding, scrolling, pressing and logging. It decides and says what to do as a list
/// of effects; the app delegate carries them out. A press or a scroll is always the last effect.
struct ScanLoop {
    enum Effect: Equatable {
        case log(String)
        case state(String)
        case waiting(count: Int)
        case notify(WaitingNotice.Message)
        /// Press the found card at this position.
        case press(Int)
        /// Scroll to the off-window card at this position.
        case scroll(Int)
        case stop(String)
    }

    private(set) var gate = DetectionGate()
    private var scrollPolicy = MuseScrollPolicy()
    private var scanStatus = ScanStatusLog()
    private var candidateLog = CandidateLog()
    private var waitingNotice = WaitingNotice()
    private var actions: [MuseActionEvidence] = []
    private var lastDiscovery: String?
    private var lastNotes: [String] = []
    private var lastScrollNotes: [String] = []
    private var lastRedlineCount = 0
    private(set) var clickCount = 0
    /// Connectors seen since the app started, for the settings menu.
    private(set) var connectors: Set<String> = []

    // MARK: Run

    /// Pause, real settings changes and sleep retain card holds and budgets; only fresh observations restart.
    mutating func started() {
        gate.interrupted()
        candidateLog.reset()
        scanStatus.reset()
        lastDiscovery = nil
        lastNotes = []
        scrollPolicy.restart()
        lastScrollNotes = []
    }

    mutating func ended() {
        gate.interrupted()
        candidateLog.reset()
        scanStatus.reset()
    }

    /// A restarted Muse shows its old cards again; none of them may pass for new.
    mutating func museRestarted() {
        scrollPolicy.restart()
        lastScrollNotes = []
    }

    mutating func spaceChanged() {
        gate.interrupted()
        candidateLog.reset()
        for index in actions.indices { actions[index].interrupt() }
    }

    mutating func suspended() { gate.suspend() }

    mutating func interrupted() { gate.interrupted() }

    /// Muse is not running, so nothing waits in it.
    mutating func museGone() -> [Effect] {
        gate.interrupted()
        waitingNotice.forget()
        return [.waiting(count: 0)]
    }

    /// Logs a scan message only when it differs from the last one.
    mutating func status(_ key: String, _ message: String) -> [Effect] {
        scanStatus.change(key, message: message).map { [.log($0)] } ?? []
    }

    // MARK: One read

    mutating func handle(_ report: ScanReport, detectOnly: Bool, idle: () -> TimeInterval, now: TimeInterval, date: Date) -> [Effect] {
        var effects: [Effect] = []
        if report.discovery != lastDiscovery {
            if let discovery = report.discovery { effects.append(.log(discovery)) }
            lastDiscovery = report.discovery
        }
        if report.notes != lastNotes {
            for note in report.notes where !lastNotes.contains(note) { effects.append(.log("主聊批准：\(note)")) }
            lastNotes = report.notes
        }
        effects += audit(report.evidence, date: date)
        connectors.formUnion(report.evidence?.connectors ?? [])
        if let evidence = report.evidence, let requests = evidence.requests {
            let message = waitingNotice.observe(evidence.waiting, now: now)
            effects.append(.waiting(count: waitingNotice.count))
            if let message { effects.append(.notify(message)) }
            scrollPolicy.observe(present: requests.cards, now: now)
        } else {
            effects.append(.waiting(count: waitingNotice.unread(now: now)))
        }
        gate.observeEmptyWindows(report.emptyWindows, cards: report.evidence?.requests, now: now)
        switch report.outcome {
        case .pause(let reason):
            effects.append(.stop("已暂停：\(reason)"))
        case .blocked(let message):
            gate.interrupted()
            effects += status("blocked:\(message)", message) + [.state(message)]
            effects += scroll(report.offWindow, detectOnly: detectOnly, idle: idle, now: now)
        case .absent(let message, let axConfirmed):
            gate.absent(axConfirmed: axConfirmed)
            lastScrollNotes = []
            effects += status("absent:\(axConfirmed)", message)
            candidateLog.reset()
            effects.append(.state(message))
        case .found(let cards):
            effects += found(cards, offWindow: report.offWindow, detectOnly: detectOnly, idle: idle, now: now)
        }
        return effects
    }

    private mutating func found(_ cards: [ScanReport.Card], offWindow: [ScanReport.OffWindow], detectOnly: Bool,
                                idle: () -> TimeInterval, now: TimeInterval) -> [Effect] {
        guard let index = gate.nextCandidate(Array(cards.indices), window: { cards[$0].promptID }, now: now) else {
            gate.interrupted()
            let message = gate.waitingSummary
            let effects = status("held:\(message)", "扫描仍在运行：候选全部等待；\(message)") + [.state(message)]
            // A held card must not keep the ones outside the window waiting too, unless its turn is seconds away.
            if cards.contains(where: { gate.retriesSoon($0.promptID, now: now) }) { return effects }
            return effects + scroll(offWindow, detectOnly: detectOnly, idle: idle, now: now)
        }
        let card = cards[index], location = "Muse 主聊天"
        var effects = status("found", "扫描命中待批卡；分别取得两次稳定观测")
        let ready = gate.observe(card.key, promptID: card.promptID, contentKey: card.contentKey, now: now,
            onReclickLimit: { effects.append(.log("已达同卡重点击上限（首次＋5 次）：停止发送点击；600 秒后仅核验")) },
            onCooldownProbe: { effects.append(.log("冷却期满：重新核验当前提示，保留已用点击预算；达限卡仍不发送点击")) },
            onTimeoutRelease: { effects.append(.log("门闩超时释放：当前完整合规提示已重新验证，仍须两次稳定观测及点前复核")) })
        if candidateLog.isNew(card.key, current: cards.map(\.key)) {
            effects.append(.log("\(card.method.rawValue) · \(location) · \(card.plan)"))
        }
        if detectOnly {
            effects.append(.state("仅识别 · \(location) · \(card.plan)"))
        } else if ready {
            gate.clicked(card.promptID, method: card.method, now: now)
            effects.append(.press(index))
        } else {
            effects.append(.state("检测到授权提示；等待稳定、冷却核验或提示消失"))
        }
        return effects
    }

    /// Scrolls at most one card per round. A card that may not be scrolled never blocks the ones after it.
    private mutating func scroll(_ cards: [ScanReport.OffWindow], detectOnly: Bool, idle: () -> TimeInterval, now: TimeInterval) -> [Effect] {
        var notes: [String] = []
        for (index, card) in cards.enumerated() {
            switch scrollPolicy.decide(request: card.request, unique: card.unique, detectOnly: detectOnly,
                                       couldPress: gate.couldPress(card.promptID, now: now), idle: idle(), now: now) {
            case .wait(let reason), .refuse(let reason):
                notes.append("\(card.tag)：\(reason)")
            case .scroll:
                scrollPolicy.willScroll(card.request)
                return [.scroll(index)]
            }
        }
        defer { lastScrollNotes = notes }
        return notes.filter { !lastScrollNotes.contains($0) }.map(Effect.log)
    }

    mutating func scrolled(_ card: ScanReport.OffWindow, sent: Bool, mayRetry: Bool, message: String, now: TimeInterval) -> [Effect] {
        if sent { gate.scrolled(now: now) }
        if !sent && mayRetry { scrollPolicy.notSent(card.request) }
        return [.log("\(card.tag)：\(message)")]
    }

    // MARK: One press

    /// `dispatchedAt` is when input was authorised; nil when nothing can have been sent.
    mutating func pressed(_ card: ScanReport.Card, id: UInt64, outcome: PressOutcome, dispatchedAt: Date?, now: TimeInterval) -> [Effect] {
        switch outcome {
        case .unsent(let reason):
            return recover(card, id: id, reason: reason, dispatchedAt: dispatchedAt, now: now) + [.state(reason)]
        case .pause(let reason):
            return recover(card, id: id, reason: reason, dispatchedAt: dispatchedAt, now: now) + [.stop("已暂停：\(reason)")]
        case .uncertain(let reason):
            return recover(card, id: id, reason: reason, dispatchedAt: dispatchedAt, now: now) + [.state("点击结果不确定，继续扫描其他卡")]
        case .sent(let choice):
            gate.clicked(card.promptID, method: card.method, now: now)
            gate.succeeded(card.promptID)
            let line = dispatched(card, id: id, at: dispatchedAt, acknowledged: true)
            scrollPolicy.pressed(card.request)
            clickCount += 1
            return line + [.log("已发送点击：\(choice) · \(card.method.rawValue) · 本次启动累计 \(clickCount) 次"),
                           .state("已发送点击，等待提示消失；累计 \(clickCount) 次")]
        }
    }

    /// The attempt ended without a confirmed press: an error, a timeout or a pause.
    mutating func recover(_ card: ScanReport.Card, id: UInt64, reason: String, dispatchedAt: Date?, cancelled: Bool = false, now: TimeInterval) -> [Effect] {
        if dispatchedAt != nil {
            gate.skipCard(card.promptID, method: card.method, now: now)
            return dispatched(card, id: id, at: dispatchedAt, acknowledged: false) + [.log("动作已发送或结果不确定，冷却 600 秒后核验：\(reason)")]
        }
        if cancelled {
            gate.cancelled(card.promptID)
            return [.log("\(reason)；点前动作未发送，不计入重验次数")]
        }
        return [.log("\(reason)；\(gate.preflightFailed(card.promptID, method: card.method, now: now))")]
    }

    private mutating func dispatched(_ card: ScanReport.Card, id: UInt64, at time: Date?, acknowledged: Bool) -> [Effect] {
        guard let time else { return [] }
        let stamp = ISO8601DateFormatter()
        stamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let outcome = acknowledged ? "AXPress 返回成功" : "AXPress 调用结果未确认"
        if acknowledged {
            actions.removeAll { $0.prompt == card.promptID }
            actions.append(MuseActionEvidence(id: id, prompt: card.promptID, fingerprint: card.fingerprint, sentAt: time))
        }
        return [.log("主聊批准动作 #\(id) · \(stamp.string(from: time)) · \(outcome) · 指纹 \(card.fingerprint.prefix(12)) · \(card.summary)")]
    }

    private mutating func audit(_ evidence: ScanReport.Evidence?, date: Date) -> [Effect] {
        var effects: [Effect] = []
        if let evidence, evidence.redlineCount != lastRedlineCount {
            if evidence.redlineCount > 0 {
                effects.append(.log("主聊批准：\(evidence.redlineCount) 张待批卡命中红线或严格类别，不发送点击"))
            }
            lastRedlineCount = evidence.redlineCount
        }
        var retained: [MuseActionEvidence] = []
        for var action in actions {
            if date.timeIntervalSince(action.sentAt) > 30 {
                effects.append(.log("主聊批准动作 #\(action.id)：30 秒内未确认同指纹消失"))
                continue
            }
            if let evidence, evidence.complete, let requests = evidence.requests {
                if action.observe(window: evidence.window, present: evidence.presentFingerprints, requests: requests.cards) {
                    effects.append(.log("主聊批准动作 #\(action.id)：同一主聊窗口两次复查未再发现指纹 \(action.fingerprint.prefix(12))"))
                    continue
                }
            } else {
                action.interrupt()
            }
            retained.append(action)
        }
        actions = retained
        return effects
    }
}
