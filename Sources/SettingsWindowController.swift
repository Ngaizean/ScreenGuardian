import Cocoa

final class SettingsWindowController: NSWindowController {
    private let tab: NSTabView
    private let generalTab: GeneralTab
    private let processTab: ProcessTab
    private let securityTab: SecurityTab

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 380),
            styleMask: [.titled, .closable],
            backing: .buffered, defer: false)
        window.title = "ScreenGuardian 设置"
        window.isReleasedWhenClosed = false
        window.center()

        tab = NSTabView()
        tab.translatesAutoresizingMaskIntoConstraints = false
        tab.tabViewType = .topTabsBezelBorder

        generalTab = GeneralTab()
        processTab = ProcessTab()
        securityTab = SecurityTab()

        tab.addTabViewItem(generalTab.item)
        tab.addTabViewItem(processTab.item)
        tab.addTabViewItem(securityTab.item)

        let contentView = window.contentView!
        contentView.addSubview(tab)
        NSLayoutConstraint.activate([
            tab.topAnchor.constraint(equalTo: contentView.topAnchor),
            tab.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            tab.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            tab.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
        ])

        super.init(window: window)
    }

    required init?(coder: NSCoder) { fatalError() }

    func showWindow() {
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    override func showWindow(_ sender: Any?) {
        showWindow()
    }
}

// MARK: - Tab helpers

private class TabView: NSObject {
    let item: NSTabViewItem
    let view: NSView

    init(title: String) {
        view = NSView()
        item = NSTabViewItem(identifier: title)
        item.label = title
        item.view = view
    }

    func addRow(at y: inout CGFloat, label: String, control: NSControl, width: CGFloat = 380) {
        let lbl = NSTextField(labelWithString: label)
        lbl.translatesAutoresizingMaskIntoConstraints = false
        lbl.alignment = .right
        lbl.preferredMaxLayoutWidth = 100
        view.addSubview(lbl)
        view.addSubview(control)

        NSLayoutConstraint.activate([
            lbl.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            lbl.centerYAnchor.constraint(equalTo: control.centerYAnchor),
            control.leadingAnchor.constraint(equalTo: lbl.trailingAnchor, constant: 8),
            control.widthAnchor.constraint(equalToConstant: width - 120),
        ])

        // Use manual frame for simplicity
        lbl.frame = NSRect(x: 16, y: y, width: 100, height: 20)
        control.frame = NSRect(x: 124, y: y, width: width - 140, height: control.intrinsicContentSize.height)
        y -= max(control.frame.height, 20) + 12
    }
}

// MARK: - General Tab

private class GeneralTab: TabView, NSTextFieldDelegate {
    private let inputLockCheck: NSButton
    private let ddcInputSourceCheck: NSButton
    private let ddcBlankInputField: NSTextField
    private let ddcRestoreInputField: NSTextField
    private let ddcCheck: NSButton
    private let iokitCheck: NSButton
    private let lutCheck: NSButton
    private let autostartCheck: NSButton
    private let shieldTextField: NSTextField

