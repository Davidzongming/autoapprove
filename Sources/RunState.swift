import Foundation

enum ArmingMode: String, Codable, Equatable {
    case paused, dryRun, automatic

    var label: String {
        switch self {
        case .paused: "暂停"
        case .dryRun: "仅识别"
        case .automatic: "自动点击"
        }
    }
}

struct SavedClickerState: Codable, Equatable {
    let settings: SettingsSnapshot
    let arming: ArmingMode
    let launchAtLogin: Bool

    var restorableMode: ArmingMode {
        guard settings.target != nil, (0...2).contains(settings.recognitionMode) else { return .paused }
        switch arming {
        case .dryRun where settings.detectOnly, .automatic where !settings.detectOnly: return arming
        default: return .paused
        }
    }

    struct Launch: Equatable {
        let mode: ArmingMode
        // The app was armed but starts paused, which the user did not ask for.
        let pausedItself: Bool
        // A saved target that cannot be used right now, kept so that it is not lost.
        let missingTarget: SettingsSnapshot.Target?
    }

    /// How to start from this saved state. Muse may be missing only for a moment, for
    /// example while it is being updated or its disk is not mounted yet.
    func launch(targetUsable: Bool) -> Launch {
        let mode = targetUsable ? restorableMode : .paused
        return Launch(mode: mode, pausedItself: arming != .paused && mode == .paused,
                      missingTarget: targetUsable ? nil : settings.target)
    }
}

struct ClickerStateStore {
    var url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/\(LegacyDataMigration.folder)/state.json")

    func load() throws -> SavedClickerState? {
        do { return try Self.decode(Data(contentsOf: url)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
    }

    /// JSONDecoder ends the app when a key in a damaged file is not valid. JSONSerialization reports an
    /// error for the same file, so it reads it first.
    static func decode(_ data: Data) throws -> SavedClickerState {
        do { _ = try JSONSerialization.jsonObject(with: data) }
        catch { throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Not valid JSON", underlyingError: error)) }
        return try JSONDecoder().decode(SavedClickerState.self, from: data)
    }

    func save(_ state: SavedClickerState) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(state).write(to: url, options: .atomic)
    }

    /// False only before the first launch: saving creates the folder and nothing removes it.
    var folderExists: Bool { FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path) }

    /// Moves an unreadable file aside, so that saving defaults does not destroy the only copy.
    func setAside() throws {
        let copy = url.appendingPathExtension("bad")
        if FileManager.default.fileExists(atPath: copy.path) { try FileManager.default.removeItem(at: copy) }
        try FileManager.default.moveItem(at: url, to: copy)
    }

    func invalidate() throws {
        do { try FileManager.default.removeItem(at: url) }
        catch let error as CocoaError where error.code == .fileNoSuchFile { }
    }
}

enum LoginPreference {
    /// Launch at Login defaults to on at the very first launch only. When saved settings are
    /// missing or unreadable later, whatever is registered with the system stays as it is.
    static func initial(saved: Bool?, firstLaunch: Bool, registered: Bool) -> Bool {
        saved ?? (firstLaunch || registered)
    }
}

struct RunLifecycle {
    enum Suspension: Hashable { case sleep, sessionInactive }

    var requestedMode: ArmingMode = .paused
    private var suspensions: Set<Suspension> = []

    var suspended: Bool { !suspensions.isEmpty }
    var activeMode: ArmingMode? { suspended || requestedMode == .paused ? nil : requestedMode }

    mutating func suspend(_ reason: Suspension) { suspensions.insert(reason) }

    mutating func resume(_ reason: Suspension) -> ArmingMode? {
        guard suspensions.remove(reason) != nil else { return nil }
        return activeMode
    }
}

/// One-time copy of saved data written under the former product name
/// (Muse Clicker). The old data is only read, and data under the new name is never overwritten.
enum LegacyDataMigration {
    static let legacyFolder = "MuseClicker"
    static let folder = "AutoApprove"
    // The settings must be copied. The samples are optional: one unreadable file must not cost the settings.
    static let items = [(name: "state.json", required: true), (name: "captures", required: false)]

    /// Returns what was copied; empty when there was nothing to do.
    @discardableResult
    static func run(support: URL = FileManager.default.homeDirectoryForCurrentUser
                        .appendingPathComponent("Library/Application Support"),
                    manager: FileManager = .default) -> [String] {
        let old = support.appendingPathComponent(legacyFolder)
        let new = support.appendingPathComponent(folder)
        // Only on first launch: existing data under the new name is never touched.
        guard !manager.fileExists(atPath: new.path), manager.fileExists(atPath: old.path) else { return [] }
        // The new folder appears only once the copy is complete, so a failed copy is tried again next time.
        let partial = support.appendingPathComponent(folder + ".partial")
        var copied: [String] = []
        do {
            if manager.fileExists(atPath: partial.path) { try manager.removeItem(at: partial) }
            try manager.createDirectory(at: partial, withIntermediateDirectories: true)
            for (name, required) in items where manager.fileExists(atPath: old.appendingPathComponent(name).path) {
                do {
                    try manager.copyItem(at: old.appendingPathComponent(name), to: partial.appendingPathComponent(name))
                    copied.append(name)
                } catch where !required {
                    try? manager.removeItem(at: partial.appendingPathComponent(name))
                    copied.append("\(name) 未复制（\(error.localizedDescription)）")
                }
            }
            try manager.moveItem(at: partial, to: new)
        } catch {
            try? manager.removeItem(at: partial)
            return ["\(failure)（\(error.localizedDescription)）"]
        }
        return copied
    }

    private static let failure = "未完成"

    static func failed(_ copied: [String]) -> Bool { copied.contains { $0.hasPrefix(failure) } }
}

/// Marks a pause the app decided on by itself, such as a lost Accessibility
/// grant, so the menu bar can show it. A pause the user asked for is silent.
struct PauseNotice {
    static let userReason = "已暂停"
    static let title = "已自行暂停"
    static let symbol = "exclamationmark.triangle.fill"

    static func isUnattended(reason: String, wasArmed: Bool) -> Bool { wasArmed && reason != userReason }

    /// Why the app paused itself. Sleep, user switching and a second stop do not clear it;
    /// only starting again or an explicit pause by the user does.
    private(set) var active: String?

    mutating func stopped(reason: String, wasArmed: Bool) {
        if reason == Self.userReason { active = nil }
        else if Self.isUnattended(reason: reason, wasArmed: wasArmed) { active = reason }
    }

    mutating func started() { active = nil }
}
