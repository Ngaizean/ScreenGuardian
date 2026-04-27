import CoreGraphics
import Foundation
import IOKit
import IOKit.i2c

private let inputSourceVCP: UInt8 = 0x60
private let ddcciWriteAddress: UInt32 = 0x6E
private let ddcciReadAddress: UInt32 = 0x6F
private let avChipAddress: UInt32 = 0x37
private let avDataAddress: UInt32 = 0x51

@_silgen_name("CGDisplayIOServicePort")
private func legacyCGDisplayIOServicePort(_ display: CGDirectDisplayID) -> io_service_t

@_silgen_name("CGSServiceForDisplayNumber")
private func CGSServiceForDisplayNumber(_ display: CGDirectDisplayID, _ service: UnsafeMutablePointer<io_service_t>) -> Int32

typealias IOAVService = CFTypeRef

@_silgen_name("IOAVServiceCreateWithService")
private func IOAVServiceCreateWithService(_ allocator: CFAllocator?, _ service: io_service_t) -> Unmanaged<IOAVService>?

@_silgen_name("IOAVServiceWriteI2C")
private func IOAVServiceWriteI2C(_ service: IOAVService, _ chipAddress: UInt32, _ offset: UInt32, _ outputBuffer: UnsafeMutablePointer<UInt8>, _ outputBufferSize: UInt32) -> kern_return_t

@_silgen_name("IOAVServiceReadI2C")
private func IOAVServiceReadI2C(_ service: IOAVService, _ chipAddress: UInt32, _ offset: UInt32, _ inputBuffer: UnsafeMutablePointer<UInt8>, _ inputBufferSize: UInt32) -> kern_return_t

private struct VCPValue {
    let current: UInt16
    let maximum: UInt16
}

private enum DDCEndpoint {
    case framebuffer(displayID: CGDirectDisplayID, bus: UInt32, framebuffer: io_service_t)
    case avService(index: Int, service: IOAVService)

    var label: String {
        switch self {
        case let .framebuffer(displayID, bus, _):
            return "display \(displayID) bus \(bus)"
        case let .avService(index, _):
            return "Apple Silicon AV service \(index + 1)"
        }
    }

    func readInputSource() -> VCPValue? {
        switch self {
        case let .framebuffer(_, bus, framebuffer):
            return readVCPViaFramebuffer(framebuffer: framebuffer, bus: bus, code: inputSourceVCP)
        case let .avService(_, service):
            return readVCPViaAVService(service: service, code: inputSourceVCP)
        }
    }

    func writeInputSource(_ value: UInt16) -> Bool {
        switch self {
        case let .framebuffer(_, bus, framebuffer):
            return writeVCPViaFramebuffer(framebuffer: framebuffer, bus: bus, code: inputSourceVCP, value: value)
        case let .avService(_, service):
            return writeVCPViaAVService(service: service, code: inputSourceVCP, value: value)
        }
    }
}

private func fail(_ message: String) -> Never {
    print(message)
    exit(2)
}

private func checksum(seed: UInt8, bytes: [UInt8]) -> UInt8 {
    bytes.reduce(seed, ^)
}

private func describeInput(_ value: UInt16) -> String {
    switch value {
    case 0x01: return "VGA-1"
    case 0x03: return "DVI-1"
    case 0x04: return "DVI-2"
    case 0x0f: return "DisplayPort-1"
    case 0x10: return "DisplayPort-2"
    case 0x11: return "HDMI-1"
    case 0x12: return "HDMI-2"
    case 0x1b: return "USB-C/DisplayPort Alt"
    default: return "未知/厂商自定义"
    }
}

private func makeSetVCPPacket(code: UInt8, value: UInt16) -> [UInt8] {
    let hi = UInt8(value >> 8)
    let lo = UInt8(value & 0x00ff)
    var packet: [UInt8] = [0x51, 0x84, 0x03, code, hi, lo]
    packet.append(checksum(seed: UInt8(ddcciWriteAddress), bytes: packet))
    return packet
}

private func makeGetVCPPacket(code: UInt8) -> [UInt8] {
    var packet: [UInt8] = [0x51, 0x82, 0x01, code]
    packet.append(checksum(seed: UInt8(ddcciWriteAddress), bytes: packet))
    return packet
}

