import AppKit
import Combine
import ServiceManagement

enum Activity: Equatable {
    case idle, taking, releasing, failed
}

final class Switcher: ObservableObject {
    static let shared = Switcher()

    @Published private(set) var known: [Device] = Device.known
    @Published private(set) var here: Set<Device> = []
    @Published private(set) var battery: [Device: Int] = [:]
    @Published private(set) var bluetoothOn = true
    @Published private(set) var activity: Activity = .idle
    @Published var releaseOnSleep: Bool { didSet { UserDefaults.standard.set(releaseOnSleep, forKey: "releaseOnSleep") } }
    @Published var takeOnWake: Bool { didSet { UserDefaults.standard.set(takeOnWake, forKey: "takeOnWake") } }

    @Published var opensAtLogin = SMAppService.mainApp.status == .enabled {
        didSet {
            guard opensAtLogin != (SMAppService.mainApp.status == .enabled) else { return }
            do {
                if opensAtLogin { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                log("open at login: \(error.localizedDescription)")
                opensAtLogin = SMAppService.mainApp.status == .enabled
            }
        }
    }

    let hud = HUDController()
    private let work = DispatchQueue(label: "lidrelay.bluetooth")
    private let power = PowerWatcher()
    private var hotKey: HotKey?
    private var timer: Timer?
    private var ticks = 0

    private init() {
        UserDefaults.standard.register(defaults: ["releaseOnSleep": true, "takeOnWake": true])
        releaseOnSleep = UserDefaults.standard.bool(forKey: "releaseOnSleep")
        takeOnWake = UserDefaults.standard.bool(forKey: "takeOnWake")
    }

    func start() {
        power.onWillSleep = { [weak self] in self?.releaseForSleep() }
        power.onScreenWake = { [weak self] in self?.wake() }
        power.start()
        hud.onTap = { [weak self] phase in
            if phase == .bluetoothOff { self?.turnBluetoothOn(thenTake: true) }
        }
        hotKey = HotKey { [weak self] in self?.toggle() }
        work.async {
            Bluetooth.learn()
            let state = Self.read(battery: false)
            log("start: helper=\(Bluetooth.tool ?? "missing") bluetooth=\(state.bluetoothOn) known=\(state.known.map(\.noun)) here=\(state.here.map(\.noun).sorted())")
        }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.refresh() }
    }

    // MARK: What the menu shows

    private var present: [Device] { known.filter(here.contains) }
    private var away: [Device] { known.filter { !here.contains($0) } }

    private func sentence(_ devices: [Device], _ place: String, capitalised: Bool = true) -> String {
        let names = Device.list(devices)
        let subject = capitalised ? names.prefix(1).uppercased() + names.dropFirst() : names
        return subject + (devices.count > 1 ? " are " : " is ") + place
    }

    var statusLine: String {
        if Bluetooth.tool == nil { return "blueutil is missing. Install it with: brew install blueutil" }
        if !bluetoothOn { return "Bluetooth is off on this Mac" }
        if known.isEmpty { return "Connect your Magic Keyboard or Mouse to this Mac once" }
        if away.isEmpty { return sentence(present, "on this Mac") }
        if present.isEmpty { return sentence(away, "away") }
        return sentence(present, "on this Mac") + ", " + sentence(away, "away", capitalised: false)
    }

    var showsPrimary: Bool { !bluetoothOn || !known.isEmpty }

    var primaryLabel: String {
        if !bluetoothOn { return "Turn Bluetooth on" }
        switch activity {
        case .taking: return "Taking…"
        case .releasing: return "Releasing…"
        default: return here.isEmpty ? "Take to this Mac" : "Release to the other Mac"
        }
    }

    func label(for device: Device) -> String {
        guard here.contains(device) else { return "Take the \(device.noun)" }
        if let level = battery[device] { return "Release the \(device.noun) (\(level)%)" }
        return "Release the \(device.noun)"
    }

    var isBusy: Bool { activity == .taking || activity == .releasing }
    var demoDevices: [Device] { known.isEmpty ? [.keyboard, .mouse] : known }

    // MARK: Actions

