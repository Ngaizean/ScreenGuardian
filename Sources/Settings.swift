import Foundation

final class Settings {
    static let shared = Settings()
    private let d = UserDefaults.standard

    private init() {
        let migrationKey = "didMigrateUUProcesses"
        if !d.bool(forKey: migrationKey), let saved = d.stringArray(forKey: "monitoredProcesses") {
            var processes = Set(saved)
            processes.formUnion(["UURemote", "UURemoteDaemon", "UURemoteServer", "UURemoteService", "UURemoteSession"])
            d.set(Array(processes), forKey: "monitoredProcesses")
        }
        d.set(true, forKey: migrationKey)
    }

    // MARK: - Monitored processes
    var monitoredProcesses: Set<String> {
        get {
            if let saved = d.stringArray(forKey: "monitoredProcesses") {
                return Set(saved)
            }
            return Set(C.defaultProcesses.map(\.name))
        }
        set { d.set(Array(newValue), forKey: "monitoredProcesses") }
    }

    func displayName(for processName: String) -> String {
        C.defaultProcesses.first(where: { $0.name == processName })?.display ?? processName
    }

    // MARK: - Preferences
    var inputLockEnabled: Bool {
        get { d.object(forKey: "inputLockEnabled") as? Bool ?? false }
        set { d.set(newValue, forKey: "inputLockEnabled") }
    }

    var useDDCInputSourceBlanking: Bool {
        get { d.object(forKey: "useDDCInputSourceBlanking") as? Bool ?? true }
        set { d.set(newValue, forKey: "useDDCInputSourceBlanking") }
    }

    var ddcBlankInputSource: UInt16 {
        get { uint16(forKey: "ddcBlankInputSource", defaultValue: 0x06) }
        set { d.set(Int(newValue), forKey: "ddcBlankInputSource") }
    }

    var ddcFallbackRestoreInputSource: UInt16 {
        get { uint16(forKey: "ddcFallbackRestoreInputSource", defaultValue: 0x05) }
        set { d.set(Int(newValue), forKey: "ddcFallbackRestoreInputSource") }
    }

    var useDDCBrightness: Bool {
        get { d.object(forKey: "useDDCBrightness") as? Bool ?? true }
        set { d.set(newValue, forKey: "useDDCBrightness") }
    }

    var useIOKitBrightness: Bool {
        get { d.bool(forKey: "useIOKitBrightness") }
        set { d.set(newValue, forKey: "useIOKitBrightness") }
    }

    var useLUTBrightness: Bool {
        get { d.bool(forKey: "useLUTBrightness") }
        set { d.set(newValue, forKey: "useLUTBrightness") }
    }

    var shieldText: String {
        get { d.string(forKey: "shieldText") ?? "" }
        set { d.set(newValue, forKey: "shieldText") }
    }

    var autoStartAtLogin: Bool {
        get { d.bool(forKey: "autoStartAtLogin") }
        set {
            d.set(newValue, forKey: "autoStartAtLogin")
            LaunchAgentManager.shared.setEnabled(newValue)
        }
    }

    // MARK: - Pause state
    var isPaused: Bool {
        get { d.bool(forKey: "isPaused") }
        set { d.set(newValue, forKey: "isPaused") }
    }

    var pauseUntil: Date? {
        get { d.object(forKey: "pauseUntil") as? Date }
        set { d.set(newValue, forKey: "pauseUntil") }
    }

    var isFirstLaunch: Bool {
        get { d.bool(forKey: "hasLaunched") == false }
        set { d.set(!newValue, forKey: "hasLaunched") }
    }

    private func uint16(forKey key: String, defaultValue: UInt16) -> UInt16 {
        guard d.object(forKey: key) != nil else { return defaultValue }
        let value = d.integer(forKey: key)
        return value >= 0 && value <= Int(UInt16.max) ? UInt16(value) : defaultValue
    }
}
