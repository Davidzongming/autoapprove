import AppKit
import ApplicationServices

struct MuseScanEvidence {
    let window: PromptWindowIdentity
    let presentFingerprints: Set<String>
    let redlineCount: Int
    let complete: Bool
    // Requests on screen in this window; nil when the list could not be read in full.
    var requests: CardPresence? = nil
    var windowRoot: AXUIElement? = nil
    var waiting: [WaitingCard] = []
    var connectors: Set<String> = []
}

enum MuseWindowResolution<Surface> {
    case matched(Surface, recovered: Bool)
    case unavailable
    case ambiguous(Int)
}

enum MuseWindowDiscovery {
    static func resolve<Window, Surface>(primary: [Window], fallback: () -> [Window],
                                         sameWindow: (Window, Window) -> Bool,
                                         verify: (Window) -> Surface?) -> MuseWindowResolution<Surface> {
        func verified(_ candidates: [Window]) -> [Surface] {
            var seen: [Window] = []
            return candidates.compactMap { candidate in
                guard !seen.contains(where: { sameWindow($0, candidate) }) else { return nil }
                seen.append(candidate)
                return verify(candidate)
            }
        }
        let direct = verified(primary)
        if direct.count > 1 { return .ambiguous(direct.count) }
        if let match = direct.first { return .matched(match, recovered: false) }
        let recovered = verified(fallback())
        if recovered.count > 1 { return .ambiguous(recovered.count) }
        if let match = recovered.first { return .matched(match, recovered: true) }
        return .unavailable
    }
}

enum MuseMainAX {
    private struct Surface {
        let window: AXUIElement
        let identity: PromptWindowIdentity
        let frame: CGRect
        let webArea: Int
        let nodes: [MuseCardNode]
        let elements: [AXUIElement]
        let review: MuseApprovalPolicy.Result
    }

    private struct Tree {
        var nodes: [MuseCardNode] = []
        var elements: [AXUIElement] = []
        var urls: [Int: URL] = [:]
    }

    private struct Capture {
        var surface: Surface? = nil
        var detail: String
        var recovered = false
    }

    private struct WalkFailure: Error {
        let detail: String
    }

