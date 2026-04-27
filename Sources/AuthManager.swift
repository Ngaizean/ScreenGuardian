import Cocoa
import Security

final class AuthManager {
    private var dialogWindow: NSWindow?
    private var pinField: NSSecureTextField?
    private var errorLabel: NSTextField?
    private var completion: ((Bool) -> Void)?
    private var failCount = 0
    private var lockedUntil: Date?

    // MARK: - Keychain

    func hasPin() -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: C.keychainService,
            kSecAttrAccount as String: C.keychainAccount,
            kSecReturnData as String: true,
        ]
        var result: AnyObject?
        return SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess
    }

    @discardableResult
    func setPin(_ pin: String) -> Bool {
        guard let data = pin.data(using: .utf8) else { return false }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: C.keychainService,
            kSecAttrAccount as String: C.keychainAccount,
        ]
        SecItemDelete(query as CFDictionary)

        var add = query
        add[kSecValueData as String] = data
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    func verifyPin(_ pin: String) -> Bool {
        if let locked = lockedUntil, Date() < locked { return false }
        lockedUntil = nil

        guard let data = pin.data(using: .utf8) else { return false }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: C.keychainService,
            kSecAttrAccount as String: C.keychainAccount,
            kSecReturnData as String: true,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let stored = result as? Data else { return false }

        let ok = stored == data
        if !ok {
            failCount += 1
            if failCount >= C.maxPinRetries {
                lockedUntil = Date().addingTimeInterval(C.lockoutDuration)
                failCount = 0
            }
        } else {
            failCount = 0
        }
        return ok
    }

    // MARK: - PIN Dialog

    func showPinDialog(requirePin: Bool = true, completion: @escaping (Bool) -> Void) {
        self.completion = completion

        if !requirePin || !hasPin() {
            completion(true)
            return
        }

        if let locked = lockedUntil, Date() < locked {
            completion(false)
            return
        }

        guard let screen = NSScreen.main else { completion(false); return }

        let w: CGFloat = 340, h: CGFloat = 190
        let frame = NSRect(x: screen.visibleFrame.midX - w/2,
                           y: screen.visibleFrame.midY - h/2, width: w, height: h)

        let win = NSPanel(contentRect: frame, styleMask: [.titled, .closable],
            backing: .buffered, defer: false, screen: screen)
        win.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()) + 1)
        win.title = "ScreenGuardian"
        win.isReleasedWhenClosed = false

        let view = NSView(frame: NSRect(x: 0, y: 0, width: w, height: h))

        let label = NSTextField(labelWithString: "输入 PIN 码以解锁屏幕")
        label.font = NSFont.systemFont(ofSize: 14)
        label.alignment = .center
        label.frame = NSRect(x: 20, y: h - 40, width: w - 40, height: 20)
        view.addSubview(label)

        let field = NSSecureTextField(frame: NSRect(x: 50, y: h - 85, width: w - 100, height: 28))
        field.placeholderString = "PIN 码"
        field.font = NSFont.monospacedSystemFont(ofSize: 20, weight: .regular)
        field.alignment = .center
        field.focusRingType = .none
        field.bezelStyle = .roundedBezel
        field.isBordered = true
        view.addSubview(field)

        let errLabel = NSTextField(labelWithString: "")
        errLabel.textColor = .systemRed
        errLabel.font = NSFont.systemFont(ofSize: 12)
        errLabel.alignment = .center
        errLabel.frame = NSRect(x: 20, y: h - 110, width: w - 40, height: 16)
        view.addSubview(errLabel)

        let btn = NSButton(frame: NSRect(x: w/2 - 60, y: 18, width: 120, height: 34))
        btn.title = "解锁"
        btn.bezelStyle = .rounded
        btn.keyEquivalent = "\r"
        btn.target = self
        btn.action = #selector(submitPin)
        view.addSubview(btn)

        win.contentView = view
        self.dialogWindow = win
        self.pinField = field
        self.errorLabel = errLabel

        win.makeKeyAndOrderFront(nil)
        win.makeFirstResponder(field)
        NSApp.activate(ignoringOtherApps: true)
    }

    func showSetPinDialog(completion: @escaping (Bool) -> Void) {
        self.completion = completion

        guard let screen = NSScreen.main else { completion(false); return }

        let w: CGFloat = 340, h: CGFloat = 220
        let frame = NSRect(x: screen.visibleFrame.midX - w/2,
                           y: screen.visibleFrame.midY - h/2, width: w, height: h)

        let win = NSPanel(contentRect: frame, styleMask: [.titled, .closable],
            backing: .buffered, defer: false, screen: screen)
        win.level = .floating
        win.title = "设置 PIN 码"
        win.isReleasedWhenClosed = false

        let view = NSView(frame: NSRect(x: 0, y: 0, width: w, height: h))

        let label = NSTextField(labelWithString: "设置 4-6 位数字 PIN 码")
        label.font = NSFont.systemFont(ofSize: 14)
        label.alignment = .center
        label.frame = NSRect(x: 20, y: h - 40, width: w - 40, height: 20)
        view.addSubview(label)

        let field = NSSecureTextField(frame: NSRect(x: 50, y: h - 85, width: w - 100, height: 28))
        field.placeholderString = "输入 PIN 码"
        field.font = NSFont.monospacedSystemFont(ofSize: 20, weight: .regular)
        field.alignment = .center
        field.focusRingType = .none
        field.isBordered = true
        field.bezelStyle = .roundedBezel
        view.addSubview(field)

        let errLabel = NSTextField(labelWithString: "")
        errLabel.textColor = .systemRed
        errLabel.font = NSFont.systemFont(ofSize: 12)
        errLabel.alignment = .center
        errLabel.frame = NSRect(x: 20, y: h - 110, width: w - 40, height: 16)
        view.addSubview(errLabel)

        let btn = NSButton(frame: NSRect(x: w/2 - 60, y: 18, width: 120, height: 34))
        btn.title = "确认"
        btn.bezelStyle = .rounded
        btn.keyEquivalent = "\r"
        btn.target = self
        btn.action = #selector(confirmSetPin)
        view.addSubview(btn)

        win.contentView = view
        self.dialogWindow = win
        self.pinField = field
        self.errorLabel = errLabel

        win.makeKeyAndOrderFront(nil)
        win.makeFirstResponder(field)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func submitPin() {
        let pin = pinField?.stringValue ?? ""
        if verifyPin(pin) {
            dialogWindow?.close()
            dialogWindow = nil
            completion?(true)
        } else {
            if let locked = lockedUntil, Date() < locked {
                let sec = Int(locked.timeIntervalSinceNow)
                errorLabel?.stringValue = "已锁定，请等待 \(sec) 秒"
            } else {
                errorLabel?.stringValue = "PIN 码错误，剩余 \(C.maxPinRetries - failCount) 次机会"
            }
            pinField?.stringValue = ""
        }
    }

    @objc private func confirmSetPin() {
        let pin = pinField?.stringValue ?? ""
        let count = pin.count
        guard count >= 4 && count <= 6 && pin.allSatisfy(\.isNumber) else {
            errorLabel?.stringValue = "请输入 4-6 位纯数字"
            return
        }
        if setPin(pin) {
            dialogWindow?.close()
            dialogWindow = nil
            completion?(true)
        } else {
            errorLabel?.stringValue = "保存失败，请重试"
        }
    }
}