    init() {
        inputLockCheck = NSButton(checkboxWithTitle: "启用输入锁定（拦截本地键鼠）", target: nil, action: nil)
        ddcInputSourceCheck = NSButton(checkboxWithTitle: "使用 DDC 输入源黑屏（推荐）", target: nil, action: nil)
        ddcBlankInputField = NSTextField()
        ddcRestoreInputField = NSTextField()
        ddcCheck = NSButton(checkboxWithTitle: "使用 DDC/CI 亮度暗屏（回退）", target: nil, action: nil)
        iokitCheck = NSButton(checkboxWithTitle: "使用 IOKit 背光控制（DDC 不可用时）", target: nil, action: nil)
        lutCheck = NSButton(checkboxWithTitle: "使用 Gamma/LUT 软件黑屏（实验，可能频闪）", target: nil, action: nil)
        autostartCheck = NSButton(checkboxWithTitle: "开机自启动", target: nil, action: nil)
        shieldTextField = NSTextField()
        ddcBlankInputField.placeholderString = "0x06"
        ddcRestoreInputField.placeholderString = "0x05"
        shieldTextField.placeholderString = "（留空则不显示文字）"

        super.init(title: "通用")

        var y: CGFloat = 300
        addRow(at: &y, label: "输入锁定:", control: inputLockCheck, width: 460)
        addRow(at: &y, label: "输入源黑屏:", control: ddcInputSourceCheck, width: 460)
        addRow(at: &y, label: "目标输入源:", control: ddcBlankInputField, width: 260)
        addRow(at: &y, label: "恢复输入源:", control: ddcRestoreInputField, width: 260)
        addRow(at: &y, label: "DDC 暗屏:", control: ddcCheck, width: 460)
        addRow(at: &y, label: "IOKit:", control: iokitCheck, width: 460)
        addRow(at: &y, label: "Gamma/LUT:", control: lutCheck, width: 460)
        addRow(at: &y, label: "开机自启:", control: autostartCheck, width: 460)

        let lbl = NSTextField(labelWithString: "遮罩文字:")
        lbl.frame = NSRect(x: 16, y: y, width: 100, height: 20)
        view.addSubview(lbl)
        shieldTextField.frame = NSRect(x: 124, y: y, width: 330, height: 24)
        view.addSubview(shieldTextField)
        y -= 36

        let exportBtn = NSButton(title: "导出配置", target: self, action: #selector(exportConfig))
        exportBtn.bezelStyle = .rounded
        exportBtn.frame = NSRect(x: 124, y: y, width: 100, height: 24)
        view.addSubview(exportBtn)

        let importBtn = NSButton(title: "导入配置", target: self, action: #selector(importConfig))
        importBtn.bezelStyle = .rounded
        importBtn.frame = NSRect(x: 234, y: y, width: 100, height: 24)
        view.addSubview(importBtn)

        loadValues()

        inputLockCheck.target = self
        inputLockCheck.action = #selector(toggleInputLock)
        ddcInputSourceCheck.target = self
        ddcInputSourceCheck.action = #selector(toggleDDCInputSource)
        ddcBlankInputField.delegate = self
        ddcRestoreInputField.delegate = self
        ddcCheck.target = self
        ddcCheck.action = #selector(toggleDDC)
        iokitCheck.target = self
        iokitCheck.action = #selector(toggleIOKit)
        lutCheck.target = self
        lutCheck.action = #selector(toggleLUT)
        autostartCheck.target = self
        autostartCheck.action = #selector(toggleAutostart)
        shieldTextField.delegate = self
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let tf = obj.object as? NSTextField else { return }
        if tf === shieldTextField {
            Settings.shared.shieldText = tf.stringValue
        } else if tf === ddcBlankInputField, let value = parseUInt16(tf.stringValue) {
            Settings.shared.ddcBlankInputSource = value
        } else if tf === ddcRestoreInputField, let value = parseUInt16(tf.stringValue) {
            Settings.shared.ddcFallbackRestoreInputSource = value
        }
    }

    private func loadValues() {
        inputLockCheck.state = Settings.shared.inputLockEnabled ? .on : .off
        ddcInputSourceCheck.state = Settings.shared.useDDCInputSourceBlanking ? .on : .off
        ddcBlankInputField.stringValue = formatUInt16(Settings.shared.ddcBlankInputSource)
        ddcRestoreInputField.stringValue = formatUInt16(Settings.shared.ddcFallbackRestoreInputSource)
        ddcCheck.state = Settings.shared.useDDCBrightness ? .on : .off
        iokitCheck.state = Settings.shared.useIOKitBrightness ? .on : .off
        lutCheck.state = Settings.shared.useLUTBrightness ? .on : .off
        autostartCheck.state = Settings.shared.autoStartAtLogin ? .on : .off
        shieldTextField.stringValue = Settings.shared.shieldText
    }

    @objc private func toggleInputLock() { Settings.shared.inputLockEnabled = inputLockCheck.state == .on }
    @objc private func toggleDDCInputSource() { Settings.shared.useDDCInputSourceBlanking = ddcInputSourceCheck.state == .on }
    @objc private func toggleDDC() { Settings.shared.useDDCBrightness = ddcCheck.state == .on }
    @objc private func toggleIOKit() { Settings.shared.useIOKitBrightness = iokitCheck.state == .on }
    @objc private func toggleLUT() { Settings.shared.useLUTBrightness = lutCheck.state == .on }
    @objc private func toggleAutostart() { Settings.shared.autoStartAtLogin = autostartCheck.state == .on }

    private func parseUInt16(_ raw: String) -> UInt16? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasPrefix("0x") {
            return UInt16(value.dropFirst(2), radix: 16)
        }
        return UInt16(value)
    }

    private func formatUInt16(_ value: UInt16) -> String {
        String(format: "0x%02X", value)
    }

    @objc private func exportConfig() {
        guard let window = view.window else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "screenguardian_config.json"
        panel.beginSheetModal(for: window) { resp in
            guard resp == .OK, let url = panel.url else { return }
            ConfigIO.export(to: url)
        }
    }

    @objc private func importConfig() {
        guard let window = view.window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.beginSheetModal(for: window) { resp in
            guard resp == .OK, let url = panel.url else { return }
            if ConfigIO.importFrom(url) {
                self.loadValues()
            } else {
                let alert = NSAlert()
                alert.messageText = "导入失败"
                alert.informativeText = "配置文件格式无效，请检查 JSON 格式。"
                alert.runModal()
            }
        }
    }
}

// MARK: - Process Tab

private class ProcessTab: TabView {
    private var processList: [(name: String, display: String)] = []
    private let tableView: NSTableView
    private let scrollView: NSScrollView