    static func inspect(target: TargetIdentity, pid: pid_t, permit: RunPermit, strengths: StrengthSettings,
                        windowHint: AXUIElement? = nil) -> InspectionResult {
        // A cancelled round and a Muse that has quit are no reason to pause the run.
        switch ScanPrecheck.decide(active: permit.isActive(), cause: target.pauseCause(pid)) {
        case .pause(let cause): return InspectionResult(outcome: .pauseRun("\(cause.message)（pid \(pid)）"), emptyWindows: [])
        case .wait(let reason): return InspectionResult(outcome: .blocked("\(reason)，等待下一轮"), emptyWindows: [])
        case .proceed: break
        }
        let capture = capture(target: target, pid: pid, permit: permit, strengths: strengths, windowHint: windowHint)
        guard let surface = capture.surface else {
            return InspectionResult(outcome: .blocked("等待可核验的 Muse 主聊天 AX 窗口：\(capture.detail)"), emptyWindows: [])
        }
        let review = surface.review
        let evidence = MuseScanEvidence(window: surface.identity,
            presentFingerprints: Set(review.cards.map(\.fingerprint)),
            redlineCount: review.redline,
            complete: review.incomplete == 0 && (!review.pending || !review.cards.isEmpty || review.redline > 0),
            requests: review.requestsReadable ? CardPresence(window: surface.identity, cards: review.requestKeys) : nil,
            windowRoot: surface.window, waiting: review.waiting, connectors: review.connectors)
        let recovery = capture.recovered ? "主聊 AX 窗口已由备用来源重新核验：\(capture.detail)" : nil
        var buttonIssues: [String] = []
        // Why a category or the red line holds a card back, or what a relaxed one lets through.
        var notes = review.rulings.map(\.note)
        if permit.isActive() { notes += review.unknown.compactMap(UnknownCardStore.note) }
        var outside = Set<Int>()
        // Reads one button and reports why it cannot be pressed, if it cannot.
        func control(_ index: Int, name: String, labels: [String]) -> (ApprovalControl?, String?) {
            let element = surface.elements[index]
            guard let label = surface.nodes[index].labels.first(where: { ApprovalRules.equals($0, labels) }) else {
                return (nil, "\(name) 标签不匹配")
            }
            var frameIssue = ""
            guard let rect = readFrame(element, timeout: 0.25, issue: &frameIssue) else { return (nil, "\(name) \(frameIssue)") }
            guard surface.frame.contains(rect) else {
                if isPressable(element) { outside.insert(index) }
                return (nil, "\(name) 几何超出窗口")
            }
            guard (AXReader.value(element, kAXEnabledAttribute) as? Bool) != false else {
                return (nil, "\(name) AXEnabled=false")
            }
            guard AXReader.supports(element) else { return (nil, "\(name) AXPress 动作未暴露或不可读") }
            return (ApprovalControl(id: "muse-\(index)", label: label, rect: rect), nil)
        }
        struct Option {
            let card: MuseCard
            let decision: MuseAlwaysPlanner.Decision
            var plan: ApprovalPlan? = nil
            var issues: [String] = []
        }
        let options: [Option] = review.cards.map { card in
            guard permit.isActive() else { return Option(card: card, decision: .none(note: "扫描已取消")) }
            let (allow, allowIssue) = card.allow.map {
                control($0, name: "Allow", labels: MuseApprovalPolicy.ordinaryAllow)
            } ?? (nil, nil)
            let downgraded = AlwaysAllowState.isDowngraded(card)
            // A downgraded card never reads or presses its Always button again.
            let (always, alwaysIssue) = downgraded || card.alwaysBlock != nil ? (nil, nil) : card.always.map {
                control($0, name: "Always Allow", labels: ApprovalRules.alwaysLabels)
            } ?? (nil, nil)
            let decision = MuseAlwaysPlanner.decide(hasAlways: card.always != nil, alwaysIssue: alwaysIssue,
                hasAllow: allow != nil, hasOpener: card.opener != nil, downgraded: downgraded, alwaysBlock: card.alwaysBlock)
            var option = Option(card: card, decision: decision, issues: [allowIssue, alwaysIssue].compactMap { $0 })
            switch decision {
            case .always:
                if let always { option.plan = ApprovalPlan(choice: .always, primary: always, anchor: always, fallback: allow) }
            case .task:
                if let allow { option.plan = ApprovalPlan(choice: .task, primary: allow, anchor: allow, fallback: nil) }
            case .none:
                break
            }
            return option
        }
        // Muse can show one request in the chat and again in the sidebar.
        // Exactly one copy becomes a candidate, chosen the same way every round.
        let candidates: [Candidate] = MuseRequestDedup.groups(options.map(\.card.requestKey)).compactMap { members in
            let copies = members.map { options[$0] }
            func tag(_ option: Option) -> String { "卡 \(option.card.fingerprint.prefix(12))" }
            guard let chosen = MuseRequestDedup.choose(copies.map(\.decision)).map({ copies[$0] }),
                  let plan = chosen.plan else {
                for copy in copies {
                    buttonIssues.append(contentsOf: copy.issues)
                    if case .none(let note) = copy.decision {
                        // "No usable Allow" alone would hide that the button is there but outside the window.
                        notes.append("\(tag(copy))：\(note)" + (copy.issues.isEmpty ? "" : "（\(copy.issues.joined(separator: "，"))）"))
                    }
                }
                return nil
            }
            // Read-only structure sample of any request that shows a dropdown opener.
            // It runs after the plan is fixed and cannot change it.
            if MuseCapture.shouldCapture(hasOpener: copies.contains { $0.card.opener != nil }, alreadyCaptured: false),
               let line = MuseCaptureStore.capture(surface: (surface.nodes, surface.elements, surface.webArea),
                                                   copies: copies.map(\.card), chosen: chosen.card, plan: plan, permit: permit) {
                notes.append(line)
            }
            // A note explains why Always Allow was not used; none is needed when it is.
            if case .task(let note?) = chosen.decision { notes.append("\(tag(chosen))：\(note)") }
            if copies.count > 1 {
                notes.append("\(tag(chosen))：同一请求显示了 \(copies.count) 处，只处理其中一处（\(plan.choice.rawValue)）")
            }
            return Candidate(target: target, pid: pid, method: .accessibility, plan: plan, frame: surface.frame,
                promptID: chosen.card.gateIdentity(in: surface.identity), window: surface.window, capturedAt: Date(), baselineWindows: [], baselineAXWindows: [],
                baselineControls: [], desktopState: DesktopWindowState(
                    targetIsFrontmost: NSWorkspace.shared.frontmostApplication?.processIdentifier == pid, isCovered: false),
                museCard: chosen.card, strengths: strengths)
        }
        // Only an ordinary Allow is ever scrolled to, and nothing while a real action is waiting.
        var listed = Set<String>()
        let offWindow = review.realActions > 0 ? [] : options.filter { option in
            option.card.allow.map(outside.contains) == true && !candidates.contains { $0.museCard?.requestKey == option.card.requestKey }
                && listed.insert(option.card.requestKey).inserted
        }.map { option in
            MuseOffWindowCard(request: option.card.requestKey, fingerprint: option.card.fingerprint,
                              promptID: option.card.gateIdentity(in: surface.identity),
                              unique: MuseScrollPolicy.copy(of: option.card.requestKey, cards: review.cards, nodes: surface.nodes) != nil,
                              window: surface.window, strengths: strengths)
        }
        notes = Array(Set(notes)).sorted()
        if !candidates.isEmpty {
            return InspectionResult(outcome: .found(candidates), emptyWindows: [], museEvidence: evidence, museDiscovery: recovery, museNotes: notes,
                                    museOffWindow: offWindow)
        }
        if review.redline > 0 {
            return InspectionResult(outcome: .blocked("主聊批准：命中红线或严格类别，不发送点击"), emptyWindows: [], museEvidence: evidence, museDiscovery: recovery, museNotes: notes,
                                    museOffWindow: offWindow)
        }
        if review.pending {
            let steps = Array(Set(buttonIssues)).sorted()
            let detail = steps.isEmpty ? "" : "（\(steps.joined(separator: "，"))）"
            return InspectionResult(outcome: .blocked("主聊批准：待批卡未能完整核验\(detail)，继续读取"),
                                    emptyWindows: [], museEvidence: evidence, museDiscovery: recovery, museNotes: notes,
                                    museOffWindow: offWindow)
        }
        return InspectionResult(outcome: .absent("等待 Muse 主聊天及批准侧栏的待批卡", axConfirmed: true),
                                emptyWindows: [surface.identity], museEvidence: evidence, museDiscovery: recovery, museNotes: notes)
    }

