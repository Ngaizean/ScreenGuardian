import CoreGraphics
import Foundation
import IOKit
import IOKit.i2c

private let brightnessVCP: UInt8 = 0x10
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

    func readBrightness() -> VCPValue? {
        switch self {
        case let .framebuffer(_, bus, framebuffer):
            return readVCPViaFramebuffer(framebuffer: framebuffer, bus: bus, code: brightnessVCP)
        case let .avService(_, service):
            return readVCPViaAVService(service: service, code: brightnessVCP)
        }
    }

    func writeBrightness(_ value: UInt16) -> Bool {
        switch self {
        case let .framebuffer(_, bus, framebuffer):
            return writeVCPViaFramebuffer(framebuffer: framebuffer, bus: bus, code: brightnessVCP, value: value)
        case let .avService(_, service):
            return writeVCPViaAVService(service: service, code: brightnessVCP, value: value)
        }
    }
}

private func fail(_ message: String) -> Never {
    print(message)
    exit(2)
}

private func hex(_ bytes: [UInt8]) -> String {
    bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
}

private func checksum(seed: UInt8, bytes: [UInt8]) -> UInt8 {
    bytes.reduce(seed, ^)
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
    print("=== DDC/CI VCP 0x10 Brightness 检测 ===")
    guard !endpoints.isEmpty else {
        print("未发现 DDC/CI 端点")
        return
    }
    for (index, endpoint) in endpoints.enumerated() {
        if let value = endpoint.readBrightness() {
            print("[\(index + 1)] \(endpoint.label): current=\(value.current), max=\(value.maximum)")
        } else {
            print("[\(index + 1)] \(endpoint.label): brightness 不可读")
        }
    }
}

private func usage() -> Never {
    print("用法: swift scripts/verify_ddc_brightness.swift list")
    print("用法: swift scripts/verify_ddc_brightness.swift set <0-100> [all|编号]")
    print("用法: swift scripts/verify_ddc_brightness.swift test [秒数] [all|编号]")
    print("test 会读取当前亮度，设置为 0，等待后恢复原值。")
    exit(2)
}

private let endpoints = endpointCandidates()
private let mode = CommandLine.arguments.dropFirst().first ?? "list"

switch mode {
case "list":
    printList(endpoints)
case "set":
    guard CommandLine.arguments.count >= 3, let value = UInt16(CommandLine.arguments[2]), value <= 100 else {
        usage()
    }
    let targets = selectedEndpoints(from: endpoints, selector: CommandLine.arguments.count >= 4 ? CommandLine.arguments[3] : nil)
    guard !targets.isEmpty else { fail("没有匹配的 DDC/CI 端点") }
    for target in targets {
        let ok = target.endpoint.writeBrightness(value)
        usleep(100_000)
        let after = target.endpoint.readBrightness()
        print("[\(target.index)] \(target.endpoint.label): set \(value) \(ok ? "成功" : "失败"), after=\(after.map { "\($0.current)/\($0.maximum)" } ?? "不可读")")
    }
case "test":
    let seconds = CommandLine.arguments.count >= 3 ? (Int(CommandLine.arguments[2]) ?? 3) : 3
    let selector = CommandLine.arguments.count >= 4 ? CommandLine.arguments[3] : nil
    let targets = selectedEndpoints(from: endpoints, selector: selector)
    guard !targets.isEmpty else { fail("没有匹配的 DDC/CI 端点") }

    var saved: [(index: Int, endpoint: DDCEndpoint, value: UInt16)] = []
    for target in targets {
        guard let current = target.endpoint.readBrightness() else {
            print("[\(target.index)] \(target.endpoint.label): 当前亮度不可读，跳过")
            continue
        }
        saved.append((target.index, target.endpoint, current.current))
        print("[\(target.index)] \(target.endpoint.label): 保存当前亮度 \(current.current)/\(current.maximum)")
    }
    guard !saved.isEmpty else { fail("没有可测试的 DDC/CI 端点") }

    for item in saved {
        let ok = item.endpoint.writeBrightness(0)
        print("[\(item.index)] \(item.endpoint.label): 设置亮度 0 \(ok ? "成功" : "失败")")
        usleep(100_000)
    }

    print("等待 \(seconds) 秒后恢复原亮度...")
    sleep(UInt32(max(seconds, 0)))

    for item in saved {
        let ok = item.endpoint.writeBrightness(item.value)
        usleep(100_000)
        let after = item.endpoint.readBrightness()
        print("[\(item.index)] \(item.endpoint.label): 恢复 \(item.value) \(ok ? "成功" : "失败"), after=\(after.map { "\($0.current)/\($0.maximum)" } ?? "不可读")")
    }
default:
    usage()
}
