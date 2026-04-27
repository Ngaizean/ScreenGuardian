import CoreGraphics
import Foundation
import IOKit

private typealias IOAVService = CFTypeRef

@_silgen_name("IOAVServiceCreateWithService")
private func IOAVServiceCreateWithService(_ allocator: CFAllocator?, _ service: io_service_t) -> Unmanaged<IOAVService>?

@_silgen_name("IOAVServiceWriteI2C")
private func IOAVServiceWriteI2C(_ service: IOAVService, _ chipAddress: UInt32, _ offset: UInt32, _ outputBuffer: UnsafeMutablePointer<UInt8>, _ outputBufferSize: UInt32) -> kern_return_t

@_silgen_name("IOAVServiceReadI2C")
private func IOAVServiceReadI2C(_ service: IOAVService, _ chipAddress: UInt32, _ offset: UInt32, _ inputBuffer: UnsafeMutablePointer<UInt8>, _ inputBufferSize: UInt32) -> kern_return_t

private struct InputSourceRecovery: Codable {
    var sources: [String: UInt16]
}

final class DDCDisplayController {
    static let shared = DDCDisplayController()

    private let vcpBrightness: UInt8 = 0x10
    private let vcpContrast: UInt8 = 0x12
    private let vcpInputSource: UInt8 = 0x60
    private let fallbackBrightness: UInt16 = 100
    private let fallbackContrast: UInt16 = 70
    private let chipAddress: UInt32 = 0x37
    private let dataAddress: UInt32 = 0x51
    private var savedBrightness: [Int: UInt16] = [:]
    private var savedContrast: [Int: UInt16] = [:]
    private var savedInputSources: [Int: UInt16] = [:]
    private var inputSourceRestoreFallbacks: Set<Int> = []
    private var inputSourceHoldTimer: Timer?
    private var inputSourceHoldTarget: UInt16?

    private static let inputSourceRecoveryURL: URL = {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("ScreenGuardian", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("ddc_input_source_recovery.json")
    }()

    func blankByInputSource(target: UInt16 = Settings.shared.ddcBlankInputSource) -> Bool {
        let services = externalServices()
        guard !services.isEmpty else { return false }

        var ok = false
        for (index, service) in services.enumerated() {
            if savedInputSources[index] == nil, !inputSourceRestoreFallbacks.contains(index) {
                if let current = readVCP(vcpInputSource, service: service) {
                    savedInputSources[index] = current
                } else {
                    inputSourceRestoreFallbacks.insert(index)
                }
            }

            persistInputSourceRecovery()
            if writeVCP(vcpInputSource, value: target, service: service) {
                ok = true
            }
        }
        if ok {
            startInputSourceHold(target: target)
        } else {
            stopInputSourceHold()
            savedInputSources.removeAll()
            inputSourceRestoreFallbacks.removeAll()
            clearInputSourceRecovery()
        }
        return ok
    }

    func restoreInputSource() {
        restoreInputSources(useRecoveryFile: false)
    }

    func restoreInputSourceToDefault() {
        restoreInputSources(useRecoveryFile: true)
    }

    func detectDisplays() -> [DisplayDetectionResult] {
        let services = externalServices()
        guard !services.isEmpty else {
            return [DisplayDetectionResult(identifier: "显示器", currentInputSource: nil, recommendedStrategy: .unsupported, detail: "未发现 DDC/CI 外接显示器", testedAt: Date())]
        }

        return services.enumerated().map { index, service in
            let input = readVCP(vcpInputSource, service: service)
            let brightness = readVCP(vcpBrightness, service: service)
            let strategy: DisplayPrivacyStrategy
            let detail: String
            if input != nil {
                strategy = .inputSource
                detail = "可读取输入源，推荐 VCP 0x60 输入源黑屏"
            } else if brightness != nil || writeVCP(vcpBrightness, value: fallbackBrightness, service: service) {
                strategy = .ddcBrightness
                detail = "输入源不可读，推荐 DDC 亮度暗屏"
            } else {
                strategy = .unsupported
                detail = "未检测到可用 DDC 黑屏能力"
            }
            return DisplayDetectionResult(identifier: "外接显示器 \(index + 1)", currentInputSource: input, recommendedStrategy: strategy, detail: detail, testedAt: Date())
        }
    }

    func testInputSourceBlanking(seconds: Int, target: UInt16 = Settings.shared.ddcBlankInputSource) {
        guard blankByInputSource(target: target) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(max(seconds, 1))) { [weak self] in
            self?.restoreInputSource()
        }
    }

