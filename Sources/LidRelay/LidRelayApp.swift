import AppKit
import SwiftUI

enum Project {
    static let page = URL(string: "https://github.com/karanb192/lidrelay")!
}

struct LidRelayApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var switcher = Switcher.shared

    var body: some Scene {
        MenuBarExtra {
            Text(switcher.statusLine)
            if switcher.showsPrimary {
                Button(switcher.primaryLabel) { switcher.toggle() }
                    .disabled(switcher.isBusy)
            }
            if switcher.offersRelease {
                Button("Release to the other Mac") { switcher.release(switcher.known) }
                    .disabled(switcher.isBusy)
            }
            if switcher.bluetoothOn, switcher.known.count > 1 {
                Divider()
                ForEach(switcher.known) { device in
                    Button(switcher.label(for: device)) { switcher.toggle(device) }
                        .disabled(switcher.isBusy)
                    if switcher.isIdle(device) {
                        Button("Release the \(device.noun)") { switcher.release([device]) }
                            .disabled(switcher.isBusy)
                    }
                }
            }
            Divider()
            Toggle(switcher.canReleaseOnSleep ? "Release when this Mac sleeps" : "Release when this Mac sleeps (unavailable)", isOn: $switcher.releaseOnSleep)
                .disabled(!switcher.canReleaseOnSleep)
            Toggle("Take when this Mac wakes", isOn: $switcher.takeOnWake)
            Toggle("Open at login", isOn: $switcher.opensAtLogin)
            Divider()
            if !switcher.known.isEmpty {
                Menu("Devices") {
                    ForEach(switcher.known) { device in
                        Button("Forget \(device.name)") { switcher.forget(device) }
                            .disabled(switcher.isBusy)
                    }
                    Divider()
                    Button("Find connected devices") { switcher.findDevices() }
                }
            } else if switcher.bluetoothOn {
                Button("Find connected devices") { switcher.findDevices() }
            }
            Button("Play the arrival animation") { switcher.hud.show(.arrived, switcher.demoDevices) }
            Button("LidRelay on GitHub") { NSWorkspace.shared.open(Project.page) }
            Button("Quit LidRelay") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        } label: {
            switch switcher.activity {
            case .taking, .releasing: Image(systemName: "arrow.left.arrow.right")
            case .failed: Image(systemName: "exclamationmark.triangle")
            case .idle: Image(nsImage: MenuIcon.image(switcher.known, here: switcher.here, bluetoothOn: switcher.bluetoothOn))
            }
        }
        .menuBarExtraStyle(.menu)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        Switcher.shared.start()
        if CommandLine.arguments.contains("--preview") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                Switcher.shared.hud.show(.arrived, Switcher.shared.demoDevices)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        log("quit")
    }
}
