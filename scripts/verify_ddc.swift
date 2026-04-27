import CoreGraphics
import Foundation
import IOKit
import IOKit.i2c

private let brightnessVCP: UInt8 = 0x10
private let contrastVCP: UInt8 = 0x12
private let powerModeVCP: UInt8 = 0xD6
private let ddcciWriteAddress: UInt32 = 0x6E

private let colorGainVCPs: [UInt8] = [0x16, 0x18, 0x1A]
private let blackLevelVCPs: [UInt8] = [0x6C, 0x6E, 0x70]

@_silgen_name("CGDisplayIOServicePort")
private func legacyCGDisplayIOServicePort(_ display: CGDirectDisplayID) -> io_service_t

@_silgen_name("CGSServiceForDisplayNumber")
private func CGSServiceForDisplayNumber(_ display: CGDirectDisplayID, _ service: UnsafeMutablePointer<io_service_t>) -> Int32

typealias IOAVService = CFTypeRef

@_silgen_name("IOAVServiceCreateWithService")
private func IOAVServiceCreateWithService(_ allocator: CFAllocator?, _ service: io_service_t) -> Unmanaged<IOAVService>?

@_silgen_name("IOAVServiceWriteI2C")
private func IOAVServiceWriteI2C(_ service: IOAVService, _ chipAddress: UInt32, _ offset: UInt32, _ outputBuffer: UnsafeMutablePointer<UInt8>, _ outputBufferSize: UInt32) -> kern_return_t

private func hex(_ bytes: [UInt8]) -> String {
    bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
}

private func makeSetVCPPacket(code: UInt8, value: UInt16) -> [UInt8] {
    let hi = UInt8(value >> 8)
    let lo = UInt8(value & 0x00ff)
    var packet: [UInt8] = [0x51, 0x84, 0x03, code, hi, lo]
    let checksum = packet.reduce(UInt8(ddcciWriteAddress), ^)
    packet.append(checksum)
    return packet
}

private func matchingFramebuffer(for displayID: CGDirectDisplayID) -> io_service_t {
    let legacy = legacyCGDisplayIOServicePort(displayID)
    if legacy != 0 {
        return legacy
    }

    var service: io_service_t = 0
    if CGSServiceForDisplayNumber(displayID, &service) == 0, service != 0 {
        return service
    }

    var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOFramebuffer"), &iterator) == kIOReturnSuccess else {
        return 0
    }
    defer { IOObjectRelease(iterator) }

    var fallback: io_service_t = 0
    var framebuffer = IOIteratorNext(iterator)
    while framebuffer != 0 {
        var busCount: IOItemCount = 0
        if IOFBGetI2CInterfaceCount(framebuffer, &busCount) == kIOReturnSuccess, busCount > 0 {
            fallback = framebuffer
            break
        }
        IOObjectRelease(framebuffer)
        framebuffer = IOIteratorNext(iterator)
    }

    return fallback
}

private func ioRegistryName(_ entry: io_registry_entry_t) -> String? {
    let name = UnsafeMutablePointer<CChar>.allocate(capacity: MemoryLayout<io_name_t>.size)
    defer { name.deallocate() }
    guard IORegistryEntryGetName(entry, name) == KERN_SUCCESS else {
        return nil
    }
    return String(cString: name)
}

