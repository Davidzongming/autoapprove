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
struct SettingsChangeChecks {
    static func main() {
        let original = SettingsSnapshot(
            target: .init(bundleID: "com.example.muse", path: "/Applications/Muse.app"),
            recognitionMode: 0, detectOnly: false, buttonText: "此任务内允许", contextText: "控制你的电脑"
        )
        let modeTitle: (Int) -> String = { $0 == 1 ? "仅辅助功能" : "自动" }
        var monitor = SettingsChangeMonitor(original)
        var armed = true
        var pauseLog: [String] = []
        func simulateInteraction(_ current: SettingsSnapshot) {
            if let reason = monitor.record(current, recognitionTitle: modeTitle) {
                armed = false
                pauseLog.append(reason)
            }
        }
        simulateInteraction(original)
        check(armed && pauseLog.isEmpty, "Focusing, cancelling a menu, or reselecting the current value leaves detection armed")

        var updated = original
        updated.recognitionMode = 1
        simulateInteraction(updated)
        check(!armed && pauseLog.count == 1 && pauseLog.last?.contains("设置已更改（识别方式），当前暂停") == true
                     && pauseLog.last?.contains("仅辅助功能") == true, "A real mode change pauses and logs the control name and new value")
        simulateInteraction(updated)
        check(pauseLog.count == 1, "Repeated notifications of the saved value do not generate another pause")

        func reason(after update: (inout SettingsSnapshot) -> Void) -> String {
            var next = original
            update(&next)
            var monitor = SettingsChangeMonitor(original)
            return monitor.record(next, recognitionTitle: modeTitle) ?? ""
        }
        check(reason { $0.target = .init(bundleID: "com.example.other", path: "/Applications/Other.app") }
            .contains("目标应用 → com.example.other"), "Switching apps identifies the new bundle")
        check(reason { $0.target = .init(bundleID: "com.example.muse", path: "/tmp/Muse.app") }
            .contains("目标应用 → com.example.muse · /tmp/Muse.app"), "A different path for the same bundle is a new target")
        check(reason { $0.detectOnly = true }.contains("仅识别 → 已勾选"), "A real checkbox change reports the new state")
        check(reason { $0.buttonText = "允许此操作" }.contains("允许按钮文字 → \"允许此操作\""), "Allow text changes identify the field and value")
        check(reason { $0.contextText = "请求电脑控制" }.contains("电脑控制说明 → \"请求电脑控制\""), "Context changes identify the field and value")
        check(reason {
            $0.buttonText = "Allow"
            $0.contextText = "Control your computer"
        }.contains("设置已更改（允许按钮文字、电脑控制说明）"), "A grouped rules reset names both changed fields")
        // Deterministic debounce clock: pause immediately on each edit, log once after quiet time.
        var debounced = SettingsChangeMonitor(original)
        var current = original
        var pauses = 0
        func edit(_ update: (inout SettingsSnapshot) -> Void, at now: TimeInterval) {
            update(&current)
            if debounced.record(current, recognitionTitle: modeTitle, now: now) != nil { pauses += 1 }
        }
        edit({ $0.buttonText = "A" }, at: 100)
        check(pauses == 1 && debounced.takeLog(now: 101.99) == nil, "First edit pauses immediately while its log waits")
        edit({ $0.buttonText = "Allow" }, at: 101.5)
        edit({ $0.contextText = "New context" }, at: 103)
        check(pauses == 3 && debounced.takeLog(now: 104.99) == nil, "Each real edit pauses immediately and extends the quiet period")
        let combined = debounced.takeLog(now: 105)
        check(combined?.contains("设置已更改（允许按钮文字、电脑控制说明），当前暂停") == true &&
                     combined?.contains("允许按钮文字 → \"Allow\"") == true && combined?.contains("New context") == true &&
                     combined?.contains("→ \"A\"") == false, "A burst logs each changed control once with its final value")
        check(debounced.takeLog(now: 1_000) == nil, "Flushing again cannot duplicate a burst log")
        edit({ $0.recognitionMode = 1 }, at: 200)
        check(debounced.record(current, recognitionTitle: modeTitle, now: 201.5) == nil,
                     "Unchanged notifications do not pause or extend the deadline")
        check(debounced.takeLog(now: 202)?.contains("识别方式 → 仅辅助功能") == true,
                     "A later burst logs independently at exactly two seconds")
        edit({ $0.detectOnly = true }, at: 300)
        edit({ $0.detectOnly = false }, at: 301)
        check(debounced.takeLog(now: 303)?.contains("仅识别 → 已取消勾选") == true,
                     "A change reverted within a burst still records the pause and final value")
        edit({ $0.contextText = "Final" }, at: 400)
        check(debounced.takeLog(now: 400, force: true)?.contains("Final") == true &&
                     debounced.takeLog(now: 402) == nil, "Starting or quitting flushes a pending log exactly once")
        // Strengths: a change stops the run like any other setting and is named in the log.
        check(original.strengths == StrengthSettings() && original.strengths.relaxedCategories.isEmpty, "Every category starts strict")
        for category in StrengthCategory.allCases {
            check(original.strengths[category] == .strict, "\(category) starts strict")
            let message = reason { $0.strengths[category] = .relaxed }
            check(message.contains("当前暂停") && message.contains("类别强度 · \(category.title) → 宽松"), "Relaxing \(category) pauses and is named: \(message)")
            check(!message.contains("严格"), "Only the changed category is listed: \(message)")
        }
        var relaxed = original
        relaxed.strengths[.publishing] = .relaxed
        var back = SettingsChangeMonitor(relaxed)
        check(back.record(original, recognitionTitle: modeTitle)?.contains("类别强度 · 发布与张贴 → 严格") == true, "Going back to strict is named too")
        // What cannot be read, or is not known, is strict. It never costs the other settings.
        func decoded(_ strengths: String?) -> SettingsSnapshot? {
            let field = strengths.map { ",\"strengths\":\($0)" } ?? ""
            let json = "{\"recognitionMode\":1,\"detectOnly\":false,\"buttonText\":\"A\",\"contextText\":\"B\"\(field)}"
            return try? JSONDecoder().decode(SettingsSnapshot.self, from: Data(json.utf8))
        }
        for damaged in [nil, "null", "{}", "[]", "\"relaxed\"", "true", "7", "[\"publishing\"]", "{\"publishing\":true}", "{\"publishing\":1}",
                        "{\"publishing\":null}", "{\"publishing\":\"Relaxed\"}", "{\"publishing\":\"loose\"}", "{\"publishing\":[\"relaxed\"]}",
                        "{\"payments\":\"relaxed\",\"sending\":\"relaxed\",\"all\":\"relaxed\"}", "{\"publishing\":\"\"}"] {
            let snapshot = decoded(damaged)
            check(snapshot?.strengths == StrengthSettings() && snapshot?.recognitionMode == 1 && snapshot?.buttonText == "A",
                         "Missing, damaged or unknown strengths are strict and the rest still loads: \(damaged ?? "missing")")
        }
        let partly = decoded("{\"publishing\":3,\"access\":\"relaxed\"}")
        check(partly?.strengths.relaxedCategories == [.access], "One damaged value does not change the others")
        for chosen in [[], [StrengthCategory.access], [.publishing, .reading], StrengthCategory.allCases] {
            var snapshot = original
            for category in chosen { snapshot.strengths[category] = .relaxed }
            let copy = try? JSONDecoder().decode(SettingsSnapshot.self, from: JSONEncoder().encode(snapshot))
            check(copy == snapshot && copy?.strengths.relaxedCategories == chosen, "Strengths survive saving and loading: \(chosen)")
        }
        // The settings offer nothing that could stand for a real action.
        check(StrengthCategory.allCases.map(\.rawValue) == ["publishing", "namedPerson", "reading", "access", "unfamiliar"] && Strength.allCases.count == 2,
                     "A new category or strength needs a new ruling by the owner")
        check(StrengthSettings().summary == "全部严格" && relaxed.strengths.summary == "宽松：发布", "The window says which categories are relaxed")
        // The switch for Always allow: on in files from before it existed, off when in doubt.
        for (stored, off) in [(nil, false), ("{}", false), ("{\"alwaysAllow\":\"readOnly\"}", false), ("{\"alwaysAllow\":\"never\"}", true), ("{\"alwaysAllow\":true}", true), ("{\"alwaysAllow\":null}", true),
                              ("{\"alwaysAllow\":\"ReadOnly\"}", true), ("{\"access\":\"relaxed\"}", false)] as [(String?, Bool)] {
            check(decoded(stored)?.strengths.neverAlways == off, "Always allow after loading \(stored ?? "an old file")")
        }
        var never = original
        never.strengths.neverAlways = true
        var neverMonitor = SettingsChangeMonitor(original)
        check(neverMonitor.record(never, recognitionTitle: { "\($0)" }, now: 0)?.contains("始终允许 → 从不点") == true, "Turning it off stops the run and is logged")
        check((try? JSONDecoder().decode(SettingsSnapshot.self, from: JSONEncoder().encode(never))) == never && never.strengths.summary == "全部严格；始终允许已关闭", "It survives saving, and the window says so")
        // The switch for Computer control: off by default and when in doubt, on only by its exact word.
        check(!original.strengths.screenAlways && original.strengths.summary == "全部严格", "Computer control starts without Always allow")
        for (stored, isOn) in [(nil, false), ("{}", false), ("{\"screenControl\":\"alwaysAllow\"}", true), ("{\"screenControl\":\"ordinary\"}", false), ("{\"screenControl\":true}", false), ("{\"screenControl\":1}", false),
                               ("{\"screenControl\":null}", false), ("{\"screenControl\":\"AlwaysAllow\"}", false), ("{\"screenControl\":\"relaxed\"}", false), ("{\"screencontrol\":\"alwaysAllow\"}", false),
                               ("{\"alwaysAllow\":\"readOnly\",\"access\":\"relaxed\"}", false)] as [(String?, Bool)] {
            check(decoded(stored)?.strengths.screenAlways == isOn, "Computer control after loading \(stored ?? "an old file")")
        }
        var screen = original
        screen.strengths.screenAlways = true
        var screenMonitor = SettingsChangeMonitor(original)
        check(screenMonitor.record(screen, recognitionTitle: { "\($0)" }, now: 0)?.contains("当前暂停。屏幕控制卡点始终允许 → 开") == true
            && screenMonitor.record(original, recognitionTitle: { "\($0)" }, now: 1)?.contains("屏幕控制卡点始终允许 → 关") == true, "Each change stops the run and is logged")
        check((try? JSONDecoder().decode(SettingsSnapshot.self, from: JSONEncoder().encode(screen))) == screen && screen.strengths.summary == "全部严格；屏幕控制可点始终允许", "It survives saving, and the window says so")
        check(screen.strengths.relaxedCategories.isEmpty, "It relaxes no category")
        screen.strengths.neverAlways = true
        check(!screen.strengths.allowsScreenAlways && screen.strengths.summary == "全部严格；始终允许已关闭", "The switch that turns Always allow off comes first")
        // The user's own rules.
        var own = OwnRules()
        check(own.setWords("  房东 \n\nroot   access\nROOT ACCESS\n---\n" + String(repeating: "x", count: 81)) == ["---", String(repeating: "x", count: 81)] && own.words == ["房东", "root access"], "One entry per line, tidied")
        check(own.setWords((0..<300).map { "word\($0)" }.joined(separator: "\n")).count == 100 && own.words.count == 200, "There is a limit, and what is refused is reported")
        own.setWords("房东")
        own.setLimit(.never, for: "Slack"); own.setLimit(.ordinaryOnly, for: "Gmail"); own.setLimit(nil, for: "slack")
        check(own.limit(for: "gmail") == .ordinaryOnly && own.limit(for: "\u{2068}Gmail\u{2069}") == .ordinaryOnly && own.limit(for: "Slack") == nil && own.limit(for: nil) == nil, "Connectors are found however they are written")
        var mine = original
        mine.strengths.own = own
        var ownMonitor = SettingsChangeMonitor(original)
        let ownLog = ownMonitor.record(mine, recognitionTitle: { "\($0)" }, now: 0)
        check(ownLog?.contains("自定义红线词 → 1 个") == true && ownLog?.contains("Gmail 只点普通允许") == true && ownLog?.contains("房东") == false, "A change is logged without the words")
        check((try? JSONDecoder().decode(SettingsSnapshot.self, from: JSONEncoder().encode(mine))) == mine, "They survive saving")
        func withOwn(_ value: String) -> SettingsSnapshot? {
            try? JSONDecoder().decode(SettingsSnapshot.self, from: Data("{\"recognitionMode\":1,\"detectOnly\":false,\"buttonText\":\"A\",\"contextText\":\"B\",\"ownRules\":\(value)}".utf8))
        }
        check(withOwn("{\"words\":[\"a\"],\"limits\":{\"Gmail\":\"never\"}}")?.strengths.own.limit(for: "Gmail") == .never, "A good file loads")
        // A damaged name of an entry must not make a new file look like an old one.
        func named(_ strengths: String, _ own: String, _ always: String = "alwaysAllow") -> SettingsSnapshot? {
            try? JSONDecoder().decode(SettingsSnapshot.self, from: Data("{\"recognitionMode\":1,\"detectOnly\":false,\"buttonText\":\"A\",\"contextText\":\"B\",\"\(strengths)\":{\"unfamiliar\":\"strict\",\"\(always)\":\"never\"},\"\(own)\":{\"words\":[\"a\"],\"limits\":{}}}".utf8))
        }
        check(named("strengths", "ownRules")?.strengths.neverAlways == true && named("strengths", "ownRules")?.strengths.own.words == ["a"], "A whole file")
        check(named("strengths", "ownR?les") == nil, "Own rules are never lost silently")
        check(named("stren?ths", "ownR?les") == nil, "Two damaged names do not make an old file")
        check(named("stren?ths", "ownRules")?.strengths.neverAlways == true && named("strengths", "ownRules", "alw?ysAllow")?.strengths.neverAlways == true, "Always allow does not come back on")
        for strengths in ["5", "null", "{}", "[]", "{\"access\":\"relaxed\"}", "{\"alwaysAllow\":7}"] {
            let loaded = try? JSONDecoder().decode(SettingsSnapshot.self, from: Data("{\"recognitionMode\":1,\"detectOnly\":false,\"buttonText\":\"A\",\"contextText\":\"B\",\"strengths\":\(strengths),\"ownRules\":{\"words\":[],\"limits\":{}}}".utf8))
            check(loaded?.strengths.neverAlways == true, "Beside own rules only a clear readOnly keeps Always allow: \(strengths)")
        }
        check(own.setWords("---\n$\n🚀\n。") == ["---", "。"] && own.words == ["$", "🚀"], "A sign can be a word, and what is refused is counted")
        for damaged in ["null", "7", "[]", "{}", "{\"words\":[1],\"limits\":{}}", "{\"words\":[],\"limits\":{\"Gmail\":\"allow\"}}", "{\"limits\":{}}"] {
            check(withOwn(damaged) == nil, "Damaged own rules make the file unreadable instead of getting lost: \(damaged)")
        }
        var separators = SettingsSnapshot(target: nil, recognitionMode: 0, detectOnly: true, buttonText: "", contextText: "")
        var separatorMonitor = SettingsChangeMonitor(separators)
        separators.buttonText = "a\u{2028}b\u{2029}c"
        check(separatorMonitor.record(separators, recognitionTitle: { "\($0)" }, now: 0)?.contains { $0.isNewline } == false, "Typed line separators do not split the log entry")
        print("PASS: \(checked) settings change, immediate pause, debounced logging, target identity, and strength checks")
    }
}
