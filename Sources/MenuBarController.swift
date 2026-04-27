import Cocoa

protocol MenuBarControllerDelegate: AnyObject {
    func didToggleShield()
    func didPauseMonitoring(duration: TimeInterval?)
    func didResumeMonitoring()
    func didRequestSetPin()
    func didRequestSettings()
    func didRequestQuit()
}

enum ShieldState {
    case monitoring
    case active(processName: String)
    case manuallyActivated
    case paused
}

final class MenuBarController {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    weak var delegate: MenuBarControllerDelegate?
    private var state: ShieldState = .monitoring

    init() {
        updateButton()
        let menu = NSMenu()
        statusItem.menu = menu
        rebuildMenu(menu)
    }

    func updateState(_ state: ShieldState) {
        self.state = state
        updateButton()
        if let menu = statusItem.menu { rebuildMenu(menu) }
    }

    // MARK: - Button appearance

    private func updateButton() {
        let button = statusItem.button!
        switch state {
        case .monitoring:
            button.image = NSImage(systemSymbolName: "lock.shield",
                accessibilityDescription: "监控中")
            button.toolTip = "ScreenGuardian — 监控中"
        case .active(let name):
            button.image = NSImage(systemSymbolName: "lock.shield.fill",
                accessibilityDescription: "已激活")
            button.toolTip = "ScreenGuardian — 检测到 \(name)"
        case .manuallyActivated:
            button.image = NSImage(systemSymbolName: "lock.shield.fill",
                accessibilityDescription: "手动激活")
            button.toolTip = "ScreenGuardian — 手动激活"
        case .paused:
            button.image = NSImage(systemSymbolName: "pause.shield",
                accessibilityDescription: "已暂停")
            button.toolTip = "ScreenGuardian — 已暂停"
        }
    }

    // MARK: - Menu

    private func rebuildMenu(_ menu: NSMenu) {
        menu.removeAllItems()

        switch state {
        case .monitoring:
            menu.addItem(withTitle: "状态：监控中", action: nil, keyEquivalent: "")
            menu.addItem(.separator())
            addItem(to: menu, title: "手动开启黑屏", action: #selector(toggleShield), key: "s")
            addPauseSubmenu(to: menu)

        case .active(let name):
            menu.addItem(withTitle: "状态：检测到 \(name)", action: nil, keyEquivalent: "")
            menu.addItem(.separator())
            addItem(to: menu, title: "关闭黑屏（需要 PIN）", action: #selector(toggleShield), key: "s")
            menu.addItem(withTitle: "快捷键：⌘⇧L 解锁", action: nil, keyEquivalent: "")

        case .manuallyActivated:
            menu.addItem(withTitle: "状态：手动激活", action: nil, keyEquivalent: "")
            menu.addItem(.separator())
            addItem(to: menu, title: "关闭黑屏", action: #selector(toggleShield), key: "s")
            menu.addItem(withTitle: "快捷键：⌘⇧L 解锁", action: nil, keyEquivalent: "")

        case .paused:
            menu.addItem(withTitle: "状态：已暂停", action: nil, keyEquivalent: "")
            menu.addItem(.separator())
            addItem(to: menu, title: "恢复监控", action: #selector(resumeMonitoring), key: "r")
        }

        menu.addItem(.separator())

        let pinItem = addItem(to: menu, title: "设置 PIN 码", action: #selector(setPin), key: "p")
        if state.isActive {
            pinItem.isEnabled = false
        }
        addItem(to: menu, title: "设置...", action: #selector(openSettings), key: ",")

        menu.addItem(.separator())
        addItem(to: menu, title: "关于 ScreenGuardian", action: #selector(showAbout), key: "")
        addItem(to: menu, title: "退出", action: #selector(quit), key: "q")
    }

    @discardableResult
    private func addItem(to menu: NSMenu, title: String, action: Selector, key: String) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    private func addPauseSubmenu(to menu: NSMenu) {
        let pauseItem = menu.addItem(withTitle: "暂停监控", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        for (title, action) in [
            ("15 分钟", #selector(pause15)),
            ("1 小时", #selector(pause60)),
            ("直到手动恢复", #selector(pauseForever)),
        ] {
            let item = submenu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
        }
        menu.setSubmenu(submenu, for: pauseItem)
    }

    // MARK: - Actions

    @objc private func toggleShield() { delegate?.didToggleShield() }
    @objc private func resumeMonitoring() { delegate?.didResumeMonitoring() }
    @objc private func setPin() { delegate?.didRequestSetPin() }
    @objc private func openSettings() { delegate?.didRequestSettings() }
    @objc private func quit() { delegate?.didRequestQuit() }

    @objc private func pause15() { delegate?.didPauseMonitoring(duration: 15 * 60) }
    @objc private func pause60() { delegate?.didPauseMonitoring(duration: 60 * 60) }
    @objc private func pauseForever() { delegate?.didPauseMonitoring(duration: nil) }

    @objc private func showAbout() {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "ScreenGuardian",
            .applicationVersion: version,
            .version: build,
        ])
    }
}

extension ShieldState {
    var isActive: Bool {
        switch self {
        case .active, .manuallyActivated: return true
        default: return false
        }
    }
}
