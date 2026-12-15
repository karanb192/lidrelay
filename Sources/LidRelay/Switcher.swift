import AppKit
import Combine
import LidRelayCore
import ServiceManagement

enum Activity: Equatable {
    case idle, taking, releasing, failed
}

enum Radio: Equatable {
    case on, off
    /// macOS has not granted this app Bluetooth access.
    case noAccess
    /// The helper is missing or did not answer.
    case unknown
}

final class Switcher: ObservableObject {
    static let shared = Switcher()

    @Published private(set) var known: [Device] = Device.known
    /// Connected to this Mac right now.
    @Published private(set) var here: Set<Device> = []
    /// Paired with this Mac, connected or not. This is what a release has to undo.
    @Published private(set) var held: Set<Device> = []
    /// False until the pairing list has been read with Bluetooth on, and again whenever it cannot be read.
    /// An empty `held` then means "not known", not "nothing paired".
    private var heldIsKnown = false
    @Published private(set) var battery: [Device: Int] = [:]
    @Published private(set) var radio: Radio = .on
    @Published private(set) var activity: Activity = .idle
    @Published private(set) var canReleaseOnSleep = true
    @Published var releaseOnSleep: Bool {
        didSet {
            UserDefaults.standard.set(releaseOnSleep, forKey: "releaseOnSleep")
            log("setting: releaseOnSleep=\(releaseOnSleep)")
        }
    }
    @Published var takeOnWake: Bool {
        didSet {
            UserDefaults.standard.set(takeOnWake, forKey: "takeOnWake")
            log("setting: takeOnWake=\(takeOnWake)")
        }
    }
    @Published var opensAtLogin = SMAppService.mainApp.status == .enabled {
        didSet {
            guard opensAtLogin != (SMAppService.mainApp.status == .enabled) else { return }
            do {
                if opensAtLogin { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                log("open at login: \(error.localizedDescription)")
            }
            let enabled = SMAppService.mainApp.status == .enabled
            if opensAtLogin != enabled {
                log("open at login: not enabled, status \(SMAppService.mainApp.status.rawValue)")
                opensAtLogin = enabled
            }
        }
    }

    let hud = HUDController()
    private let work = DispatchQueue(label: "lidrelay.bluetooth")
    private let power = PowerWatcher()
    private var hotKey: HotKey?
    private var timer: Timer?
    private var ticks = 0
    private var refreshing = false
    /// Who may start Bluetooth work, and when. Only touched on the main thread.
    private var gate = Gate()
    private var invitation = StarInvitation(
        arrivals: UserDefaults.standard.integer(forKey: "arrivals"),
        invited: UserDefaults.standard.bool(forKey: "starInvited")
    )

    private init() {
        UserDefaults.standard.register(defaults: ["releaseOnSleep": true, "takeOnWake": true])
        releaseOnSleep = UserDefaults.standard.bool(forKey: "releaseOnSleep")
        takeOnWake = UserDefaults.standard.bool(forKey: "takeOnWake")
    }

    func start() {
        power.onWillSleep = { [weak self] in self?.releaseForSleep() }
        power.onDidWake = { Bluetooth.runner.resume() }
        power.onScreenWake = { [weak self] in self?.wake() }
        power.start()
        canReleaseOnSleep = power.isWatchingSleep
        hud.onTap = { [weak self] phase in
            switch phase {
            case .bluetoothOff: self?.turnBluetoothOn(thenTake: true)
            case .starAsk: NSWorkspace.shared.open(Project.page)
            default: break
            }
        }
        hotKey = HotKey { [weak self] in self?.toggle() }
        if Bluetooth.access == .undetermined {
            Bluetooth.requestAccess { [weak self] in self?.refresh() }
        }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unbundled"
        log("start: version=\(version) helper=\(Bluetooth.tool == nil ? "missing" : "found") access=\(Bluetooth.access) sleepWatch=\(power.isWatchingSleep) releaseOnSleep=\(releaseOnSleep) takeOnWake=\(takeOnWake)")
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.refresh() }
    }

    // MARK: What the menu shows

    var bluetoothOn: Bool { radio == .on }
    private var present: [Device] { known.filter(here.contains) }
    private var idle: [Device] { known.filter(isIdle) }
    private var away: [Device] { known.filter { !held.contains($0) && !here.contains($0) } }

    private func sentence(_ devices: [Device], _ place: String, capitalised: Bool) -> String {
        let names = Device.list(devices)
        let subject = capitalised ? names.prefix(1).uppercased() + names.dropFirst() : names
        return subject + (devices.count > 1 ? " are " : " is ") + place
    }

