import AppKit
import ApplicationServices

struct MuseScanEvidence {
    let window: PromptWindowIdentity
    let presentFingerprints: Set<String>
    let redlineCount: Int
    let complete: Bool
    var windowRoot: AXUIElement? = nil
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

    static func inspect(target: TargetIdentity, pid: pid_t, permit: RunPermit, windowHint: AXUIElement? = nil) -> InspectionResult {
        guard permit.isActive(), AXIsProcessTrusted(), target.matches(pid) else {
            return InspectionResult(outcome: .pauseRun("Muse 或辅助功能权限已改变"), emptyWindows: [])
        }
        let capture = capture(target: target, pid: pid, permit: permit, windowHint: windowHint)
        guard let surface = capture.surface else {
            return InspectionResult(outcome: .blocked("等待可核验的 Muse 主聊天 AX 窗口：\(capture.detail)"), emptyWindows: [])
        }
        let review = surface.review
        let evidence = MuseScanEvidence(window: surface.identity,
            presentFingerprints: Set(review.cards.map(\.fingerprint)),
            redlineCount: review.redline,
            complete: review.incomplete == 0 && (!review.pending || !review.cards.isEmpty || review.redline > 0),
            windowRoot: surface.window)
        let recovery = capture.recovered ? "主聊 AX 窗口已由备用来源重新核验：\(capture.detail)" : nil
        var buttonIssues: [String] = []
        let candidates: [Candidate] = review.cards.compactMap { card in
            let element = surface.elements[card.allow]
            guard permit.isActive(),
                  let label = surface.nodes[card.allow].labels.first(where: {
                      ApprovalRules.equals($0, MuseApprovalPolicy.ordinaryAllow)
                  }) else { return nil }
            var frameIssue = ""
            guard let rect = readFrame(element, timeout: 0.25, issue: &frameIssue),
                  surface.frame.contains(rect) else {
                buttonIssues.append(frameIssue.isEmpty ? "Allow 几何超出窗口" : "Allow \(frameIssue)")
                return nil
            }
            guard (AXReader.value(element, kAXEnabledAttribute) as? Bool) != false else {
                buttonIssues.append("Allow AXEnabled=false")
                return nil
            }
            guard AXReader.supports(element) else {
                buttonIssues.append("Allow AXPress 动作未暴露或不可读")
                return nil
            }
            let control = ApprovalControl(id: "muse-\(card.allow)", label: label, rect: rect)
            let plan = ApprovalPlan(choice: .task, primary: control, anchor: control, fallback: nil)
            var key = surface.identity
            key.cardFingerprint = card.fingerprint
            return Candidate(target: target, pid: pid, method: .accessibility, plan: plan, frame: surface.frame,
                promptID: key, window: surface.window, capturedAt: Date(), baselineWindows: [], baselineAXWindows: [],
                baselineControls: [], desktopState: DesktopWindowState(
                    targetIsFrontmost: NSWorkspace.shared.frontmostApplication?.processIdentifier == pid, isCovered: false),
                museCard: card)
        }
        if !candidates.isEmpty {
            return InspectionResult(outcome: .found(candidates), emptyWindows: [], museEvidence: evidence, museDiscovery: recovery)
        }
        if review.redline > 0 {
            return InspectionResult(outcome: .blocked("主聊批准：命中红线，不发送点击"), emptyWindows: [], museEvidence: evidence, museDiscovery: recovery)
        }
        if review.pending {
            let steps = Array(Set(buttonIssues)).sorted()
            let detail = steps.isEmpty ? "" : "（\(steps.joined(separator: "，"))）"
            return InspectionResult(outcome: .blocked("主聊批准：待批卡未能完整核验\(detail)，继续读取"),
                                    emptyWindows: [], museEvidence: evidence, museDiscovery: recovery)
        }
        return InspectionResult(outcome: .absent("等待 Muse 主聊天及批准侧栏的待批卡", axConfirmed: true),
                                emptyWindows: [surface.identity], museEvidence: evidence, museDiscovery: recovery)
    }

