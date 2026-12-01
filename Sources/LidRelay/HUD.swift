import AppKit
import SwiftUI

enum HUDPhase {
    case taking, arrived, released, failed, asksForCode, releaseFailed, releaseUnverified, bluetoothOff, starAsk

    var needsAttention: Bool { self != .taking && self != .arrived && self != .released && self != .starAsk }
    var takesClicks: Bool { needsAttention || self == .starAsk }
}

struct HUDMetrics {
    var notchHeight: CGFloat
    var notchWidth: CGFloat
    var menuBarHeight: CGFloat

    var hasNotch: Bool { notchHeight > 0 }

    init(screen: NSScreen) {
        notchHeight = screen.safeAreaInsets.top
        let left = screen.auxiliaryTopLeftArea?.width ?? 0
        let right = screen.auxiliaryTopRightArea?.width ?? 0
        notchWidth = notchHeight > 0 ? max(0, screen.frame.width - left - right) : 0
        menuBarHeight = screen.frame.maxY - screen.visibleFrame.maxY
    }

    var canvas: CGSize { CGSize(width: 640, height: (hasNotch ? notchHeight : menuBarHeight + 8) + 96) }
}

final class HUDModel: ObservableObject {
    @Published var shown = false
    @Published var phase: HUDPhase = .arrived
    @Published var devices: [Device] = [.keyboard, .mouse]
    @Published var glyphsIn = false
    @Published var litRows = 0
    @Published var mouseLit = false
    @Published var textIn = false
    @Published var breathing = false

    /// The resting frame of a phase, with no animation. Used for off-screen renders.
    func settle(_ phase: HUDPhase, _ devices: [Device]) {
        self.phase = phase
        self.devices = devices
        shown = true
        glyphsIn = true
        textIn = true
        breathing = false
        let lit = phase == .arrived
        litRows = lit ? 3 : 0
        mouseLit = lit
    }
}

struct HUDView: View {
    @ObservedObject var model: HUDModel
    var metrics: HUDMetrics
    @State private var pulse = false

    private var title: String {
        let names = Device.list(model.devices)
        switch model.phase {
        case .taking: return "Bringing your \(names) over"
        case .arrived: return names.prefix(1).uppercased() + names.dropFirst() + (model.devices.count > 1 ? " are here" : " is here")
        case .released: return "Released"
        case .failed: return "Couldn't reach your \(names)"
        case .asksForCode: return "Your \(names) \(model.devices.count > 1 ? "ask" : "asks") for a code"
        case .releaseFailed: return "Couldn't release your \(names)"
        case .releaseUnverified: return "Couldn't confirm the release"
        case .bluetoothOff: return "Bluetooth is off on this Mac"
        case .starAsk: return "If LidRelay saves you the cable, star it on GitHub"
        }
    }

    private var detail: String? {
        switch model.phase {
        case .released: return "Ready for your other Mac"
        case .failed: return "Your other Mac may still hold \(model.devices.count > 1 ? "them" : "it"). Release there, or use the cable."
        case .releaseFailed: return "This Mac still holds \(model.devices.count > 1 ? "them" : "it"). Try again, or remove \(model.devices.count > 1 ? "them" : "it") in Bluetooth settings."
        case .asksForCode: return "LidRelay never answers that for you. Pair \(model.devices.count > 1 ? "them" : "it") once in Bluetooth settings on this Mac."
        case .releaseUnverified: return "Bluetooth did not answer. Open the menu to see where your \(Device.list(model.devices)) \(model.devices.count > 1 ? "are" : "is")."
        case .bluetoothOff: return "Click here to turn it on and bring your \(Device.list(model.devices)) over."
        case .starAsk: return "A star helps the next person with two Macs find it. Click to open. This shows once."
        default: return nil
        }
    }

    private var shape: UnevenRoundedRectangle {
        let top: CGFloat = metrics.hasNotch ? 0 : 20
        return UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: 20, bottomTrailingRadius: 20, topTrailingRadius: top, style: .continuous)
    }

    var body: some View {
        HStack(spacing: 14) {
            if model.phase.needsAttention {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(Color(red: 1, green: 0.74, blue: 0.29))
            }
            HStack(spacing: 7) {
                if model.phase == .starAsk {
                    Image(systemName: "star.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(.white)
                } else {
                    if model.devices.contains(.keyboard) { KeyboardGlyph(litRows: model.litRows) }
                    if model.devices.contains(.mouse) { MouseGlyph(lit: model.mouseLit) }
                    if model.devices.contains(.trackpad) { TrackpadGlyph(lit: model.mouseLit) }
                }
            }
            .opacity(model.breathing && pulse ? 0.4 : 1)
            .offset(x: model.glyphsIn ? 0 : 26)
            .opacity(model.glyphsIn ? 1 : 0)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                if let detail {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.62))
                }
            }
            .fixedSize()
            .opacity(model.textIn ? 1 : 0)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 15)
        .padding(.top, metrics.hasNotch ? metrics.notchHeight + 9 : 15)
        .frame(minWidth: metrics.hasNotch ? metrics.notchWidth + 64 : 0)
        .background(Color.black, in: shape)
        .scaleEffect(x: model.shown ? 1 : 0.62, y: model.shown ? 1 : 0.3, anchor: .top)
        .opacity(model.shown ? 1 : 0)
        .padding(.top, metrics.hasNotch ? 0 : metrics.menuBarHeight + 8)
        .frame(width: metrics.canvas.width, height: metrics.canvas.height, alignment: .top)
        .onChange(of: model.breathing) { _, on in
            if on {
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { pulse = true }
            } else {
                withAnimation(.easeOut(duration: 0.2)) { pulse = false }
            }
        }
    }
}

