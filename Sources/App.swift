import AppKit
import ApplicationServices
import Carbon
import ServiceManagement
import UniformTypeIdentifiers
import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSTextFieldDelegate {
    private var window: NSWindow!
    private var statusItem: NSStatusItem!
    private var pauseMenuItem: NSMenuItem!
    private var targetURL: URL?
    private var targetBundleID: String?
    // The saved target when it could not be used at launch; replaced by the next selection.
    private var missingTarget: SettingsSnapshot.Target?
    private var targetName = "未选择"
    private let targetLabel = NSTextField(labelWithString: "尚未选择目标应用")
    private let runningApps = NSPopUpButton()
    private let methodPopup = NSPopUpButton()
    private let dryRun = NSButton(checkboxWithTitle: "仅识别，不点击（建议第一次测试时保持勾选）", target: nil, action: nil)
    private let strengthButton = NSButton(title: "", target: nil, action: nil)
    private var strengths = StrengthSettings()
    private let buttonField = NSTextField()
    private let contextField = NSTextField()
    private let statusBadge = StatusBadge(mode: .paused)
    private let accessibilityStatus = PermissionIndicator("辅助功能")
    private let loginToggle = NSButton(checkboxWithTitle: "登录时自动启动", target: nil, action: nil)
    private let loginStatus = NSTextField(labelWithString: "")
    private var loginEnabled = true
    private var loginError: String?
    private let stateLabel = NSTextField(wrappingLabelWithString: "已暂停")
    private let startButton = NSButton(title: "开始识别", target: nil, action: nil)
    private let stopButton = NSButton(title: "暂停", target: nil, action: nil)
    private let logView = NSTextView()
    private var logLines: [String] = []
    private let logFile = RuntimeLog()
    private var reportedLogWriteError = false
    private var timer: Timer?
    private var running = false
    private var lifecycle = RunLifecycle()
    private var pauseNotice = PauseNotice()
    private let stateStore = ClickerStateStore()
    private var scanHealth = ScanHealth()
    private var spaceObservationGeneration: UInt64 = 0
    private var spaceScanPending = false
    private var museWindowHint: (pid: pid_t, bundleID: String, url: URL, window: AXUIElement)?
    // Every decision between reading Muse and pressing or scrolling.
    private var loop = ScanLoop()
    private var scrollPID: pid_t?
    private var activeAttempt: (ticket: ScanHealth.Ticket, card: ScanReport.Card, permit: RunPermit)?
    private let waitingNotifier = WaitingNotifier()
    private var permit: RunPermit?
    private var settingsChanges: SettingsChangeMonitor?
    private var settingsLogTimer: Timer?
    private var hotKey: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private var workspaceObservers: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildWindow()
        buildMenu()
        let hadFolder = stateStore.folderExists
        let migrated = LegacyDataMigration.run()
        let migrationFailed = LegacyDataMigration.failed(migrated)
        if migrationFailed {
            appendLog("旧名称 Muse Clicker 的数据未能复制，下次启动会重试（在此之前开始、暂停或更改设置都会保存新状态，之后不再重试）：\(migrated.joined(separator: "、"))")
        } else if !migrated.isEmpty { appendLog("已从旧名称 Muse Clicker 的数据目录复制：\(migrated.joined(separator: "、"))") }
        loadState(firstLaunch: !hadFolder && !migrationFailed, saveDefaults: !migrationFailed)
        refreshApps()
        updatePermissions()
        registerPauseHotKey()
        waitingNotifier.report = { [weak self] in self?.appendLog($0) }
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers = [
            center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.suspend(.sleep, reason: "电脑即将休眠，暂时停止扫描") }
            },
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.resume(.sleep, event: "唤醒后已恢复") }
            },
            center.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.suspend(.sessionInactive, reason: "会话离开前台，暂时停止扫描") }
            },
            center.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.resume(.sessionInactive, event: "会话恢复后已恢复") }
            },
            center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.activeSpaceChanged() }
            },
        ]
        let timer = Timer(timeInterval: 0.85, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        applyLoginPreference()
        if let mode = lifecycle.activeMode {
            restoreRun(mode, event: "已恢复上次状态")
        } else {
            appendLog("准备就绪，当前暂停。")
        }
        showWindow()
    }

    private func buildWindow() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 840),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "AutoApprove · 授权点击助手"
        window.contentMinSize = NSSize(width: 760, height: 820)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        window.titlebarAppearsTransparent = true
        window.backgroundColor = MusePalette.canvas
        guard let content = window.contentView else { return }

        let stack = column([
            makeHeader(),
            makeTargetSection(),
            makeRulesSection(),
            makePermissionsSection(),
            makeActivitySection(),
            note("本地处理，不上传或保存截图。关闭窗口后仍在菜单栏。再次启动时恢复上次的布防模式。")
        ], spacing: 12)
        pin(stack, to: content, horizontal: 24, vertical: 18)
    }

    private func makeHeader() -> NSView {
        let appIcon = NSImageView(image: NSImage(named: NSImage.applicationIconName) ?? NSImage())
        appIcon.imageScaling = .scaleProportionallyUpOrDown
        appIcon.setAccessibilityElement(false)
        NSLayoutConstraint.activate([
            appIcon.widthAnchor.constraint(equalToConstant: 48),
            appIcon.heightAnchor.constraint(equalToConstant: 48)
        ])
        let title = label("AutoApprove")
        title.font = .systemFont(ofSize: 27, weight: .bold)
        let heading = row([appIcon, title, NSView(), statusBadge])
        let subtitle = note("辅助功能读取 Muse 主聊天及批准侧栏。", size: 12)
        return column([heading, subtitle], spacing: 8)
    }

    private func makeTargetSection() -> NSView {
        runningApps.target = self
        runningApps.action = #selector(selectRunningApplication)
        runningApps.setAccessibilityLabel("正在运行的目标应用")
        runningApps.cell?.lineBreakMode = .byTruncatingTail
        runningApps.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let choose = button("选择应用…", #selector(chooseApplication))
        let refresh = button("刷新列表", #selector(refreshApps))

        runningApps.heightAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
        targetLabel.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        targetLabel.textColor = .secondaryLabelColor
        targetLabel.lineBreakMode = .byTruncatingMiddle
        targetLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return section("目标应用", symbol: "app.dashed", [
            row([runningApps, refresh, choose]),
            targetLabel
        ])
    }

    private func makeRulesSection() -> NSView {
        // Retain the saved fields for compatibility with existing state files.
        methodPopup.addItems(withTitles: ["自动：辅助功能优先，文字识别备用", "仅辅助功能（不截图）", "仅文字识别（需要屏幕录制）"])
        dryRun.state = .on
        dryRun.target = self
        dryRun.action = #selector(settingsChanged)
        strengthButton.target = self
        strengthButton.action = #selector(showStrengths)
        strengthButton.bezelStyle = .rounded
        strengthButton.cell?.lineBreakMode = .byTruncatingTail
        strengthButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        updateStrengthButton()
        return section("识别范围", symbol: "slider.horizontal.3", [
            row([dryRun, NSView(), strengthButton]),
            note("仅用辅助功能读取 Muse 主聊天及其批准侧栏。两次确认同一张普通待批卡后，原地按允许。")
        ])
    }

    private func updateStrengthButton() {
        strengthButton.title = "类别强度 · \(strengths.summary)…"
        strengthButton.bezelColor = strengths.relaxedCategories.isEmpty ? nil : .systemOrange
        strengthButton.toolTip = StrengthCategory.allCases.map { "\($0.title)：\(strengths[$0].title)" }.joined(separator: "\n")
    }

    /// One tick per relaxed category. Real actions are named here because there is nothing to tick for them.
    @objc private func showStrengths() {
        let menu = NSMenu()
        // Items without an action are shown greyed out.
        menu.addItem(NSMenuItem(title: "勾选为宽松，不勾选为严格（默认）", action: nil, keyEquivalent: ""))
        for category in StrengthCategory.allCases {
            let item = NSMenuItem(title: "\(category.title)：\(category.relaxedMeaning)", action: #selector(toggleStrength), keyEquivalent: "")
            item.target = self
            item.representedObject = category.rawValue
            item.state = strengths[category] == .relaxed ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let never = NSMenuItem(title: "从不点始终允许，只读请求也只点普通允许", action: #selector(toggleNeverAlways), keyEquivalent: "")
        never.target = self
        never.state = strengths.neverAlways ? .on : .off
        menu.addItem(never)
        let screen = NSMenuItem(title: "屏幕控制（Computer control）卡点始终允许（默认关闭）…", action: strengths.neverAlways ? nil : #selector(toggleScreenAlways), keyEquivalent: "")
        screen.target = self
        screen.state = strengths.screenAlways ? .on : .off
        menu.addItem(screen)
        menu.addItem(.separator())
        let words = NSMenuItem(title: "自定义红线词（\(strengths.own.words.count) 个）…", action: #selector(editOwnWords), keyEquivalent: "")
        words.target = self
        menu.addItem(words)
        let connectors = NSMenuItem(title: "按连接器限制", action: nil, keyEquivalent: "")
        connectors.submenu = connectorMenu()
        menu.addItem(connectors)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "真正的发送、付款、退订和生产变更始终不点，没有选项可以放行", action: nil, keyEquivalent: ""))
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: strengthButton.bounds.maxY + 4), in: strengthButton)
    }

    /// One submenu per connector: the usual ones, those seen since the start, and those with a limit.
    private func connectorMenu() -> NSMenu {
        let menu = NSMenu()
        var names: [String] = []
        for name in strengths.own.limits.keys.sorted() + loop.connectors.sorted() + ["Gmail", "Google Calendar", "Google Drive", "Slack", "Notion", "GitHub", "Computer control"]
        where !names.contains(where: { OwnRules.plain($0) == OwnRules.plain(name) }) { names.append(name) }
        for name in names {
            let choices = NSMenu()
            let current = strengths.own.limit(for: name)
            for limit in [nil] + OwnRules.Limit.allCases.map(Optional.some) {
                let item = NSMenuItem(title: limit?.title ?? "按其他规则（默认）", action: #selector(chooseLimit), keyEquivalent: "")
                item.target = self
                item.representedObject = [name, limit?.rawValue ?? ""]
                item.state = current == limit ? .on : .off
                choices.addItem(item)
            }
            let entry = NSMenuItem(title: current.map { "\(name)：\($0.title)" } ?? name, action: nil, keyEquivalent: "")
            entry.submenu = choices
            menu.addItem(entry)
        }
        return menu
    }

    @objc private func chooseLimit(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? [String], choice.count == 2 else { return }
        strengths.own.setLimit(OwnRules.Limit(rawValue: choice[1]), for: choice[0])
        updateStrengthButton()
        settingsChanged()
    }

    @objc private func editOwnWords() {
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 360, height: 160))
        text.isEditable = true
        text.isRichText = false
        text.font = .systemFont(ofSize: 13)
        text.string = strengths.own.words.joined(separator: "\n")
        let scroll = NSScrollView(frame: text.frame)
        scroll.hasVerticalScroller = true
        scroll.documentView = text
        let alert = NSAlert()
        alert.messageText = "自定义红线词"
        alert.informativeText = "每行一个词或短语。卡片上出现其中任何一个，就不点。只会让 AutoApprove 点得更少，不能放行任何内容。英文按整词匹配（call 也匹配 calls、calling），中文按包含匹配。"
        alert.accessoryView = scroll
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let refused = strengths.own.setWords(text.string)
        if !refused.isEmpty { appendLog("有 \(refused.count) 行自定义红线词未保存：每行最多 \(OwnRules.maxLength) 个字符，最多 \(OwnRules.maxWords) 行") }
        updateStrengthButton()
        settingsChanged()
    }

    @objc private func toggleNeverAlways() {
        strengths.neverAlways.toggle()
        updateStrengthButton()
        settingsChanged()
    }

    /// Turning it on asks first: Muse then stops asking, and only Muse can take that back.
    @objc private func toggleScreenAlways() {
        if !strengths.screenAlways {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "让屏幕控制卡点始终允许？"
            alert.informativeText = "点过一次后，Muse 可能不再为屏幕操作弹卡。它之后在屏幕上做的任何事，包括发送和付款，AutoApprove 都看不到，也拦不住：红线只对弹出来的卡有效。这个授权只能在 Muse 里收回，关闭本选项不会收回。\n\n只对明确的屏幕控制卡生效，其他卡不变。"
            alert.addButton(withTitle: "取消")
            alert.addButton(withTitle: "打开")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        strengths.screenAlways.toggle()
        updateStrengthButton()
        settingsChanged()
    }

    @objc private func toggleStrength(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String, let category = StrengthCategory(rawValue: name) else { return }
        strengths[category] = strengths[category] == .relaxed ? .strict : .relaxed
        updateStrengthButton()
        // Stops the run, so nothing planned under the old strengths can still be pressed.
        settingsChanged()
    }

    private func makePermissionsSection() -> NSView {
        let ax = button("授权辅助功能", #selector(requestAccessibility))
        let refresh = button("刷新权限", #selector(updatePermissions))
        let options = row([ax, refresh, NSView()])
        let permissions = row([accessibilityStatus, NSView()])
        loginToggle.target = self
        loginToggle.action = #selector(loginPreferenceChanged)
        loginStatus.font = .systemFont(ofSize: 11)
        loginStatus.textColor = .secondaryLabelColor
        loginStatus.lineBreakMode = .byTruncatingTail
        loginStatus.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return section("权限状态", symbol: "lock.shield", [permissions, options, row([loginToggle, loginStatus])])
    }

    private func makeActivitySection() -> NSView {
        startButton.target = self
        startButton.action = #selector(start)
        startButton.bezelStyle = .rounded
        startButton.hasDestructiveAction = false
        startButton.bezelColor = .systemIndigo
        startButton.controlSize = .large
        startButton.font = .systemFont(ofSize: 13, weight: .semibold)
        stopButton.target = self
        stopButton.action = #selector(pause)
        stopButton.bezelStyle = .rounded
        stopButton.isEnabled = false
        let shortcut = label("紧急暂停  ⌃⌥⌘P", size: 11)
        shortcut.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        let actions = row([startButton, stopButton, NSView(), shortcut])

        stateLabel.font = .systemFont(ofSize: 13, weight: .medium)
        stateLabel.textColor = .secondaryLabelColor
        stateLabel.maximumNumberOfLines = 2
        stateLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 18).isActive = true

        let logPane = makeLogPane()
        logPane.heightAnchor.constraint(greaterThanOrEqualToConstant: 84).isActive = true
        return section("状态与日志", symbol: "waveform.path", [actions, stateLabel, logPane])
    }

    private func makeLogPane() -> NSView {
        let surface = NSView()
        let background = roundedSurface(fill: MusePalette.canvas, radius: 9)
        pin(background, to: surface)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        logView.isEditable = false
        logView.isSelectable = true
        logView.isRichText = false
        logView.drawsBackground = false
        logView.setAccessibilityLabel("运行日志")
        logView.font = font
        logView.textColor = .labelColor
        logView.defaultParagraphStyle = paragraph
        logView.textContainerInset = NSSize(width: 12, height: 10)
        logView.autoresizingMask = [.width]
        logView.isVerticallyResizable = true
        logView.isHorizontallyResizable = false
        logView.frame = scroll.contentView.bounds
        logView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        logView.textContainer?.widthTracksTextView = true
        scroll.documentView = logView
        pin(scroll, to: surface, horizontal: 1, vertical: 1)
        // Let the log surface absorb extra window height before stretching any of the labels or controls.
        let preferredHeight = surface.heightAnchor.constraint(equalToConstant: 84)
        preferredHeight.priority = .fittingSizeCompression
        preferredHeight.isActive = true
        return surface
    }

    private func section(_ title: String, symbol: String, _ views: [NSView]) -> NSView {
        let container = NSView()
        let background = roundedSurface(fill: MusePalette.card, radius: 14)
        pin(background, to: container)
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.symbolConfiguration = .init(pointSize: 13, weight: .semibold)
        icon.contentTintColor = .systemIndigo
        icon.setAccessibilityElement(false)
        icon.widthAnchor.constraint(equalToConstant: 18).isActive = true
        let heading = label(title)
        heading.font = .systemFont(ofSize: 13, weight: .semibold)
        let headingRow = row([icon, heading, NSView()])
        headingRow.spacing = 7
        let body = column([headingRow] + views, spacing: 9)
        pin(body, to: container, horizontal: 16, vertical: 12)
        return container
    }

    private func note(_ text: String, size: CGFloat = 11) -> NSTextField {
        let view = NSTextField(wrappingLabelWithString: text)
        view.font = .systemFont(ofSize: size)
        view.textColor = .secondaryLabelColor
        view.setContentCompressionResistancePriority(.required, for: .vertical)
        return view
    }

    private func column(_ views: [NSView], spacing: CGFloat = 12) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.distribution = .fill
        stack.spacing = spacing
        stack.detachesHiddenViews = false
        for view in views {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        return stack
    }

    private func label(_ text: String, size: CGFloat = 13) -> NSTextField {
        let view = NSTextField(labelWithString: text)
        view.font = .systemFont(ofSize: size)
        if size < 13 { view.textColor = .secondaryLabelColor }
        return view
    }

    private func button(_ text: String, _ selector: Selector) -> NSButton {
        let view = NSButton(title: text, target: self, action: selector)
        view.bezelStyle = .rounded
        return view
    }

    private func row(_ views: [NSView]) -> NSStackView {
        let view = NSStackView(views: views)
        view.orientation = .horizontal
        view.alignment = .centerY
        view.distribution = .fill
        view.spacing = 12
        return view
    }

    private func buildMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "hand.tap", accessibilityDescription: "AutoApprove")
        statusItem.button?.toolTip = "AutoApprove · 已暂停"
        let menu = NSMenu()
        let show = NSMenuItem(title: "打开 AutoApprove…", action: #selector(showWindow), keyEquivalent: "")
        show.target = self
        menu.addItem(show)
        pauseMenuItem = NSMenuItem(title: "暂停自动操作", action: #selector(pause), keyEquivalent: "")
        pauseMenuItem.target = self
        menu.addItem(pauseMenuItem)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "退出", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        statusItem.menu = menu
        let appMenu = NSMenu()
        let root = NSMenuItem()
        appMenu.addItem(root)
        let submenu = NSMenu()
        submenu.addItem(withTitle: "关于 AutoApprove", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        submenu.addItem(.separator())
        submenu.addItem(withTitle: "退出 AutoApprove", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        root.submenu = submenu
        NSApp.mainMenu = appMenu
    }

    @objc private func showWindow() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func refreshApps() {
        runningApps.removeAllItems()
        runningApps.addItem(withTitle: "从正在运行的应用中选择…")
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.bundleURL != Bundle.main.bundleURL && $0.bundleIdentifier != nil
        }.sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
        for app in apps {
            runningApps.addItem(withTitle: app.localizedName ?? app.bundleIdentifier ?? "应用")
            runningApps.lastItem?.representedObject = app.bundleURL
        }
    }

    @objc private func selectRunningApplication() {
        guard let url = runningApps.selectedItem?.representedObject as? URL else { return }
        selectTarget(url)
    }

    @objc private func chooseApplication() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "选择要检测授权提示的 Muse 应用"
        panel.beginSheetModal(for: window) { [weak self] result in
            if result == .OK, let url = panel.url { self?.selectTarget(url) }
        }
    }

    @discardableResult
    private func selectTarget(_ url: URL, expectedBundleID: String? = nil) -> Bool {
        let resolvedURL = url.standardizedFileURL.resolvingSymlinksInPath()
        guard let bundle = Bundle(url: resolvedURL), let id = bundle.bundleIdentifier, id != Bundle.main.bundleIdentifier,
              expectedBundleID == nil || (expectedBundleID == id && resolvedURL.path == url.path) else {
            setState("无法选择此应用：需要有效的 .app 和 Bundle Identifier")
            return false
        }
        guard resolvedURL != targetURL || id != targetBundleID else { return true }
        targetURL = resolvedURL
        missingTarget = nil
        targetBundleID = id
        museWindowHint = nil
        targetName = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
        targetLabel.stringValue = "\(targetName) · \(id) · \(resolvedURL.path)"
        settingsChanged()
        return true
    }

    private func armingIssue() -> String? {
        if let missingTarget, !selectTarget(URL(fileURLWithPath: missingTarget.path), expectedBundleID: missingTarget.bundleID) {
            return "保存的目标应用仍不可用，请重新选择"
        }
        guard let id = targetBundleID, let url = targetURL else { return "请先选择目标应用" }
        if let cause = targetChange(id: id, url: url) { return cause.message }
        guard id == MuseApprovalPolicy.bundleID else { return "请选择 Muse 作为目标应用" }
        guard AXIsProcessTrusted() else { return "请点击“授权辅助功能”，在系统设置中开启权限" }
        return nil
    }

    private func targetChange(id: String, url: URL) -> PauseCause? {
        let resolved = url.resolvingSymlinksInPath()
        return PauseCause.installed(exists: FileManager.default.fileExists(atPath: url.path), movedTo: resolved == url ? nil : resolved.path,
                                    bundleID: Bundle(url: url)?.bundleIdentifier, expectedBundleID: id)
    }

    @objc private func start() {
        updatePermissions()
        guard !lifecycle.suspended else { return }
        if let issue = armingIssue() { setState(issue); return }
        let mode: ArmingMode = dryRun.state == .on ? .dryRun : .automatic
        lifecycle.requestedMode = mode
        guard persistState() else { return }
        startScanning(mode, event: "开始")
    }

    private func restoreRun(_ mode: ArmingMode, event: String) {
        if let issue = armingIssue() {
            let message = "未自动恢复：\(issue)"
            stop(reason: message, logWhenPaused: true)
            return
        }
        startScanning(mode, event: "\(event)：")
    }

    private func startScanning(_ mode: ArmingMode, event: String) {
        flushSettingsChangeLog()
        cancelRound(reason: "运行重新布防")
        permit?.cancel()
        permit = RunPermit()
        // Pause, real settings changes and sleep retain card holds/budgets; only fresh observations restart.
        loop.started()
        running = true
        pauseNotice.started()
        startButton.isEnabled = false
        stopButton.isEnabled = true
        setState("\(mode.label)已开启，等待 \(targetName) 的授权提示")
        appendLog("\(event)\(mode.label)。按 ⌃⌥⌘P 可随时暂停。类别强度：\(strengths.summary)")
        statusItem.button?.image = NSImage(systemSymbolName: "hand.tap.fill", accessibilityDescription: "正在检测")
        statusItem.button?.title = ""
        statusItem.button?.toolTip = "AutoApprove · \(mode.label)中"
    }

    @objc private func pause() { stop(reason: "已暂停") }

    private func stop(reason: String, logWhenPaused: Bool = false, logReason: Bool = true) {
        let wasArmed = lifecycle.requestedMode != .paused
        lifecycle.requestedMode = .paused
        pauseNotice.stopped(reason: reason, wasArmed: wasArmed)
        endScanning(reason: reason)
        updatePermissions()
        if logReason && (wasArmed || logWhenPaused) { appendLog(reason) }
        persistState()
    }

    private func endScanning(reason: String) {
        cancelRound(reason: reason)
        permit?.cancel()
        permit = nil
        running = false
        spaceScanPending = false
        loop.ended()
        startButton.isEnabled = !lifecycle.suspended
        stopButton.isEnabled = lifecycle.requestedMode != .paused
        // Nobody watches the cards now, so an old notification would mislead.
        waitingNotifier.clear()
        if let notice = pauseNotice.active {
            // The app stopped itself: keep that visible in the menu bar until it is started again.
            statusItem?.button?.image = NSImage(systemSymbolName: PauseNotice.symbol, accessibilityDescription: PauseNotice.title)
            statusItem?.button?.title = " " + PauseNotice.title
            statusItem?.button?.toolTip = "AutoApprove · \(notice)"
        } else {
            statusItem?.button?.image = NSImage(systemSymbolName: "hand.tap", accessibilityDescription: "已暂停")
            statusItem?.button?.title = ""
            statusItem?.button?.toolTip = "AutoApprove · 已暂停"
        }
        setState(reason)
    }

    private func suspend(_ cause: RunLifecycle.Suspension, reason: String) {
        let wasRunning = running
        lifecycle.suspend(cause)
        endScanning(reason: wasRunning ? reason : stateLabel.stringValue)
        loop.suspended()
        if wasRunning { appendLog(reason) }
    }

    private func resume(_ cause: RunLifecycle.Suspension, event: String) {
        if let mode = lifecycle.resume(cause) {
            restoreRun(mode, event: event)
        } else if !lifecycle.suspended, lifecycle.requestedMode == .paused {
            startButton.isEnabled = true
        }
    }

    private func cancelRound(reason: String) {
        if let attempt = activeAttempt {
            attempt.permit.cancel()
            recoverAttempt(attempt, reason: reason, cancelled: true)
            activeAttempt = nil
        }
        if let round = scanHealth.active {
            appendLog("扫描轮次结束：\(round.ticket.generation)/\(round.ticket.sequence)，取消：\(reason)")
        }
        scanHealth.invalidate()
    }

    private func recoverAttempt(_ attempt: (ticket: ScanHealth.Ticket, card: ScanReport.Card, permit: RunPermit), reason: String,
                                cancelled: Bool = false) {
        carryOut(loop.recover(attempt.card, id: attempt.ticket.sequence, reason: reason, dispatchedAt: attempt.permit.inputDispatchTime,
                              cancelled: cancelled, now: ProcessInfo.processInfo.systemUptime))
    }

    /// Carries out everything but a press or a scroll, which need the live card.
    private func carryOut(_ effects: [ScanLoop.Effect]) {
        for effect in effects {
            switch effect {
            case .log(let line): appendLog(line)
            case .state(let text): setState(text)
            case .waiting(let count): showWaiting(count)
            case .notify(let message): waitingNotifier.show(message)
            case .stop(let reason): stop(reason: reason)
            case .press, .scroll: break
            }
        }
    }

    /// The count beside the menu bar symbol.
    private func showWaiting(_ count: Int) {
        statusItem.button?.title = WaitingNotice.badge(count)
        statusItem.button?.toolTip = "AutoApprove · \(lifecycle.requestedMode.label)中" + (count == 0 ? "" : " · \(count) 个请求在等你")
        if count == 0 { waitingNotifier.clear() }
    }

    private func scanMessage(_ key: String, _ message: String) { carryOut(loop.status(key, message)) }

    /// Seconds since the last keyboard or pointer input of any kind, remote control
    /// included. Reads a system counter only; it needs no extra permission.
    nonisolated private static func idleSeconds() -> TimeInterval {
        guard let any = CGEventType(rawValue: ~0) else { return 0 }
        return min(CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any),
                   CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: any))
    }

    private func scroll(_ card: MuseOffWindowCard, entry: ScanReport.OffWindow, detector: Detector, target: TargetIdentity, pid: pid_t,
                        permit: RunPermit) async throws {
        // Logged by onFinish, so a scroll that returns after the deadline still leaves a line.
        _ = try await AsyncDeadline.run(seconds: permit.remaining, onTimeout: { permit.cancel() },
                                        onFinish: { [weak self] (result: MuseScrollResult) in
            await self?.finishScroll(entry, result: result)
        }) {
            await detector.scrollMuse(card, target: target, pid: pid, permit: permit) {
                Self.idleSeconds() >= MuseScrollPolicy.idleSeconds
            }
        }
    }

    private func finishScroll(_ entry: ScanReport.OffWindow, result: MuseScrollResult) {
        carryOut(loop.scrolled(entry, sent: result.sent, mayRetry: result.mayRetry, message: result.message, now: ProcessInfo.processInfo.systemUptime))
    }

    private func activeSpaceChanged() {
        guard running, permit?.isActive() == true else { return }
        spaceObservationGeneration &+= 1
        loop.spaceChanged()
        if !spaceScanPending {
            let next = scanHealth.busy ? "本轮结束后立即重新探测 Muse AX 窗口" : "立即重新探测 Muse AX 窗口"
            appendLog("收到桌面 Space 切换通知；\(next)")
        }
        spaceScanPending = true
        if !scanHealth.busy { tick() }
    }

    private func tick() {
        guard running, let permit, permit.isActive(), let targetBundleID, let targetURL else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let healthLine = scanHealth.heartbeat(now: now)
        if let healthLine { appendLog(healthLine) }
        guard !scanHealth.busy else { return }
        if let cause = targetChange(id: targetBundleID, url: targetURL) { stop(reason: "已暂停：\(cause.message)"); return }
        guard AXIsProcessTrusted() else { stop(reason: "已暂停：\(PauseCause.accessibilityLost.message)"); return }
        let copies = NSRunningApplication.runningApplications(withBundleIdentifier: targetBundleID).filter { !$0.isTerminated }
        guard let app = copies.first(where: {
            $0.bundleURL?.standardizedFileURL.resolvingSymlinksInPath() == targetURL
        }) else {
            museWindowHint = nil
            carryOut(loop.museGone())
            let elsewhere = copies.compactMap { $0.bundleURL?.path }.first
            scanMessage("waiting-app:\(elsewhere ?? "")", elsewhere.map { "Muse 正从另一个路径运行（\($0)），继续等待所选路径" }
                ?? "目标应用未运行，继续等待所选路径")
            setState("等待 \(targetName) 启动（请打开所选路径的应用）"); return
        }
        guard let ticket = scanHealth.begin(now: now) else { return }
        let spaceGeneration = spaceObservationGeneration
        spaceScanPending = false
        let pid = app.processIdentifier
        if let hint = museWindowHint, hint.pid != pid || hint.bundleID != targetBundleID || hint.url != targetURL {
            museWindowHint = nil
        }
        // A restarted Muse shows its old cards again; none of them may pass for new.
        if scrollPID != pid { loop.museRestarted(); scrollPID = pid }
        let windowHint = museWindowHint?.window
        let roundPermit = RunPermit(parent: permit, deadline: now + ScanHealth.roundTimeout)
        // A stalled AX/Vision operation must not hold a shared detector actor hostage.
        let detector = Detector()
        let detectOnly = dryRun.state == .on
        let strengths = strengths
        if healthLine != nil { appendLog("扫描轮次开始：\(ticket.generation)/\(ticket.sequence)，截止 30 秒") }
        Task { @MainActor in
            defer {
                roundPermit.cancel()
                if scanHealth.finish(ticket, now: ProcessInfo.processInfo.systemUptime) {
                    if healthLine != nil { appendLog("扫描轮次结束：\(ticket.generation)/\(ticket.sequence)") }
                    if spaceScanPending { tick() }
                }
            }
            do {
                let target = TargetIdentity(bundleID: targetBundleID, url: targetURL)
                let result = try await AsyncDeadline.run(seconds: roundPermit.remaining, onTimeout: { roundPermit.cancel() }) {
                    await detector.inspectMuse(pid: pid, target: target, permit: roundPermit, strengths: strengths, windowHint: windowHint)
                }
                guard running, permit.isActive(), scanHealth.accepts(ticket) else { return }
                // A Space notification invalidates old observations but does not cancel or
                // misaccount an action that has already passed this point and begun preflight.
                guard spaceGeneration == spaceObservationGeneration else { return }
                guard roundPermit.isActive() else { throw ScanTimeout() }
                if let root = result.museEvidence?.windowRoot {
                    museWindowHint = (pid, targetBundleID, targetURL, root)
                }
                let report = ScanReport(result)
                let effects = loop.handle(report, detectOnly: detectOnly, idle: Self.idleSeconds, now: ProcessInfo.processInfo.systemUptime, date: Date())
                carryOut(effects)
                switch effects.last {
                case .scroll(let index):
                    try await scroll(result.museOffWindow[index], entry: report.offWindow[index], detector: detector, target: target, pid: pid, permit: roundPermit)
                case .press(let index):
                    guard case .found(let candidates) = result.outcome, case .found(let cards) = report.outcome else { return }
                    let candidate = candidates[index], card = cards[index]
                    activeAttempt = (ticket, card, roundPermit)
                    scanHealth.phase("点前复核/发送动作", ticket: ticket)
                    // Audit lines are logged on every path: an unsent Always Allow, a run paused
                    // while the press was in flight, and a press that returns after the deadline.
                    let press = try await AsyncDeadline.run(seconds: roundPermit.remaining, onTimeout: { roundPermit.cancel() },
                                                            onFinish: { [weak self] (report: ApprovalReport) in
                        await self?.appendLogs(report.logs)
                    }) {
                        await detector.performMuse(candidate, permit: roundPermit)
                    }
                    guard running, permit.isActive(), scanHealth.accepts(ticket) else { return }
                    guard roundPermit.isActive() else { throw ScanTimeout() }
                    activeAttempt = nil
                    if let outcome = PressOutcome(press) {
                        carryOut(loop.pressed(card, id: ticket.sequence, outcome: outcome, dispatchedAt: roundPermit.inputDispatchTime,
                                              now: ProcessInfo.processInfo.systemUptime))
                    }
                default: break
                }
            } catch {
                guard scanHealth.accepts(ticket) else { return }
                roundPermit.cancel()
                if let attempt = activeAttempt, attempt.ticket == ticket {
                    recoverAttempt(attempt, reason: error.localizedDescription)
                    activeAttempt = nil
                }
                loop.interrupted()
                appendLog("扫描轮次截止/失败：\(ticket.generation)/\(ticket.sequence)，阶段 \(scanHealth.active?.phase ?? "未知")：\(error.localizedDescription)；旧代次结果不再接收")
                scanMessage("scan-timeout", "扫描占用已释放，下次 tick 将开启新轮次")
            }
        }
    }

    @objc private func settingsChanged() {
        let current = settingsSnapshot
        guard let message = settingsChanges?.record(current, recognitionTitle: { index in
            guard index >= 0, index < methodPopup.numberOfItems else { return "未选择" }
            return methodPopup.item(at: index)?.title ?? "未选择"
        }) else { return }
        startButton.title = current.detectOnly ? "开始识别" : "开始自动点击"
        stop(reason: message, logWhenPaused: true, logReason: false)
        settingsLogTimer?.invalidate()
        let timer = Timer(timeInterval: SettingsChangeMonitor.logDebounceInterval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.flushSettingsChangeLog() }
        }
        RunLoop.main.add(timer, forMode: .common)
        settingsLogTimer = timer
    }

    private func flushSettingsChangeLog() {
        settingsLogTimer?.invalidate()
        settingsLogTimer = nil
        if let message = settingsChanges?.takeLog(force: true) { appendLog(message) }
    }

    func controlTextDidChange(_ obj: Notification) { settingsChanged() }

    @objc private func requestAccessibility() {
        stop(reason: "正在设置权限，当前暂停")
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        openPrivacy("Privacy_Accessibility")
    }

    private func openPrivacy(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") { NSWorkspace.shared.open(url) }
    }

    @objc private func updatePermissions() {
        accessibilityStatus.update(granted: AXIsProcessTrusted())
    }

    private func setState(_ value: String) {
        stateLabel.stringValue = value
        if !running {
            statusBadge.update(.paused)
        } else {
            statusBadge.update(dryRun.state == .on ? .recognizing : .clicking)
        }
    }

    private func appendLogs(_ messages: [String]) {
        for message in messages { appendLog(message) }
    }

    private func appendLog(_ message: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        let line = RuntimeLog.oneLine("[\(formatter.string(from: Date()))] \(message)")
        logLines.append(line)
        if logLines.count > 160 { logLines.removeFirst(logLines.count - 160) }
        logView.string = logLines.joined(separator: "\n")
        logView.scrollToEndOfDocument(nil)
        do {
            try logFile.append(line)
            reportedLogWriteError = false
        } catch {
            if !reportedLogWriteError {
                NSLog("AutoApprove 写入运行日志失败：%@", error.localizedDescription)
                reportedLogWriteError = true
            }
        }
    }

    private var settingsSnapshot: SettingsSnapshot {
        let target: SettingsSnapshot.Target?
        if let targetBundleID, let targetURL {
            target = SettingsSnapshot.Target(bundleID: targetBundleID, path: targetURL.path)
        } else {
            target = missingTarget
        }
        return SettingsSnapshot(target: target, recognitionMode: methodPopup.indexOfSelectedItem,
                                detectOnly: dryRun.state == .on,
                                buttonText: buttonField.currentEditor()?.string ?? buttonField.stringValue,
                                contextText: contextField.currentEditor()?.string ?? contextField.stringValue,
                                strengths: strengths)
    }

    @discardableResult
    private func persistState() -> Bool {
        let state = SavedClickerState(settings: settingsSnapshot, arming: lifecycle.requestedMode, launchAtLogin: loginEnabled)
        do {
            try stateStore.save(state)
            return true
        } catch {
            let message = "状态保存失败，已暂停：\(error.localizedDescription)"
            pauseNotice.stopped(reason: message, wasArmed: lifecycle.requestedMode != .paused)
            lifecycle.requestedMode = .paused
            endScanning(reason: message)
            appendLog(message)
            do { try stateStore.invalidate() }
            catch { appendLog("无法移除旧状态文件：\(error.localizedDescription)") }
            return false
        }
    }

    private func loadState(firstLaunch: Bool, saveDefaults: Bool) {
        let saved: SavedClickerState?
        do { saved = try stateStore.load() }
        catch {
            saved = nil
            appendLog("无法读取上次状态，将以暂停模式启动，自定义红线词和连接器限制未载入：\(error.localizedDescription)")
            do { try stateStore.setAside(); appendLog("无法读取的状态文件已改名为 state.json.bad") }
            catch { appendLog("无法保留原状态文件：\(error.localizedDescription)") }
        }
        let defaults = UserDefaults.standard
        let rules = ApprovalRules()
        let mode = saved?.settings.recognitionMode ?? defaults.integer(forKey: "recognitionMode")
        buttonField.stringValue = saved?.settings.buttonText ?? defaults.string(forKey: "buttonLabels") ?? rules.buttonLabels.joined(separator: " | ")
        contextField.stringValue = saved?.settings.contextText ?? defaults.string(forKey: "contextPhrases") ?? rules.contextPhrases.joined(separator: " | ")
        methodPopup.selectItem(at: min(2, max(0, mode)))
        dryRun.state = (saved?.settings.detectOnly ?? true) ? .on : .off
        strengths = saved?.settings.strengths ?? StrengthSettings()
        updateStrengthButton()
        startButton.title = dryRun.state == .on ? "开始识别" : "开始自动点击"
        let loginItem = SMAppService.mainApp.status
        loginEnabled = LoginPreference.initial(saved: saved?.launchAtLogin, firstLaunch: firstLaunch,
                                               registered: loginItem == .enabled || loginItem == .requiresApproval)
        loginToggle.state = loginEnabled ? .on : .off

        if let saved {
            let usable = saved.settings.target.map {
                selectTarget(URL(fileURLWithPath: $0.path), expectedBundleID: $0.bundleID)
            } ?? false
            let launch = saved.launch(targetUsable: usable)
            lifecycle.requestedMode = launch.mode
            missingTarget = launch.missingTarget
            if let missing = launch.missingTarget { targetLabel.stringValue = "暂时无法使用：\(missing.bundleID) · \(missing.path)" }
            if launch.pausedItself {
                let reason = launch.missingTarget == nil ? "未自动恢复：保存的状态不完整"
                    : "未自动恢复：保存的目标应用不可用，或其路径、bundle ID 已变化"
                pauseNotice.stopped(reason: reason, wasArmed: true)
                endScanning(reason: reason)
                appendLog(reason)
            }
        } else if let path = defaults.string(forKey: "targetPath"), FileManager.default.fileExists(atPath: path) {
            selectTarget(URL(fileURLWithPath: path))
        }
        settingsChanges = SettingsChangeMonitor(settingsSnapshot)
        if saveDefaults, saved == nil || saved?.arming != lifecycle.requestedMode { _ = persistState() }
    }

    @objc private func loginPreferenceChanged() {
        let enabled = loginToggle.state == .on
        if loginEnabled != enabled {
            let previous = loginEnabled
            loginEnabled = enabled
            guard persistState() else {
                loginEnabled = previous
                loginToggle.state = previous ? .on : .off
                return
            }
        }
        applyLoginPreference()
    }

    private func applyLoginPreference() {
        let service = SMAppService.mainApp
        loginError = nil
        do {
            if loginEnabled {
                // A registered item awaiting approval must be approved by the user in System Settings.
                if service.status == .notRegistered || service.status == .notFound { try service.register() }
            } else if service.status == .enabled || service.status == .requiresApproval {
                try service.unregister()
            }
        } catch {
            loginError = "\(loginEnabled ? "注册" : "取消注册")失败：\(error.localizedDescription)"
        }
        refreshLoginStatus()
    }

    private func refreshLoginStatus() {
        let status = SMAppService.mainApp.status
        let actual: String
        switch status {
        case .enabled: actual = "已注册"
        case .requiresApproval: actual = "请在系统设置 → 通用 → 登录项中允许"
        case .notRegistered: actual = "未注册"
        case .notFound: actual = "系统未找到此应用的登录项"
        @unknown default: actual = "系统状态未知"
        }
        let matched = (loginEnabled && status == .enabled) || (!loginEnabled && status == .notRegistered)
        if matched { loginError = nil }
        let message = ([actual] + (loginError.map { [$0] } ?? [])).joined(separator: " · ")
        if loginStatus.stringValue != message {
            loginStatus.stringValue = message
            loginStatus.toolTip = message
            appendLog("登录时自动启动（\(loginEnabled ? "开" : "关")）：\(message)")
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if window != nil { refreshLoginStatus(); updatePermissions() }
    }

    private func registerPauseHotKey() {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        let installed = InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            let delegate = Unmanaged<AppDelegate>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async { delegate.pause() }
            return noErr
        }, 1, &type, context, &eventHandler)
        let identifier = EventHotKeyID(signature: 0x4D434C4B, id: 1)
        let registered = RegisterEventHotKey(UInt32(kVK_ANSI_P), UInt32(controlKey | optionKey | cmdKey), identifier,
                                           GetApplicationEventTarget(), 0, &hotKey)
        if installed != noErr || registered != noErr {
            appendLog("全局暂停快捷键注册失败，请用菜单栏的暂停按钮。")
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) {
        flushSettingsChangeLog()
        permit?.cancel()
        timer?.invalidate()
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let eventHandler { RemoveEventHandler(eventHandler) }
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }
}

