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

    /// Goes up every time sleep starts. Work that began under an older number may never start another
    /// helper, even after wake, so a take that sleep cut off cannot pair a device that was just released.
    static var currentEpoch: Int {
        lock.lock()
        defer { lock.unlock() }
        return epoch
    }

    /// Sleep is starting: stop every helper in flight and refuse new ones.
    static func suspend() {
        lock.lock()
        epoch += 1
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

    /// Runs a tool and returns its output, or `.failed` if it cannot start, exits non-zero, or is not done by the deadline.
    /// - Parameters:
    ///   - epoch: when given, the tool only starts if no sleep has begun since that epoch was read.
    ///   - input: text for the tool's standard input; without it the tool reads end-of-file.
    static func run(_ path: String, _ args: [String], until deadline: Date, epoch required: Int? = nil,
                    evenIfSuspended: Bool = false, input: String? = nil) -> Output {
        guard deadline > Date() else { return .failed }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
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
        }

        if let input { try? stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8)) }
        try? stdin.fileHandleForWriting.close()

        // Drain the pipe while the tool runs: a tool that fills the pipe buffer never exits otherwise.
        var data = Data()
        let read = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            data = pipe.fileHandleForReading.readDataToEndOfFile()
            read.signal()
        }
        if read.wait(timeout: .now() + max(0, deadline.timeIntervalSinceNow)) == .timedOut {
            process.terminate()
            return .failed
        }
        // A tool can close its output and still not exit, so the exit is held to the same deadline.
        while process.isRunning {
            if Date() >= deadline {
                process.terminate()
                return .failed
            }
            usleep(5_000)
        }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return Output(ok: process.terminationStatus == 0, text: text)
    }

    /// The one door to the Bluetooth helper. It stays shut until macOS has granted access, because a helper
    /// started before that hangs on the permission question.
    static func blueutil(_ args: [String], until deadline: Date, epoch: Int? = nil,
                         evenIfSuspended: Bool = false, input: String? = nil) -> Output {
        guard let tool, access == .allowed else { return .failed }
        return run(tool, args, until: deadline, epoch: epoch, evenIfSuspended: evenIfSuspended, input: input)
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

    static func isHere(_ device: Device, epoch: Int, until deadline: Date) -> Bool {
        guard let address = device.address else { return false }
        let out = blueutil(["--is-connected", normalise(address)], until: min(deadline, Date().addingTimeInterval(5)), epoch: epoch)
        return out.ok && out.text == "1"
    }

    /// One try at pairing and connecting a device. Every helper call is tied to the epoch the take began in.
    static func attempt(_ device: Device, epoch: Int, until deadline: Date) -> Bool {
        guard let address = device.address.map(normalise) else { return false }
        func step(_ args: [String], _ seconds: TimeInterval, input: String? = nil) {
            _ = blueutil(args, until: min(deadline, Date().addingTimeInterval(seconds)), epoch: epoch, input: input)
        }
        // A stale record from the last visit blocks a fresh pairing.
        step(["--unpair", address], 5)
        Thread.sleep(forTimeInterval: 1)
        // The helper asks "does the device show this number?" on its standard input. A keyboard or mouse has
        // no display to compare with, and macOS's own pairing accepts for such devices, so the answer is yes.
        step(["--pair", address], 15, input: "yes\n")
        step(["--connect", address], 10)
        Thread.sleep(forTimeInterval: 1)
        return isHere(device, epoch: epoch, until: deadline)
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