    private static func isPressable(_ element: AXUIElement) -> Bool {
        (AXReader.value(element, kAXEnabledAttribute) as? Bool) != false && AXReader.supports(element)
    }

    /// Asks Muse to scroll one card's ordinary Allow into view. It re-reads the
    /// window first and never presses, activates Muse, or opens another chat.
    /// `stillIdle` is read again immediately before the action.
    static func scrollIntoView(_ card: MuseOffWindowCard, target: TargetIdentity, pid: pid_t, permit: RunPermit,
                               stillIdle: () -> Bool) -> MuseScrollResult {
        func unsent(_ reason: String, retry: Bool = true) -> MuseScrollResult { .init(message: "未滚动：\(reason)", mayRetry: retry) }
        let capture = capture(target: target, pid: pid, permit: permit, strengths: card.strengths, windowHint: card.window)
        guard permit.isActive() else { return unsent("本轮扫描已取消") }
        guard let current = capture.surface, CFEqual(current.window, card.window) else { return unsent("主聊天窗口已改变或读取不完整") }
        guard current.review.realActions == 0 else { return unsent("主聊天有红线卡") }
        guard let copy = MuseScrollPolicy.copy(of: card.request, cards: current.review.cards, nodes: current.nodes),
              let index = copy.allow, MuseApprovalPolicy.contains(index, under: copy.container, in: current.nodes) else { return unsent("卡片已变化或不唯一") }
        let button = current.elements[index]
        guard let before = AXReader.frame(button), !current.frame.contains(before) else { return unsent("按钮已在窗口内或位置不可读") }
        var names: CFArray?
        guard isPressable(button), AXUIElementCopyActionNames(button, &names) == .success,
              (names as? [String])?.contains(MuseScrollPolicy.scrollAction) == true else { return unsent("按钮不支持滚动到可见", retry: false) }
        guard permit.isActive(), AXIsProcessTrusted(), target.matches(pid) else { return unsent("运行已取消或目标已变化") }
        guard stillIdle() else { return unsent("电脑刚被使用") }
        AXUIElementSetMessagingTimeout(button, 0.5)
        defer { AXUIElementSetMessagingTimeout(button, 0) }
        let result = AXUIElementPerformAction(button, MuseScrollPolicy.scrollAction as CFString)
        guard result == .success else { return .init(message: "已请求滚动，结果未确认（\(result.rawValue)），不点击", sent: true) }
        return .init(message: "已请求把允许按钮滚动到可见，下一轮重新完整核验后才会点击", sent: true)
    }