@MainActor
private enum MusePalette {
    static let canvas = adaptive(
        NSColor(srgbRed: 0.96, green: 0.96, blue: 0.985, alpha: 1),
        NSColor(srgbRed: 0.095, green: 0.095, blue: 0.125, alpha: 1))
    static let card = adaptive(.white,
        NSColor(srgbRed: 0.14, green: 0.14, blue: 0.18, alpha: 1))
    static let border = adaptive(
        NSColor(srgbRed: 0.86, green: 0.86, blue: 0.91, alpha: 1),
        NSColor(srgbRed: 0.25, green: 0.25, blue: 0.32, alpha: 1))

    private static func adaptive(_ light: NSColor, _ dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        }
    }
}

@MainActor
private func pin(_ view: NSView, to parent: NSView, horizontal: CGFloat = 0, vertical: CGFloat = 0) {
    view.translatesAutoresizingMaskIntoConstraints = false
    parent.addSubview(view)
    NSLayoutConstraint.activate([
        view.leadingAnchor.constraint(equalTo: parent.leadingAnchor, constant: horizontal),
        view.trailingAnchor.constraint(equalTo: parent.trailingAnchor, constant: -horizontal),
        view.topAnchor.constraint(equalTo: parent.topAnchor, constant: vertical),
        view.bottomAnchor.constraint(equalTo: parent.bottomAnchor, constant: -vertical)
    ])
}

