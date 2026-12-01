import Foundation

enum Device: String, CaseIterable, Identifiable {
    case keyboard, mouse, trackpad

    var id: String { rawValue }
    var noun: String { rawValue }

    /// Learned the first time the device is seen connected to this Mac, so nothing is typed in or hardcoded.
    var address: String? {
        get { UserDefaults.standard.string(forKey: "address.\(rawValue)") }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: "address.\(rawValue)") }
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

    @discardableResult
    static func run(_ path: String, _ args: [String], timeout: TimeInterval = 25) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return "" }

        // Drain the pipe while the tool runs: a tool that fills the pipe buffer never exits otherwise.
        var data = Data()
        let read = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            data = pipe.fileHandleForReading.readDataToEndOfFile()
            read.signal()
        }
        if read.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            return ""
        }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func blueutil(_ args: String...) -> String {
        guard let tool else { return "" }
        return run(tool, args)
    }

    static var isOn: Bool { blueutil("--power") != "0" }

    static func turnOn() {
        _ = blueutil("--power", "1")
    }

    /// Remembers every Apple keyboard, mouse and trackpad connected to this Mac right now.
    static func learn() {
        let out = run("/usr/sbin/system_profiler", ["SPBluetoothDataType", "-json"], timeout: 20)
        guard let root = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any],
              let section = (root["SPBluetoothDataType"] as? [[String: Any]])?.first,
              let connected = section["device_connected"] as? [[String: Any]] else { return }
        for entry in connected {
            for case let info as [String: Any] in entry.values {
                guard info["device_vendorID"] as? String == "0x004C",
                      let kind = (info["device_minorType"] as? String)?.lowercased(),
                      let device = Device(rawValue: kind),
                      let raw = info["device_address"] as? String else { continue }
                let address = raw.lowercased().replacingOccurrences(of: ":", with: "-")
                if device.address != address {
                    device.address = address
                    log("learned the \(device.noun)")
                }
            }
        }
    }

    static func isHere(_ device: Device) -> Bool {
        guard let address = device.address else { return false }
        return blueutil("--is-connected", address) == "1"
    }

    static func release(_ device: Device) {
        guard let address = device.address else { return }
        _ = blueutil("--unpair", address)
    }

    static func take(_ device: Device, tries: Int = 3) -> Bool {
        guard let address = device.address else { return false }
        if isHere(device) { return true }
        for attempt in 1...tries {
            // A stale record from the last visit blocks a fresh pairing.
            _ = blueutil("--unpair", address)
            Thread.sleep(forTimeInterval: 1)
            _ = blueutil("--pair", address)
            _ = blueutil("--connect", address)
            Thread.sleep(forTimeInterval: 1)
            if isHere(device) {
                log("take \(device.noun): connected on try \(attempt)")
                return true
            }
            Thread.sleep(forTimeInterval: 2)
        }
        log("take \(device.noun): failed after \(tries) tries")
        return false
    }

    static func batteryLevels() -> [Device: Int] {
        let out = run("/usr/sbin/ioreg", ["-r", "-l", "-k", "BatteryPercent"], timeout: 5)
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
