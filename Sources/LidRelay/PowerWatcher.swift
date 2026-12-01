import AppKit
import IOKit
import IOKit.pwr_mgt

// IOKit's message constants are C macros, so Swift cannot import them.
private let systemCanSleep: UInt32 = 0xE000_0270
private let systemWillSleep: UInt32 = 0xE000_0280
private let systemHasPoweredOn: UInt32 = 0xE000_0300

final class PowerWatcher {
    var onWillSleep: (() -> Void)?
    var onDidWake: (() -> Void)?
    var onScreenWake: (() -> Void)?

    /// False when macOS refused the registration, so nothing can be released on sleep.
    private(set) var isWatchingSleep = false

    private var rootPort: io_connect_t = 0
    private var notifier: io_object_t = 0
    private var port: IONotificationPortRef?

    func start() {
        let me = Unmanaged.passUnretained(self).toOpaque()
        rootPort = IORegisterForSystemPower(me, &port, { refcon, _, type, argument in
            guard let refcon else { return }
            let watcher = Unmanaged<PowerWatcher>.fromOpaque(refcon).takeUnretainedValue()
            switch type {
            case systemWillSleep:
                // macOS waits for this acknowledgement, so the release runs before it.
                watcher.onWillSleep?()
                IOAllowPowerChange(watcher.rootPort, Int(bitPattern: argument))
            case systemCanSleep:
                IOAllowPowerChange(watcher.rootPort, Int(bitPattern: argument))
            case systemHasPoweredOn:
                watcher.onDidWake?()
            default:
                break
            }
        }, &notifier)
        if rootPort != 0, let port {
            CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port).takeUnretainedValue(), .commonModes)
            isWatchingSleep = true
        } else {
            log("power: macOS refused the sleep registration, release on sleep cannot run")
        }
        // Screens waking, not the system: a background wake must never take the devices.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.onScreenWake?() }
    }
}
