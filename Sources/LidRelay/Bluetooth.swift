import CoreBluetooth
import Foundation

enum Device: String, CaseIterable, Identifiable {
    case keyboard, mouse, trackpad

    var id: String { rawValue }
    var noun: String { rawValue }

    /// Learned the first time a device of this kind is seen connected to this Mac, then kept until forgotten.
    var address: String? {
        get { UserDefaults.standard.string(forKey: "address.\(rawValue)") }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: "address.\(rawValue)") }
    }

    /// The name the owner gave the device, for the menu.
    var name: String {
        get { UserDefaults.standard.string(forKey: "name.\(rawValue)") ?? noun }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: "name.\(rawValue)") }
    }

    func forget() {
        UserDefaults.standard.removeObject(forKey: "address.\(rawValue)")
        UserDefaults.standard.removeObject(forKey: "name.\(rawValue)")
    }

    static var known: [Device] { allCases.filter { $0.address != nil } }

    /// "keyboard", "keyboard and mouse", "keyboard, mouse and trackpad".
    static func list(_ devices: [Device]) -> String {
        let nouns = allCases.filter(devices.contains).map(\.noun)
        guard let last = nouns.last else { return "keyboard and mouse" }
        return nouns.count == 1 ? last : nouns.dropLast().joined(separator: ", ") + " and " + last
    }
}

func log(_ line: String) {
    let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/LidRelay.log")
    let stamp = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withInternetDateTime, .withFractionalSeconds])
    let data = Data("\(stamp) \(line)\n".utf8)
    if let handle = try? FileHandle(forWritingTo: url) {
        handle.seekToEndOfFile()
        handle.write(data)
        try? handle.close()
    } else {
        try? data.write(to: url)
    }
}

