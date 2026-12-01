import AppKit
import IOKit
import IOKit.pwr_mgt

// IOKit's message constants are C macros, so Swift cannot import them.
private let systemCanSleep: UInt32 = 0xE000_0270
private let systemWillSleep: UInt32 = 0xE000_0280

final class PowerWatcher {
    var onWillSleep: (() -> Void)?
    var onScreenWake: (() -> Void)?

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
            default:
                break
            }
        }, &notifier)
        if let port {
            CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port).takeUnretainedValue(), .commonModes)
        }
        // Screens waking, not the system: a background wake must never take the devices.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.onScreenWake?() }
    }
}
