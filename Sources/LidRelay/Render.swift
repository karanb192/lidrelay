import AppKit
import SwiftUI

/// Draws the app's own HUD view off screen, one PNG per state, so the design can be checked without a pop-up.
enum Render {
    @MainActor static func run(into directory: String) {
        _ = NSApplication.shared
        guard let screen = NSScreen.main else { return }
        let metrics = HUDMetrics(screen: screen)
        let pair: [Device] = [.keyboard, .mouse]
        let cases: [(String, HUDPhase, [Device])] = [
            ("arrived", .arrived, pair),
            ("taking", .taking, pair),
            ("released", .released, pair),
            ("failed", .failed, pair),
            ("asks-for-code", .asksForCode, [.keyboard]),
            ("release-failed", .releaseFailed, pair),
            ("release-unverified", .releaseUnverified, pair),
            ("bluetooth-off", .bluetoothOff, pair),
            ("arrived-mouse", .arrived, [.mouse]),
            ("arrived-trackpad", .arrived, [.keyboard, .trackpad]),
            ("star-ask", .starAsk, pair),
        ]
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        for (name, phase, devices) in cases {
            let model = HUDModel()
            model.settle(phase, devices)
            // Four pixels to the point, so the image stays sharp when a README shows it large.
            let renderer = ImageRenderer(content: HUDView(model: model, metrics: metrics))
            renderer.scale = 4
            guard let image = renderer.cgImage else { continue }
            let rep = NSBitmapImageRep(cgImage: image)
            let url = URL(fileURLWithPath: directory).appendingPathComponent("\(name).png")
            try? (panelOnly(rep) ?? rep).representation(using: .png, properties: [:])?.write(to: url)
            print(url.path)
        }
        for (name, scale) in [("icons", CGFloat(2)), ("icons-large", CGFloat(8))] {
            let url = URL(fileURLWithPath: directory).appendingPathComponent("\(name).png")
            try? iconSheet(scale: scale)?.representation(using: .png, properties: [:])?.write(to: url)
            print(url.path)
        }
    }

    /// The panel alone: the canvas around it is transparent, so the image is cut down to what was drawn.
    private static func panelOnly(_ rep: NSBitmapImageRep) -> NSBitmapImageRep? {
        guard let image = rep.cgImage, rep.hasAlpha else { return nil }
        var minX = rep.pixelsWide, minY = rep.pixelsHigh, maxX = -1, maxY = -1
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0 {
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY,
              let cut = image.cropping(to: CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1))
        else { return nil }
        return NSBitmapImageRep(cgImage: cut)
    }

    /// Every state of the menu bar mark on a light and a dark strip. A chart, not a capture of the menu bar.
    private static func iconSheet(scale: CGFloat) -> NSBitmapImageRep? {
        let pair: [Device] = [.keyboard, .mouse]
        let states: [(String, [Device], Set<Device>, Bool)] = [
            ("on this Mac", pair, [.keyboard, .mouse], true),
            ("away", pair, [], true),
            ("mouse here, keyboard away", pair, [.mouse], true),
            ("Bluetooth off", pair, [.keyboard, .mouse], false),
            ("with a trackpad", [.keyboard, .trackpad], [.keyboard, .trackpad], true),
        ]
        let cell = CGSize(width: 110, height: 44)
        let size = CGSize(width: cell.width * CGFloat(states.count), height: cell.height * 2)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }
        // The point size must be set before the context is made, or drawing ignores the scale.
        rep.size = size
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let bands: [(NSColor, NSColor)] = [(NSColor(white: 0.93, alpha: 1), .black), (NSColor(white: 0.16, alpha: 1), .white)]
        for (index, (background, ink)) in bands.enumerated() {
            let base = size.height - cell.height * CGFloat(index + 1)
            background.setFill()
            CGRect(x: 0, y: base, width: size.width, height: cell.height).fill()
            let text: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 7), .foregroundColor: ink.withAlphaComponent(0.6)]
            for (column, state) in states.enumerated() {
                let x = cell.width * CGFloat(column) + 10
                state.0.draw(at: CGPoint(x: x, y: base + cell.height - 14), withAttributes: text)
                // Each mark is drawn in its own layer so the slash's cut-out does not punch through the strip.
                let mark = MenuIcon.image(state.1, here: state.2, bluetoothOn: state.3)
                let box = CGRect(origin: CGPoint(x: x, y: base + 9), size: mark.size)
                let tinted = NSImage(size: mark.size, flipped: false) { rect in
                    mark.draw(in: rect)
                    ink.set()
                    rect.fill(using: .sourceAtop)
                    return true
                }
                tinted.draw(in: box)
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }
}
