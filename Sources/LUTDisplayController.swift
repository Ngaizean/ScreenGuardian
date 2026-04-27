import CoreGraphics
import Foundation

final class LUTDisplayController {
    static let shared = LUTDisplayController()

    private let tableSize = 256
    private var activeDisplays: Set<CGDirectDisplayID> = []

    func blackOut() -> Bool {
        applyBlackOut()
    }

    func restore() {
        restoreDisplays(activeDisplays)
        activeDisplays.removeAll()
    }

    func restoreToDefault() {
        var displays = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(displays.count), &displays, &count) == .success else { return }
        restoreDisplays(Set(displays.prefix(Int(count)).filter { CGDisplayIsBuiltin($0) == 0 }))
        activeDisplays.removeAll()
    }

    private func applyBlackOut() -> Bool {
        var displays = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(displays.count), &displays, &count) == .success else { return false }

        var ok = false
        let zeros = [CGGammaValue](repeating: 0, count: tableSize)

        for display in displays.prefix(Int(count)) where CGDisplayIsBuiltin(display) == 0 {
            let rc = zeros.withUnsafeBufferPointer { red in
                zeros.withUnsafeBufferPointer { green in
                    zeros.withUnsafeBufferPointer { blue in
                        CGSetDisplayTransferByTable(display, UInt32(tableSize), red.baseAddress!, green.baseAddress!, blue.baseAddress!)
                    }
                }
            }
            if rc == .success {
                activeDisplays.insert(display)
                ok = true
            }
        }

        return ok
    }

    private func restoreDisplays(_ displays: Set<CGDirectDisplayID>) {
        CGDisplayRestoreColorSyncSettings()
        for display in displays {
            _ = CGSetDisplayTransferByFormula(display, 0, 1, 1, 0, 1, 1, 0, 1, 1)
        }
    }
}