    func blackOut() -> Bool {
        let services = externalServices()
        guard !services.isEmpty else { return false }

        var ok = false
        for (index, service) in services.enumerated() {
            if savedBrightness[index] == nil {
                savedBrightness[index] = readVCP(vcpBrightness, service: service) ?? fallbackBrightness
            }
            if savedContrast[index] == nil {
                savedContrast[index] = readVCP(vcpContrast, service: service) ?? fallbackContrast
            }

            let contrastOK = writeVCP(vcpContrast, value: 0, service: service)
            usleep(10_000)
            let brightnessOK = writeVCP(vcpBrightness, value: 0, service: service)
            if contrastOK || brightnessOK {
                ok = true
            }
        }
        return ok
    }

    func restore() {
        let services = externalServices()
        for (index, service) in services.enumerated() {
            let contrast = savedContrast[index] ?? fallbackContrast
            let brightness = savedBrightness[index] ?? fallbackBrightness
            _ = writeVCP(vcpContrast, value: contrast, service: service)
            usleep(10_000)
            _ = writeVCP(vcpBrightness, value: brightness, service: service)
        }
        savedBrightness.removeAll()
        savedContrast.removeAll()
    }

    func restoreToVisibleBrightness() {
        for service in externalServices() {
            _ = writeVCP(vcpContrast, value: fallbackContrast, service: service)
            usleep(10_000)
            _ = writeVCP(vcpBrightness, value: fallbackBrightness, service: service)
        }
        savedBrightness.removeAll()
        savedContrast.removeAll()
    }

    private func restoreInputSources(useRecoveryFile: Bool) {
        stopInputSourceHold()
        let recovery = useRecoveryFile ? readInputSourceRecovery() : nil
        if useRecoveryFile, recovery == nil, savedInputSources.isEmpty, inputSourceRestoreFallbacks.isEmpty {
            return
        }

        let services = externalServices()
        for (index, service) in services.enumerated() {
            let target = savedInputSources[index]
                ?? recovery?.sources[String(index)]
                ?? Settings.shared.ddcFallbackRestoreInputSource
            _ = writeVCP(vcpInputSource, value: target, service: service)
        }
        savedInputSources.removeAll()
        inputSourceRestoreFallbacks.removeAll()
        clearInputSourceRecovery()
    }