    static func perform(_ candidate: Candidate, permit: RunPermit) -> ApprovalReport {
        guard let old = candidate.museCard, let expectedWindow = candidate.window else {
            return unsent("主聊天窗口已改变或复核读取不完整")
        }
        let capture = capture(target: candidate.target, pid: candidate.pid, permit: permit, strengths: candidate.strengths, windowHint: expectedWindow)
        guard let current = capture.surface else {
            return unsent("主聊天窗口已改变或复核读取不完整：\(capture.detail)")
        }
        guard CFEqual(current.window, expectedWindow) else { return unsent("主聊天窗口已改变，未发送动作") }
        let wantsAlways = candidate.plan.choice == .always
        guard candidate.plan.choice == .always || candidate.plan.choice == .task else {
            return unsent("主聊路径不支持该动作计划，未发送动作")
        }
        // The pressed element always matches the plan: Always for .always, Allow for .task.
        func target(_ card: MuseCard) -> Int? { wantsAlways ? card.always : card.allow }
        let possible = current.review.cards.compactMap { card -> (MuseCard, Int)? in
            guard card.fingerprint == old.fingerprint, let index = target(card),
                  let rect = AXReader.frame(current.elements[index]),
                  current.frame.contains(rect), PromptPlanner.close(rect, candidate.plan.primary.rect) else { return nil }
            return (card, index)
        }
        guard possible.count == 1, let (card, index) = possible.first else {
            return unsent("待批卡内容、按钮位置已变化，或位置有歧义")
        }
        if wantsAlways, AlwaysAllowState.isDowngraded(card) {
            return unsent("始终允许已对该卡降级，未发送动作")
        }
        if wantsAlways, let block = card.alwaysBlock {
            return unsent("复核时该卡不允许点始终允许（\(block)），未发送动作")
        }

        let reference = current.elements[index]
        let ancestorProof = MuseApprovalPolicy.contains(current.webArea, under: 0, in: current.nodes)
            && MuseApprovalPolicy.contains(card.container, under: current.webArea, in: current.nodes)
            && MuseApprovalPolicy.contains(index, under: card.container, in: current.nodes)
        var buttonPID: pid_t = 0
        let sameProcess = AXUIElementGetPid(reference, &buttonPID) == .success && buttonPID == candidate.pid
        let owner = reportedOwner(reference, window: current.window, expectedPID: candidate.pid)
        guard MuseOwnership.accepts(descendsFromWindow: ancestorProof, sameProcess: sameProcess, reportedOwner: owner)
        else {
            // Diagnostics only: record what the control reported. The decision above is unchanged.
            let detail = owner == .other ? "：" + ownerDiagnostics(reference, window: current.window) : ""
            return unsent("控件未通过新主聊窗口子树归属复核（\(owner)）\(detail)")
        }

        let currentNames = labelAttributes.compactMap { AXReader.string(reference, $0) }
        // An Always press additionally requires the fresh label to be an Always label.
        let pressedLabel = currentNames.first { name in
            ApprovalRules.equals(name, [candidate.plan.primary.label])
                && ApprovalRules.equals(name, wantsAlways ? ApprovalRules.alwaysLabels : MuseApprovalPolicy.ordinaryAllow)
        }
        guard let pressedLabel,
              (AXReader.value(reference, kAXEnabledAttribute) as? Bool) != false,
              AXReader.supports(reference),
              url(AXReader.value(current.elements[current.webArea], kAXURLAttribute)).map(MuseApprovalPolicy.isMainChat) == true,
              candidate.target.matches(candidate.pid), AXIsProcessTrusted() else {
            return unsent("发送前 Muse 页面、按钮或权限已变")
        }
        AXUIElementSetMessagingTimeout(reference, 0.5)
        defer { AXUIElementSetMessagingTimeout(reference, 0) }
        let discovery = (owner == .invalid ? "；\(MuseOwnership.invalidNote)" : "")
            + (capture.recovered ? "；窗口由备用 AX 来源重新核验（\(capture.detail)）" : "")

        guard wantsAlways else {
            guard permit.authorizeInput() else { return unsent("运行已取消") }
            let result = AXUIElementPerformAction(reference, kAXPressAction as CFString)
            if result == .success {
                return ApprovalReport(choice: .task, logs: ["主聊归属复核通过：新读窗口 → 主聊天 → 同一待批容器 → Allow；AXWindow=\(owner)\(discovery)"])
            }
            return ApprovalReport(abort: .skipCard("主聊 AXPress 已调用，结果未确认（\(result.rawValue)）"))
        }

        // Always Allow: the intent line must reach the dedicated audit file
        // before the press. No record, no press.
        func entry(_ phase: MuseAlwaysAudit.Phase, _ result: String) -> MuseAlwaysAudit.Entry {
            MuseAlwaysAudit.Entry(phase: phase, time: Date(), route: .direct, label: pressedLabel, summary: card.summary,
                                  fingerprint: card.fingerprint, pid: candidate.pid, result: result,
                                  version: AlwaysAllowState.appVersion)
        }
        let intent = MuseAlwaysAudit.line(entry(.intent, "pending"))
        guard MuseAlwaysAudit.mayPress(intentWritten: AlwaysAllowState.write(intent)) else {
            AlwaysAllowState.downgrade(card, reason: "审计写入失败")
            return ApprovalReport(logs: ["始终允许审计记录写入失败（\(AlwaysAllowState.auditPath)）：未点击始终允许，该卡降级为普通允许"],
                                  skippedFrame: .init(message: "始终允许审计记录写入失败，未发送动作", primaryWasSent: false))
        }
        guard permit.authorizeInput() else {
            let cancelled = MuseAlwaysAudit.line(entry(.result, "not-sent(run-cancelled)"))
            _ = AlwaysAllowState.write(cancelled)
            return ApprovalReport(logs: [intent, cancelled],
                                  skippedFrame: .init(message: "运行已取消", primaryWasSent: false))
        }
        let result = AXUIElementPerformAction(reference, kAXPressAction as CFString)
        let outcome = MuseAlwaysAudit.line(entry(.result, MuseAlwaysAudit.pressResult(code: result.rawValue)))
        let recorded = AlwaysAllowState.write(outcome)
        var logs = [intent, outcome]
        if !recorded { logs.append("始终允许结果行未能写入专用审计文件（\(AlwaysAllowState.auditPath)）；意向行已写入") }
        if result == .success {
            logs.append("主聊归属复核通过：新读窗口 → 主聊天 → 同一待批容器 → Always Allow；AXWindow=\(owner)\(discovery)")
            return ApprovalReport(choice: .always, logs: logs)
        }
        // One press per attempt. Later rounds plan the ordinary Allow for this card.
        AlwaysAllowState.downgrade(card, reason: "AXPress 返回 \(result.rawValue)")
        logs.append("始终允许 AXPress 未成功（\(result.rawValue)）：该卡降级，后续轮次改点普通允许")
        return ApprovalReport(logs: logs, abort: .skipCard("主聊 Always Allow AXPress 已调用，结果未确认（\(result.rawValue)）"))
    }

    private static func unsent(_ message: String) -> ApprovalReport {
        ApprovalReport(skippedFrame: .init(message: message, primaryWasSent: false))
    }

    private static func ownerDiagnostics(_ reference: AXUIElement, window: AXUIElement) -> String {
        func describe(_ name: String, _ element: AXUIElement?) -> String {
            guard let element else {
                return MuseOwnership.diagnostic(attribute: name, role: nil, subrole: nil, pid: nil, equalsExpected: nil)
            }
            var pid: pid_t = 0
            let known = AXUIElementGetPid(element, &pid) == .success
            return MuseOwnership.diagnostic(attribute: name, role: AXReader.string(element, kAXRoleAttribute),
                                            subrole: AXReader.string(element, kAXSubroleAttribute), pid: known ? pid : nil,
                                            equalsExpected: CFEqual(element, window))
        }
        return [describe("AXWindow", AXReader.element(reference, kAXWindowAttribute)),
                describe("AXTopLevelUIElement", AXReader.element(reference, kAXTopLevelUIElementAttribute)),
                describe("预期窗口", window)].joined(separator: "；")
    }