@MainActor
private func roundedSurface(fill: NSColor, radius: CGFloat, borderWidth: CGFloat = 1) -> NSBox {
    let box = NSBox()
    box.boxType = .custom
    box.titlePosition = .noTitle
    box.borderWidth = borderWidth
    box.borderColor = MusePalette.border
    box.cornerRadius = radius
    box.fillColor = fill
    return box
}

@MainActor
private func makeStatusIcon() -> NSImageView {
    let icon = NSImageView()
    icon.symbolConfiguration = .init(pointSize: 12, weight: .semibold)
    icon.setAccessibilityElement(false)
    return icon
}

@MainActor
private final class StatusBadge: NSView {
    enum Mode {
        case paused, recognizing, clicking

        var appearance: (title: String, symbol: String, tint: NSColor) {
            switch self {
            case .paused: ("已暂停", "pause.fill", .secondaryLabelColor)
            case .recognizing: ("仅识别中", "eye", .systemBlue)
            case .clicking: ("自动点击已开", "hand.tap.fill", .systemOrange)
            }
        }
    }

    private let icon = makeStatusIcon()
    private let title = NSTextField(labelWithString: "")
    private let background = roundedSurface(fill: .clear, radius: 14, borderWidth: 0)
    private var mode: Mode?

    init(mode: Mode) {
        super.init(frame: .zero)
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        let row = NSStackView(views: [icon, title])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6
        pin(background, to: self)
        pin(row, to: self, horizontal: 12, vertical: 7)
        update(mode)
    }