enum Bluetooth {
    /// The copy inside the app bundle wins, so a downloaded build needs nothing installed.
    static let tool: String? = {
        let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/blueutil").path
        return [bundled, "/opt/homebrew/bin/blueutil", "/usr/local/bin/blueutil"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }()

    struct Output {
        /// The tool ran, finished in time and exited with status 0.
        var ok: Bool
        var text: String

        static let failed = Output(ok: false, text: "")
    }

    // MARK: Running the helper

    private static let lock = NSLock()
    private static var running: [Process] = []
    private static var suspended = false

    static var isSuspended: Bool {
        lock.lock()
        defer { lock.unlock() }
        return suspended
    }

    /// Sleep is starting: stop every helper in flight and refuse new ones, so a take that is half done cannot reclaim a device after its release.
    static func suspend() {
        lock.lock()
        suspended = true
        let stopping = running
        lock.unlock()
        stopping.forEach { $0.terminate() }
    }

    static func resume() {
        lock.lock()
        suspended = false
        lock.unlock()
    }

    static func run(_ path: String, _ args: [String], timeout: TimeInterval, evenIfSuspended: Bool = false) -> Output {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        // No terminal: a pairing that asks for a PIN fails at once.
        process.standardInput = FileHandle.nullDevice

        lock.lock()
        if suspended, !evenIfSuspended {
            lock.unlock()
            return .failed
        }
        guard (try? process.run()) != nil else {
            lock.unlock()
            return .failed
        }
        running.append(process)
        lock.unlock()
        defer {
            lock.lock()
            running.removeAll { $0 === process }
            lock.unlock()
        }

        // Drain the pipe while the tool runs: a tool that fills the pipe buffer never exits otherwise.
        var data = Data()
        let read = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            data = pipe.fileHandleForReading.readDataToEndOfFile()
            read.signal()
        }
        if read.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            return .failed
        }
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return Output(ok: process.terminationStatus == 0, text: text)
    }

    static func blueutil(_ args: [String], timeout: TimeInterval, evenIfSuspended: Bool = false) -> Output {
        guard let tool else { return .failed }
        return run(tool, args, timeout: timeout, evenIfSuspended: evenIfSuspended)
    }

    // MARK: Permission

    enum Access { case allowed, undetermined, denied }

    /// A bare binary run from a shell borrows the terminal's permission and has no prompt of its own.
    private static let isBundled = Bundle.main.bundleIdentifier != nil

    static var access: Access {
        guard isBundled else { return .allowed }
        switch CBCentralManager.authorization {
        case .allowedAlways: return .allowed
        case .notDetermined: return .undetermined
        default: return .denied
        }
    }

    private final class Prompt: NSObject, CBCentralManagerDelegate {
        var onChange: (() -> Void)?
        var manager: CBCentralManager?

        func centralManagerDidUpdateState(_ central: CBCentralManager) {
            onChange?()
        }
    }

    private static let prompt = Prompt()

    /// Shows the system's Bluetooth permission prompt. The helper is never run before this is answered, because its calls would hang on the same question.
    static func requestAccess(onChange: @escaping () -> Void) {
        guard isBundled, prompt.manager == nil else { return }
        prompt.onChange = onChange
        prompt.manager = CBCentralManager(delegate: prompt, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }

    // MARK: State

    enum Power { case on, off, unknown }

    static var power: Power {
        let out = blueutil(["--power"], timeout: 5)
        guard out.ok else { return .unknown }
        switch out.text {
        case "1": return .on
        case "0": return .off
        default: return .unknown
        }
    }

    static func turnOn() {
        _ = blueutil(["--power", "1"], timeout: 8)
    }

    struct Link {
        var paired: Bool
        var connected: Bool
    }

    /// Every device this Mac holds a pairing for, by address. Nil when the helper could not answer, which is not the same as "none".
    static func links(evenIfSuspended: Bool = false) -> [String: Link]? {
        let out = blueutil(["--paired", "--format", "json"], timeout: 6, evenIfSuspended: evenIfSuspended)
        guard out.ok, let list = try? JSONSerialization.jsonObject(with: Data(out.text.utf8)) as? [[String: Any]] else { return nil }
        var links: [String: Link] = [:]
        for item in list {
            guard let address = item["address"] as? String else { continue }
            links[address.lowercased()] = Link(paired: item["paired"] as? Bool ?? true, connected: item["connected"] as? Bool ?? false)
        }
        return links
    }

    /// Remembers an Apple keyboard, mouse or trackpad connected to this Mac, for each kind that has none yet.
    /// A kind that is already enrolled is never replaced here: a visitor's keyboard must not become the one that gets released.
    static func learn() {
        guard Device.known.count < Device.allCases.count else { return }
        let out = run("/usr/sbin/system_profiler", ["SPBluetoothDataType", "-json"], timeout: 20)
        guard out.ok,
              let root = try? JSONSerialization.jsonObject(with: Data(out.text.utf8)) as? [String: Any],
              let section = (root["SPBluetoothDataType"] as? [[String: Any]])?.first,
              let connected = section["device_connected"] as? [[String: Any]] else { return }
        for entry in connected {
            for (name, value) in entry {
                guard let info = value as? [String: Any],
                      info["device_vendorID"] as? String == "0x004C",
                      let kind = (info["device_minorType"] as? String)?.lowercased(),
                      let device = Device(rawValue: kind),
                      device.address == nil,
                      let raw = info["device_address"] as? String else { continue }
                device.address = raw.lowercased().replacingOccurrences(of: ":", with: "-")
                device.name = name
                log("learned the \(device.noun)")
            }
        }
    }

    static func isHere(_ device: Device) -> Bool {
        guard let address = device.address else { return false }
        let out = blueutil(["--is-connected", address], timeout: 5)
        return out.ok && out.text == "1"
    }

    // MARK: Release and take

    struct ReleaseReport {
        /// Devices this Mac still holds a pairing for after the release.
        var stillHeld: [Device]
        /// False when the pairing list could not be read afterwards, so nothing is known either way.
        var verified: Bool
    }

    /// Removes this Mac's pairing for every given device at once, inside one deadline, then checks what is left.
    static func release(_ devices: [Device], deadline: TimeInterval, evenIfSuspended: Bool = false) -> ReleaseReport {
        let group = DispatchGroup()
        for device in devices {
            guard let address = device.address else { continue }
            DispatchQueue.global(qos: .userInitiated).async(group: group) {
                _ = blueutil(["--unpair", address], timeout: deadline, evenIfSuspended: evenIfSuspended)
            }
        }
        _ = group.wait(timeout: .now() + deadline)
        Thread.sleep(forTimeInterval: 0.5)
        guard let links = links(evenIfSuspended: evenIfSuspended) else {
            return ReleaseReport(stillHeld: [], verified: false)
        }
        let held = devices.filter { device in
            guard let address = device.address else { return false }
            return links[address]?.paired == true
        }
        return ReleaseReport(stillHeld: held, verified: true)
    }

    /// Pairs and connects one device, trying again until the deadline.
    static func take(_ device: Device, until deadline: Date) -> Bool {
        guard let address = device.address else { return false }
        if isHere(device) { return true }
        var attempt = 0
        while Date() < deadline, !isSuspended {
            attempt += 1
            // A stale record from the last visit blocks a fresh pairing.
            _ = blueutil(["--unpair", address], timeout: 5)
            Thread.sleep(forTimeInterval: 1)
            _ = blueutil(["--pair", address], timeout: 15)
            _ = blueutil(["--connect", address], timeout: 10)
            Thread.sleep(forTimeInterval: 1)
            if isHere(device) {
                log("take \(device.noun): connected on try \(attempt)")
                return true
            }
            Thread.sleep(forTimeInterval: 2)
        }
        log("take \(device.noun): gave up after \(attempt) tries")
        return false
    }

    static func batteryLevels() -> [Device: Int] {
        let out = run("/usr/sbin/ioreg", ["-r", "-l", "-k", "BatteryPercent"], timeout: 5).text
        var levels: [Device: Int] = [:]
        var address: String?
        var percent: Int?
        func flush() {
            if let address, let percent, let device = Device.known.first(where: { $0.address == address }) {
                levels[device] = percent
            }
            address = nil
            percent = nil
        }
        for line in out.split(separator: "\n") {
            if line.contains("+-o") { flush() }
            if line.contains("\"DeviceAddress\""), let value = line.split(separator: "=").last {
                address = value.trimmingCharacters(in: CharacterSet(charactersIn: " \"")).lowercased().replacingOccurrences(of: ":", with: "-")
            }
            if line.contains("\"BatteryPercent\""), let value = line.split(separator: "=").last {
                percent = Int(value.trimmingCharacters(in: .whitespaces))
            }
        }
        flush()
        return levels
    }
}
