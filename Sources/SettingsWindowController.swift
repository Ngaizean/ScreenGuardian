import Cocoa

final class SettingsWindowController: NSWindowController {
    private let autostartCheck: NSButton
    private let inputLockCheck: NSButton
    private let displayDetectionCheck: NSButton
    private let detectButton: NSButton
    private let testButton: NSButton
    private let durationField: NSTextField
    private let resultLabel: NSTextField
    private let tableView: NSTableView
    private let scrollView: NSScrollView
    private var detectionResults: [DisplayDetectionResult] = []

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 420),
            styleMask: [.titled, .closable],
            backing: .buffered, defer: false)
        window.title = "ScreenGuardian 设置"
        window.isReleasedWhenClosed = false
        window.center()

        autostartCheck = NSButton(checkboxWithTitle: "开机自启动", target: nil, action: nil)
        inputLockCheck = NSButton(checkboxWithTitle: "输入锁定（会拦截本地和远程键鼠）", target: nil, action: nil)
        displayDetectionCheck = NSButton(checkboxWithTitle: "启用显示器自动检测", target: nil, action: nil)
        detectButton = NSButton(title: "检测显示器", target: nil, action: nil)
        testButton = NSButton(title: "测试黑屏并自动恢复", target: nil, action: nil)
        durationField = NSTextField()
        resultLabel = NSTextField(labelWithString: "")
        tableView = NSTableView()
        scrollView = NSScrollView()

        super.init(window: window)
        setupUI()
        loadValues()
    }

    required init?(coder: NSCoder) { fatalError() }

    func showWindow() {
        loadValues()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    override func showWindow(_ sender: Any?) {
        showWindow()
    }

    private func setupUI() {
        guard let content = window?.contentView else { return }

        var y: CGFloat = 365
        addCheckbox(autostartCheck, y: &y, in: content)
        addCheckbox(inputLockCheck, y: &y, in: content)
        addCheckbox(displayDetectionCheck, y: &y, in: content)

        let detectTitle = NSTextField(labelWithString: "显示器检测")
        detectTitle.font = .boldSystemFont(ofSize: 13)
        detectTitle.frame = NSRect(x: 24, y: y - 4, width: 160, height: 20)
        content.addSubview(detectTitle)

        detectButton.frame = NSRect(x: 420, y: y - 8, width: 110, height: 28)
        detectButton.target = self
        detectButton.action = #selector(detectDisplays)
        content.addSubview(detectButton)
        y -= 42

        setupTable()
        scrollView.frame = NSRect(x: 24, y: y - 155, width: 506, height: 150)
        content.addSubview(scrollView)
        y -= 180

        let testTitle = NSTextField(labelWithString: "黑屏测试")
        testTitle.font = .boldSystemFont(ofSize: 13)
        testTitle.frame = NSRect(x: 24, y: y, width: 100, height: 20)
        content.addSubview(testTitle)

        let durationLabel = NSTextField(labelWithString: "时长（秒）:")
        durationLabel.frame = NSRect(x: 24, y: y - 36, width: 80, height: 22)
        content.addSubview(durationLabel)

        durationField.frame = NSRect(x: 105, y: y - 40, width: 80, height: 24)
        durationField.placeholderString = "10"
        content.addSubview(durationField)

        testButton.frame = NSRect(x: 200, y: y - 42, width: 160, height: 28)
        testButton.target = self
        testButton.action = #selector(testBlanking)
        content.addSubview(testButton)

        resultLabel.frame = NSRect(x: 24, y: 20, width: 506, height: 48)
        resultLabel.lineBreakMode = .byWordWrapping
        resultLabel.maximumNumberOfLines = 2
        content.addSubview(resultLabel)

        autostartCheck.target = self
        autostartCheck.action = #selector(toggleAutostart)
        inputLockCheck.target = self
        inputLockCheck.action = #selector(toggleInputLock)
        displayDetectionCheck.target = self
        displayDetectionCheck.action = #selector(toggleDisplayDetection)
    }

    private func addCheckbox(_ checkbox: NSButton, y: inout CGFloat, in view: NSView) {
        checkbox.frame = NSRect(x: 24, y: y, width: 420, height: 24)
        view.addSubview(checkbox)
        y -= 34
    }

    private func setupTable() {
        let displayColumn = NSTableColumn(identifier: .init("display"))
        displayColumn.title = "显示器"
        displayColumn.width = 130
        let inputColumn = NSTableColumn(identifier: .init("input"))
        inputColumn.title = "当前输入源"
        inputColumn.width = 100
        let strategyColumn = NSTableColumn(identifier: .init("strategy"))
        strategyColumn.title = "推荐方案"
        strategyColumn.width = 110
        let detailColumn = NSTableColumn(identifier: .init("detail"))
        detailColumn.title = "说明"
        detailColumn.width = 160

        tableView.addTableColumn(displayColumn)
        tableView.addTableColumn(inputColumn)
        tableView.addTableColumn(strategyColumn)
        tableView.addTableColumn(detailColumn)
        tableView.headerView = nil
        tableView.delegate = self
        tableView.dataSource = self
        tableView.rowHeight = 26

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
    }

    private func loadValues() {
        autostartCheck.state = Settings.shared.autoStartAtLogin ? .on : .off
        inputLockCheck.state = Settings.shared.inputLockEnabled ? .on : .off
        displayDetectionCheck.state = Settings.shared.displayDetectionEnabled ? .on : .off
        durationField.stringValue = "10"
        detectionResults = Settings.shared.displayDetectionResults
        tableView.reloadData()
    }

    @objc private func toggleAutostart() { Settings.shared.autoStartAtLogin = autostartCheck.state == .on }
    @objc private func toggleInputLock() { Settings.shared.inputLockEnabled = inputLockCheck.state == .on }
    @objc private func toggleDisplayDetection() { Settings.shared.displayDetectionEnabled = displayDetectionCheck.state == .on }

    @objc private func detectDisplays() {
        resultLabel.stringValue = "正在检测显示器..."
        detectButton.isEnabled = false
        DispatchQueue.global(qos: .userInitiated).async {
            let results = DDCDisplayController.shared.detectDisplays()
            DispatchQueue.main.async {
                self.detectionResults = results
                Settings.shared.displayDetectionResults = results
                self.tableView.reloadData()
                self.resultLabel.stringValue = results.map { "\($0.identifier): \($0.recommendedStrategy.displayName)" }.joined(separator: "；")
                self.detectButton.isEnabled = true
            }
        }
    }

    @objc private func testBlanking() {
        let seconds = max(Int(durationField.stringValue) ?? 10, 1)
        resultLabel.stringValue = "正在测试黑屏，\(seconds) 秒后自动恢复..."
        testButton.isEnabled = false
        DDCDisplayController.shared.testInputSourceBlanking(seconds: seconds)
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(seconds + 1)) {
            self.resultLabel.stringValue = "测试完成，已尝试恢复显示器。"
            self.testButton.isEnabled = true
            self.detectDisplays()
        }
    }
}

extension SettingsWindowController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int {
        detectionResults.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < detectionResults.count else { return nil }
        let result = detectionResults[row]
        let text: String
        switch tableColumn?.identifier.rawValue {
        case "display": text = result.identifier
        case "input": text = result.currentInputSource.map { String(format: "0x%02X", $0) } ?? "不可读"
        case "strategy": text = result.recommendedStrategy.displayName
        case "detail": text = result.detail
        default: text = ""
        }
        return NSTextField(labelWithString: text)
    }
}