private func makeArmSetVCPPacket(code: UInt8, value: UInt16) -> [UInt8] {
    let send: [UInt8] = [code, UInt8(value >> 8), UInt8(value & 0x00ff)]
    var packet: [UInt8] = [UInt8(0x80 | (send.count + 1)), 0x03] + send + [0]
    packet[packet.count - 1] = checksum(seed: UInt8(((avChipAddress << 1) ^ avDataAddress) & 0xff), bytes: Array(packet.dropLast()))
    return packet
}

private func makeArmGetVCPPacket(code: UInt8) -> [UInt8] {
    let send: [UInt8] = [code]
    var packet: [UInt8] = [UInt8(0x80 | (send.count + 1)), 0x01] + send + [0]
    packet[packet.count - 1] = checksum(seed: UInt8(((avChipAddress << 1) ^ avDataAddress) & 0xff), bytes: Array(packet.dropLast()))
    return packet
}

private func parseVCPReply(_ bytes: [UInt8], code: UInt8) -> VCPValue? {
    guard bytes.count >= 9 else { return nil }
    for offset in 0...(bytes.count - 9) {
        let lengthByte = bytes[offset]
        guard lengthByte & 0x80 != 0 else { continue }
        guard bytes[offset + 1] == 0x02 else { continue }
        guard bytes[offset + 2] == 0x00 else { continue }
        guard bytes[offset + 3] == code else { continue }
        let maximum = (UInt16(bytes[offset + 5]) << 8) | UInt16(bytes[offset + 6])
        let current = (UInt16(bytes[offset + 7]) << 8) | UInt16(bytes[offset + 8])
        return VCPValue(current: current, maximum: maximum)
    }
    return nil
}

private func directFramebuffer(for displayID: CGDirectDisplayID) -> io_service_t {
    let legacy = legacyCGDisplayIOServicePort(displayID)
    if legacy != 0 {
        return legacy
    }

    var service: io_service_t = 0
    if CGSServiceForDisplayNumber(displayID, &service) == 0, service != 0 {
        return service
    }
    return 0
}

private func fallbackFramebuffers() -> [io_service_t] {
    var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOFramebuffer"), &iterator) == kIOReturnSuccess else {
        return []
    }
    defer { IOObjectRelease(iterator) }

    var framebuffers: [io_service_t] = []
    var framebuffer = IOIteratorNext(iterator)
    while framebuffer != 0 {
        var busCount: IOItemCount = 0
        if IOFBGetI2CInterfaceCount(framebuffer, &busCount) == kIOReturnSuccess, busCount > 0 {
            framebuffers.append(framebuffer)
        } else {
            IOObjectRelease(framebuffer)
        }
        framebuffer = IOIteratorNext(iterator)
    }
    return framebuffers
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

private func onlineExternalDisplays() -> [CGDirectDisplayID] {
    let maxDisplays: UInt32 = 16
    let displays = UnsafeMutablePointer<CGDirectDisplayID>.allocate(capacity: Int(maxDisplays))
    defer { displays.deallocate() }
    var displayCount: UInt32 = 0
    guard CGGetOnlineDisplayList(maxDisplays, displays, &displayCount) == .success else {
        fail("无法获取显示器列表")
    }
    return (0..<Int(displayCount)).compactMap { index in
        let display = displays[index]
        return CGDisplayIsBuiltin(display) == 0 ? display : nil
    }
}

private func endpointCandidates() -> [DDCEndpoint] {
    var endpoints: [DDCEndpoint] = []
    var seenFramebuffers = Set<io_service_t>()

    for display in onlineExternalDisplays() {
        let framebuffer = directFramebuffer(for: display)
        guard framebuffer != 0, !seenFramebuffers.contains(framebuffer) else { continue }
        seenFramebuffers.insert(framebuffer)
        var busCount: IOItemCount = 0
        guard IOFBGetI2CInterfaceCount(framebuffer, &busCount) == kIOReturnSuccess, busCount > 0 else { continue }
        for bus in 0..<UInt32(busCount) {
            endpoints.append(.framebuffer(displayID: display, bus: bus, framebuffer: framebuffer))
        }
    }

    if endpoints.isEmpty {
        for framebuffer in fallbackFramebuffers() where !seenFramebuffers.contains(framebuffer) {
            seenFramebuffers.insert(framebuffer)
            var busCount: IOItemCount = 0
            guard IOFBGetI2CInterfaceCount(framebuffer, &busCount) == kIOReturnSuccess, busCount > 0 else { continue }
            for bus in 0..<UInt32(busCount) {
                endpoints.append(.framebuffer(displayID: 0, bus: bus, framebuffer: framebuffer))
            }
        }
    }

    for (index, service) in externalAVServices().enumerated() {
        endpoints.append(.avService(index: index, service: service))
    }

    return endpoints
}

