import Foundation

struct SettingsSnapshot: Codable, Equatable {
    struct Target: Codable, Equatable {
        let bundleID: String
        let path: String
    }

    var target: Target?
    var recognitionMode: Int
    var detectOnly: Bool
    var buttonText: String
    var contextText: String
    var strengths = StrengthSettings()
}

extension SettingsSnapshot {
    /// Files written before the strengths existed, or with a damaged value, still load: strict.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        target = try values.decodeIfPresent(Target.self, forKey: .target)
        recognitionMode = try values.decode(Int.self, forKey: .recognitionMode)
        detectOnly = try values.decode(Bool.self, forKey: .detectOnly)
        buttonText = try values.decode(String.self, forKey: .buttonText)
        contextText = try values.decode(String.self, forKey: .contextText)
        strengths = (try? values.decode(StrengthSettings.self, forKey: .strengths)) ?? StrengthSettings()
    }
}

struct SettingsChangeMonitor {
    static let logDebounceInterval: TimeInterval = 2
    private var previous: SettingsSnapshot
    private var pendingChanges: [(control: String, value: String)] = []
    private var logAfter: TimeInterval?

    init(_ initial: SettingsSnapshot) { previous = initial }

    mutating func record(_ current: SettingsSnapshot, recognitionTitle: (Int) -> String,
                         now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> String? {
        let old = previous
        previous = current
        guard old != current else { return nil }

        var changes: [(control: String, value: String)] = []
        if old.target != current.target {
            let value = current.target.map { "\($0.bundleID) · \($0.path)" } ?? "未选择"
            changes.append(("目标应用", value))
        }
        if old.recognitionMode != current.recognitionMode {
            changes.append(("识别方式", recognitionTitle(current.recognitionMode)))
        }
        if old.detectOnly != current.detectOnly {
            changes.append(("仅识别", current.detectOnly ? "已勾选" : "已取消勾选"))
        }
        if old.buttonText != current.buttonText {
            changes.append(("允许按钮文字", Self.logText(current.buttonText)))
        }
        if old.contextText != current.contextText {
            changes.append(("电脑控制说明", Self.logText(current.contextText)))
        }
        for category in StrengthCategory.allCases where old.strengths[category] != current.strengths[category] {
            changes.append(("类别强度 · \(category.title)", current.strengths[category].title))
        }
        if old.strengths.neverAlways != current.strengths.neverAlways {
            changes.append(("始终允许", current.strengths.neverAlways ? "从不点" : "只读请求可点"))
        }
        for change in changes {
            if let index = pendingChanges.firstIndex(where: { $0.control == change.control }) {
                pendingChanges[index] = change
            } else { pendingChanges.append(change) }
        }
        logAfter = now + Self.logDebounceInterval
        return Self.message(changes)
    }

    mutating func takeLog(now: TimeInterval = ProcessInfo.processInfo.systemUptime, force: Bool = false) -> String? {
        guard let logAfter, force || now >= logAfter else { return nil }
        let message = Self.message(pendingChanges)
        pendingChanges.removeAll()
        self.logAfter = nil
        return message
    }

    private static func message(_ changes: [(control: String, value: String)]) -> String {
        let controls = changes.map(\.control).joined(separator: "、")
        let values = changes.map { "\($0.control) → \($0.value)" }.joined(separator: "；")
        return "设置已更改（\(controls)），当前暂停。\(values)"
    }

    private static func logText(_ value: String) -> String {
        let prefix = value.prefix(100)
        // debugDescription escapes \n but leaves the Unicode line separators as they are.
        return String(prefix).debugDescription.split(omittingEmptySubsequences: false) { $0.isNewline }.joined(separator: " ") + (prefix.endIndex == value.endIndex ? "" : "…")
    }
}