    init() {
        tableView = NSTableView()
        scrollView = NSScrollView()
        super.init(title: "进程管理")

        let col1 = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        col1.title = "进程名"
        col1.width = 180
        let col2 = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("display"))
        col2.title = "显示名"
        col2.width = 180
        let col3 = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("enabled"))
        col3.title = "监控"
        col3.width = 50

        tableView.addTableColumn(col1)
        tableView.addTableColumn(col2)
        tableView.addTableColumn(col3)
        tableView.headerView = nil
        tableView.delegate = ProcessTableDelegate.shared
        tableView.dataSource = ProcessTableDelegate.shared
        tableView.rowHeight = 24
        tableView.style = .plain
        tableView.usesAlternatingRowBackgroundColors = true

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.frame = NSRect(x: 16, y: 50, width: 440, height: 230)
        view.addSubview(scrollView)

        let addBtn = NSButton(title: "+ 添加进程", target: self, action: #selector(addProcess))
        addBtn.bezelStyle = .rounded
        addBtn.frame = NSRect(x: 16, y: 14, width: 100, height: 24)
        view.addSubview(addBtn)

        let removeBtn = NSButton(title: "- 移除选中", target: self, action: #selector(removeProcess))
        removeBtn.bezelStyle = .rounded
        removeBtn.frame = NSRect(x: 126, y: 14, width: 100, height: 24)
        view.addSubview(removeBtn)

        reloadList()
        NotificationCenter.default.addObserver(forName: .init("SGSettingsChanged"), object: nil, queue: .main) { [weak self] _ in
            self?.reloadList()
            self?.tableView.reloadData()
        }
    }

    private func reloadList() {
        ProcessTableDelegate.shared.items = C.defaultProcesses.filter {
            Settings.shared.monitoredProcesses.contains($0.name)
        }
        let custom = Settings.shared.monitoredProcesses.subtracting(Set(C.defaultProcesses.map(\.name)))
        for name in custom.sorted() {
            ProcessTableDelegate.shared.items.append((name, name))
        }
    }

    @objc private func addProcess() {
        let alert = NSAlert()
        alert.messageText = "添加自定义进程"
        alert.informativeText = "输入要监控的进程名（例如：MyRemoteApp）"
        alert.addButton(withTitle: "添加")
        alert.addButton(withTitle: "取消")

        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 250, height: 24))
        alert.accessoryView = input

        guard let window = view.window else { return }
        alert.beginSheetModal(for: window) { resp in
            if resp == .alertFirstButtonReturn {
                let name = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return }
                Settings.shared.monitoredProcesses.insert(name)
                self.reloadList()
                self.tableView.reloadData()
            }
        }
    }

    @objc private func removeProcess() {
        let row = tableView.selectedRow
        guard row >= 0 && row < ProcessTableDelegate.shared.items.count else { return }
        let item = ProcessTableDelegate.shared.items[row]
        Settings.shared.monitoredProcesses.remove(item.name)
        reloadList()
        tableView.reloadData()
    }
}