    private func startInputSourceHold(target: UInt16) {
        inputSourceHoldTarget = target
        inputSourceHoldTimer?.invalidate()
        inputSourceHoldTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.enforceInputSourceHold()
        }
    }

    private func stopInputSourceHold() {
        inputSourceHoldTimer?.invalidate()
        inputSourceHoldTimer = nil
        inputSourceHoldTarget = nil
    }

    private func enforceInputSourceHold() {
        guard let target = inputSourceHoldTarget else { return }
        for service in externalServices() {
            _ = writeVCP(vcpInputSource, value: target, service: service)
        }
    }

    private func persistInputSourceRecovery() {
        var sources = [String: UInt16]()
        for (index, value) in savedInputSources {
            sources[String(index)] = value
        }
        for index in inputSourceRestoreFallbacks where sources[String(index)] == nil {
            sources[String(index)] = Settings.shared.ddcFallbackRestoreInputSource
        }
        guard !sources.isEmpty, let data = try? JSONEncoder().encode(InputSourceRecovery(sources: sources)) else { return }
        try? data.write(to: Self.inputSourceRecoveryURL, options: Data.WritingOptions.atomicWrite)
    }

    private func readInputSourceRecovery() -> InputSourceRecovery? {
        guard let data = try? Data(contentsOf: Self.inputSourceRecoveryURL) else { return nil }
        return try? JSONDecoder().decode(InputSourceRecovery.self, from: data)
    }

    private func clearInputSourceRecovery() {
        try? FileManager.default.removeItem(at: Self.inputSourceRecoveryURL)
    }

    private func readVCP(_ code: UInt8, service: IOAVService) -> UInt16? {
        var send: [UInt8] = [code]
        var reply = [UInt8](repeating: 0, count: 16)
        guard communicate(service: service, send: &send, reply: &reply) else { return nil }
        return parseVCPReply(reply, code: code)
    }

    private func writeVCP(_ code: UInt8, value: UInt16, service: IOAVService) -> Bool {
        var send: [UInt8] = [code, UInt8(value >> 8), UInt8(value & 0x00ff)]
        var reply: [UInt8] = []
        return communicate(service: service, send: &send, reply: &reply)
    }

    private func parseVCPReply(_ reply: [UInt8], code: UInt8) -> UInt16? {
        guard reply.count >= 9 else { return nil }
        for offset in 0...(reply.count - 9) {
            guard reply[offset] & 0x80 != 0 else { continue }
            guard reply[offset + 1] == 0x02 else { continue }
            guard reply[offset + 2] == 0x00 else { continue }
            guard reply[offset + 3] == code else { continue }
            return UInt16(reply[offset + 7]) << 8 | UInt16(reply[offset + 8])
        }
        return nil
    }

    private func communicate(service: IOAVService, send: inout [UInt8], reply: inout [UInt8]) -> Bool {
        var packet: [UInt8] = [UInt8(0x80 | (send.count + 1)), UInt8(send.count)] + send + [0]
        packet[packet.count - 1] = checksum(UInt8((chipAddress << 1) ^ dataAddress), packet, packet.count - 2)

        for _ in 0..<5 {
            usleep(10_000)
            var writePacket = packet
            let writeRC = IOAVServiceWriteI2C(service, chipAddress, dataAddress, &writePacket, UInt32(writePacket.count))
            if writeRC != kIOReturnSuccess {
                usleep(20_000)
                continue
            }

            if reply.isEmpty {
                return true
            }

            usleep(50_000)
            for offset in [dataAddress, UInt32(0)] {
                var readReply = [UInt8](repeating: 0, count: reply.count)
                if IOAVServiceReadI2C(service, chipAddress, offset, &readReply, UInt32(readReply.count)) == kIOReturnSuccess {
                    reply = readReply
                    return true
                }
            }
            usleep(20_000)
        }
        return false
    }

    private func checksum(_ seed: UInt8, _ data: [UInt8], _ end: Int) -> UInt8 {
        guard end >= 0 else { return seed }
        var result = seed
        for i in 0...end {
            result ^= data[i]
        }
        return result
    }

    private func externalServices() -> [IOAVService] {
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
            if registryName(entry) == "DCPAVServiceProxy" {
                let location = IORegistryEntryCreateCFProperty(entry, "Location" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String
                if location == "External", let service = IOAVServiceCreateWithService(kCFAllocatorDefault, entry)?.takeRetainedValue() {
                    services.append(service)
                }
            }
            IOObjectRelease(entry)
            entry = IOIteratorNext(iterator)
        }
        return services
    }

    private func registryName(_ entry: io_registry_entry_t) -> String? {
        let name = UnsafeMutablePointer<CChar>.allocate(capacity: MemoryLayout<io_name_t>.size)
        defer { name.deallocate() }
        guard IORegistryEntryGetName(entry, name) == KERN_SUCCESS else { return nil }
        return String(cString: name)
    }
}