private func externalAVServices() -> [IOAVService] {
    let root = IORegistryGetRootEntry(kIOMainPortDefault)
    guard root != 0 else { return [] }
    defer { IOObjectRelease(root) }

    var iterator: io_iterator_t = 0
    guard IORegistryEntryCreateIterator(root, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &iterator) == KERN_SUCCESS else {
        return []
    }
    defer { IOObjectRelease(iterator) }

    var services: [IOAVService] = []
    var entry = IOIteratorNext(iterator)
    while entry != 0 {
        if ioRegistryName(entry) == "DCPAVServiceProxy" {
            let location = IORegistryEntryCreateCFProperty(entry, "Location" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String
            if location == "External", let avService = IOAVServiceCreateWithService(kCFAllocatorDefault, entry)?.takeRetainedValue() {
                services.append(avService)
            }
        }
        IOObjectRelease(entry)
        entry = IOIteratorNext(iterator)
    }
    return services
}

private func makeArmDDCPacket(command: UInt8, value: UInt16) -> [UInt8] {
    let send: [UInt8] = [command, UInt8(value >> 8), UInt8(value & 0x00ff)]
    var packet: [UInt8] = [UInt8(0x80 | (send.count + 1)), UInt8(send.count)] + send + [0]
    packet[packet.count - 1] = packet.dropLast().reduce(UInt8((0x37 << 1) ^ 0x51), ^)
    return packet
}

private func sendViaAVService(vcpCode: UInt8, value: UInt16) -> Bool {
    let services = externalAVServices()
    guard !services.isEmpty else {
        print("  未发现外接 DCPAVServiceProxy")
        return false
    }

    let packet = makeArmDDCPacket(command: vcpCode, value: value)
    print("  Apple Silicon DDC 包: \(hex(packet))")

    var ok = false
    for (index, service) in services.enumerated() {
        var mutablePacket = packet
        let rc = IOAVServiceWriteI2C(service, 0x37, 0x51, &mutablePacket, UInt32(mutablePacket.count))
        print("  AV service \(index): rc=\(rc)")
        if rc == kIOReturnSuccess {
            ok = true
        }
        usleep(10000)
    }
    return ok
}

private func send(packet: [UInt8], over framebuffer: io_service_t, bus: UInt32) -> kern_return_t {
    var interface: io_service_t = 0
    let copyRC = IOFBCopyI2CInterfaceForBus(framebuffer, bus, &interface)
    guard copyRC == kIOReturnSuccess, interface != 0 else {
        return copyRC
    }
    defer { IOObjectRelease(interface) }

    var connect: IOI2CConnectRef?
    let openRC = IOI2CInterfaceOpen(interface, 0, &connect)
    guard openRC == kIOReturnSuccess, let connect else {
        return openRC
    }
    defer { _ = IOI2CInterfaceClose(connect, 0) }

    var mutablePacket = packet
    var request = IOI2CRequest()
    request.sendTransactionType = UInt32(kIOI2CSimpleTransactionType)
    request.replyTransactionType = UInt32(kIOI2CNoTransactionType)
    request.sendAddress = ddcciWriteAddress
    request.replyAddress = 0
    request.sendSubAddress = 0
    request.replySubAddress = 0
    request.minReplyDelay = 0
    request.commFlags = 0
    request.sendBytes = UInt32(mutablePacket.count)
    request.replyBytes = 0
    request.sendBuffer = vm_address_t(UInt(bitPattern: mutablePacket.withUnsafeMutableBufferPointer { $0.baseAddress! }))
    request.replyBuffer = 0
    request.completion = nil

    let startRC = IOI2CSendRequest(connect, 0, &request)
    guard startRC == kIOReturnSuccess else {
        return startRC
    }
    return request.result
}

@discardableResult
func sendDDCCommand(displayID: CGDirectDisplayID, vcpCode: UInt8, value: UInt16) -> Bool {
    let framebuffer = matchingFramebuffer(for: displayID)
    guard framebuffer != 0 else {
        print("  无法获取 IOFramebuffer，尝试 Apple Silicon IOAVService 路线")
        return sendViaAVService(vcpCode: vcpCode, value: value)
    }

    var busCount: IOItemCount = 0
    let countRC = IOFBGetI2CInterfaceCount(framebuffer, &busCount)
    guard countRC == kIOReturnSuccess, busCount > 0 else {
        print("  没有可用 I2C bus，rc=\(countRC)")
        return false
    }

    let packet = makeSetVCPPacket(code: vcpCode, value: value)
    print("  发送 DDC 包: \(hex(packet))")

    for bus in 0..<UInt32(busCount) {
        let rc = send(packet: packet, over: framebuffer, bus: bus)
        print("  bus \(bus): rc=\(rc)")
        if rc == kIOReturnSuccess {
            return true
        }
    }

    return false
}

enum Mode {
    case brightness(brightness: UInt16, contrast: UInt16)
    case power(UInt16)
    case color(value: UInt16)
    case vcp(code: UInt8, value: UInt16)
}

let mode: Mode
if CommandLine.arguments.count > 2, CommandLine.arguments[1] == "power", let value = UInt16(CommandLine.arguments[2]) {
    mode = .power(value)
} else if CommandLine.arguments.count > 2, CommandLine.arguments[1] == "color", let value = UInt16(CommandLine.arguments[2]) {
    mode = .color(value: value)
} else if CommandLine.arguments.count > 3,
          CommandLine.arguments[1] == "vcp",
          let code = UInt8(CommandLine.arguments[2].replacingOccurrences(of: "0x", with: ""), radix: 16),
          let value = UInt16(CommandLine.arguments[3]) {
    mode = .vcp(code: code, value: value)
} else if CommandLine.arguments.count > 1,
          let targetBrightness = UInt16(CommandLine.arguments[1]),
          targetBrightness <= 100 {
    let targetContrast = CommandLine.arguments.count > 2 ? (UInt16(CommandLine.arguments[2]) ?? 70) : 70
    guard targetContrast <= 100 else {
        print("对比度必须在 0-100。")
        exit(2)
    }
    mode = .brightness(brightness: targetBrightness, contrast: targetContrast)
} else {
    print("用法: swift scripts/verify_ddc.swift <亮度 0-100> [对比度 0-100]")
    print("用法: swift scripts/verify_ddc.swift power <模式值>")
    print("用法: swift scripts/verify_ddc.swift color <RGB增益值 0-100>")
    print("用法: swift scripts/verify_ddc.swift vcp <hex code> <value>")
    print("常用电源模式: 1=开机, 4=关机/软关屏, 5=关机/深度省电。")
    print("安全建议: 先运行 100 70 确认通道；电源黑屏测试后用 power 1 或 100 70 恢复。")
    exit(2)
}

print("=== DDC/CI 外接显示器测试 ===\n")
switch mode {
case let .brightness(targetBrightness, targetContrast):
    print("目标亮度: \(targetBrightness)，目标对比度: \(targetContrast)\n")
case let .power(value):
    print("目标电源模式 VCP 0xD6: \(value)\n")
case let .color(value):
    print("目标 RGB gain: \(value)，同时设置亮度/对比度和 RGB gain，不发送电源断开\n")
case let .vcp(code, value):
    print(String(format: "目标自定义 VCP 0x%02X: %u\n", code, value))
}

let maxDisplays: UInt32 = 16
let onlineDisplays = UnsafeMutablePointer<CGDirectDisplayID>.allocate(capacity: Int(maxDisplays))
var displayCount: UInt32 = 0
CGGetOnlineDisplayList(maxDisplays, onlineDisplays, &displayCount)
defer { onlineDisplays.deallocate() }

print("检测到 \(displayCount) 个在线显示器:\n")

for i in 0..<Int(displayCount) {
    let id = onlineDisplays[i]
    let bounds = CGDisplayBounds(id)
    let vendor = CGDisplayVendorNumber(id)
    let model = CGDisplayModelNumber(id)
    let builtin = CGDisplayIsBuiltin(id) != 0

    print("显示器 \(i + 1): ID=\(id), Vendor=\(vendor), Model=\(model), \(Int(bounds.size.width))x\(Int(bounds.size.height))\(builtin ? " [内建]" : " [外接]")")
    if builtin {
        print("  跳过内建显示器")
        print()
        continue
    }

    switch mode {
    case let .brightness(targetBrightness, targetContrast):
        print("  尝试 DDC/CI 设置对比度为 \(targetContrast)...")
        let contrastOK = sendDDCCommand(displayID: id, vcpCode: contrastVCP, value: targetContrast)
        usleep(10000)
        print("  尝试 DDC/CI 设置亮度为 \(targetBrightness)...")
        let brightnessOK = sendDDCCommand(displayID: id, vcpCode: brightnessVCP, value: targetBrightness)
        print("  结果: \(contrastOK || brightnessOK ? "成功" : "失败")")
    case let .power(value):
        print("  尝试 DDC/CI 设置电源模式为 \(value)...")
        let powerOK = sendDDCCommand(displayID: id, vcpCode: powerModeVCP, value: value)
        print("  结果: \(powerOK ? "成功" : "失败")")
    case let .color(value):
        var ok = false
        print("  尝试设置对比度为 \(value)...")
        ok = sendDDCCommand(displayID: id, vcpCode: contrastVCP, value: value) || ok
        usleep(10000)
        print("  尝试设置亮度为 \(value)...")
        ok = sendDDCCommand(displayID: id, vcpCode: brightnessVCP, value: value) || ok
        for code in colorGainVCPs {
            usleep(10000)
            print(String(format: "  尝试设置 RGB gain VCP 0x%02X 为 %u...", code, value))
            ok = sendDDCCommand(displayID: id, vcpCode: code, value: value) || ok
        }
        for code in blackLevelVCPs {
            usleep(10000)
            print(String(format: "  尝试设置 black level VCP 0x%02X 为 %u...", code, value))
            ok = sendDDCCommand(displayID: id, vcpCode: code, value: value) || ok
        }
        print("  结果: \(ok ? "成功" : "失败")")
    case let .vcp(code, value):
        print(String(format: "  尝试设置 VCP 0x%02X 为 %u...", code, value))
        let ok = sendDDCCommand(displayID: id, vcpCode: code, value: value)
        print("  结果: \(ok ? "成功" : "失败")")
    }
    print()
}

print("完成。若物理屏幕深黑而 UU 远程端画面保持正常，DDC/CI 路线可作为主策略。")
print("恢复亮度/对比度: swift scripts/verify_ddc.swift 100 70")
print("恢复电源模式: swift scripts/verify_ddc.swift power 1")