final class HUDController {
    let model = HUDModel()
    private var panel: NSPanel?
    private var generation = 0
    private var pending: (HUDPhase, [Device])?
    var onTap: ((HUDPhase) -> Void)?
    /// Set when the star invitation has fallen due. It follows the next arrival the user actually sees, and
    /// stays set until the invitation itself is on screen.
    var inviteAfterArrival = false

    init() {
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main
        ) { [weak self] _ in
            guard let self, let pending = self.pending else { return }
            self.pending = nil
            self.show(pending.0, pending.1)
        }
    }

    private var screenIsLocked: Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return session?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private func spring() -> Animation {
        reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.82)
    }

    private func after(_ delay: TimeInterval, _ token: Int, _ body: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.generation == token else { return }
            body()
        }
    }

    func show(_ phase: HUDPhase, _ devices: [Device]) {
        if screenIsLocked {
            // Nothing can draw over the lock screen, so the result waits for the unlock. The star request
            // does not wait: it would displace a result that does, so it follows a later arrival instead.
            if phase != .starAsk { pending = phase == .released ? nil : (phase, devices) }
            return
        }
        if phase == .starAsk { inviteAfterArrival = false }
        generation += 1
        let token = generation
        let wasShown = model.shown
        place()
        panel?.ignoresMouseEvents = !phase.takesClicks
        panel?.orderFrontRegardless()

        model.phase = phase
        model.devices = devices
        let m = model

        switch phase {
        case .taking:
            m.litRows = 0
            m.mouseLit = false
            m.glyphsIn = true
            m.textIn = true
            m.breathing = true
            withAnimation(spring()) { m.shown = true }

        case .arrived:
            m.breathing = false
            if !wasShown {
                m.litRows = 0
                m.mouseLit = false
                m.glyphsIn = reduceMotion
                m.textIn = false
                withAnimation(spring()) { m.shown = true }
                after(0.12, token) { withAnimation(self.spring()) { m.glyphsIn = true } }
            }
            let base = wasShown ? 0.1 : 0.48
            for row in 1...3 {
                after(base + Double(row - 1) * 0.08, token) { withAnimation(.easeOut(duration: 0.18)) { m.litRows = row } }
            }
            after(base + 0.26, token) { withAnimation(.easeOut(duration: 0.18)) { m.mouseLit = true } }
            after(base, token) { withAnimation(.easeOut(duration: 0.25)) { m.textIn = true } }
            after(base + 2.3, token) {
                self.hide(token)
                guard self.inviteAfterArrival else { return }
                self.after(0.6, token) { self.show(.starAsk, devices) }
            }

        case .released:
            m.breathing = false
            m.litRows = 3
            m.mouseLit = true
            m.glyphsIn = true
            m.textIn = true
            withAnimation(spring()) { m.shown = true }
            after(0.35, token) {
                withAnimation(.easeIn(duration: 0.3)) {
                    m.litRows = 0
                    m.mouseLit = false
                    m.glyphsIn = self.reduceMotion
                }
            }
            after(1.7, token) { self.hide(token) }

        case .failed, .asksForCode, .releaseFailed, .releaseUnverified, .bluetoothOff, .starAsk:
            m.breathing = false
            m.litRows = 0
            m.mouseLit = false
            m.glyphsIn = true
            m.textIn = true
            withAnimation(spring()) { m.shown = true }
            after(9, token) { self.hide(token) }
        }
    }

    func dismiss() {
        generation += 1
        hide(generation)
    }

    private func hide(_ token: Int) {
        withAnimation(.easeIn(duration: 0.22)) { model.shown = false }
        after(0.4, token) { self.panel?.orderOut(nil) }
    }

    private func place() {
        let screens = NSScreen.screens
        let builtIn = screens.first { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return false }
            return CGDisplayIsBuiltin(id) != 0
        }
        guard let screen = NSScreen.main ?? builtIn ?? screens.first else { return }
        let metrics = HUDMetrics(screen: screen)
        let size = metrics.canvas
        let frame = NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height, width: size.width, height: size.height)

        if panel == nil {
            let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 2)
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            panel.hidesOnDeactivate = false
            self.panel = panel
        }
        let view = HUDView(model: model, metrics: metrics).onTapGesture { [weak self] in
            guard let self else { return }
            let phase = self.model.phase
            self.dismiss()
            self.onTap?(phase)
        }
        panel?.contentView = NSHostingView(rootView: view)
        panel?.setFrame(frame, display: true)
    }
}
