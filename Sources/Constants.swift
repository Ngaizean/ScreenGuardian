import Cocoa
import IOKit

enum C {
    static let pollingInterval: TimeInterval = 2.0
    static let debounceConfirmCount = 1
    static let keychainService = "com.screenguardian"
    static let keychainAccount = "user_pin"
    static let maxPinRetries = 5
    static let lockoutDuration: TimeInterval = 30
    static let bundleId = "com.screenguardian"

    static let defaultProcesses: [(name: String, display: String)] = [
        ("UUBooth",               "UU远程"),
        ("UUClient",              "UU远程"),
        ("UURemote",              "UU远程"),
        ("UURemoteDaemon",        "UU远程"),
        ("UURemoteServer",        "UU远程"),
        ("UURemoteService",       "UU远程"),
        ("UURemoteSession",       "UU远程"),
        ("ToDesk",                "ToDesk"),
        ("SunloginClient",        "向日葵"),
        ("SunloginClient_Desktop","向日葵"),
        ("AnyDesk",               "AnyDesk"),
        ("TeamViewer",            "TeamViewer"),
        ("TeamViewer_Service",    "TeamViewer"),
        ("ScreensharingAgent",    "macOS屏幕共享"),
    ]

    static let unlockKeyCode: Int64 = 37  // L
}

// MARK: - IOKit display helpers
@_silgen_name("IODisplaySetFloatParameter")
func _IODisplaySetFloatParameter(_ service: UInt32, _ options: UInt32,
    _ paramName: UnsafePointer<CChar>, _ value: Float) -> kern_return_t

@_silgen_name("IODisplayGetFloatParameter")
func _IODisplayGetFloatParameter(_ service: UInt32, _ options: UInt32,
    _ paramName: UnsafePointer<CChar>, _ value: UnsafeMutablePointer<Float>) -> kern_return_t