private func writeVCPViaFramebuffer(framebuffer: io_service_t, bus: UInt32, code: UInt8, value: UInt16) -> Bool {
    var interface: io_service_t = 0
    let copyRC = IOFBCopyI2CInterfaceForBus(framebuffer, bus, &interface)
    guard copyRC == kIOReturnSuccess, interface != 0 else { return false }
    defer { IOObjectRelease(interface) }

    var connect: IOI2CConnectRef?
    let openRC = IOI2CInterfaceOpen(interface, 0, &connect)
    guard openRC == kIOReturnSuccess, let connect else { return false }
    defer { _ = IOI2CInterfaceClose(connect, 0) }

    var packet = makeSetVCPPacket(code: code, value: value)
    var request = IOI2CRequest()
    request.sendTransactionType = UInt32(kIOI2CSimpleTransactionType)
    request.replyTransactionType = UInt32(kIOI2CNoTransactionType)
    request.sendAddress = ddcciWriteAddress
    request.replyAddress = 0
    request.sendSubAddress = 0
    request.replySubAddress = 0
    request.minReplyDelay = 0
    request.commFlags = 0
    request.sendBytes = UInt32(packet.count)
    request.replyBytes = 0
    request.replyBuffer = 0
    request.completion = nil

    let startRC = packet.withUnsafeMutableBufferPointer { buffer -> kern_return_t in
        request.sendBuffer = vm_address_t(UInt(bitPattern: buffer.baseAddress!))
        return IOI2CSendRequest(connect, 0, &request)
    }
    return startRC == kIOReturnSuccess && request.result == kIOReturnSuccess
}

private func readVCPViaFramebuffer(framebuffer: io_service_t, bus: UInt32, code: UInt8) -> VCPValue? {
    var interface: io_service_t = 0
    let copyRC = IOFBCopyI2CInterfaceForBus(framebuffer, bus, &interface)
    guard copyRC == kIOReturnSuccess, interface != 0 else { return nil }
    defer { IOObjectRelease(interface) }

    var connect: IOI2CConnectRef?
    let openRC = IOI2CInterfaceOpen(interface, 0, &connect)
    guard openRC == kIOReturnSuccess, let connect else { return nil }
    defer { _ = IOI2CInterfaceClose(connect, 0) }

    var packet = makeGetVCPPacket(code: code)
    var reply = [UInt8](repeating: 0, count: 16)
    var request = IOI2CRequest()
    request.sendTransactionType = UInt32(kIOI2CSimpleTransactionType)
    request.replyTransactionType = UInt32(kIOI2CSimpleTransactionType)
    request.sendAddress = ddcciWriteAddress
    request.replyAddress = ddcciReadAddress
    request.sendSubAddress = 0
    request.replySubAddress = 0
    request.minReplyDelay = 40_000
    request.commFlags = 0
    request.sendBytes = UInt32(packet.count)
    request.replyBytes = UInt32(reply.count)
    request.completion = nil

    let startRC = packet.withUnsafeMutableBufferPointer { sendBuffer -> kern_return_t in
        reply.withUnsafeMutableBufferPointer { replyBuffer -> kern_return_t in
            request.sendBuffer = vm_address_t(UInt(bitPattern: sendBuffer.baseAddress!))
            request.replyBuffer = vm_address_t(UInt(bitPattern: replyBuffer.baseAddress!))
            return IOI2CSendRequest(connect, 0, &request)
        }
    }
    guard startRC == kIOReturnSuccess, request.result == kIOReturnSuccess else { return nil }
    return parseVCPReply(reply, code: code)
}