    private static func reportedOwner(_ reference: AXUIElement, window: AXUIElement, expectedPID: pid_t) -> MuseOwnerReport {
        guard let owner = AXReader.element(reference, kAXWindowAttribute) else { return .unavailable }
        if CFEqual(owner, window) { return .expectedWindow }
        var pid: pid_t = 0
        // The same PID only identifies the AXApplication fallback and never
        // replaces the child proof from the freshly enumerated AX window.
        let sameProcess = AXUIElementGetPid(owner, &pid) == .success && pid == expectedPID
        let (roleStatus, role) = read(owner, kAXRoleAttribute)
        // Muse can leave its web content pointing at a window object that has been
        // destroyed. Such a dead reference names no other window.
        return MuseOwnership.classify(equalsExpected: false, isApplication: role as? String == kAXApplicationRole,
                                      roleReadInvalidElement: roleStatus == .invalidUIElement, ownerInSameProcess: sameProcess)
    }

    private static func capture(target: TargetIdentity, pid: pid_t, permit: RunPermit, strengths: StrengthSettings,
                                windowHint: AXUIElement?) -> Capture {
        guard permit.isActive(), AXIsProcessTrusted(), target.bundleID == MuseApprovalPolicy.bundleID, target.matches(pid)
        else { return Capture(detail: "扫描已取消，或目标身份/辅助功能权限已变") }
        let app = AXUIElementCreateApplication(pid)
        var notes: [String] = []
        func note(_ text: String) {
            if notes.count < 12 && !notes.contains(text) { notes.append(text) }
        }
        func readWindows(_ timeout: Float, step: String) -> (AXError, [AXUIElement]?) {
            let (status, value) = read(app, kAXWindowsAttribute, timeout: timeout)
            let windows = value as? [AXUIElement]
            note("\(step)=\(readDescription(status, count: windows?.count))")
            return (status, windows)
        }
        let windows = AXDiscoveryRetry.windows(mayRetry: permit.isActive, read: {
            readWindows(AXDiscoveryRetry.appTimeout, step: "AXWindows")
        }, retry: {
            readWindows(AXDiscoveryRetry.retryTimeout, step: "AXWindows 重试")
        })
        let fullWindows = windows.filter { AXReader.string($0, kAXIdentifierAttribute) == "hatch-full" }

        func alternatives() -> [AXUIElement] {
            guard permit.isActive() else { return [] }
            var candidates: [AXUIElement] = []
            for attribute in [kAXMainWindowAttribute, kAXFocusedWindowAttribute] where permit.isActive() {
                let (status, value) = read(app, attribute)
                let window = element(value)
                note("\(attribute)=\(readDescription(status, count: window == nil ? nil : 1))")
                if let window { candidates.append(window) }
            }
            if permit.isActive() {
                let (status, value) = read(app, kAXChildrenAttribute)
                let direct = (value as? [AXUIElement])?.filter { AXReader.string($0, kAXRoleAttribute) == kAXWindowRole }
                note("应用 AXChildren 窗口=\(readDescription(status, count: direct?.count))")
                candidates.append(contentsOf: direct ?? [])
            }
            if let windowHint {
                note("带入最近核验的窗口引用")
                candidates.append(windowHint)
            }
            let preferred = candidates.filter { AXReader.string($0, kAXIdentifierAttribute) == "hatch-full" }
            return preferred.isEmpty ? candidates : preferred
        }

        func verify(_ window: AXUIElement) -> Surface? {
            guard permit.isActive() else { return nil }
            let (roleStatus, role) = read(window, kAXRoleAttribute)
            guard role as? String == kAXWindowRole else {
                note("窗口 AXRole=\(readDescription(roleStatus, count: role == nil ? nil : 0))，不是可读的 AXWindow")
                return nil
            }
            var owner: pid_t = 0
            let pidStatus = AXUIElementGetPid(window, &owner)
            guard pidStatus == .success, owner == pid else {
                note("窗口 AXUIElementGetPid=\(pidStatus.rawValue)，PID 未匹配")
                return nil
            }
            let (minimizedStatus, minimized) = read(window, kAXMinimizedAttribute)
            if minimized as? Bool == true {
                note("窗口 AXMinimized=true")
                return nil
            }
            guard isOptionalValue(minimizedStatus) || minimizedStatus == .success else {
                note("窗口 AXMinimized=\(minimizedStatus.rawValue)")
                return nil
            }
            var frameIssue = ""
            let frame = AXDiscoveryRetry.frame(mayRetry: permit.isActive, read: {
                readFrame(window, timeout: 0.25, issue: &frameIssue)
            }, retry: {
                readFrame(window, timeout: AXDiscoveryRetry.retryTimeout, issue: &frameIssue)
            })
            guard let frame else {
                note("窗口 \(frameIssue)")
                return nil
            }
            let walked = AXSnapshotBudget.inspect(mayRetry: permit.isActive, isComplete: {
                if case .success = $0 { return true }
                return false
            }) { walk(window, budget: $0, permit: permit) }
            guard case .success(let tree) = walked else {
                if case .failure(let issue) = walked { note(issue.detail) }
                return nil
            }
            let webAreas = tree.nodes.indices.filter { tree.nodes[$0].role == "AXWebArea" }
            let main = webAreas.filter { tree.urls[$0].map(MuseApprovalPolicy.isMainChat) == true }
            guard main.count == 1, let index = main.first else {
                note("主聊天 AXWebArea=\(main.count)，WebArea \(webAreas.count) 个／可读 AXURL \(webAreas.filter { tree.urls[$0] != nil }.count) 个")
                return nil
            }
            guard tree.nodes.contains(where: { $0.parent == index }) else {
                note("主聊天 AXWebArea 的 AXChildren / AXContents 未暴露")
                return nil
            }
            let identity = PromptWindowIdentity(pid: pid, accessibilityID: CFHash(window))
            return Surface(window: window, identity: identity, frame: frame, webArea: index,
                           nodes: tree.nodes, elements: tree.elements,
                           review: MuseApprovalPolicy.inspect(tree.nodes, webArea: index, strengths: strengths))
        }
        let resolved = MuseWindowDiscovery.resolve(primary: fullWindows.isEmpty ? windows : fullWindows,
                                                  fallback: alternatives, sameWindow: { CFEqual($0, $1) }, verify: verify)
        switch resolved {
        case .matched(let surface, let recovered):
            return Capture(surface: surface, detail: notes.joined(separator: "；"), recovered: recovered)
        case .unavailable:
            note("未暴露可完整核验的主聊天窗口子树")
        case .ambiguous(let count):
            note("发现 \(count) 个可核验的主聊天窗口，归属歧义")
        }
        return Capture(detail: notes.joined(separator: "；"))
    }