    required init?(coder: NSCoder) { return nil }

    func update(_ newMode: Mode) {
        guard mode != newMode else { return }
        mode = newMode
        let style = newMode.appearance
        title.stringValue = style.title
        icon.image = NSImage(systemSymbolName: style.symbol, accessibilityDescription: nil)
        icon.contentTintColor = style.tint
        background.fillColor = style.tint.withAlphaComponent(0.16)
    }
}

@MainActor
private final class PermissionIndicator: NSView {
    private let icon = makeStatusIcon()
    private let title = NSTextField(labelWithString: "")
    private let permission: String
    private let optionalNote: String?

    init(_ permission: String, optionalNote: String? = nil) {
        self.permission = permission
        self.optionalNote = optionalNote
        super.init(frame: .zero)
        title.font = .systemFont(ofSize: 11, weight: .medium)
        let row = NSStackView(views: [icon, title])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 5
        let background = roundedSurface(fill: MusePalette.canvas, radius: 8, borderWidth: 0)
        pin(background, to: self)
        pin(row, to: self, horizontal: 9, vertical: 6)
    }

    required init?(coder: NSCoder) { return nil }

    func update(granted: Bool) {
        title.stringValue = "\(permission)  \(granted ? "已授权" : "未授权")"
        icon.image = NSImage(systemSymbolName: granted ? "checkmark.shield" : "exclamationmark.triangle",
                             accessibilityDescription: nil)
        icon.contentTintColor = granted ? .systemGreen : .systemOrange
        title.toolTip = granted ? nil : optionalNote
        title.setAccessibilityHelp(title.toolTip)
    }
}

