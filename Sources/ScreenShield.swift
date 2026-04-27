import Cocoa
import IOKit

final class ScreenShield {
    private var windows: [NSWindow] = []
    private var savedBrightness: [UInt32: Float] = [:]  // service ID -> brightness
    private var usedLUT = false
    private var usedDDC = false
    private var usedDDCInputSource = false
    private var usedIOKit = false
    private(set) var isActive = false

    private static let recoveryURL: URL = {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("ScreenGuardian", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("brightness_recovery.json")
    }()

    func activate() {
        guard !isActive else { return }
        isActive = true

        if Settings.shared.useDDCInputSourceBlanking && DDCDisplayController.shared.blankByInputSource() {
            usedLUT = false
            usedDDC = false
            usedDDCInputSource = true
            usedIOKit = false
        } else if Settings.shared.useDDCBrightness && DDCDisplayController.shared.blackOut() {
            usedLUT = false
            usedDDC = true
            usedDDCInputSource = false
            usedIOKit = false
        } else if Settings.shared.useIOKitBrightness && tryIOKitZero() {
            usedLUT = false
            usedDDC = false
            usedDDCInputSource = false
            usedIOKit = true
            persistRecovery()
        } else if Settings.shared.useLUTBrightness && LUTDisplayController.shared.blackOut() {
            usedLUT = true
            usedDDC = false
            usedDDCInputSource = false
            usedIOKit = false
        } else {
            usedLUT = false
            usedDDC = false
            usedDDCInputSource = false
            usedIOKit = false
            savedBrightness.removeAll()
            createWindows()
        }

        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    func deactivate() {
        guard isActive else { return }
        isActive = false
        NotificationCenter.default.removeObserver(self)

        if usedLUT { LUTDisplayController.shared.restore() }
        if usedDDCInputSource { DDCDisplayController.shared.restoreInputSource() }
        if usedDDC { DDCDisplayController.shared.restore() }
        if usedIOKit { restoreBrightness() }
        usedLUT = false
        usedDDC = false
        usedDDCInputSource = false
        removeWindows()
        clearRecovery()
    }

    static func recoverFromCrash() {
        LUTDisplayController.shared.restoreToDefault()
        DDCDisplayController.shared.restoreInputSourceToDefault()

        guard let data = try? Data(contentsOf: recoveryURL),
              let dict = try? JSONDecoder().decode([String: Float].self, from: data),
              !dict.isEmpty else { return }

        DDCDisplayController.shared.restoreToVisibleBrightness()

        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault,
            IOServiceMatching("IODisplayConnect"), &iterator) == kIOReturnSuccess else { return }

        var service = IOIteratorNext(iterator)
        while service != 0 {
            let key = String(service)
            if let target = dict[key] {
                _ = _IODisplaySetFloatParameter(service, 0, "brightness", target)
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
        IOObjectRelease(iterator)

        try? FileManager.default.removeItem(at: recoveryURL)
    }

    // MARK: - Display hot-plug

    @objc private func screensChanged() {
        guard isActive else { return }
        removeWindows()
        if usedLUT {
            _ = LUTDisplayController.shared.blackOut()
        } else if usedDDCInputSource {
            _ = DDCDisplayController.shared.blankByInputSource()
        } else if usedDDC {
            _ = DDCDisplayController.shared.blackOut()
        } else if usedIOKit {
            tryIOKitZero()
            persistRecovery()
        } else {
            createWindows()
        }
    }

    // MARK: - Black windows

    private func createWindows() {
        for screen in NSScreen.screens {
            let w = NSWindow(contentRect: screen.frame,
                styleMask: .borderless, backing: .buffered, defer: false, screen: screen)
            w.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
            w.backgroundColor = .black
            w.isOpaque = true
            w.ignoresMouseEvents = false
            w.hasShadow = false
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

            if !Settings.shared.shieldText.isEmpty {
                let label = NSTextField(labelWithString: Settings.shared.shieldText)
                label.textColor = NSColor.white.withAlphaComponent(0.15)
                label.font = NSFont.systemFont(ofSize: 28, weight: .ultraLight)
                label.alignment = .center
                label.sizeToFit()
                label.frame.origin = NSPoint(
                    x: screen.frame.width / 2 - label.frame.width / 2,
                    y: screen.frame.height / 2 - label.frame.height / 2)
                w.contentView?.addSubview(label)
            }

            w.orderFrontRegardless()
            windows.append(w)
        }
    }

    private func removeWindows() {
        for w in windows { w.close() }
        windows.removeAll()
    }

    // MARK: - IOKit brightness

    @discardableResult
    private func tryIOKitZero() -> Bool {
        var ok = false
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault,
            IOServiceMatching("IODisplayConnect"), &iterator) == kIOReturnSuccess else { return false }

        var service = IOIteratorNext(iterator)
        while service != 0 {
            var brightness: Float = 1.0
            if _IODisplayGetFloatParameter(service, 0, "brightness", &brightness) == kIOReturnSuccess {
                // Only save if we haven't already saved this display's original brightness
                if savedBrightness[service] == nil {
                    savedBrightness[service] = brightness
                }
                if _IODisplaySetFloatParameter(service, 0, "brightness", 0) == kIOReturnSuccess {
                    ok = true
                }
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
        IOObjectRelease(iterator)
        return ok
    }

    private func restoreBrightness() {
        guard !savedBrightness.isEmpty else { return }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault,
            IOServiceMatching("IODisplayConnect"), &iterator) == kIOReturnSuccess else { return }

        var service = IOIteratorNext(iterator)
        while service != 0 {
            if let target = savedBrightness[service] {
                _ = _IODisplaySetFloatParameter(service, 0, "brightness", target)
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
        IOObjectRelease(iterator)
        savedBrightness.removeAll()
    }

    // MARK: - Recovery persistence

    private func persistRecovery() {
        let dict = savedBrightness.mapKeys { String($0) }
        guard let data = try? JSONEncoder().encode(dict) else { return }
        try? data.write(to: Self.recoveryURL, options: .atomicWrite)
    }

    private func clearRecovery() {
        try? FileManager.default.removeItem(at: Self.recoveryURL)
    }
}

private extension Dictionary {
    func mapKeys<T: Hashable>(_ transform: (Key) -> T) -> [T: Value] {
        var result = [T: Value]()
        result.reserveCapacity(count)
        for (k, v) in self {
            result[transform(k)] = v
        }
        return result
    }
}