    private static func read(_ element: AXUIElement, _ attribute: String, timeout: Float = 0.25) -> (AXError, CFTypeRef?) {
        AXUIElementSetMessagingTimeout(element, timeout)
        defer { AXUIElementSetMessagingTimeout(element, 0) }
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        return (status, value)
    }

    private static func element(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeBitCast(value, to: AXUIElement.self)
    }

    private static func isOptionalValue(_ error: AXError) -> Bool {
        error == .noValue || error == .attributeUnsupported || error == .notImplemented
    }

    private static func readDescription(_ error: AXError, count: Int?) -> String {
        if error == .success { return count.map(String.init) ?? "返回值不可用" }
        let name: String
        switch error {
        case .noValue: name = "无值"
        case .attributeUnsupported: name = "不支持"
        case .cannotComplete: name = "未响应"
        case .invalidUIElement: name = "引用失效"
        default: name = "读取失败"
        }
        return "\(name)(\(error.rawValue))"
    }

    private static func readFrame(_ element: AXUIElement, timeout: Float, issue: inout String) -> CGRect? {
        issue = ""
        let frame = AXReader.frame(element) { root, name in
            let (status, value) = read(root, name, timeout: timeout)
            if status != .success || value == nil || value.map({ CFGetTypeID($0) }) != AXValueGetTypeID() {
                issue = "\(name)=\(readDescription(status, count: nil))"
            }
            return status == .success ? value : nil
        }
        guard let frame, frame.hasUsableBounds else {
            if issue.isEmpty { issue = "AXPosition / AXSize 几何不可用" }
            return nil
        }
        return frame
    }

    private static func attributeError(_ field: Any) -> AXError? {
        let value = field as CFTypeRef
        guard CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        let axValue = unsafeBitCast(value, to: AXValue.self)
        guard AXValueGetType(axValue) == .axError else { return nil }
        var status: AXError = .success
        return AXValueGetValue(axValue, .axError, &status) ? status : .failure
    }

    private static func url(_ value: Any?) -> URL? {
        (value as? URL) ?? (value as? String).flatMap(URL.init(string:))
    }

    // Where a control may carry its label. The scan and the re-check before a press use the same
    // list, or a button found by its help text could never be pressed. `walk` relies on there being four.
    private static let labelAttributes = [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXHelpAttribute]

    private static func walk(_ root: AXUIElement, budget: AXSnapshotBudget,
                             permit: RunPermit) -> Result<Tree, WalkFailure> {
        let deadline = ProcessInfo.processInfo.systemUptime + min(permit.remaining, budget.seconds)
        let names = [kAXRoleAttribute] + labelAttributes + [kAXURLAttribute, kAXChildrenAttribute, "AXContents", "AXHidden", "AXExpanded", "AXHasPopup"]
        var tree = Tree()
        var stack: [(AXUIElement, Int?)] = [(root, nil)]
        var visited = Set<AXUIElement>()
        while let (node, parent) = stack.popLast() {
            guard permit.isActive(), tree.nodes.count < budget.elementLimit else {
                return .failure(WalkFailure(detail: "窗口子树取消或达到节点上限 \(budget.elementLimit)"))
            }
            let left = deadline - ProcessInfo.processInfo.systemUptime
            guard left > 0 else { return .failure(WalkFailure(detail: "窗口 AX 子树读取超时")) }
            guard visited.insert(node).inserted else { continue }
            AXUIElementSetMessagingTimeout(node, Float(min(left, 0.25)))
            var raw: CFArray?
            let status = AXUIElementCopyMultipleAttributeValues(node, names as CFArray, [], &raw)
            AXUIElementSetMessagingTimeout(node, 0)
            if status == .invalidUIElement {
                return .failure(WalkFailure(detail: "窗口 AX 批读引用失效 (\(status.rawValue))"))
            }
            var fields: [Any?] = []
            if status == .success, let values = raw as? [Any], values.count == names.count {
                for (name, field) in zip(names, values) {
                    if let error = attributeError(field), error != .success {
                        guard isOptionalValue(error) else {
                            return .failure(WalkFailure(detail: "窗口子树 \(name)=\(readDescription(error, count: nil))"))
                        }
                        fields.append(nil)
                    } else {
                        fields.append(field)
                    }
                }
            } else {
                // Some WK leaves reject the batch. Preserve per-attribute errors
                // and keep all requests within the same read deadline.
                for name in names {
                    let remaining = deadline - ProcessInfo.processInfo.systemUptime
                    guard permit.isActive(), remaining > 0 else {
                        return .failure(WalkFailure(detail: "窗口子树 \(name) 读取超时"))
                    }
                    let (error, value) = read(node, name, timeout: Float(min(remaining, 0.25)))
                    guard error == .success || isOptionalValue(error) else {
                        return .failure(WalkFailure(detail: "窗口子树 \(name)=\(readDescription(error, count: nil))"))
                    }
                    fields.append(error == .success ? value : nil)
                }
            }
            guard permit.isActive(), deadline > ProcessInfo.processInfo.systemUptime else {
                return .failure(WalkFailure(detail: "窗口 AX 子树读取超时"))
            }
            guard let role = fields[0] as? String, !role.isEmpty else {
                return .failure(WalkFailure(detail: "窗口子树 AXRole 不可读"))
            }
            if fields[8] as? Bool == true {
                if parent == nil || (role == "AXWebArea" && url(fields[5]).map(MuseApprovalPolicy.isMainChat) == true) {
                    return .failure(WalkFailure(detail: "\(role) AXHidden=true，主聊天子树未核验"))
                }
                continue
            }
            let labels = fields[1...4].compactMap { $0 as? String }.filter { !$0.isEmpty }
            let index = tree.nodes.count
            tree.nodes.append(MuseCardNode(parent: parent, role: role, labels: labels, expanded: fields[9] as? Bool,
                                           hasPopup: MuseApprovalPolicy.truthyPopup(fields[10])))
            tree.elements.append(node)
            if let document = url(fields[5]) { tree.urls[index] = document }
            let children = (fields[6] as? [AXUIElement] ?? []) + (fields[7] as? [AXUIElement] ?? [])
            stack.append(contentsOf: children.reversed().map { ($0, index) })
        }
        return .success(tree)
    }
}