    func toggle() {
        if !bluetoothOn { return turnBluetoothOn(thenTake: false) }
        if here.isEmpty { take(away) } else { release(present) }
    }

    func toggle(_ device: Device) {
        if here.contains(device) { release([device]) } else { take([device]) }
    }

    func take(_ devices: [Device]) {
        guard !isBusy, !devices.isEmpty else { return }
        activity = .taking
        work.async {
            guard Bluetooth.isOn else {
                let state = Self.read(battery: false)
                DispatchQueue.main.async {
                    self.apply(state)
                    self.activity = .idle
                    self.hud.show(.bluetoothOff, devices)
                }
                return
            }
            let missing = devices.filter { !Bluetooth.isHere($0) }
            guard !missing.isEmpty else {
                let state = Self.read(battery: true)
                DispatchQueue.main.async {
                    self.apply(state)
                    self.activity = .idle
                }
                return
            }
            DispatchQueue.main.async { self.hud.show(.taking, missing) }
            let failed = missing.filter { !Bluetooth.take($0) }
            let state = Self.read(battery: true)
            DispatchQueue.main.async {
                self.apply(state)
                if failed.isEmpty {
                    self.activity = .idle
                    self.hud.show(.arrived, missing)
                } else {
                    self.activity = .failed
                    self.hud.show(.failed, failed)
                }
            }
        }
    }

    func release(_ devices: [Device]) {
        guard !isBusy, !devices.isEmpty else { return }
        activity = .releasing
        hud.show(.released, devices)
        work.async {
            devices.forEach(Bluetooth.release)
            Thread.sleep(forTimeInterval: 1)
            let state = Self.read(battery: false)
            DispatchQueue.main.async {
                self.apply(state)
                self.activity = .idle
            }
        }
    }

    func turnBluetoothOn(thenTake: Bool) {
        guard !isBusy else { return }
        work.async {
            Bluetooth.turnOn()
            // Devices this Mac still holds reconnect by themselves once the radio is back.
            Thread.sleep(forTimeInterval: 4)
            let state = Self.read(battery: true)
            log("bluetooth turned on: \(state.bluetoothOn)")
            DispatchQueue.main.async {
                self.apply(state)
                if thenTake, state.bluetoothOn { self.take(self.away) }
            }
        }
    }

    private func releaseForSleep() {
        guard releaseOnSleep, !here.isEmpty else { return }
        let started = Date()
        here.forEach(Bluetooth.release)
        log(String(format: "sleep: released %d device(s) in %.2f s", here.count, Date().timeIntervalSince(started)))
        here = []
    }

    private func wake() {
        log("screen wake: takeOnWake=\(takeOnWake)")
        guard takeOnWake, !known.isEmpty else { return refresh() }
        take(known)
    }

    // MARK: State

    private struct Snapshot {
        var known: [Device]
        var here: Set<Device>
        var battery: [Device: Int]?
        var bluetoothOn: Bool
    }

    private static func read(battery: Bool) -> Snapshot {
        let on = Bluetooth.isOn
        let known = Device.known
        let here = on ? Set(known.filter(Bluetooth.isHere)) : []
        let levels = battery ? (here.isEmpty ? [:] : Bluetooth.batteryLevels()) : nil
        return Snapshot(known: known, here: here, battery: levels, bluetoothOn: on)
    }

    private func apply(_ state: Snapshot) {
        if known != state.known { known = state.known }
        if here != state.here { here = state.here }
        if bluetoothOn != state.bluetoothOn { bluetoothOn = state.bluetoothOn }
        let levels = (state.battery ?? battery).filter { state.here.contains($0.key) }
        if battery != levels { battery = levels }
    }

    private func refresh() {
        guard !isBusy else { return }
        // Once a minute: pick up a new or replaced device, and read the batteries.
        let slow = ticks % 12 == 0
        ticks += 1
        work.async {
            if slow { Bluetooth.learn() }
            let state = Self.read(battery: slow)
            DispatchQueue.main.async {
                guard !self.isBusy else { return }
                self.apply(state)
                if self.activity == .failed, !state.here.isEmpty { self.activity = .idle }
            }
        }
    }
}