/// Shows the notification about waiting cards. macOS asks the user for permission the first time a
/// card waits; without it the count in the menu bar still works.
@MainActor
final class WaitingNotifier: NSObject, UNUserNotificationCenterDelegate {
    var report: (String) -> Void = { _ in }
    private var shown: [String] = []
    private var problemReported = false

    func show(_ message: WaitingNotice.Message) {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let identifier = UUID().uuidString
        shown.append(identifier)
        center.requestAuthorization(options: [.alert, .sound]) { granted, error in
            Task { @MainActor in
                guard granted else { return self.failed(error?.localizedDescription ?? "系统设置中未允许 AutoApprove 发送通知") }
                // Cleared while macOS was still asking.
                guard self.shown.contains(identifier) else { return }
                let content = UNMutableNotificationContent()
                content.title = message.title
                content.body = message.body
                content.sound = .default
                UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil)) { error in
                    guard let error else { return }
                    let reason = error.localizedDescription
                    Task { @MainActor in self.failed(reason) }
                }
            }
        }
    }

    func clear() {
        guard !shown.isEmpty else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: shown)
        center.removeDeliveredNotifications(withIdentifiers: shown)
        shown = []
    }

    private func failed(_ reason: String) {
        guard !problemReported else { return }
        problemReported = true
        report("有请求在等你，但通知未能显示：\(reason)。菜单栏仍显示数量")
    }

    /// Also while the AutoApprove window is in front.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }
}

@main
struct AutoApproveMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
        withExtendedLifetime(delegate) {}
    }
}