/// Writes structure samples of requests that show a dropdown opener. It only
/// reads accessibility attributes and writes local files.
enum MuseCaptureStore {
    private static let lock = NSLock()
    private static var attempted = Set<String>()
    static var directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/AutoApprove/\(MuseCapture.folderName)")

    private static func row(_ node: MuseCardNode, _ element: AXUIElement, depth: Int) -> MuseCapture.Row {
        var row = MuseCapture.Row(depth: depth, role: node.role, hasPopup: node.hasPopup, expanded: node.expanded)
        let names = [kAXSubroleAttribute, kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute, kAXEnabledAttribute]
        AXUIElementSetMessagingTimeout(element, 0.15)
        defer { AXUIElementSetMessagingTimeout(element, 0) }
        var raw: CFArray?
        if AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &raw) == .success,
           let values = raw as? [Any], values.count == names.count {
            row.subrole = values[0] as? String ?? ""
            row.title = values[1] as? String ?? ""
            row.value = values[2] as? String ?? ""
            row.description = values[3] as? String ?? ""
            row.enabled = values[4] as? Bool
        }
        var actions: CFArray?
        if AXUIElementCopyActionNames(element, &actions) == .success {
            row.actions = (actions as? [String] ?? []).map { $0.hasPrefix("AX") ? String($0.dropFirst(2)) : $0 }
        }
        return row
    }

    /// Returns the main-log line when a new sample was written, otherwise nil.
    static func capture(surface: (nodes: [MuseCardNode], elements: [AXUIElement], webArea: Int),
                        copies: [MuseCard], chosen: MuseCard, plan: ApprovalPlan, permit: RunPermit) -> String? {
        let menus = surface.nodes.indices.filter {
            surface.nodes[$0].role == "AXMenu" && MuseApprovalPolicy.contains($0, under: surface.webArea, in: surface.nodes)
        }
        let name = MuseCapture.fileName(fingerprint: chosen.fingerprint, menuOpen: !menus.isEmpty)
        lock.lock()
        let first = attempted.insert(name).inserted
        lock.unlock()
        // One attempt per file name per process; a failure is not retried every scan.
        guard first, permit.isActive() else { return nil }
        let file = directory.appendingPathComponent(name)
        guard !FileManager.default.fileExists(atPath: file.path) else { return nil }

        let deadline = ProcessInfo.processInfo.systemUptime + 0.6
        var budget = MuseCapture.maxNodes
        func section(_ heading: String, root: Int) -> MuseCapture.Section {
            var rows: [MuseCapture.Row] = []
            for (index, depth) in MuseCapture.subtree(of: root, in: surface.nodes, limit: budget) {
                guard ProcessInfo.processInfo.systemUptime < deadline, permit.isActive() else { break }
                rows.append(row(surface.nodes[index], surface.elements[index], depth: depth))
            }
            budget = max(0, budget - rows.count)
            return MuseCapture.Section(heading: heading, rows: rows,
                                       total: MuseCapture.subtree(of: root, in: surface.nodes, limit: .max).count)
        }
        var sections: [MuseCapture.Section] = []
        for (position, card) in copies.enumerated() {
            let inSidebar = surface.nodes.indices.contains { index in
                surface.nodes[index].labels.contains { ApprovalRules.equals($0, MuseApprovalPolicy.review) }
                    && MuseApprovalPolicy.contains(card.container, under: index, in: surface.nodes)
            }
            let marks = [inSidebar ? "sidebar" : "main chat", card.opener != nil ? "has opener" : "no opener",
                         card.always != nil ? "direct Always button" : nil, card.container == chosen.container ? "CHOSEN" : nil]
            sections.append(section("instance \(position + 1) of \(copies.count): " + marks.compactMap { $0 }.joined(separator: ", "),
                                    root: card.container))
        }
        for menu in menus { sections.append(section("open AXMenu under the web area", root: menu)) }

        let chosenPlace = sections.first { $0.heading.contains("CHOSEN") }?.heading ?? "unknown"
        let header = MuseCapture.Header(time: Date(), fingerprint: chosen.fingerprint, url: "https://muse.ai/",
                                        version: AlwaysAllowState.appVersion, chosen: chosenPlace,
                                        plan: "\(plan.choice.rawValue) (\(plan.primary.label))")
        let body = MuseCapture.render(header, sections: sections)
        do {
            let manager = FileManager.default
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            let existing = (try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey]))?
                .filter { $0.lastPathComponent.hasPrefix("dropdown-") }
                .map { (name: $0.lastPathComponent,
                        modified: (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) } ?? []
            for old in MuseCapture.prune(existing: existing) { try? manager.removeItem(at: directory.appendingPathComponent(old)) }
            let fd = open(file.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, S_IRUSR | S_IWUSR)
            guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? handle.close() }
            try handle.write(contentsOf: Data(body.utf8))
            return MuseCapture.logLine(fingerprint: chosen.fingerprint, file: name,
                                       nodes: sections.reduce(0) { $0 + $1.rows.count })
        } catch {
            return "带下拉开关的卡片结构样本未能保存（\(error.localizedDescription)）；不影响点击"
        }
    }
}