private class ProcessTableDelegate: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    static let shared = ProcessTableDelegate()
    var items: [(name: String, display: String)] = []

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < items.count else { return nil }
        let item = items[row]
        let id = tableColumn?.identifier.rawValue ?? ""

        if id == "enabled" {
            let check = NSButton(checkboxWithTitle: "", target: nil, action: nil)
            check.state = .on
            check.isEnabled = false
            return check
        }

        let label = NSTextField(labelWithString: id == "name" ? item.name : item.display)
        return label
    }
}

// MARK: - Security Tab

private class SecurityTab: TabView {
    private let changePinBtn: NSButton
    private let statusLabel: NSTextField

    init() {
        changePinBtn = NSButton(title: "修改 PIN 码", target: nil, action: nil)
        changePinBtn.bezelStyle = .rounded
        statusLabel = NSTextField(labelWithString: "")

        super.init(title: "安全")

        changePinBtn.target = self
        changePinBtn.action = #selector(changePin)

        var y: CGFloat = 300
        addRow(at: &y, label: "PIN 码:", control: changePinBtn, width: 460)
        addRow(at: &y, label: "状态:", control: statusLabel, width: 460)

        updateStatusLabel()
    }

    private func updateStatusLabel() {
        let hasPin = AuthManager().hasPin()
        statusLabel.stringValue = hasPin ? "PIN 已设置" : "PIN 未设置"
    }

    @objc private func changePin() {
        guard view.window != nil else { return }
        let auth = AuthManager()
        auth.showSetPinDialog { [weak self] _ in
            self?.updateStatusLabel()
        }
    }
}

// MARK: - Config Import/Export

struct ConfigIO {
    struct Config: Codable {
        var monitoredProcesses: [String]
        var inputLockEnabled: Bool
        var useDDCInputSourceBlanking: Bool?
        var ddcBlankInputSource: UInt16?
        var ddcFallbackRestoreInputSource: UInt16?
        var useDDCBrightness: Bool?
        var useIOKitBrightness: Bool
        var useLUTBrightness: Bool?
        var shieldText: String
    }

    static func export(to url: URL) {
        let config = Config(
            monitoredProcesses: Array(Settings.shared.monitoredProcesses),
            inputLockEnabled: Settings.shared.inputLockEnabled,
            useDDCInputSourceBlanking: Settings.shared.useDDCInputSourceBlanking,
            ddcBlankInputSource: Settings.shared.ddcBlankInputSource,
            ddcFallbackRestoreInputSource: Settings.shared.ddcFallbackRestoreInputSource,
            useDDCBrightness: Settings.shared.useDDCBrightness,
            useIOKitBrightness: Settings.shared.useIOKitBrightness,
            useLUTBrightness: Settings.shared.useLUTBrightness,
            shieldText: Settings.shared.shieldText
        )
        guard let data = try? JSONEncoder().encode(config) else { return }
        try? data.write(to: url, options: .atomic)
    }

    @discardableResult
    static func importFrom(_ url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url),
              let config = try? JSONDecoder().decode(Config.self, from: data) else { return false }
        Settings.shared.monitoredProcesses = Set(config.monitoredProcesses)
        Settings.shared.inputLockEnabled = config.inputLockEnabled
        if let useDDCInputSourceBlanking = config.useDDCInputSourceBlanking {
            Settings.shared.useDDCInputSourceBlanking = useDDCInputSourceBlanking
        }
        if let ddcBlankInputSource = config.ddcBlankInputSource {
            Settings.shared.ddcBlankInputSource = ddcBlankInputSource
        }
        if let ddcFallbackRestoreInputSource = config.ddcFallbackRestoreInputSource {
            Settings.shared.ddcFallbackRestoreInputSource = ddcFallbackRestoreInputSource
        }
        if let useDDCBrightness = config.useDDCBrightness {
            Settings.shared.useDDCBrightness = useDDCBrightness
        }
        Settings.shared.useIOKitBrightness = config.useIOKitBrightness
        if let useLUTBrightness = config.useLUTBrightness {
            Settings.shared.useLUTBrightness = useLUTBrightness
        }
        Settings.shared.shieldText = config.shieldText
        NotificationCenter.default.post(name: .init("SGSettingsChanged"), object: nil)
        return true
    }
}
