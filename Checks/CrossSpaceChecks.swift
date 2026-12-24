import CoreGraphics
import Foundation

/// Counts the checks that really ran; stops at the first one that fails.
nonisolated(unsafe) private var checked = 0
private func check(_ holds: @autoclosure () throws -> Bool, _ text: @autoclosure () -> String = "",
                          file: StaticString = #file, line: UInt = #line) rethrows {
    let held = try holds()
    precondition(held, text(), file: file, line: line)
    checked += 1
}

@main
struct CrossSpaceChecks {
    static func main() throws {
        let pid: pid_t = 10
        let frame = CGRect(x: 80, y: 50, width: 600, height: 550)
        let axIdentity = PromptWindowIdentity(pid: pid, accessibilityID: 42)
        let rules = ApprovalRules()
        let unavailable = DesktopWindowState(targetIsFrontmost: true, isCovered: false, isOnCurrentDesktop: false)
        let allow = ApprovalControl(id: "allow", label: "此任务内允许", rect: CGRect(x: 110, y: 500, width: 100, height: 25))
        let deny = ApprovalControl(id: "deny", label: "拒绝", rect: CGRect(x: 240, y: 500, width: 80, height: 25))
        let texts = [allow.label, deny.label, "Yo wants to control your computer"]
        check(axIdentity.cgWindowID == nil && unavailable.allows(.accessibility) &&
                     PromptPlanner.selectAX(controls: [allow, deny], texts: texts, frame: frame, rules: rules).plan?.choice == .task,
                     "AX content without an on-screen CG record can generate a plan")
        check(!unavailable.allows(.ocr) && unavailable.description.contains("不在当前桌面"),
                     "Other Space prohibits OCR even when the app itself is frontmost")
        check(PromptPlanner.selectAX(controls: [allow], texts: [allow.label, texts[2]], frame: frame, rules: rules).plan == nil &&
                     PromptPlanner.selectAX(controls: [allow, deny], texts: [allow.label, deny.label], frame: frame, rules: rules).plan == nil,
                     "Off-desktop AX still requires both deny and context")

        var gate = DetectionGate()
        check(!gate.observe("ax", promptID: axIdentity) && gate.observe("ax", promptID: axIdentity),
                     "Off-desktop AX still requires two stable observations")
        gate.clicked(axIdentity, method: .accessibility)
        let onDesktop = PromptWindowIdentity(pid: pid, accessibilityID: 42, cgWindowID: 90)
        _ = gate.observe("ax now visible", promptID: onDesktop)
        check(!gate.observe("ax now visible", promptID: onDesktop),
                     "Returning to the current Space cannot bypass the AX latch")

        let ocrOnly = PromptWindowIdentity(pid: pid, cgWindowID: 90)
        gate.absent(axConfirmed: false)
        gate.absent(axConfirmed: false)
        _ = gate.observe("ocr", promptID: ocrOnly)
        check(!gate.observe("ocr", promptID: ocrOnly), "OCR nonmatches cannot clear an unassociated AX latch")
        gate.absent(axConfirmed: true)
        gate.absent(axConfirmed: true)
        check(!gate.observe("ocr", promptID: ocrOnly) && gate.observe("ocr", promptID: ocrOnly),
                     "Two confirmed AX absences release the latch and still require stable observations")

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let logURL = root.appendingPathComponent("Logs/AutoApprove.log")
        let previous = "[10:28:00] 旧日志"
        let next = "[10:28:01] 辅助功能 · 窗口不在当前桌面"
        try RuntimeLog(url: logURL).append(previous)
        try RuntimeLog(url: logURL).append(next)
        let saved = try String(contentsOf: logURL, encoding: .utf8)
        check(saved == "\(previous)\n\(next)\n", "New log writer appends instead of truncating")
        print("PASS: \(checked) cross-Space AX/OCR, latch, and persistent log checks")
    }
}
