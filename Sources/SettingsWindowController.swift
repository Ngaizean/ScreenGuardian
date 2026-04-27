import Cocoa

final class SettingsWindowController: NSWindowController {
    private var autostartCheck: NSButton!
    private var inputLockCheck: NSButton!
    private var detectButton: NSButton!
    private var testButton: NSButton!
    private var durationField: NSTextField!
    private var resultLabel: NSTextField!
    private var resultsBox: NSView!
    private var resultsContent: NSView!
    private var placeholderLabel: NSTextField!
    private var detectionResults: [DisplayDetectionResult] = []

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 560),
            styleMask: [.titled, .closable],
            backing: .buffered, defer: false)
        window.title = "ScreenGuardian"
        window.isReleasedWhenClosed = false
        window.center()
        window.minSize = NSSize(width: 480, height: 500)
        super.init(window: window)
        buildUI()
    }

    required init?(coder: NSCoder) { fatalError() }

    func showWindow() {
        loadValues()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    override func showWindow(_ sender: Any?) { showWindow() }

    // MARK: - Build UI

    private func buildUI() {
        guard let content = window?.contentView else { return }
        content.wantsLayer = true
        content.layer?.backgroundColor = Design.bgSecondary.cgColor

        let W: CGFloat = 480
        let PX: CGFloat = 28
        let CW = W - PX * 2
        let GAP: CGFloat = 10
        let SEC: CGFloat = 22
        var y: CGFloat = 532

        // ---- Header ----
        let iconCfg = NSImage.SymbolConfiguration(pointSize: 30, weight: .bold)
        let headerIcon = NSImageView()
        headerIcon.image = NSImage(systemSymbolName: "shield.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(iconCfg)
        headerIcon.contentTintColor = Design.accent
        headerIcon.frame = NSRect(x: PX, y: y - 34, width: 34, height: 34)
        content.addSubview(headerIcon)

        let hTitle = makeLabel("ScreenGuardian", font: NSFont.systemFont(ofSize: 17, weight: .bold), color: Design.textPrimary)
        hTitle.frame = NSRect(x: PX + 46, y: y - 24, width: 300, height: 22)
        content.addSubview(hTitle)

        let hSub = makeLabel("macOS 远程控制隐私保护", font: Design.fontCaption, color: Design.textSecondary)
        hSub.frame = NSRect(x: PX + 46, y: y - 42, width: 300, height: 16)
        content.addSubview(hSub)

        y -= 54 + SEC

        // ---- General section ----
        addSeparator(to: content, y: y + 24, width: CW, x: PX)
        y -= 8

        let s1 = sectionHeader("通用")
        s1.frame = NSRect(x: PX, y: y, width: CW, height: 18)
        content.addSubview(s1)
        y -= 18 + GAP + 2

        autostartCheck = NSButton(checkboxWithTitle: "开机自启动", target: self, action: #selector(toggleAutostart))
        autostartCheck.frame = NSRect(x: PX + 4, y: y, width: CW - 8, height: 22)
        content.addSubview(autostartCheck)
        y -= 22 + GAP

        inputLockCheck = NSButton(checkboxWithTitle: "输入锁定（拦截本地和远程键鼠）", target: self, action: #selector(toggleInputLock))
        inputLockCheck.frame = NSRect(x: PX + 4, y: y, width: CW - 8, height: 22)
        content.addSubview(inputLockCheck)
        y -= 22 + SEC

        // ---- Detection section ----
        addSeparator(to: content, y: y + 24, width: CW, x: PX)
        y -= 8

        let s2 = sectionHeader("环境检测")
        s2.frame = NSRect(x: PX, y: y, width: CW - 72, height: 18)
        content.addSubview(s2)

        detectButton = makePillButton("检测", accent: true, action: #selector(detectDisplays))
        detectButton.frame = NSRect(x: W - PX - 56, y: y - 1, width: 56, height: 24)
        content.addSubview(detectButton)
        y -= 18 + GAP + 4

        resultsBox = NSView()
        resultsBox.wantsLayer = true
        resultsBox.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.6).cgColor
        resultsBox.layer?.cornerRadius = Design.rMd
        let resultsH: CGFloat = 110
        resultsBox.frame = NSRect(x: PX, y: y - resultsH, width: CW, height: resultsH)
        content.addSubview(resultsBox)

        placeholderLabel = makeLabel("点击「检测」扫描显示器和远程控制状态", font: Design.fontCaption, color: NSColor.tertiaryLabelColor)
        placeholderLabel.alignment = .center
        placeholderLabel.frame = NSRect(x: 20, y: 35, width: CW - 40, height: 40)
        resultsBox.addSubview(placeholderLabel)

        resultsContent = NSView(frame: NSRect(x: 0, y: 0, width: CW, height: resultsH))
        resultsContent.isHidden = true
        resultsBox.addSubview(resultsContent)

        y -= resultsH + SEC + 6

        // ---- Test section ----
        addSeparator(to: content, y: y + 24, width: CW, x: PX)
        y -= 8

        let s3 = sectionHeader("黑屏测试")
        s3.frame = NSRect(x: PX, y: y, width: CW, height: 18)
        content.addSubview(s3)
        y -= 18 + GAP + 4

        let durLabel = makeLabel("时长", font: Design.fontCaption, color: Design.textSecondary)
        durLabel.frame = NSRect(x: PX, y: y + 3, width: 32, height: 16)
        content.addSubview(durLabel)

        durationField = NSTextField()
        durationField.placeholderString = "10"
        durationField.font = Design.fontBody
        durationField.alignment = .center
        durationField.wantsLayer = true
        durationField.layer?.cornerRadius = 6
        durationField.layer?.borderWidth = 1
        durationField.layer?.borderColor = Design.border.cgColor
        durationField.frame = NSRect(x: PX + 36, y: y, width: 44, height: 22)
        content.addSubview(durationField)

        let secLabel = makeLabel("秒", font: Design.fontCaption, color: Design.textSecondary)
        secLabel.frame = NSRect(x: PX + 84, y: y + 3, width: 16, height: 16)
        content.addSubview(secLabel)

        testButton = makePillButton("测试黑屏并自动恢复", accent: false, action: #selector(testBlanking))
        testButton.frame = NSRect(x: PX + 108, y: y - 1, width: 180, height: 24)
        content.addSubview(testButton)

        y -= 28

        resultLabel = NSTextField(labelWithString: "")
        resultLabel.font = NSFont.systemFont(ofSize: 10)
        resultLabel.textColor = Design.textSecondary
        resultLabel.lineBreakMode = .byWordWrapping
        resultLabel.frame = NSRect(x: PX, y: y, width: CW, height: 16)
        content.addSubview(resultLabel)

        // ---- Footer ----
        let ver = makeLabel("ScreenGuardian v\(appVersion)", font: NSFont.systemFont(ofSize: 10), color: NSColor.quaternaryLabelColor)
        ver.alignment = .center
        ver.frame = NSRect(x: 0, y: 10, width: W, height: 14)
        content.addSubview(ver)

        loadValues()
    }

    // MARK: - UI Components

    private func makePillButton(_ title: String, accent: Bool, action: Selector) -> NSButton {
        let btn = NSButton(title: title, target: self, action: action)
        btn.wantsLayer = true
        btn.isBordered = false
        btn.layer?.cornerRadius = 6
        btn.layer?.backgroundColor = accent ? Design.accent.cgColor : Design.bgTertiary.cgColor
        btn.contentTintColor = accent ? .white : Design.textPrimary
        btn.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        btn.alignment = .center
        return btn
    }

    private func sectionHeader(_ text: String) -> NSView {
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 18))
        let cfg = NSImage.SymbolConfiguration(pointSize: 8, weight: .bold)

        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(cfg)
        icon.contentTintColor = Design.accent
        icon.frame = NSRect(x: 0, y: 5, width: 8, height: 8)
        v.addSubview(icon)

        let label = makeLabel(text, font: Design.fontSection, color: Design.textSecondary)
        label.frame = NSRect(x: 14, y: 1, width: 300, height: 16)
        v.addSubview(label)

        return v
    }

    private func addSeparator(to view: NSView, y: CGFloat, width: CGFloat, x: CGFloat) {
        let sep = NSView()
        sep.wantsLayer = true
        sep.layer?.backgroundColor = Design.border.cgColor
        sep.frame = NSRect(x: x, y: y, width: width, height: 1)
        view.addSubview(sep)
    }

    private func makeLabel(_ text: String, font: NSFont, color: NSColor) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = font
        l.textColor = color
        l.isEditable = false
        l.isBordered = false
        l.backgroundColor = .clear
        return l
    }

    private func loadValues() {
        autostartCheck?.state = Settings.shared.autoStartAtLogin ? .on : .off
        inputLockCheck?.state = Settings.shared.inputLockEnabled ? .on : .off
        detectionResults = Settings.shared.displayDetectionResults
        if !detectionResults.isEmpty {
            showDetectionResults(displays: detectionResults, remoteStatus: scanRemoteStatus())
        }
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    // MARK: - Remote process scanning

    private struct RemoteStatus {
        let statusText: String
        let color: NSColor
        let iconName: String
    }

    private func scanRemoteStatus() -> RemoteStatus {
        var buf = [pid_t](repeating: 0, count: 1024)
        let count = proc_listallpids(&buf, pid_t(buf.count * MemoryLayout<pid_t>.size))
        guard count > 0 else {
            return RemoteStatus(statusText: "未检测到", color: Design.success, iconName: "checkmark.shield")
        }

        let monitored = Settings.shared.monitoredProcesses
        let sessionProcs: Set<String> = ["UUBooth", "UUClient", "UURemoteSession",
                                          "TeamViewer", "ScreensharingAgent"]
        var foundSessions = Set<String>()
        var foundServices = Set<String>()

        for i in 0..<Int(count) {
            var nameBuf = [CChar](repeating: 0, count: 256)
            if proc_name(buf[i], &nameBuf, 256) > 0 {
                let name = String(cString: nameBuf)
                if monitored.contains(name) {
                    let display = Settings.shared.displayName(for: name)
                    if sessionProcs.contains(name) {
                        foundSessions.insert(display)
                    } else {
                        foundServices.insert(display)
                    }
                }
            }
        }

        // UU heartbeat check for active session
        if foundSessions.isEmpty && foundServices.contains("UU远程") && hasUUActiveSession() {
            foundSessions.insert("UU远程")
            foundServices.remove("UU远程")
        }

        if !foundSessions.isEmpty {
            let names = foundSessions.sorted().joined(separator: "、")
            return RemoteStatus(statusText: "\(names)连接中", color: Design.danger, iconName: "antenna.radiowaves.left.and.right")
        } else if !foundServices.isEmpty {
            let names = foundServices.sorted().joined(separator: "、")
            return RemoteStatus(statusText: "\(names)后台运行", color: Design.warning, iconName: "antenna.radiowaves.left.and.right")
        } else {
            return RemoteStatus(statusText: "未检测到", color: Design.success, iconName: "checkmark.shield")
        }
    }

    private func hasUUActiveSession() -> Bool {
        let path = "/Users/Shared/UURemote/501/com.netease.uuremote.server/Logs/Server/UURemoteServer.log"
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let modified = attrs[.modificationDate] as? Date,
              Date().timeIntervalSince(modified) < 30,
              let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe),
              let text = String(data: data.suffix(64 * 1024), encoding: .utf8),
              let lastLine = text.split(separator: "\n").last(where: { $0.contains("[Session:") }),
              lastLine.contains("streamerDidQosStatsChanged") || lastLine.contains("getConnectionStatus") else {
            return false
        }
        return true
    }

    // MARK: - Results display

    private func showDetectionResults(displays: [DisplayDetectionResult], remoteStatus: RemoteStatus) {
        placeholderLabel.isHidden = true
        resultsContent.isHidden = false
        resultsContent.subviews.forEach { $0.removeFromSuperview() }

        let CW = resultsBox.frame.width
        let boxH = resultsBox.frame.height
        var lineY = boxH - 10
        let lineH: CGFloat = 24
        let iconSize: CGFloat = 14
        let cfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)

        // Display results
        for display in displays {
            lineY -= lineH
            guard lineY > 0 else { break }

            let supported = display.recommendedStrategy != .unsupported
            let iconName = supported ? "checkmark.circle.fill" : "xmark.circle.fill"
            let iconColor = supported ? Design.success : Design.textSecondary

            let dIcon = NSImageView()
            dIcon.image = NSImage(systemSymbolName: iconName, accessibilityDescription: nil)?
                .withSymbolConfiguration(cfg)
            dIcon.contentTintColor = iconColor
            dIcon.frame = NSRect(x: 18, y: lineY + 6, width: iconSize, height: iconSize)
            resultsContent.addSubview(dIcon)

            let nameLbl = makeLabel(display.identifier, font: Design.fontBody, color: Design.textPrimary)
            nameLbl.frame = NSRect(x: 40, y: lineY + 2, width: 200, height: 20)
            resultsContent.addSubview(nameLbl)

            let statusText = supported ? "支持" : "不支持"
            let statusLbl = makeLabel(statusText, font: Design.fontCaption, color: iconColor)
            statusLbl.frame = NSRect(x: 240, y: lineY + 4, width: 80, height: 16)
            resultsContent.addSubview(statusLbl)
        }

        // Separator
        if !displays.isEmpty {
            lineY -= 6
            let sep = NSView()
            sep.wantsLayer = true
            sep.layer?.backgroundColor = Design.border.withAlphaComponent(0.5).cgColor
            sep.frame = NSRect(x: 16, y: lineY, width: CW - 32, height: 1)
            resultsContent.addSubview(sep)
            lineY -= 6
        }

        // Remote control status
        lineY -= lineH
        if lineY > -10 {
            let rIcon = NSImageView()
            rIcon.image = NSImage(systemSymbolName: remoteStatus.iconName, accessibilityDescription: nil)?
                .withSymbolConfiguration(cfg)
            rIcon.contentTintColor = remoteStatus.color
            rIcon.frame = NSRect(x: 18, y: lineY + 6, width: iconSize, height: iconSize)
            resultsContent.addSubview(rIcon)

            let rLabel = makeLabel("远程控制", font: Design.fontBody, color: Design.textPrimary)
            rLabel.frame = NSRect(x: 40, y: lineY + 2, width: 200, height: 20)
            resultsContent.addSubview(rLabel)

            let statusLbl = makeLabel(remoteStatus.statusText, font: Design.fontCaption, color: remoteStatus.color)
            statusLbl.lineBreakMode = .byTruncatingTail
            statusLbl.frame = NSRect(x: 240, y: lineY + 4, width: CW - 256, height: 16)
            resultsContent.addSubview(statusLbl)
        }
    }

    // MARK: - Actions

    @objc private func toggleAutostart() { Settings.shared.autoStartAtLogin = autostartCheck.state == .on }
    @objc private func toggleInputLock() { Settings.shared.inputLockEnabled = inputLockCheck.state == .on }

    @objc private func detectDisplays() {
        resultLabel.stringValue = "检测中..."
        detectButton.isEnabled = false
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let results = DDCDisplayController.shared.detectDisplays()
            let status = self?.scanRemoteStatus() ?? RemoteStatus(statusText: "未检测到", color: Design.success, iconName: "checkmark.shield")
            DispatchQueue.main.async {
                self?.detectionResults = results
                Settings.shared.displayDetectionResults = results
                self?.showDetectionResults(displays: results, remoteStatus: status)
                self?.resultLabel.stringValue = ""
                self?.detectButton.isEnabled = true
            }
        }
    }

    @objc private func testBlanking() {
        let seconds = max(Int(durationField.stringValue) ?? 10, 1)
        resultLabel.stringValue = "测试中，\(seconds) 秒后恢复..."
        testButton.isEnabled = false
        DDCDisplayController.shared.testInputSourceBlanking(seconds: seconds)
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(seconds + 1)) { [weak self] in
            self?.resultLabel.stringValue = "测试完成"
            self?.testButton.isEnabled = true
            self?.detectDisplays()
        }
    }
}
