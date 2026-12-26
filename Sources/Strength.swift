import Foundation

/// How much the app may press on a card of one category. There is deliberately no setting for
/// real sends, payments, unsubscribes or production changes: those are never pressed.
enum Strength: String, CaseIterable, Sendable {
    case strict, relaxed

    var title: String { self == .strict ? "严格" : "宽松" }
}

enum StrengthCategory: String, CaseIterable, CodingKey, Sendable {
    case publishing, namedPerson, reading, access, unfamiliar

    var title: String {
        switch self {
        case .publishing: "发布与张贴"
        case .namedPerson: "提到某人的消息"
        case .reading: "只查看付款或生产信息"
        case .access: "访问请求"
        case .unfamiliar: "措辞未识别"
        }
    }

    var shortTitle: String {
        switch self {
        case .publishing: "发布"
        case .namedPerson: "提到某人"
        case .reading: "付款/生产查询"
        case .access: "访问"
        case .unfamiliar: "未识别措辞"
        }
    }

    /// What ticking the category changes, for the menu.
    var relaxedMeaning: String {
        switch self {
        case .publishing: "点普通允许（严格：不点）"
        case .namedPerson: "只是查看时点普通允许（严格：不点）"
        case .reading: "只是查看时点普通允许（严格：不点）"
        case .access: "只读时可点始终允许（严格：只点普通允许）"
        case .unfamiliar: "点普通允许（严格：不点，等你处理）"
        }
    }
}

/// One strength per category. Whatever is missing, unknown or unreadable is strict.
struct StrengthSettings: Hashable, Sendable {
    private var relaxed: Set<StrengthCategory> = []
    /// Never press Always allow, whatever the card says. A standing grant can only be taken back in Muse.
    var neverAlways = false
    /// Press Always allow on a card that clearly asks for Computer control and nothing else. Off unless
    /// the user turns it on. No category and no other card depends on it, see `ScreenControl`.
    var screenAlways = false
    /// The switch that turns Always allow off altogether comes first.
    var allowsScreenAlways: Bool { screenAlways && !neverAlways }
    /// The user's own words and connector limits. Saved beside the strengths, see `SettingsSnapshot`.
    var own = OwnRules()

    subscript(_ category: StrengthCategory) -> Strength {
        get { relaxed.contains(category) ? .relaxed : .strict }
        set { if newValue == .relaxed { relaxed.insert(category) } else { relaxed.remove(category) } }
    }

    var relaxedCategories: [StrengthCategory] { StrengthCategory.allCases.filter(relaxed.contains) }

    var summary: String {
        (relaxed.isEmpty ? "全部严格" : "宽松：" + relaxedCategories.map(\.shortTitle).joined(separator: "、"))
            + (neverAlways ? "；始终允许已关闭" : "") + (allowsScreenAlways ? "；屏幕控制可点始终允许" : "") + (own.summary.isEmpty ? "" : "；" + own.summary)
    }
}

extension StrengthSettings: Codable {
    private enum OtherKeys: String, CodingKey { case alwaysAllow, screenControl }

    init(from decoder: Decoder) throws {
        guard let values = try? decoder.container(keyedBy: StrengthCategory.self) else { return }
        // Off when in doubt. Only a file from before this switch, which does not know the category
        // that came with it either, keeps Always allow as it was.
        if let others = try? decoder.container(keyedBy: OtherKeys.self), others.contains(.alwaysAllow) || values.contains(.unfamiliar) {
            neverAlways = (try? others.decode(String.self, forKey: .alwaysAllow)) != "readOnly"
        }
        // Only the exact word turns it on: a file from before this switch, or a damaged one, leaves it off.
        screenAlways = (try? decoder.container(keyedBy: OtherKeys.self).decode(String.self, forKey: .screenControl)) == Self.screenOn
        for category in StrengthCategory.allCases {
            // Read as text first: a value of another type must not cost the other categories.
            if let text = try? values.decode(String.self, forKey: category), let strength = Strength(rawValue: text) {
                self[category] = strength
            }
        }
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: StrengthCategory.self)
        for category in StrengthCategory.allCases { try values.encode(self[category].rawValue, forKey: category) }
        var others = encoder.container(keyedBy: OtherKeys.self)
        try others.encode(neverAlways ? "never" : "readOnly", forKey: .alwaysAllow)
        try others.encode(screenAlways ? Self.screenOn : "ordinary", forKey: .screenControl)
    }

    private static let screenOn = "alwaysAllow"
}
