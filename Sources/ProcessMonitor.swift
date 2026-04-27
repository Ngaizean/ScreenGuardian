import Foundation

protocol ProcessMonitorDelegate: AnyObject {
    func remoteSessionDidStart(processName: String, displayName: String)
    func remoteSessionDidEnd()
}

final class ProcessMonitor {
    weak var delegate: ProcessMonitorDelegate?

    private var timer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "com.screenguardian.monitor", qos: .utility)
    private var detected: Set<String> = []
    private var pending: [String: Int] = [:]
    private var lastUUHeartbeatAt: Date?
    private(set) var isRunning = false

    func start() {
        guard !isRunning else { return }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: C.pollingInterval)
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
        isRunning = true
    }

    func stop() {
        timer?.cancel()
        timer = nil
        isRunning = false
    }

    var activeProcesses: Set<String> {
        queue.sync { detected }
    }

    // MARK: - Private

    private func tick() {
        guard !Settings.shared.isPaused else { return }
        if let until = Settings.shared.pauseUntil, Date() < until { return }
        if Settings.shared.pauseUntil != nil {
            Settings.shared.pauseUntil = nil
            Settings.shared.isPaused = false
        }

        let running = scanProcesses()
        let monitored = Settings.shared.monitoredProcesses
        let uuMatches = running.filter { isUUProcess($0) }
        let nonUUMatches = running.subtracting(uuMatches)
        let uuActive = monitored.contains { isUUProcess($0) } && hasRecentUUSessionActivity()
        let matched = nonUUMatches.union(uuActive ? ["UURemoteSession"] : [])

        var newDetections: [(String, String)] = []

        for proc in matched where !detected.contains(proc) {
            let count = (pending[proc] ?? 0) + 1
            pending[proc] = count
            if count > C.debounceConfirmCount {
                detected.insert(proc)
                let display = Settings.shared.displayName(for: proc)
                newDetections.append((proc, display))
            }
        }

        for proc in pending.keys where !matched.contains(proc) {
            pending.removeValue(forKey: proc)
        }

        let disappeared = detected.subtracting(matched)
        if !disappeared.isEmpty {
            for proc in disappeared {
                detected.remove(proc)
                pending.removeValue(forKey: proc)
            }
            if detected.isEmpty {
                DispatchQueue.main.async { self.delegate?.remoteSessionDidEnd() }
            }
        }

        for (proc, display) in newDetections {
            DispatchQueue.main.async { self.delegate?.remoteSessionDidStart(processName: proc, displayName: display) }
        }
    }

    private func scanProcesses() -> Set<String> {
        var buf = [pid_t](repeating: 0, count: 1024)
        let count = proc_listallpids(&buf, pid_t(buf.count * MemoryLayout<pid_t>.size))
        guard count > 0 else { return [] }

        let monitored = Settings.shared.monitoredProcesses
        var result = Set<String>()
        result.reserveCapacity(min(Int(count), monitored.count))

        for i in 0..<Int(count) {
            var nameBuf = [CChar](repeating: 0, count: 256)
            if proc_name(buf[i], &nameBuf, 256) > 0 {
                let name = String(cString: nameBuf)
                if monitored.contains(name) {
                    result.insert(name)
                    continue
                }
                let lowerName = name.lowercased()
                if let match = monitored.first(where: { monitoredName in
                    let lowerMonitored = monitoredName.lowercased()
                    return lowerName.hasPrefix(lowerMonitored) && lowerMonitored.count >= 8
                        || lowerMonitored.hasPrefix(lowerName) && lowerName.count >= 8
                }) {
                    result.insert(match)
                }
            }
        }
        return result
    }

    private func isUUProcess(_ name: String) -> Bool {
        name.lowercased().hasPrefix("uuremote") || name.lowercased().hasPrefix("uubooth") || name.lowercased().hasPrefix("uuclient")
    }

    private func hasRecentUUSessionActivity() -> Bool {
        let path = "/Users/Shared/UURemote/501/com.netease.uuremote.server/Logs/Server/UURemoteServer.log"
        if let attrs = try? FileManager.default.attributesOfItem(atPath: path),
           let modified = attrs[.modificationDate] as? Date,
           Date().timeIntervalSince(modified) < 8,
           let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe),
           let text = String(data: data.suffix(64 * 1024), encoding: .utf8),
           let lastLine = text.split(separator: "\n").last(where: { $0.contains("[Session:") }),
           lastLine.contains("streamerDidQosStatsChanged") || lastLine.contains("getConnectionStatus") {
            lastUUHeartbeatAt = Date()
            return true
        }

        guard detected.contains("UURemoteSession"), let lastUUHeartbeatAt else {
            return false
        }
        return Date().timeIntervalSince(lastUUHeartbeatAt) < 30
    }
}
