import Cocoa
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBar: MenuBarController!
    private var monitor: ProcessMonitor!
    private var shield: ScreenShield!
    private var inputGuard: InputGuard!
    private var auth: AuthManager!
    private var log: EventLog!

    private var isShielded = false
    private var shieldTrigger: String = ""
    private var shieldDisplay: String = ""
    private var settingsWC: SettingsWindowController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        ScreenShield.recoverFromCrash()
        setupSignalHandlers()

        log = EventLog()
        auth = AuthManager()
        shield = ScreenShield()
        inputGuard = InputGuard()
        menuBar = MenuBarController()
        monitor = ProcessMonitor()
        settingsWC = SettingsWindowController()

        monitor.delegate = self
        menuBar.delegate = self
        inputGuard.unlockHandler = { [weak self] in self?.requestUnlock() }

        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }

        if !AXIsProcessTrusted() {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary
            AXIsProcessTrustedWithOptions(options)
        }

        if Settings.shared.isFirstLaunch {
            Settings.shared.isFirstLaunch = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                self?.promptSetPin()
            }
        }

        monitor.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + C.pollingInterval + 0.5) { [weak self] in
            self?.activateForAlreadyRunningRemoteSession()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor.stop()
        inputGuard.stop()
        shield.deactivate()
    }

    private func setupSignalHandlers() {
        let sigtermSrc = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        sigtermSrc.setEventHandler { NSApp.terminate(nil) }
        sigtermSrc.resume()
        signal(SIGTERM, SIG_IGN)

        let sigintSrc = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        sigintSrc.setEventHandler { NSApp.terminate(nil) }
        sigintSrc.resume()
        signal(SIGINT, SIG_IGN)
    }

    // MARK: - Shield control

    private func activateShield(processName: String, displayName: String) {
        guard !isShielded else { return }
        isShielded = true
        shieldTrigger = processName
        shieldDisplay = displayName

        shield.activate()
        if Settings.shared.inputLockEnabled { inputGuard.start() }
        menuBar.updateState(.active(processName: displayName))

        notify(title: "检测到远程控制", body: "\(displayName) 会话已开始，屏幕已保护")
        log.log(event: .sessionStarted, processName: processName, displayName: displayName)
    }

    private func deactivateShield() {
        guard isShielded else { return }
        isShielded = false

        let wasManual = shieldTrigger == "manual"
        inputGuard.stop()
        shield.deactivate()
        menuBar.updateState(.monitoring)

        if wasManual {
            log.log(event: .manualDeactivate)
        } else {
            notify(title: "远程控制已结束", body: "屏幕保护已关闭")
            log.log(event: .sessionEnded, processName: shieldTrigger, displayName: shieldDisplay)
        }
        shieldTrigger = ""
        shieldDisplay = ""
    }

    private func requestUnlock() {
        inputGuard.stop()
        auth.showPinDialog { [weak self] ok in
            if ok {
                self?.deactivateShield()
            } else {
                if self?.isShielded == true && Settings.shared.inputLockEnabled {
                    self?.inputGuard.start()
                }
            }
        }
    }

    private func activateForAlreadyRunningRemoteSession() {
        guard !isShielded, let processName = monitor.activeProcesses.first else { return }
        activateShield(processName: processName, displayName: Settings.shared.displayName(for: processName))
    }

    // MARK: - Notifications

    private func notify(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    // MARK: - First launch

    private func promptSetPin() {
        let alert = NSAlert()
        alert.messageText = "欢迎使用 ScreenGuardian"
        alert.informativeText = "建议设置 PIN 码以防止旁人关闭黑屏。\n\n你也可以稍后在菜单栏中设置。"
        alert.addButton(withTitle: "设置 PIN 码")
        alert.addButton(withTitle: "稍后")
        if alert.runModal() == .alertFirstButtonReturn {
            auth.showSetPinDialog { _ in }
        }
    }
}

// MARK: - ProcessMonitorDelegate

extension AppDelegate: ProcessMonitorDelegate {
    func remoteSessionDidStart(processName: String, displayName: String) {
        activateShield(processName: processName, displayName: displayName)
    }

    func remoteSessionDidEnd() {
        deactivateShield()
    }
}

// MARK: - MenuBarControllerDelegate

extension AppDelegate: MenuBarControllerDelegate {
    func didToggleShield() {
        if isShielded {
            requestUnlock()
        } else {
            isShielded = true
            shieldTrigger = "manual"
            shieldDisplay = "手动激活"
            shield.activate()
            if Settings.shared.inputLockEnabled { inputGuard.start() }
            menuBar.updateState(.manuallyActivated)
            log.log(event: .manualActivate)
        }
    }

    func didPauseMonitoring(duration: TimeInterval?) {
        if let d = duration {
            Settings.shared.pauseUntil = Date().addingTimeInterval(d)
        } else {
            Settings.shared.isPaused = true
        }
        monitor.stop()
        menuBar.updateState(.paused)
    }

    func didResumeMonitoring() {
        Settings.shared.isPaused = false
        Settings.shared.pauseUntil = nil
        monitor.start()
        menuBar.updateState(.monitoring)
    }

    func didRequestSetPin() {
        auth.showSetPinDialog { _ in }
    }

    func didRequestSettings() {
        settingsWC.showWindow()
    }

    func didRequestQuit() {
        NSApp.terminate(nil)
    }
}
