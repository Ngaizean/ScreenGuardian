import AppKit
import CoreGraphics
import Foundation

let mode = CommandLine.arguments.dropFirst().first ?? "restore"
let maxDisplays = 16
var displays = [CGDirectDisplayID](repeating: 0, count: maxDisplays)
var count: UInt32 = 0

func fail(_ message: String) -> Never {
    print(message)
    exit(2)
}

func applyBlack() {
    let zeros = [CGGammaValue](repeating: 0, count: 256)
    for display in displays.prefix(Int(count)) where CGDisplayIsBuiltin(display) == 0 {
        let rc = zeros.withUnsafeBufferPointer { red in
            zeros.withUnsafeBufferPointer { green in
                zeros.withUnsafeBufferPointer { blue in
                    CGSetDisplayTransferByTable(display, 256, red.baseAddress!, green.baseAddress!, blue.baseAddress!)
                }
            }
        }
        print("display \(display): rc=\(rc.rawValue)")
    }
}

func readTransferTable(_ display: CGDirectDisplayID) -> [CGGammaValue]? {
    var red = [CGGammaValue](repeating: -1, count: 256)
    var green = [CGGammaValue](repeating: -1, count: 256)
    var blue = [CGGammaValue](repeating: -1, count: 256)
    var sampleCount: UInt32 = 0
    let rc = red.withUnsafeMutableBufferPointer { r in
        green.withUnsafeMutableBufferPointer { g in
            blue.withUnsafeMutableBufferPointer { b in
                CGGetDisplayTransferByTable(display, 256, r.baseAddress!, g.baseAddress!, b.baseAddress!, &sampleCount)
            }
        }
    }
    guard rc == .success, sampleCount > 0 else { return nil }
    return Array(red.prefix(Int(sampleCount)))
}

func isBlack(_ display: CGDirectDisplayID) -> Bool {
    guard let table = readTransferTable(display) else { return false }
    return table.allSatisfy { abs($0) < 0.0001 }
}

func watch(seconds: Int) {
    applyBlack()
    observe(seconds: seconds, rewriteOnRestore: false)
}

func pulse(seconds: Int) {
    applyBlack()
    observe(seconds: seconds, rewriteOnRestore: true)
}

func observe(seconds: Int, rewriteOnRestore: Bool) {
    let externalDisplays = Array(displays.prefix(Int(count)).filter { CGDisplayIsBuiltin($0) == 0 })
    let start = Date()
    var didRewrite = false
    for tick in 0...seconds {
        let blackStates = externalDisplays.map { isBlack($0) }
        let states = zip(externalDisplays, blackStates).map { display, black in
            "display \(display)=\(black ? "black" : "restored")"
        }.joined(separator: ", ")
        print(String(format: "t=%5.1fs %@", Date().timeIntervalSince(start), states))
        fflush(stdout)
        if rewriteOnRestore, !didRewrite, blackStates.contains(false) {
            print("检测到恢复，执行一次延迟重写")
            applyBlack()
            didRewrite = true
        }
        if tick < seconds {
            Thread.sleep(forTimeInterval: 1)
        }
    }
}

final class GammaEnforcerApp: NSObject, NSApplicationDelegate {
    private let seconds: Int
    private var window: NSWindow?
    private var start = Date()
    private var tick = 0
    private var alphaToggle = false

    init(seconds: Int) {
        self.seconds = seconds
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        createWindow()
        applyBlack()
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { timer in
            self.report()
            self.enforceActivity()
            self.tick += 1
            if self.tick > self.seconds {
                timer.invalidate()
                CGDisplayRestoreColorSyncSettings()
                NSApp.terminate(nil)
            }
        }
    }

    private func createWindow() {
        let screen = NSScreen.screens.first ?? NSScreen.main
        let origin = screen?.frame.origin ?? .zero
        let window = NSWindow(contentRect: NSRect(x: origin.x, y: origin.y, width: 1, height: 1), styleMask: .borderless, backing: .buffered, defer: false)
        window.title = "ScreenGuardian Gamma Enforcer"
        window.backgroundColor = .black
        window.alphaValue = 0.01
        window.ignoresMouseEvents = true
        window.level = .screenSaver
        window.collectionBehavior = [.stationary, .canJoinAllSpaces]
        window.orderFrontRegardless()
        self.window = window
    }

    private func enforceActivity() {
        alphaToggle.toggle()
        window?.alphaValue = alphaToggle ? 0.02 : 0.01
        window?.orderFrontRegardless()
        applyBlack()
    }

    private func report() {
        let externalDisplays = Array(displays.prefix(Int(count)).filter { CGDisplayIsBuiltin($0) == 0 })
        let states = externalDisplays.map { display in
            "display \(display)=\(isBlack(display) ? "black" : "restored")"
        }.joined(separator: ", ")
        print(String(format: "t=%5.1fs %@", Date().timeIntervalSince(start), states))
        fflush(stdout)
    }
}

func enforce(seconds: Int) -> Never {
    let app = NSApplication.shared
    let delegate = GammaEnforcerApp(seconds: seconds)
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
    exit(0)
}

guard CGGetOnlineDisplayList(UInt32(maxDisplays), &displays, &count) == .success else {
    fail("无法获取显示器列表")
}

switch mode {
case "black":
    print("设置外接显示器 LUT 为全黑；若出现频闪，说明系统或其他亮度软件正在恢复色表")
    applyBlack()
case "watch":
    let seconds = CommandLine.arguments.count > 2 ? (Int(CommandLine.arguments[2]) ?? 30) : 30
    print("设置外接显示器 LUT 为全黑，并监测 \(seconds) 秒内是否被恢复")
    watch(seconds: seconds)
case "pulse":
    let seconds = CommandLine.arguments.count > 2 ? (Int(CommandLine.arguments[2]) ?? 30) : 30
    print("设置外接显示器 LUT 为全黑；若被恢复，只执行一次延迟重写，然后继续监测")
    pulse(seconds: seconds)
case "enforce":
    let seconds = CommandLine.arguments.count > 2 ? (Int(CommandLine.arguments[2]) ?? 30) : 30
    print("设置外接显示器 LUT 为全黑，并使用透明活动窗口尝试保持 Gamma 生效")
    enforce(seconds: seconds)
case "restore":
    print("恢复外接显示器 LUT...")
    CGDisplayRestoreColorSyncSettings()
    for display in displays.prefix(Int(count)) where CGDisplayIsBuiltin(display) == 0 {
        let rc = CGSetDisplayTransferByFormula(display, 0, 1, 1, 0, 1, 1, 0, 1, 1)
        print("display \(display): rc=\(rc.rawValue)")
    }
default:
    fail("用法: verify_lut.swift black|watch [秒数]|pulse [秒数]|enforce [秒数]|restore")
}
