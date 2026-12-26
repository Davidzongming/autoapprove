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
        // Unlike the strengths there is no safe value to fall back to: without the user's words more
        // would be pressed. So a damaged entry makes the file unreadable, and the app starts paused.
        if values.contains(.ownRules) { strengths.own = try values.decode(OwnRules.self, forKey: .ownRules) }
        // This version always writes both entries. One without the other is a damaged name, not an old file.
        let isNew = (try? values.nestedContainer(keyedBy: StrengthCategory.self, forKey: .strengths))?.contains(.unfamiliar) == true
        if isNew, !values.contains(.ownRules) {
            throw DecodingError.keyNotFound(CodingKeys.ownRules, .init(codingPath: values.codingPath, debugDescription: "Own rules are missing"))
        }
        // Neither entry, but a name nobody ever wrote: both names are damaged.
        let names = (try? decoder.container(keyedBy: AnyName.self))?.allKeys.map(\.stringValue) ?? []
        if !values.contains(.ownRules), !values.contains(.strengths), names.contains(where: { CodingKeys(stringValue: $0) == nil }) {
            throw DecodingError.keyNotFound(CodingKeys.strengths, .init(codingPath: values.codingPath, debugDescription: "Unknown entries instead of the strengths"))
        }
        // For the same reason only a clear "readOnly" keeps Always allow in a new file.
        struct Raw: Decodable { let alwaysAllow: String? }
        if values.contains(.ownRules) { strengths.neverAlways = (try? values.decode(Raw.self, forKey: .strengths))?.alwaysAllow != "readOnly" }
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encodeIfPresent(target, forKey: .target)
        try values.encode(recognitionMode, forKey: .recognitionMode)
        try values.encode(detectOnly, forKey: .detectOnly)
        try values.encode(buttonText, forKey: .buttonText)
        try values.encode(contextText, forKey: .contextText)
        try values.encode(strengths, forKey: .strengths)
        try values.encode(strengths.own, forKey: .ownRules)
    }

    private struct AnyName: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    private enum CodingKeys: String, CodingKey { case target, recognitionMode, detectOnly, buttonText, contextText, strengths, ownRules }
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
        if old.strengths.screenAlways != current.strengths.screenAlways {
            changes.append(("屏幕控制卡点始终允许", current.strengths.screenAlways ? "开" : "关"))
        }
        if old.strengths.own.words != current.strengths.own.words {
            changes.append(("自定义红线词", "\(current.strengths.own.words.count) 个"))
        }
        if old.strengths.own.limits != current.strengths.own.limits {
            let limits = current.strengths.own.limits.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value.title)" }
            changes.append(("连接器限制", limits.isEmpty ? "无" : Self.logText(limits.joined(separator: "，"))))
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
