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
struct RunStateChecks {
    static func main() async throws {
        var settings = SettingsSnapshot(target: .init(bundleID: "example.agent", path: "/Applications/Agent.app"),
                                        recognitionMode: 1, detectOnly: false,
                                        buttonText: "Allow for this task", contextText: "control your computer")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ClickerStateStore(url: root.appendingPathComponent("state.json"))
        let initial = try store.load()
        check(initial == nil, "Missing state is safe for first launch")
        let armed = SavedClickerState(settings: settings, arming: .automatic, launchAtLogin: true)
        try store.save(armed)
        let restored = try ClickerStateStore(url: store.url).load()
        check(restored == armed && restored?.restorableMode == .automatic, "A different reader restores all saved values and automatic mode")

        let paused = SavedClickerState(settings: settings, arming: .paused, launchAtLogin: false)
        try store.save(paused)
        let afterPause = try store.load()
        check(afterPause == paused && afterPause?.restorableMode == .paused, "Pause and login off immediately replace armed state")
        try Data("bad JSON".utf8).write(to: store.url)
        do {
            _ = try store.load()
            preconditionFailure("Corrupt state must not enable recovery")
        } catch is DecodingError {}
        settings.detectOnly = true
        let dryRun = SavedClickerState(settings: settings, arming: .dryRun, launchAtLogin: true)
        try store.save(dryRun)
        let restoredDryRun = try store.load()
        check(restoredDryRun?.restorableMode == .dryRun, "Dry-run restarts in dry-run")
        check(SavedClickerState(settings: settings, arming: .automatic, launchAtLogin: true).restorableMode == .paused,
                     "Mismatched armed mode and checkbox fail closed")
        settings.target = nil
        check(SavedClickerState(settings: settings, arming: .dryRun, launchAtLogin: true).restorableMode == .paused,
                     "A missing target cannot restore armed")

        var lifecycle = RunLifecycle()
        lifecycle.requestedMode = .automatic
        lifecycle.suspend(.sleep)
        check(lifecycle.activeMode == nil && lifecycle.requestedMode == .automatic, "Sleep preserves arming intent while canceling scanning")
        let waking = lifecycle.resume(.sleep)
        let duplicateWake = lifecycle.resume(.sleep)
        check(waking == .automatic && duplicateWake == nil, "Wake resumes exactly once")
        lifecycle.requestedMode = .dryRun
        lifecycle.suspend(.sessionInactive)
        lifecycle.suspend(.sleep)
        let wakeWithInactiveSession = lifecycle.resume(.sleep)
        let activeSession = lifecycle.resume(.sessionInactive)
        check(wakeWithInactiveSession == nil && activeSession == .dryRun, "Wait for active user session and resume original mode")
        lifecycle.suspend(.sleep)
        lifecycle.requestedMode = .paused
        let wakeAfterPause = lifecycle.resume(.sleep)
        check(wakeAfterPause == nil && lifecycle.activeMode == nil, "A manual or global pause prevents wake restoration")

        let control = ApprovalControl(id: "button", label: "Allow for this task", rect: CGRect(x: 0, y: 0, width: 80, height: 20))
        let plan = ApprovalPlan(choice: .task, primary: control, anchor: control, fallback: control)
        var events: [String] = []
        var operations = ApprovalOperations(validate: {},
                                            primary: { throw ApprovalFailure("点击前允许选项发生变化") },
                                            readMenu: { .waiting },
                                            chooseMenu: { _ in events.append("selected") },
                                            dismissMenu: { events.append("dismissed") },
                                            fallback: { events.append("fallback") }, wait: {})
        let abort = await ApprovalWorkflow.run(plan: plan, rules: ApprovalRules(), dryRun: false, operations: operations)
        guard case .skipCard(let reason) = abort.abort else { preconditionFailure("Card revalidation must keep the run armed") }
        check(events.isEmpty && reason == "点击前允许选项发生变化", "The changed card dispatches no input and explains the skip")
        operations.validate = { throw ApprovalFailure("辅助功能权限失效", global: true) }
        let denied = await ApprovalWorkflow.run(plan: plan, rules: ApprovalRules(), dryRun: false, operations: operations)
        guard case .pauseRun = denied.abort else { preconditionFailure("Global permission failures must pause") }

        let skipped = PromptWindowIdentity(pid: 41, accessibilityID: 10)
        let later = PromptWindowIdentity(pid: 41, accessibilityID: 11)
        var gate = DetectionGate()
        gate.clicked(skipped, method: .accessibility)
        check(gate.nextCandidate([skipped, later], window: { $0 }) == later,
                     "A clicked window must not starve a later exposed window")
        check(gate.nextCandidate([skipped], window: { $0 }) == skipped,
                     "Continue observing a clicked window for its normal timeout")
        gate.skipCard(skipped, method: .accessibility)
        check(gate.nextCandidate([skipped], window: { $0 }) == nil,
                     "An uncertain input must never be selected for a retry")
        check(gate.isSkipping(skipped) && !gate.isSkipping(later), "A skipped card is quarantined and another window remains eligible")
        let laterFirst = gate.observe("later", promptID: later)
        let laterSecond = gate.observe("later", promptID: later)
        check(!laterFirst && laterSecond, "The next window still requires a new stable pair")
        gate.observeEmptyWindows([skipped])
        check(gate.isSkipping(skipped), "One absence cannot clear a skipped window")
        gate.observeEmptyWindows([skipped])
        check(!gate.isSkipping(skipped), "Two verified absences clear only the skipped window")

        // One-time copy of data saved under the former product name.
        let manager = FileManager.default
        func supportDir() -> URL {
            let dir = manager.temporaryDirectory.appendingPathComponent("autoapprove-migration-\(UUID().uuidString)")
            try! manager.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir
        }
        func text(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }
        let support = supportDir()
        defer { try? manager.removeItem(at: support) }
        let oldDir = support.appendingPathComponent(LegacyDataMigration.legacyFolder)
        let newDir = support.appendingPathComponent(LegacyDataMigration.folder)
        check(LegacyDataMigration.run(support: support).isEmpty && !manager.fileExists(atPath: newDir.path),
                     "Nothing to migrate creates nothing")
        try! manager.createDirectory(at: oldDir.appendingPathComponent("captures"), withIntermediateDirectories: true)
        try! "{\"arming\":\"paused\"}".write(to: oldDir.appendingPathComponent("state.json"), atomically: true, encoding: .utf8)
        try! "sample".write(to: oldDir.appendingPathComponent("captures/dropdown-ab12.txt"), atomically: true, encoding: .utf8)
        try! "unrelated".write(to: oldDir.appendingPathComponent("other.txt"), atomically: true, encoding: .utf8)
        check(LegacyDataMigration.run(support: support) == ["state.json", "captures"], "First launch copies state and captures")
        check(text(newDir.appendingPathComponent("state.json")) == "{\"arming\":\"paused\"}"
            && text(newDir.appendingPathComponent("captures/dropdown-ab12.txt")) == "sample"
            && !manager.fileExists(atPath: newDir.appendingPathComponent("other.txt").path),
                     "Only state.json and captures are copied, with their contents")
        check(text(oldDir.appendingPathComponent("state.json")) == "{\"arming\":\"paused\"}"
            && text(oldDir.appendingPathComponent("captures/dropdown-ab12.txt")) == "sample",
                     "The old data is copied, not moved")
        try! "{\"arming\":\"automatic\"}".write(to: newDir.appendingPathComponent("state.json"), atomically: true, encoding: .utf8)
        try! "{\"arming\":\"dryRun\"}".write(to: oldDir.appendingPathComponent("state.json"), atomically: true, encoding: .utf8)
        check(LegacyDataMigration.run(support: support).isEmpty
            && text(newDir.appendingPathComponent("state.json")) == "{\"arming\":\"automatic\"}",
                     "Existing data under the new name is never overwritten")
        let stateOnly = supportDir()
        defer { try? manager.removeItem(at: stateOnly) }
        try! manager.createDirectory(at: stateOnly.appendingPathComponent(LegacyDataMigration.legacyFolder), withIntermediateDirectories: true)
        try! "{}".write(to: stateOnly.appendingPathComponent("MuseClicker/state.json"), atomically: true, encoding: .utf8)
        check(LegacyDataMigration.run(support: stateOnly) == ["state.json"], "Missing captures are simply skipped")
        // Trigger: one item cannot be copied, for example because the disk is full.
        final class FullDisk: FileManager {
            var refused = "state.json"
            override func copyItem(at source: URL, to target: URL) throws {
                if source.lastPathComponent == refused { throw CocoaError(.fileWriteOutOfSpace) }
                try super.copyItem(at: source, to: target)
            }
        }
        let retried = supportDir()
        defer { try? manager.removeItem(at: retried) }
        try! manager.createDirectory(at: retried.appendingPathComponent("MuseClicker/captures"), withIntermediateDirectories: true)
        try! "{}".write(to: retried.appendingPathComponent("MuseClicker/state.json"), atomically: true, encoding: .utf8)
        let interrupted = LegacyDataMigration.run(support: retried, manager: FullDisk())
        check(LegacyDataMigration.failed(interrupted), "A failed copy is reported")
        check(try! manager.contentsOfDirectory(atPath: retried.path) == ["MuseClicker"], "A failed copy leaves nothing behind")
        try! manager.createDirectory(at: retried.appendingPathComponent("AutoApprove.partial/captures"), withIntermediateDirectories: true)
        let second = LegacyDataMigration.run(support: retried)
        check(second == ["state.json", "captures"] && !LegacyDataMigration.failed(second), "The next launch copies everything")
        // Trigger: a sample the user cannot read.
        try! manager.removeItem(at: retried.appendingPathComponent("AutoApprove"))
        let unreadable = FullDisk()
        unreadable.refused = "captures"
        let partly = LegacyDataMigration.run(support: retried, manager: unreadable)
        check(partly.count == 2 && partly[0] == "state.json" && partly[1].hasPrefix("captures 未复制") && !LegacyDataMigration.failed(partly),
                     "Unreadable samples do not cost the settings, and the log says so")
        check(text(retried.appendingPathComponent("AutoApprove/state.json")) == "{}", "The settings are there")
        check(ClickerStateStore().url.path.hasSuffix("Library/Application Support/AutoApprove/state.json"),
                     "Saved state lives under the new name")

        check(PauseNotice.isUnattended(reason: "已暂停：Muse 或辅助功能权限已改变", wasArmed: true),
                     "A pause the app decided on by itself is marked in the menu bar")
        check(!PauseNotice.isUnattended(reason: PauseNotice.userReason, wasArmed: true),
                     "A pause the user asked for is not marked")
        check(!PauseNotice.isUnattended(reason: "未自动恢复：辅助功能未授权", wasArmed: false),
                     "Nothing is marked when the app was not armed")

        // Trigger: Accessibility is revoked while armed, then the Mac sleeps and wakes.
        var notice = PauseNotice()
        notice.stopped(reason: "已暂停：辅助功能权限已失效", wasArmed: true)
        check(notice.active == "已暂停：辅助功能权限已失效", "A self-initiated pause is shown with its reason")
        notice.stopped(reason: "设置已更改", wasArmed: false)
        check(notice.active == "已暂停：辅助功能权限已失效", "A stop while already paused does not hide it")
        notice.stopped(reason: PauseNotice.userReason, wasArmed: false)
        check(notice.active == nil, "An explicit pause by the user acknowledges it")
        notice.stopped(reason: "状态保存失败", wasArmed: true)
        check(notice.active != nil, "A pause caused by a failed save is shown too")
        notice.started()
        check(notice.active == nil, "Starting again clears it")

        // Trigger: the app was armed, and at login Muse is being updated or its disk is not mounted.
        let missing = armed.launch(targetUsable: false)
        check(missing.mode == .paused && missing.pausedItself, "An unusable target starts paused and says so")
        check(missing.missingTarget == armed.settings.target, "The saved target is kept for when Muse is back")
        check(armed.launch(targetUsable: true) == .init(mode: .automatic, pausedItself: false, missingTarget: nil),
                     "A usable target restores the saved mode")
        check(!paused.launch(targetUsable: false).pausedItself, "Nothing is marked when the app was already paused")

        // Trigger: Launch at Login is off, then state.json is corrupt or was removed after a failed save.
        check(!LoginPreference.initial(saved: nil, firstLaunch: false, registered: false),
                     "Lost settings do not switch Launch at Login back on")
        check(LoginPreference.initial(saved: nil, firstLaunch: false, registered: true)
            && LoginPreference.initial(saved: nil, firstLaunch: true, registered: false), "A registered item and a first launch stay on")
        check(!LoginPreference.initial(saved: false, firstLaunch: true, registered: true)
            && LoginPreference.initial(saved: true, firstLaunch: false, registered: false), "A saved choice always wins")
        check(store.folderExists && !ClickerStateStore(url: root.appendingPathComponent("none/state.json")).folderExists,
                     "Only a missing folder is a first launch")
        // Trigger: a key in state.json has a byte that is not valid text, a control character or a broken
        // escape. JSONDecoder stops the whole app on that, so it would crash at every launch.
        for damaged in [Data("{\"ar".utf8) + [0xFF] + Data("ing\":\"paused\"}".utf8), Data("{\"arming\":\"pa".utf8) + [0xFF] + Data("sed\"}".utf8), Data([0xC3]), Data("{\"ar\u{1}ming\":\"paused\"}".utf8), Data("{\"ar\\qing\":1}".utf8), Data("{\"a\\u12\":1}".utf8)] {
            try damaged.write(to: store.url)
            check((try? store.load()) == nil, "A damaged file is an error, not a crash")
        }
        for text in ["broken one", "broken two"] {
            try Data(text.utf8).write(to: store.url)
            try store.setAside()
            let kept = try String(contentsOf: store.url.appendingPathExtension("bad"), encoding: .utf8)
            check(kept == text && !manager.fileExists(atPath: store.url.path), "An unreadable state file is kept aside, the newest one last")
        }

        let muse = "com.meta.endo", path = "/Applications/Muse.app"
        func cause(trusted: Bool = true, found: Bool = true, terminated: Bool = false,
                   bundle: String? = "com.meta.endo", at: String? = "/Applications/Muse.app") -> PauseCause? {
            PauseCause.classify(.init(trusted: trusted, found: found, terminated: terminated, bundleID: bundle, path: at),
                                expectedBundleID: muse, expectedPath: path)
        }
        check(cause() == nil, "A matching, permitted target is no reason to pause")
        check(cause(trusted: false, found: false) == .accessibilityLost, "A lost permission is named first")
        check(cause(found: false, bundle: nil, at: nil) == .processMissing, "A missing process is named")
        check(cause(terminated: true) == .processTerminated, "A terminated process is named")
        check(cause(bundle: "other") == .bundleChanged("other") && cause(bundle: nil) == .bundleChanged(nil),
                     "A changed or unreadable bundle ID is named")
        check(cause(at: "/tmp/Muse.app") == .pathChanged("/tmp/Muse.app") && cause(at: nil) == .pathChanged(nil),
                     "A changed or unreadable path is named")
        func installed(_ exists: Bool = true, movedTo: String? = nil, id: String? = "com.meta.endo") -> PauseCause? {
            PauseCause.installed(exists: exists, movedTo: movedTo, bundleID: id, expectedBundleID: muse)
        }
        check(installed() == nil && installed(false) == .appMissing && installed(movedTo: "/tmp/Muse.app") == .pathChanged("/tmp/Muse.app")
            && installed(id: "other") == .bundleChanged("other"), "The check before every scan names the cause too")
        let causes: [PauseCause] = [.appMissing, .accessibilityLost, .processMissing, .processTerminated, .bundleChanged(nil), .pathChanged(nil)]
        check(Set(causes.map(\.message)).count == causes.count, "Every pause cause has its own log text")
        check(causes.allSatisfy { PauseNotice.isUnattended(reason: "已暂停：\($0.message)", wasArmed: true) },
                     "Every pause cause is still marked in the menu bar")

        // A file saved by build 24 or earlier has no strengths. It still arms, with everything strict.
        func state(_ strengths: String) -> SavedClickerState? {
            let json = """
            {"settings":{"target":{"bundleID":"com.meta.endo","path":"/Applications/Muse.app"},"recognitionMode":0,"detectOnly":false,
             "buttonText":"此任务内允许","contextText":"控制你的电脑"\(strengths)},"arming":"automatic","launchAtLogin":true}
            """
            return try? JSONDecoder().decode(SavedClickerState.self, from: Data(json.utf8))
        }
        for strengths in ["", ",\"strengths\":{\"access\":\"everything\"}", ",\"strengths\":12"] {
            check(state(strengths)?.restorableMode == .automatic && state(strengths)?.settings.strengths == StrengthSettings(),
                         "Old or damaged strengths load as strict and do not disarm the app: \(strengths)")
        }
        check(state(",\"strengths\":{\"access\":\"relaxed\"}")?.settings.strengths.relaxedCategories == [.access],
                     "A relaxed category is still relaxed after a restart")
        print("PASS: \(checked) durable state, launch/wake recovery, legacy data copy, pause notice, and per-card abort checks")
    }
}
