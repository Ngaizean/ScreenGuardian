import Cocoa

protocol MenuBarControllerDelegate: AnyObject {
    func didToggleShield()
    func didPauseMonitoring(duration: TimeInterval?)
    func didResumeMonitoring()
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
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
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

    // MARK: - Button

    private func updateButton() {
        guard let button = statusItem.button else { return }
        let config = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
        switch state {
        case .monitoring:
            button.image = NSImage(systemSymbolName: "lock.shield", accessibilityDescription: nil)?.withSymbolConfiguration(config)
            button.toolTip = "ScreenGuardian"
        case .active(let name):
            button.image = NSImage(systemSymbolName: "lock.shield.fill", accessibilityDescription: nil)?.withSymbolConfiguration(config)
            button.toolTip = "检测到 \(name)"
        case .manuallyActivated:
            button.image = NSImage(systemSymbolName: "lock.shield.fill", accessibilityDescription: nil)?.withSymbolConfiguration(config)
            button.toolTip = "手动激活"
        case .paused:
            button.image = NSImage(systemSymbolName: "pause.shield", accessibilityDescription: nil)?.withSymbolConfiguration(config)
            button.toolTip = "已暂停"
        }
        button.image?.isTemplate = true
    }

    // MARK: - Menu

    private func rebuildMenu(_ menu: NSMenu) {
        menu.removeAllItems()

        // Status line
        let statusText: String
        switch state {
        case .monitoring: statusText = "● 监控中"
        case .active(let name): statusText = "● 已激活 — \(name)"
        case .manuallyActivated: statusText = "● 手动激活"
        case .paused: statusText = "⏸ 已暂停"
        }
        menu.addItem(withTitle: statusText, action: nil, keyEquivalent: "")
        menu.addItem(.separator())

        switch state {
        case .monitoring:
            addItem(to: menu, title: "手动开启黑屏", action: #selector(toggleShield), key: "s")
            addPauseSubmenu(to: menu)
        case .active:
            addItem(to: menu, title: "关闭黑屏", action: #selector(toggleShield), key: "s")
            menu.addItem(withTitle: "快捷键：⌘⇧L 解锁", action: nil, keyEquivalent: "")
        case .manuallyActivated:
            addItem(to: menu, title: "关闭黑屏", action: #selector(toggleShield), key: "s")
            menu.addItem(withTitle: "快捷键：⌘⇧L 解锁", action: nil, keyEquivalent: "")
        case .paused:
            addItem(to: menu, title: "恢复监控", action: #selector(resumeMonitoring), key: "r")
        }

        menu.addItem(.separator())

        addItem(to: menu, title: "设置...", action: #selector(openSettings), key: ",")

        menu.addItem(.separator())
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

    @objc private func toggleShield() { delegate?.didToggleShield() }
    @objc private func resumeMonitoring() { delegate?.didResumeMonitoring() }
    @objc private func openSettings() { delegate?.didRequestSettings() }
    @objc private func quit() { delegate?.didRequestQuit() }
    @objc private func pause15() { delegate?.didPauseMonitoring(duration: 15 * 60) }
    @objc private func pause60() { delegate?.didPauseMonitoring(duration: 60 * 60) }
    @objc private func pauseForever() { delegate?.didPauseMonitoring(duration: nil) }
}

extension ShieldState {
    var isActive: Bool {
        switch self {
        case .active, .manuallyActivated: return true
        default: return false
        }
    }
}