    static func perform(_ candidate: Candidate, permit: RunPermit) -> ApprovalReport {
        guard let old = candidate.museCard, let expectedWindow = candidate.window else {
            return unsent("主聊天窗口已改变或复核读取不完整")
        }
        let capture = capture(target: candidate.target, pid: candidate.pid, permit: permit, windowHint: expectedWindow)
        guard let current = capture.surface else {
            return unsent("主聊天窗口已改变或复核读取不完整：\(capture.detail)")
        }
        guard CFEqual(current.window, expectedWindow) else { return unsent("主聊天窗口已改变，未发送动作") }
        let possible = current.review.cards.compactMap { card -> (MuseCard, CGRect)? in
            guard card.fingerprint == old.fingerprint,
                  let rect = AXReader.frame(current.elements[card.allow]),
                  current.frame.contains(rect), PromptPlanner.close(rect, candidate.plan.primary.rect) else { return nil }
            return (card, rect)
        }
        guard possible.count == 1, let (card, _) = possible.first else {
            return unsent("待批卡内容、按钮位置已变化，或位置有歧义")
        }

        let reference = current.elements[card.allow]
        let ancestorProof = MuseApprovalPolicy.contains(current.webArea, under: 0, in: current.nodes)
            && MuseApprovalPolicy.contains(card.container, under: current.webArea, in: current.nodes)
            && MuseApprovalPolicy.contains(card.allow, under: card.container, in: current.nodes)
        var buttonPID: pid_t = 0
        let sameProcess = AXUIElementGetPid(reference, &buttonPID) == .success && buttonPID == candidate.pid
        let owner = reportedOwner(reference, window: current.window, expectedPID: candidate.pid)
        guard MuseOwnership.accepts(descendsFromWindow: ancestorProof, sameProcess: sameProcess, reportedOwner: owner)
        else { return unsent("控件未通过新主聊窗口子树归属复核（\(owner)）") }

        let currentNames = [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute]
            .compactMap { AXReader.string(reference, $0) }
        guard currentNames.contains(where: { ApprovalRules.equals($0, [candidate.plan.primary.label]) }),
              (AXReader.value(reference, kAXEnabledAttribute) as? Bool) != false,
              AXReader.supports(reference),
              url(AXReader.value(current.elements[current.webArea], kAXURLAttribute)).map(MuseApprovalPolicy.isMainChat) == true,
              candidate.target.matches(candidate.pid), AXIsProcessTrusted() else {
            return unsent("发送前 Muse 页面、按钮或权限已变")
        }
        AXUIElementSetMessagingTimeout(reference, 0.5)
        defer { AXUIElementSetMessagingTimeout(reference, 0) }
        guard permit.authorizeInput() else { return unsent("运行已取消") }
        let result = AXUIElementPerformAction(reference, kAXPressAction as CFString)
        if result == .success {
            let discovery = capture.recovered ? "；窗口由备用 AX 来源重新核验（\(capture.detail)）" : ""
            return ApprovalReport(choice: .task, logs: ["主聊归属复核通过：新读窗口 → 主聊天 → 同一待批容器 → Allow；AXWindow=\(owner)\(discovery)"])
        }
        return ApprovalReport(abort: .skipCard("主聊 AXPress 已调用，结果未确认（\(result.rawValue)）"))
    }

    private static func unsent(_ message: String) -> ApprovalReport {
        ApprovalReport(skippedFrame: .init(message: message, primaryWasSent: false))
    }

    private static func reportedOwner(_ reference: AXUIElement, window: AXUIElement, expectedPID: pid_t) -> MuseOwnerReport {
        guard let owner = AXReader.element(reference, kAXWindowAttribute) else { return .unavailable }
        if CFEqual(owner, window) { return .expectedWindow }
        var pid: pid_t = 0
        // The same PID only identifies the AXApplication fallback and never
        // replaces the child proof from the freshly enumerated AX window.
        if AXReader.string(owner, kAXRoleAttribute) == kAXApplicationRole,
           AXUIElementGetPid(owner, &pid) == .success && pid == expectedPID { return .application }
        return .other
    }

    private static func capture(target: TargetIdentity, pid: pid_t, permit: RunPermit,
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
                           review: MuseApprovalPolicy.inspect(tree.nodes, webArea: index))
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

    private static func walk(_ root: AXUIElement, budget: AXSnapshotBudget,
                             permit: RunPermit) -> Result<Tree, WalkFailure> {
        let deadline = ProcessInfo.processInfo.systemUptime + min(permit.remaining, budget.seconds)
        let names = [kAXRoleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXHelpAttribute,
                     kAXURLAttribute, kAXChildrenAttribute, "AXContents", "AXHidden"]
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
            tree.nodes.append(MuseCardNode(parent: parent, role: role, labels: labels))
            tree.elements.append(node)
            if let document = url(fields[5]) { tree.urls[index] = document }
            let children = (fields[6] as? [AXUIElement] ?? []) + (fields[7] as? [AXUIElement] ?? [])
            stack.append(contentsOf: children.reversed().map { ($0, index) })
        }
        return .success(tree)
    }
}

extension Detector {
    func inspectMuse(pid: pid_t, target: TargetIdentity, permit: RunPermit, windowHint: AXUIElement? = nil) -> InspectionResult {
        MuseMainAX.inspect(target: target, pid: pid, permit: permit, windowHint: windowHint)
    }

    func performMuse(_ candidate: Candidate, permit: RunPermit) -> ApprovalReport {
        MuseMainAX.perform(candidate, permit: permit)
    }
}
