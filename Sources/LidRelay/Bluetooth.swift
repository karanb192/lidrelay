import CoreBluetooth
import Foundation
import LidRelayCore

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

    typealias Output = HelperRunner.Output

    /// Tools print addresses with dashes or colons and in either case; every comparison goes through this.
    static func normalise(_ address: String) -> String {
        address.lowercased().replacingOccurrences(of: ":", with: "-")
    }

    // MARK: Running the helper

    static let runner = HelperRunner()

    // Two doors to the Bluetooth helper, and both stay shut until macOS has granted access, because a helper
    // started before that hangs on the permission question.

    /// Reads state. Changes nothing, so it needs no ticket.
    static func query(_ args: [String], until deadline: Date, duringSleep: Bool = false) -> Output {
        guard let tool, access == .allowed else { return .failed }
        return runner.query(tool, args, until: deadline, duringSleep: duringSleep)
    }

    /// Changes a pairing, a connection or the radio. The ticket is the gate ticket of the operation that asked,
    /// and the helper is not started once a sleep has made that ticket stale.
    static func change(_ args: [String], ticket: Int, until deadline: Date,
                       duringSleep: Bool = false, interactive: Bool = false) -> Output {
        guard let tool, access == .allowed else { return .failed }
        return runner.change(tool, args, ticket: ticket, until: deadline, duringSleep: duringSleep, interactive: interactive)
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
        let out = query(["--power"], until: Date().addingTimeInterval(5))
        guard out.ok else { return .unknown }
        switch out.text {
        case "1": return .on
        case "0": return .off
        default: return .unknown
        }
    }

    static func turnOn(ticket: Int) {
        _ = change(["--power", "1"], ticket: ticket, until: Date().addingTimeInterval(8))
    }

    struct Link {
        var paired: Bool
        var connected: Bool
    }

    /// Every device this Mac holds a pairing for, by normalised address. Nil when the helper could not answer,
    /// which is not the same as "none".
    static func links(until deadline: Date, duringSleep: Bool = false) -> [String: Link]? {
        let out = query(["--paired", "--format", "json"], until: deadline, duringSleep: duringSleep)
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
        let out = runner.query("/usr/sbin/system_profiler", ["SPBluetoothDataType", "-json"], until: Date().addingTimeInterval(20))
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
    /// starts or keeps running past the cutoff, and no unpair starts under a stale ticket.
    static func release(_ devices: [Device], ticket: Int, until cutoff: Date, duringSleep: Bool = false) -> ReleaseReport {
        // The addresses are read once, so a device forgotten meanwhile is still checked under the address that was unpaired.
        let targets = devices.compactMap { device in device.address.map { (device, normalise($0)) } }
        // The check afterwards needs its own share of the time.
        let unpairCutoff = cutoff.addingTimeInterval(-4)
        let group = DispatchGroup()
        for (_, address) in targets {
            DispatchQueue.global(qos: .userInitiated).async(group: group) {
                _ = change(["--unpair", address], ticket: ticket, until: unpairCutoff, duringSleep: duringSleep)
            }
        }
        _ = group.wait(timeout: .now() + max(0, unpairCutoff.timeIntervalSinceNow))
        Thread.sleep(forTimeInterval: 0.5)
        func held(_ links: [String: Link]) -> [Device] { targets.filter { links[$0.1]?.paired == true }.map(\.0) }
        // macOS answers an unpair before the device leaves the list, so the first reading can still show a
        // device that is already let go. A device counts as kept only if it is still listed a few seconds on.
        let checkCutoff = min(cutoff, Date().addingTimeInterval(4))
        let settled = Settle.read(
            until: checkCutoff, every: 0.4,
            { links(until: checkCutoff, duringSleep: duringSleep) },
            done: { held($0).isEmpty }
        )
        guard let settled else { return ReleaseReport(stillHeld: [], verified: false) }
        return ReleaseReport(stillHeld: held(settled), verified: true)
    }

    enum Connection { case connected, absent, unknown }

    private static func connection(_ address: String, until deadline: Date) -> Connection {
        let out = query(["--is-connected", address], until: min(deadline, Date().addingTimeInterval(5)))
        guard out.ok else { return .unknown }
        return out.text == "1" ? .connected : .absent
    }

    enum Attempt {
        case connected, failed
        /// The device asked for a PIN or a number to be confirmed. This app never answers that for the user.
        case asksForCode
    }

    /// One try at pairing and connecting a device, under the ticket of the take that asked for it.
    static func attempt(_ device: Device, ticket: Int, until deadline: Date) -> Attempt {
        guard let address = device.address.map(normalise) else { return .failed }
        // Looked up fresh on every try: the device may have come back by itself since the take began, and
        // the unpair below would cut a working device off. No answer means nothing is touched.
        switch connection(address, until: deadline) {
        case .connected: return .connected
        case .unknown: return .failed
        case .absent: break
        }
        func cutoff(_ seconds: TimeInterval) -> Date { min(deadline, Date().addingTimeInterval(seconds)) }
        // A pairing this Mac still holds may simply work: the device was asleep or out of range. It is tried
        // before anything is removed, so a take does not throw away a pairing it could have used.
        // As above, no answer is not a no: only a pairing or a connection that was read as absent is acted on.
        guard let held = links(until: cutoff(5)) else { return .failed }
        if held[address]?.paired == true {
            _ = change(["--connect", address], ticket: ticket, until: cutoff(10))
            Thread.sleep(forTimeInterval: 1)
            switch connection(address, until: deadline) {
            case .connected: return .connected
            case .unknown: return .failed
            case .absent: log("take \(device.noun): the pairing held here did not connect, pairing again")
            }
        }
        // A stale record from the last visit blocks a fresh pairing.
        _ = change(["--unpair", address], ticket: ticket, until: cutoff(5))
        Thread.sleep(forTimeInterval: 1)
        let pairing = change(["--pair", address], ticket: ticket, until: cutoff(15), interactive: true)
        let asked = ["pin code", "display number", "input pin", "input passkey"]
        if asked.contains(where: pairing.text.lowercased().contains) {
            log("take \(device.noun): the device asked for a code, which LidRelay does not answer")
            return .asksForCode
        }
        _ = change(["--connect", address], ticket: ticket, until: cutoff(10))
        Thread.sleep(forTimeInterval: 1)
        return connection(address, until: deadline) == .connected ? .connected : .failed
    }

    static func batteryLevels() -> [Device: Int] {
        let out = runner.query("/usr/sbin/ioreg", ["-r", "-l", "-k", "BatteryPercent"], until: Date().addingTimeInterval(5)).text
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
