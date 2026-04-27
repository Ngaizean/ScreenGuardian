import Foundation

final class LaunchAgentManager {
    static let shared = LaunchAgentManager()

    private let launchAgentID = "com.screenguardian"
    private let plistName = "com.screenguardian.plist"

    var launchAgentsPath: String {
        (NSSearchPathForDirectoriesInDomains(.libraryDirectory, .userDomainMask, true).first! as NSString)
            .appendingPathComponent("LaunchAgents")
    }

    var plistPath: String {
        (launchAgentsPath as NSString).appendingPathComponent(plistName)
    }

    func setEnabled(_ enabled: Bool) {
        if enabled {
            install()
        } else {
            unload()
            uninstall()
        }
    }

    var isEnabled: Bool {
        FileManager.default.fileExists(atPath: plistPath)
    }

    private func install() {
        let executable = Bundle.main.executablePath ?? ""
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>\(launchAgentID)</string>
            <key>ProgramArguments</key>
            <array>
                <string>\(executable)</string>
            </array>
            <key>RunAtLoad</key>
            <true/>
            <key>KeepAlive</key>
            <true/>
            <key>ThrottleInterval</key>
            <integer>1</integer>
        </dict>
        </plist>
        """

        try? FileManager.default.createDirectory(atPath: launchAgentsPath,
            withIntermediateDirectories: true)
        try? plist.write(toFile: plistPath, atomically: true, encoding: .utf8)
        load()
    }

    private func uninstall() {
        try? FileManager.default.removeItem(atPath: plistPath)
    }

    private func load() {
        Process.launchedProcess(launchPath: "/bin/launchctl", arguments: ["load", plistPath])
    }

    private func unload() {
        guard FileManager.default.fileExists(atPath: plistPath) else { return }
        Process.launchedProcess(launchPath: "/bin/launchctl", arguments: ["unload", plistPath])
    }
}