private func writeVCPViaAVService(service: IOAVService, code: UInt8, value: UInt16) -> Bool {
    var packet = makeArmSetVCPPacket(code: code, value: value)
    let rc = IOAVServiceWriteI2C(service, avChipAddress, avDataAddress, &packet, UInt32(packet.count))
    return rc == kIOReturnSuccess
}

private func readVCPViaAVService(service: IOAVService, code: UInt8) -> VCPValue? {
    var packet = makeArmGetVCPPacket(code: code)
    let writeRC = IOAVServiceWriteI2C(service, avChipAddress, avDataAddress, &packet, UInt32(packet.count))
    guard writeRC == kIOReturnSuccess else { return nil }
    usleep(50_000)

    for offset in [avDataAddress, UInt32(0)] {
        var reply = [UInt8](repeating: 0, count: 16)
        let readRC = IOAVServiceReadI2C(service, avChipAddress, offset, &reply, UInt32(reply.count))
        if readRC == kIOReturnSuccess, let value = parseVCPReply(reply, code: code) {
            return value
        }
    }
    return nil
}

private func parseInputValue(_ raw: String) -> UInt16? {
    let lower = raw.lowercased()
    if lower.hasPrefix("0x") {
        return UInt16(lower.dropFirst(2), radix: 16)
    }
    return UInt16(lower)
}

private func selectedEndpoints(from endpoints: [DDCEndpoint], selector: String?) -> [(index: Int, endpoint: DDCEndpoint)] {
    let indexed: [(index: Int, endpoint: DDCEndpoint)] = Array(endpoints.enumerated()).map { item in
        (index: item.offset + 1, endpoint: item.element)
    }
    guard let selector, selector.lowercased() != "all" else { return indexed }
    guard let target = Int(selector), target > 0 else {
        fail("目标必须是 all 或 list 输出中的编号")
    }
    return indexed.filter { $0.index == target }
}

private func printList(_ endpoints: [DDCEndpoint]) {
    print("=== DDC/CI VCP 0x60 Input Source 检测 ===")
    guard !endpoints.isEmpty else {
        print("未发现 DDC/CI 端点")
        return
    }
    for (index, endpoint) in endpoints.enumerated() {
        if let value = endpoint.readInputSource() {
            print(String(format: "[%d] %@: current=0x%02X (%@), max=%u", index + 1, endpoint.label, value.current, describeInput(value.current), value.maximum))
        } else {
            print("[\(index + 1)] \(endpoint.label): input source 不可读")
        }
    }
}

private func usage() -> Never {
    print("用法: swift scripts/verify_ddc_input.swift list")
    print("用法: swift scripts/verify_ddc_input.swift set <输入源值> [all|编号]")
    print("用法: swift scripts/verify_ddc_input.swift test <输入源值> [秒数] [all|编号]")
    print("用法: swift scripts/verify_ddc_input.swift hold <输入源值> [秒数] [all|编号]")
    print("常见值: 0x0f=DP-1, 0x10=DP-2, 0x11=HDMI-1, 0x12=HDMI-2, 0x1b=USB-C/DP Alt")
    print("test 会读取当前输入源，切到目标输入源，等待后恢复原输入源。")
    print("hold 会持续检测输入源，若跳回则重写目标输入源，结束后恢复原输入源。")
    exit(2)
}

private let endpoints = endpointCandidates()
private let mode = CommandLine.arguments.dropFirst().first ?? "list"