    var statusLine: String {
        switch radio {
        case .noAccess: return "LidRelay needs Bluetooth access"
        case .off: return "Bluetooth is off on this Mac"
        case .unknown: return Bluetooth.tool == nil ? "The Bluetooth helper is missing from this build" : "Bluetooth is not answering"
        case .on: break
        }
        if known.isEmpty { return "Connect your Magic Keyboard or Mouse to this Mac once" }
        let parts: [([Device], String)] = [
            (present, "on this Mac"),
            (idle, "paired here but not connected"),
            (away, "away"),
        ]
        var line = ""
        for (devices, place) in parts where !devices.isEmpty {
            line += (line.isEmpty ? "" : ", ") + sentence(devices, place, capitalised: line.isEmpty)
        }
        return line
    }

    var showsPrimary: Bool { radio != .on ? radio != .unknown : !known.isEmpty }

    var primaryLabel: String {
        switch radio {
        case .noAccess: return "Allow Bluetooth…"
        case .off: return "Turn Bluetooth on"
        case .unknown, .on: break
        }
        switch activity {
        case .taking: return "Taking…"
        case .releasing: return "Releasing…"
        default: return here.isEmpty ? "Take to this Mac" : "Release to the other Mac"
        }
    }

    /// Nothing is connected, yet this Mac still holds a pairing. The first line takes, so releasing gets a line of its own.
    var offersRelease: Bool { radio == .on && here.isEmpty && !held.isEmpty }

    func label(for device: Device) -> String {
        guard here.contains(device) else { return "Take the \(device.noun)" }
        if let level = battery[device] { return "Release the \(device.noun) (\(level)%)" }
        return "Release the \(device.noun)"
    }

    /// Paired with this Mac but not connected. Such a device can be taken or released, so it gets both lines.
    func isIdle(_ device: Device) -> Bool { held.contains(device) && !here.contains(device) }

    var isBusy: Bool { activity == .taking || activity == .releasing }
    var demoDevices: [Device] { known.isEmpty ? [.keyboard, .mouse] : known }

    // MARK: Actions

    func toggle() {
        switch radio {
        case .noAccess: return askForAccess()
        case .off: return turnBluetoothOn(thenTake: false)
        case .unknown: return
        case .on: break
        }
        if here.isEmpty { take(known) } else { release(known) }
    }

    func toggle(_ device: Device) {
        if here.contains(device) { release([device]) } else { take([device]) }
    }

    /// Queued behind any release or take, so an operation never sees its device vanish half way.
    func forget(_ device: Device) {
        work.async {
            device.forget()
            log("forgot the \(device.noun)")
            let state = Self.read(battery: false)
            DispatchQueue.main.async { self.apply(state) }
        }
    }

    /// Enrols whatever is connected now, including a device that was forgotten earlier.
    func findDevices() {
        work.async {
            Device.clearIgnored()
            Bluetooth.learn()
            let state = Self.read(battery: true)
            DispatchQueue.main.async { self.apply(state) }
        }
    }

