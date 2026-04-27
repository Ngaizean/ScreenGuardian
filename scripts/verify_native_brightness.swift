import CoreGraphics
import Darwin
import Foundation

private typealias DisplayServicesGetBrightnessFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
private typealias DisplayServicesSetBrightnessFn = @convention(c) (CGDirectDisplayID, Float) -> Int32

private struct NativeBrightnessAPI {
    let getBrightness: DisplayServicesGetBrightnessFn
    let setBrightness: DisplayServicesSetBrightnessFn
}

private enum Target: CustomStringConvertible {
    case all
    case builtin
    case external
    case display(CGDirectDisplayID)

    var description: String {
        switch self {
        case .all: return "all"
        case .builtin: return "builtin"
        case .external: return "external"
        case let .display(id): return "display \(id)"
        }
    }
}

private func fail(_ message: String) -> Never {
    print(message)
    exit(2)
}

private func loadDisplayServices() -> NativeBrightnessAPI {
    let path = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
    guard let handle = dlopen(path, RTLD_LAZY) else {
        let error = dlerror().map { String(cString: $0) } ?? "unknown error"
        fail("无法加载 DisplayServices: \(error)")
    }

    guard let getSymbol = dlsym(handle, "DisplayServicesGetBrightness") else {
        fail("无法找到 DisplayServicesGetBrightness")
    }
    guard let setSymbol = dlsym(handle, "DisplayServicesSetBrightness") else {
        fail("无法找到 DisplayServicesSetBrightness")
    }

    return NativeBrightnessAPI(
        getBrightness: unsafeBitCast(getSymbol, to: DisplayServicesGetBrightnessFn.self),
        setBrightness: unsafeBitCast(setSymbol, to: DisplayServicesSetBrightnessFn.self)
    )
}

private func onlineDisplays() -> [CGDirectDisplayID] {
    let maxDisplays = 16
    var displays = [CGDirectDisplayID](repeating: 0, count: maxDisplays)
    var count: UInt32 = 0
    guard CGGetOnlineDisplayList(UInt32(maxDisplays), &displays, &count) == .success else {
        fail("无法获取显示器列表")
    }
    return Array(displays.prefix(Int(count)))
}

private func readBrightness(_ api: NativeBrightnessAPI, display: CGDirectDisplayID) -> (rc: Int32, value: Float?) {
    var value: Float = -1
    let rc = api.getBrightness(display, &value)
    return rc == 0 ? (rc, value) : (rc, nil)
}

private func displayLine(_ api: NativeBrightnessAPI, display: CGDirectDisplayID) -> String {
    let bounds = CGDisplayBounds(display)
    let builtin = CGDisplayIsBuiltin(display) != 0
    let vendor = CGDisplayVendorNumber(display)
    let model = CGDisplayModelNumber(display)
    let brightness = readBrightness(api, display: display)
    let brightnessText = brightness.value.map { String(format: "%.4f", $0) } ?? "不可读(rc=\(brightness.rc))"
    return "ID=\(display), Vendor=\(vendor), Model=\(model), \(Int(bounds.width))x\(Int(bounds.height)), \(builtin ? "内建" : "外接"), brightness=\(brightnessText)"
}

private func parseTarget(_ value: String?) -> Target {
    guard let value else { return .all }
    switch value.lowercased() {
    case "all": return .all
    case "builtin", "built-in", "internal": return .builtin
    case "external": return .external
    default:
        guard let id = CGDirectDisplayID(value) else {
            fail("目标必须是 all、builtin、external 或显示器 ID")
        }
        return .display(id)
    }
}

private func matches(display: CGDirectDisplayID, target: Target) -> Bool {
    let builtin = CGDisplayIsBuiltin(display) != 0
    switch target {
    case .all: return true
    case .builtin: return builtin
    case .external: return !builtin
    case let .display(id): return display == id
    }
}

private func usage() -> Never {
    print("用法: swift scripts/verify_native_brightness.swift list")
    print("用法: swift scripts/verify_native_brightness.swift set <0.0-1.0> [all|builtin|external|displayID]")
    print("示例: swift scripts/verify_native_brightness.swift set 0 builtin")
    print("恢复: swift scripts/verify_native_brightness.swift set 1 all")
    exit(2)
}

private let api = loadDisplayServices()
private let displays = onlineDisplays()
private let mode = CommandLine.arguments.dropFirst().first ?? "list"

switch mode {
case "list":
    print("=== DisplayServices 原生亮度检测 ===")
    for display in displays {
        print(displayLine(api, display: display))
    }
case "set":
    guard CommandLine.arguments.count >= 3, let value = Float(CommandLine.arguments[2]), value >= 0, value <= 1 else {
        usage()
    }
    let target = parseTarget(CommandLine.arguments.count >= 4 ? CommandLine.arguments[3] : nil)
    let targetDisplays = displays.filter { matches(display: $0, target: target) }
    guard !targetDisplays.isEmpty else {
        fail("没有匹配目标显示器: \(target)")
    }

    print("=== DisplayServices 设置亮度 ===")
    print(String(format: "目标: %@, 亮度: %.4f", target.description, value))
    for display in targetDisplays {
        let before = readBrightness(api, display: display)
        let rc = api.setBrightness(display, value)
        usleep(100_000)
        let after = readBrightness(api, display: display)
        let beforeText = before.value.map { String(format: "%.4f", $0) } ?? "不可读(rc=\(before.rc))"
        let afterText = after.value.map { String(format: "%.4f", $0) } ?? "不可读(rc=\(after.rc))"
        print("display \(display): setRC=\(rc), before=\(beforeText), after=\(afterText)")
    }
    print("如屏幕过暗，请运行: swift scripts/verify_native_brightness.swift set 1 all")
default:
    usage()
}
