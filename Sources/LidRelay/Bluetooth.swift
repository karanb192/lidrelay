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

    var hasName: Bool { UserDefaults.standard.string(forKey: "name.\(rawValue)") != nil }

    /// Stops managing the device and remembers its address, so the next scan does not enrol it straight back.
    func forget() {
        if let address {
            UserDefaults.standard.set(Array(Device.ignored.union([address])), forKey: "ignored")
        }
        UserDefaults.standard.removeObject(forKey: "address.\(rawValue)")
        UserDefaults.standard.removeObject(forKey: "name.\(rawValue)")
    }

    static var ignored: Set<String> { Set(UserDefaults.standard.stringArray(forKey: "ignored") ?? []) }

    static func clearIgnored() {
        UserDefaults.standard.removeObject(forKey: "ignored")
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

    /// Tools print addresses with dashes or colons and in either case; every comparison goes through this.
    static func normalise(_ address: String) -> String {
        address.lowercased().replacingOccurrences(of: ":", with: "-")
    }

    // MARK: Running the helper

    private static let lock = NSLock()
    private static var running: [Process] = []
    private static var suspended = false
    private static var epoch = 0

    /// Sleep is starting: stop every helper in flight and refuse new ones. `epoch` is the gate's new epoch;
    /// a helper call that carries an older one is refused for good, even after wake.
    static func suspend(epoch newEpoch: Int) {
        lock.lock()
        epoch = newEpoch
        suspended = true
        let stopping = running
        lock.unlock()
        stopping.forEach { $0.terminate() }
    }

    /// Whether work begun in this epoch may still start a helper.
    static func isLive(_ ticket: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return !suspended && ticket == epoch
    }

    static func resume() {
        lock.lock()
        suspended = false
        lock.unlock()
    }

    /// Runs a tool and returns its output, or `.failed` if it cannot start, exits non-zero, or is not done by the deadline.
    /// The text is returned even on failure, so a caller can read what a tool said before it was stopped.
    /// - Parameters:
    ///   - epoch: when given, the tool only starts if no sleep has begun since that epoch.
    ///   - interactive: the tool's standard input stays open and silent, and its error text is captured.
    ///     A tool that asks a question then waits until the deadline instead of reading end-of-file.
    static func run(_ path: String, _ args: [String], until deadline: Date, epoch required: Int? = nil,
                    evenIfSuspended: Bool = false, interactive: Bool = false) -> Output {
        guard deadline > Date() else { return .failed }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = interactive ? pipe : FileHandle.nullDevice
        let stdin = Pipe()
        process.standardInput = stdin

        lock.lock()
        if (suspended && !evenIfSuspended) || (required != nil && required != epoch) {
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
            try? stdin.fileHandleForWriting.close()
        }
        if !interactive { try? stdin.fileHandleForWriting.close() }

        // Drain the pipe while the tool runs: a tool that fills the pipe buffer never exits otherwise.
        var data = Data()
        let read = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            data = pipe.fileHandleForReading.readDataToEndOfFile()
            read.signal()
        }
        var finished = read.wait(timeout: .now() + max(0, deadline.timeIntervalSinceNow)) == .success
        // A tool can close its output and still not exit, so the exit is held to the same deadline.
        while finished, process.isRunning {
            if Date() >= deadline { finished = false } else { usleep(5_000) }
        }
        if !finished {
            process.terminate()
            // Ending the tool closes its output, so whatever it wrote can still be collected.
            guard read.wait(timeout: .now() + 1) == .success else { return .failed }
        }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return Output(ok: finished && process.terminationStatus == 0, text: text)
    }

    /// The one door to the Bluetooth helper. It stays shut until macOS has granted access, because a helper
    /// started before that hangs on the permission question.
    static func blueutil(_ args: [String], until deadline: Date, epoch: Int? = nil,
                         evenIfSuspended: Bool = false, interactive: Bool = false) -> Output {
        guard let tool, access == .allowed else { return .failed }
        return run(tool, args, until: deadline, epoch: epoch, evenIfSuspended: evenIfSuspended, interactive: interactive)
    }

    static func blueutil(_ args: [String], timeout: TimeInterval) -> Output {
        blueutil(args, until: Date().addingTimeInterval(timeout))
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

    /// Shows the system's Bluetooth permission prompt.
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

    /// Every device this Mac holds a pairing for, by normalised address. Nil when the helper could not answer,
    /// which is not the same as "none".
    static func links(until deadline: Date, evenIfSuspended: Bool = false) -> [String: Link]? {
        let out = blueutil(["--paired", "--format", "json"], until: deadline, evenIfSuspended: evenIfSuspended)
        guard out.ok, let list = try? JSONSerialization.jsonObject(with: Data(out.text.utf8)) as? [[String: Any]] else { return nil }
        var links: [String: Link] = [:]
        for item in list {
            guard let address = item["address"] as? String else { continue }
            links[normalise(address)] = Link(paired: item["paired"] as? Bool ?? true, connected: item["connected"] as? Bool ?? false)
        }
        return links
    }

    /// Remembers an Apple keyboard, mouse or trackpad connected to this Mac, for each kind that has none yet.
    /// A kind that is already enrolled is never replaced here, and a forgotten device is not enrolled again:
    /// a visitor's keyboard must not become the one that gets released.
    static func learn() {
        guard Device.allCases.contains(where: { $0.address == nil || !$0.hasName }) else { return }
        let out = run("/usr/sbin/system_profiler", ["SPBluetoothDataType", "-json"], until: Date().addingTimeInterval(20))
        guard out.ok,
              let root = try? JSONSerialization.jsonObject(with: Data(out.text.utf8)) as? [String: Any],
              let section = (root["SPBluetoothDataType"] as? [[String: Any]])?.first,
              let connected = section["device_connected"] as? [[String: Any]] else { return }
        let ignored = Device.ignored
        for entry in connected {
            for (name, value) in entry {
                guard let info = value as? [String: Any],
                      info["device_vendorID"] as? String == "0x004C",
                      let kind = (info["device_minorType"] as? String)?.lowercased(),
                      let device = Device(rawValue: kind),
                      let raw = info["device_address"] as? String else { continue }
                let address = normalise(raw)
                if device.address == nil, !ignored.contains(address) {
                    device.address = address
                    device.name = name
                    log("learned the \(device.noun)")
                } else if device.address == address, !device.hasName {
                    device.name = name
                }
            }
        }
    }

    // MARK: Release and take

    struct ReleaseReport {
        /// Devices this Mac still holds a pairing for after the release.
        var stillHeld: [Device]
        /// False when the pairing list could not be read afterwards, so nothing is known either way.
        var verified: Bool
    }

    /// Removes this Mac's pairing for every given device at once, then checks what is left. Nothing in here
    /// starts or keeps running past the cutoff.
    static func release(_ devices: [Device], until cutoff: Date, evenIfSuspended: Bool = false) -> ReleaseReport {
        // The addresses are read once, so a device forgotten meanwhile is still checked under the address that was unpaired.
        let targets = devices.compactMap { device in device.address.map { (device, normalise($0)) } }
        // The check afterwards needs its own share of the time.
        let unpairCutoff = cutoff.addingTimeInterval(-4)
        let group = DispatchGroup()
        for (_, address) in targets {
            DispatchQueue.global(qos: .userInitiated).async(group: group) {
                _ = blueutil(["--unpair", address], until: unpairCutoff, evenIfSuspended: evenIfSuspended)
            }
        }
        _ = group.wait(timeout: .now() + max(0, unpairCutoff.timeIntervalSinceNow))
        Thread.sleep(forTimeInterval: 0.5)
        guard let links = links(until: cutoff, evenIfSuspended: evenIfSuspended) else {
            return ReleaseReport(stillHeld: [], verified: false)
        }
        let held = targets.filter { links[$0.1]?.paired == true }.map(\.0)
        return ReleaseReport(stillHeld: held, verified: true)
    }

    enum Connection { case connected, absent, unknown }

    private static func connection(_ address: String, epoch: Int, until deadline: Date) -> Connection {
        let out = blueutil(["--is-connected", address], until: min(deadline, Date().addingTimeInterval(5)), epoch: epoch)
        guard out.ok else { return .unknown }
        return out.text == "1" ? .connected : .absent
    }

    enum Attempt {
        case connected, failed
        /// The device asked for a PIN or a number to be confirmed. This app never answers that for the user.
        case asksForCode
    }

    /// One try at pairing and connecting a device. Every helper call is tied to the epoch the take began in.
    static func attempt(_ device: Device, epoch: Int, until deadline: Date) -> Attempt {
        guard let address = device.address.map(normalise) else { return .failed }
        // Looked up fresh on every try: the device may have come back by itself since the take began, and
        // the unpair below would cut a working device off. No answer means nothing is touched.
        switch connection(address, epoch: epoch, until: deadline) {
        case .connected: return .connected
        case .unknown: return .failed
        case .absent: break
        }
        func cutoff(_ seconds: TimeInterval) -> Date { min(deadline, Date().addingTimeInterval(seconds)) }
        // A stale record from the last visit blocks a fresh pairing.
        _ = blueutil(["--unpair", address], until: cutoff(5), epoch: epoch)
        Thread.sleep(forTimeInterval: 1)
        let pairing = blueutil(["--pair", address], until: cutoff(15), epoch: epoch, interactive: true)
        let asked = ["pin code", "display number", "input pin", "input passkey"]
        if asked.contains(where: pairing.text.lowercased().contains) {
            log("take \(device.noun): the device asked for a code, which LidRelay does not answer")
            return .asksForCode
        }
        _ = blueutil(["--connect", address], until: cutoff(10), epoch: epoch)
        Thread.sleep(forTimeInterval: 1)
        return connection(address, epoch: epoch, until: deadline) == .connected ? .connected : .failed
    }

    static func batteryLevels() -> [Device: Int] {
        let out = run("/usr/sbin/ioreg", ["-r", "-l", "-k", "BatteryPercent"], until: Date().addingTimeInterval(5)).text
        var levels: [Device: Int] = [:]
        var address: String?
        var percent: Int?
        func flush() {
            if let address, let percent, let device = Device.known.first(where: { $0.address.map(normalise) == address }) {
                levels[device] = percent
            }
            address = nil
            percent = nil
        }
        for line in out.split(separator: "\n") {
            if line.contains("+-o") { flush() }
            if line.contains("\"DeviceAddress\""), let value = line.split(separator: "=").last {
                address = normalise(value.trimmingCharacters(in: CharacterSet(charactersIn: " \"")))
            }
            if line.contains("\"BatteryPercent\""), let value = line.split(separator: "=").last {
                percent = Int(value.trimmingCharacters(in: .whitespaces))
            }
        }
        flush()
        return levels
    }
}