    private func askForAccess() {
        if Bluetooth.access == .undetermined {
            Bluetooth.requestAccess { [weak self] in self?.refresh() }
        } else if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth") {
            NSWorkspace.shared.open(url)
        }
    }

    /// The invitation is recorded before it is shown, so it can be lost but never shown twice.
    private func countArrival() {
        let due = invitation.arrival()
        UserDefaults.standard.set(invitation.arrivals, forKey: "arrivals")
        UserDefaults.standard.set(invitation.invited, forKey: "starInvited")
        if due { hud.inviteAfterArrival = true }
    }

    /// Ends an operation, then runs a wake that arrived while it was busy.
    private func finish(_ result: Activity) {
        activity = result
        guard gate.end() else { return }
        log("queued wake: running now")
        takeAfterWake()
    }

    func take(_ devices: [Device]) {
        guard !devices.isEmpty, let ticket = gate.begin() else { return }
        activity = .taking
        work.async {
            let before = Self.read(battery: false)
            guard before.radio == .on else {
                log(Bluetooth.runner.isLive(ticket) ? "take: not tried, bluetooth=\(before.radio)" : "take: cut off by sleep before the first try")
                DispatchQueue.main.async {
                    self.apply(before)
                    if before.radio == .off { self.hud.show(.bluetoothOff, devices) }
                    self.finish(.idle)
                }
                return
            }
            let missing = devices.filter { !before.here.contains($0) }
            guard !missing.isEmpty else {
                log("take: nothing to take, \(Device.list(devices)) already connected")
                DispatchQueue.main.async {
                    self.apply(before)
                    self.finish(.idle)
                }
                return
            }
            // Written before the first try, so a take that a sleep or a quit cuts off still leaves a line.
            log("take: trying \(Device.list(missing))")
            DispatchQueue.main.async { self.hud.show(.taking, missing) }
            // One budget for the whole take, so a device that never answers cannot hold the controls for minutes.
            // Every device gets a try in each round, so one that never answers cannot starve the others.
            let deadline = Date().addingTimeInterval(min(110, 35 * Double(missing.count)))
            var failed = missing
            var asking: [Device] = []
            var round = 0
            while !failed.isEmpty, Date() < deadline, Bluetooth.runner.isLive(ticket) {
                round += 1
                if round > 1 { Thread.sleep(forTimeInterval: 2) }
                failed = failed.filter { device in
                    switch Bluetooth.attempt(device, ticket: ticket, until: deadline) {
                    case .connected: return false
                    case .failed: return true
                    case .asksForCode:
                        asking.append(device)
                        return false
                    }
                }
            }
            let arrived = failed.isEmpty && asking.isEmpty
            if !arrived, !Bluetooth.runner.isLive(ticket) {
                // A sleep stopped the tries, which is not the same as the devices refusing.
                log("take: cut off by sleep in round \(round), not connected yet: \(Device.list(failed + asking))")
            } else {
                log("take: \(Device.list(missing)), round \(round), " + (arrived ? "all connected" : "not connected: \(Device.list(failed + asking))"))
            }
            let state = Self.read(battery: true)
            DispatchQueue.main.async {
                if !self.gate.isCurrent(ticket) {
                    // Sleep cut in; the next wake starts again.
                    self.hud.dismiss()
                    self.finish(.idle)
                    return
                }
                self.apply(state)
                if !asking.isEmpty {
                    self.hud.show(.asksForCode, asking)
                    self.finish(.failed)
                } else if failed.isEmpty {
                    self.countArrival()
                    self.hud.show(.arrived, missing)
                    self.finish(.idle)
                } else {
                    self.hud.show(.failed, failed)
                    self.finish(.failed)
                }
            }
        }
    }

    func release(_ devices: [Device]) {
        guard !devices.isEmpty, let ticket = gate.begin() else { return }
        activity = .releasing
        let heldBefore = heldIsKnown ? held : nil
        work.async {
            let report = Bluetooth.release(devices, ticket: ticket, until: Date().addingTimeInterval(12))
            // Asked before the state is read again: a sleep that starts after the release is not a cut-off release.
            let wasLive = Bluetooth.runner.isLive(ticket)
            let state = Self.read(battery: false)
            // A sleep that cut in stopped the unpairs part way, so the report describes the sleep's work, not this release.
            log(wasLive
                ? "release: \(Self.describe(report, of: devices, heldBefore: heldBefore))"
                : "release: cut off by sleep")
            DispatchQueue.main.async {
                if !self.gate.isCurrent(ticket) {
                    // Sleep cut in. What it did is in its own log line; this stale result is not shown.
                    self.finish(.idle)
                    return
                }
                self.apply(state)
                if !report.verified {
                    self.hud.show(.releaseUnverified, devices)
                    self.finish(.failed)
                } else if report.stillHeld.isEmpty {
                    self.hud.show(.released, devices)
                    self.finish(.idle)
                } else {
                    self.hud.show(.releaseFailed, report.stillHeld)
                    self.finish(.failed)
                }
            }
        }
    }

    func turnBluetoothOn(thenTake: Bool) {
        guard let ticket = gate.begin() else { return }
        work.async {
            Bluetooth.turnOn(ticket: ticket)
            // Devices this Mac still holds reconnect by themselves once the radio is back.
            Thread.sleep(forTimeInterval: 4)
            let state = Self.read(battery: true)
            log("bluetooth turned on: \(state.radio == .on)")
            DispatchQueue.main.async {
                self.apply(state)
                // A sleep since the click makes the follow-up take stale: the Mac released on the way down.
                let follow = thenTake && state.radio == .on && self.gate.isCurrent(ticket)
                self.finish(self.activity)
                if follow { self.take(self.known) }
            }
        }
    }

    /// Runs inside the sleep notice, before macOS is allowed to sleep. macOS waits about 30 seconds for the
    /// acknowledgement; everything here, the check included, ends by one 12 second cutoff.
    private func releaseForSleep() {
        let started = Date()
        // Every sleep ends the era, whatever the settings say: a take in flight, a wake queued behind it or a
        // release still waiting for its turn must not act once the Mac has been asleep.
        gate.sleep()
        Bluetooth.runner.suspend(epoch: gate.epoch)
        guard releaseOnSleep, !known.isEmpty, Bluetooth.access == .allowed else {
            let reason = !releaseOnSleep ? "release on sleep is off" : known.isEmpty ? "no device is known here" : "no Bluetooth access"
            return log("sleep: nothing released, \(reason)")
        }
        let devices = known
        let heldBefore = heldIsKnown ? held : nil
        let report = Bluetooth.release(devices, ticket: gate.epoch, until: started.addingTimeInterval(12), duringSleep: true)
        log(String(format: "sleep: %@ in %.2f s", Self.describe(report, of: devices, heldBefore: heldBefore), Date().timeIntervalSince(started)))
        // An unchecked release says nothing about the devices, so the last known state stays.
        guard report.verified else {
            // The unpairs ran, so the state from before no longer describes this Mac either.
            heldIsKnown = false
            return
        }
        here = Set(report.stillHeld).intersection(here)
        held = Set(report.stillHeld)
    }

    /// `heldBefore` is the pairing state this app last read, so a Mac that held nothing does not log a release.
    /// Nil when that state was never read or could not be: then the line says so.
    private static func describe(_ report: Bluetooth.ReleaseReport, of devices: [Device], heldBefore: Set<Device>?) -> String {
        guard report.verified else { return "asked to release \(Device.list(devices)), could not check the result" }
        let gone = devices.filter { !report.stillHeld.contains($0) }
        var parts: [String] = []
        if let heldBefore {
            let released = gone.filter(heldBefore.contains)
            let absent = gone.filter { !heldBefore.contains($0) }
            if !released.isEmpty { parts.append("released \(Device.list(released))") }
            if !absent.isEmpty { parts.append("not paired here at the last reading: \(Device.list(absent))") }
        } else if !gone.isEmpty {
            parts.append("\(Device.list(gone)) not paired now, not known whether paired before")
        }
        if !report.stillHeld.isEmpty { parts.append("STILL PAIRED: \(Device.list(report.stillHeld))") }
        return parts.joined(separator: "; ")
    }

    private func wake() {
        Bluetooth.runner.resume()
        log("screen wake: takeOnWake=\(takeOnWake)")
        takeAfterWake()
    }

    /// The work a screen wake asks for. A wake that arrived during another operation runs this later, once.
    private func takeAfterWake() {
        guard takeOnWake else { return refresh() }
        guard !known.isEmpty else {
            log("take: not tried, no device is known here")
            return refresh()
        }
        if gate.wake() { take(known) } else { log("take: waiting for the operation in progress") }
    }

    // MARK: State

    private struct Snapshot {
        var known: [Device]
        var here: Set<Device>
        var held: Set<Device>
        var battery: [Device: Int]?
        var radio: Radio
    }

    private static func read(battery: Bool) -> Snapshot {
        let known = Device.known
        var snapshot = Snapshot(known: known, here: [], held: [], battery: battery ? [:] : nil, radio: .unknown)
        // Asking the helper before access is granted would hang on the permission prompt.
        guard Bluetooth.access == .allowed else {
            snapshot.radio = .noAccess
            return snapshot
        }
        switch Bluetooth.power {
        case .off:
            snapshot.radio = .off
            return snapshot
        case .unknown:
            return snapshot
        case .on:
            break
        }
        guard let links = Bluetooth.links(until: Date().addingTimeInterval(6)) else { return snapshot }
        snapshot.radio = .on
        for device in known {
            guard let address = device.address, let link = links[Bluetooth.normalise(address)] else { continue }
            if link.paired { snapshot.held.insert(device) }
            if link.connected { snapshot.here.insert(device) }
        }
        if battery, !snapshot.here.isEmpty { snapshot.battery = Bluetooth.batteryLevels() }
        return snapshot
    }

    private func apply(_ state: Snapshot) {
        if known != state.known { known = state.known }
        if radio != state.radio || (state.radio != .unknown && (here != state.here || held != state.held)) {
            log("state: bluetooth=\(state.radio) connected=\(state.known.filter(state.here.contains).map(\.noun)) paired=\(state.known.filter(state.held.contains).map(\.noun))")
        }
        if radio != state.radio { radio = state.radio }
        // A helper that did not answer says nothing about the devices, so the last known state stays.
        guard state.radio != .unknown else {
            heldIsKnown = false
            return
        }
        heldIsKnown = state.radio == .on
        if here != state.here { here = state.here }
        if held != state.held { held = state.held }
        let levels = (state.battery ?? battery).filter { state.here.contains($0.key) }
        if battery != levels { battery = levels }
    }

    private func refresh() {
        // One refresh at a time: a slow helper must not let them pile up behind each other.
        guard !gate.isBusy, !refreshing else { return }
        refreshing = true
        // Once a minute: pick up a newly connected device, and read the batteries.
        let slow = ticks % 12 == 0
        ticks += 1
        work.async {
            if slow { Bluetooth.learn() }
            let state = Self.read(battery: slow)
            DispatchQueue.main.async {
                self.refreshing = false
                guard !self.gate.isBusy else { return }
                self.apply(state)
                if self.activity == .failed, !state.here.isEmpty { self.activity = .idle }
            }
        }
    }
}