switch mode {
case "list":
    printList(endpoints)
case "set":
    guard CommandLine.arguments.count >= 3, let value = parseInputValue(CommandLine.arguments[2]) else {
        usage()
    }
    let targets = selectedEndpoints(from: endpoints, selector: CommandLine.arguments.count >= 4 ? CommandLine.arguments[3] : nil)
    guard !targets.isEmpty else { fail("没有匹配的 DDC/CI 端点") }
    for target in targets {
        let ok = target.endpoint.writeInputSource(value)
        print(String(format: "[%d] %@: set 0x%02X (%@) %@", target.index, target.endpoint.label, value, describeInput(value), ok ? "成功" : "失败"))
        usleep(100_000)
    }
case "test":
    guard CommandLine.arguments.count >= 3, let value = parseInputValue(CommandLine.arguments[2]) else {
        usage()
    }
    let seconds = CommandLine.arguments.count >= 4 ? (Int(CommandLine.arguments[3]) ?? 3) : 3
    let selector = CommandLine.arguments.count >= 5 ? CommandLine.arguments[4] : nil
    let targets = selectedEndpoints(from: endpoints, selector: selector)
    guard !targets.isEmpty else { fail("没有匹配的 DDC/CI 端点") }

    var saved: [(index: Int, endpoint: DDCEndpoint, value: UInt16)] = []
    for target in targets {
        guard let current = target.endpoint.readInputSource() else {
            print("[\(target.index)] \(target.endpoint.label): 当前输入源不可读，跳过")
            continue
        }
        saved.append((target.index, target.endpoint, current.current))
        print(String(format: "[%d] %@: 保存当前输入源 0x%02X (%@)", target.index, target.endpoint.label, current.current, describeInput(current.current)))
    }
    guard !saved.isEmpty else { fail("没有可测试的 DDC/CI 端点") }

    for item in saved {
        let ok = item.endpoint.writeInputSource(value)
        print(String(format: "[%d] %@: 切换到 0x%02X (%@) %@", item.index, item.endpoint.label, value, describeInput(value), ok ? "成功" : "失败"))
        usleep(100_000)
    }

    print("等待 \(seconds) 秒后恢复原输入源...")
    sleep(UInt32(max(seconds, 0)))

    for item in saved {
        let ok = item.endpoint.writeInputSource(item.value)
        print(String(format: "[%d] %@: 恢复 0x%02X (%@) %@", item.index, item.endpoint.label, item.value, describeInput(item.value), ok ? "成功" : "失败"))
        usleep(100_000)
    }
case "hold":
    guard CommandLine.arguments.count >= 3, let value = parseInputValue(CommandLine.arguments[2]) else {
        usage()
    }
    let seconds = CommandLine.arguments.count >= 4 ? (Int(CommandLine.arguments[3]) ?? 10) : 10
    let selector = CommandLine.arguments.count >= 5 ? CommandLine.arguments[4] : nil
    let targets = selectedEndpoints(from: endpoints, selector: selector)
    guard !targets.isEmpty else { fail("没有匹配的 DDC/CI 端点") }

    var saved: [(index: Int, endpoint: DDCEndpoint, value: UInt16)] = []
    for target in targets {
        guard let current = target.endpoint.readInputSource() else {
            print("[\(target.index)] \(target.endpoint.label): 当前输入源不可读，跳过")
            continue
        }
        saved.append((target.index, target.endpoint, current.current))
        print(String(format: "[%d] %@: 保存当前输入源 0x%02X (%@)", target.index, target.endpoint.label, current.current, describeInput(current.current)))
    }
    guard !saved.isEmpty else { fail("没有可测试的 DDC/CI 端点") }

    for item in saved {
        let ok = item.endpoint.writeInputSource(value)
        print(String(format: "[%d] %@: 切换到 0x%02X (%@) %@", item.index, item.endpoint.label, value, describeInput(value), ok ? "成功" : "失败"))
        usleep(100_000)
    }

    let start = Date()
    var rewrites = 0
    while Date().timeIntervalSince(start) < Double(max(seconds, 0)) {
        usleep(500_000)
        for item in saved {
            guard let current = item.endpoint.readInputSource() else {
                print(String(format: "t=%4.1fs [%d] %@: 不可读，重写目标", Date().timeIntervalSince(start), item.index, item.endpoint.label))
                _ = item.endpoint.writeInputSource(value)
                rewrites += 1
                continue
            }
            print(String(format: "t=%4.1fs [%d] %@: current=0x%02X", Date().timeIntervalSince(start), item.index, item.endpoint.label, current.current))
            if current.current != value {
                _ = item.endpoint.writeInputSource(value)
                rewrites += 1
                print(String(format: "t=%4.1fs [%d] 检测到跳回，重写 0x%02X", Date().timeIntervalSince(start), item.index, value))
            }
        }
    }

    print("保持结束，重写次数: \(rewrites)，恢复原输入源...")
    for item in saved {
        let ok = item.endpoint.writeInputSource(item.value)
        print(String(format: "[%d] %@: 恢复 0x%02X (%@) %@", item.index, item.endpoint.label, item.value, describeInput(item.value), ok ? "成功" : "失败"))
        usleep(100_000)
    }
default:
    usage()
}