extension UnknownCardStore {
    /// The main-log line for a card that is new in the record, otherwise nil.
    static func note(_ card: UnknownCard) -> String? {
        let start = card.unknown.first.map { String($0.prefix(40)) } ?? ""
        switch shared.record(card, app: AlwaysAllowState.appVersion, time: Date()) {
        case .saved: return "措辞未识别（“\(start)”），全文已记入 \(fileName)；处理方式不变"
        case .full: return "措辞未识别（“\(start)”），但 \(fileName) 已满，未记录；处理方式不变"
        case .failed(let reason): return "措辞未识别（“\(start)”），全文未能记录（\(reason)）；处理方式不变"
        case .known: return nil
        }
    }
}

/// Process-wide Always Allow state: the downgrade store and the audit file.
enum AlwaysAllowState {
    private static let lock = NSLock()
    private static var store = MuseAlwaysDowngrade()
    private static let audit = RuntimeLog(url: FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/\(MuseAlwaysAudit.fileName)"))

    static var auditPath: String { audit.url.path }

    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "unknown"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version)(\(build))"
    }

    static func isDowngraded(_ card: MuseCard) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return store.contains(card)
    }

    static func downgrade(_ card: MuseCard, reason: String) {
        lock.lock(); defer { lock.unlock() }
        store.record(card, reason: reason)
    }

    /// Appends one line to the dedicated append-only audit file.
    static func write(_ line: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        do { try audit.append(line); return true } catch { return false }
    }
}

extension ScanReport {
    /// The same positions as in the result, so an index in an effect names the live card.
    init(_ result: InspectionResult) {
        let outcome: Outcome = switch result.outcome {
        case .found(let candidates):
            .found(candidates.map {
                Card(key: $0.key, promptID: $0.promptID, contentKey: $0.contentKey, method: $0.method, plan: $0.plan.description,
                     request: $0.museCard?.requestKey ?? "", fingerprint: $0.museCard?.fingerprint ?? "", summary: $0.museCard?.summary ?? "")
            })
        case .absent(let message, let axConfirmed): .absent(message, axConfirmed: axConfirmed)
        case .blocked(let message): .blocked(message)
        case .pauseRun(let reason): .pause(reason)
        }
        self.init(outcome: outcome, emptyWindows: result.emptyWindows,
                  evidence: result.museEvidence.map {
                      Evidence(window: $0.window, presentFingerprints: $0.presentFingerprints, redlineCount: $0.redlineCount, complete: $0.complete,
                               requests: $0.requests, waiting: $0.waiting, connectors: $0.connectors)
                  }, discovery: result.museDiscovery, notes: result.museNotes,
                  offWindow: result.museOffWindow.map { OffWindow(request: $0.request, fingerprint: $0.fingerprint, promptID: $0.promptID, unique: $0.unique) })
    }
}

extension PressOutcome {
    init?(_ report: ApprovalReport) {
        if let skipped = report.skippedFrame { self = .unsent(skipped.message) }
        else if case .pauseRun(let reason) = report.abort { self = .pause(reason) }
        else if case .skipCard(let reason) = report.abort { self = .uncertain(reason) }
        else if let choice = report.choice { self = .sent(choice: choice.rawValue) }
        else { return nil }
    }
}

extension Detector {
    func inspectMuse(pid: pid_t, target: TargetIdentity, permit: RunPermit, strengths: StrengthSettings,
                     windowHint: AXUIElement? = nil) -> InspectionResult {
        MuseMainAX.inspect(target: target, pid: pid, permit: permit, strengths: strengths, windowHint: windowHint)
    }

    func scrollMuse(_ card: MuseOffWindowCard, target: TargetIdentity, pid: pid_t, permit: RunPermit,
                    stillIdle: @Sendable () -> Bool) -> MuseScrollResult {
        MuseMainAX.scrollIntoView(card, target: target, pid: pid, permit: permit, stillIdle: stillIdle)
    }

    func performMuse(_ candidate: Candidate, permit: RunPermit) -> ApprovalReport {
        MuseMainAX.perform(candidate, permit: permit)
    }
}
