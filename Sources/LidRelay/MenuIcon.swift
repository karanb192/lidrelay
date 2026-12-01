import AppKit

/// The menu bar mark: the same shapes the arrival display uses, at 13 pt.
/// A device that is on this Mac is solid; one that is away is an outline.
enum MenuIcon {
    // Every measure is a multiple of half a point, so edges land on whole pixels at 2x.
    static let height: CGFloat = 13
    static let gap: CGFloat = 2.5

    static func width(_ device: Device) -> CGFloat {
        switch device {
        case .keyboard: return 22
        case .mouse: return 7.5
        case .trackpad: return 14
        }
    }

    static func size(_ devices: [Device]) -> CGSize {
        let total = devices.map(width).reduce(0, +) + gap * CGFloat(max(0, devices.count - 1))
        return CGSize(width: total, height: height)
    }

    static func image(_ devices: [Device], here: Set<Device>, bluetoothOn: Bool) -> NSImage {
        let shown = devices.isEmpty ? [Device.keyboard, .mouse] : devices
        let image = NSImage(size: size(shown), flipped: false) { rect in
            draw(shown, here: here, bluetoothOn: bluetoothOn, at: rect.origin, color: .black)
            return true
        }
        image.isTemplate = true
        return image
    }

    static func draw(_ devices: [Device], here: Set<Device>, bluetoothOn: Bool, at origin: CGPoint, color: NSColor) {
        let ink = bluetoothOn ? color : color.withAlphaComponent(0.45)
        var x = origin.x
        for device in devices {
            let rect = CGRect(x: x, y: origin.y, width: width(device), height: height)
            let solid = bluetoothOn && here.contains(device)
            switch device {
            case .keyboard: drawKeyboard(rect, solid: solid, color: ink)
            case .mouse: drawShell(rect, radius: rect.width / 2, solid: solid, color: ink)
            case .trackpad: drawShell(rect, radius: 3, solid: solid, color: ink)
            }
            x += rect.width + gap
        }
        if !bluetoothOn {
            slash(CGRect(origin: origin, size: size(devices)), color: color)
        }
    }

    private static func keys(in rect: CGRect) -> [CGRect] {
        let left = rect.minX + 3
        let step: CGFloat = 3.5
        var out: [CGRect] = []
        for row in 0..<2 {
            let y = rect.maxY - 2.5 - 2 - CGFloat(row) * 3
            for column in 0..<5 {
                out.append(CGRect(x: left + CGFloat(column) * step, y: y, width: 2, height: 2))
            }
        }
        let y = rect.minY + 2.5
        out.append(CGRect(x: left, y: y, width: 2, height: 2))
        out.append(CGRect(x: left + step, y: y, width: 9, height: 2))
        out.append(CGRect(x: left + step * 4, y: y, width: 2, height: 2))
        return out
    }

    private static func drawKeyboard(_ rect: CGRect, solid: Bool, color: NSColor) {
        color.set()
        if solid {
            let path = NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3)
            for key in keys(in: rect) {
                path.append(NSBezierPath(roundedRect: key, xRadius: 0.5, yRadius: 0.5))
            }
            path.windingRule = .evenOdd
            path.fill()
        } else {
            let outline = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 2.5, yRadius: 2.5)
            outline.lineWidth = 1
            outline.stroke()
            for key in keys(in: rect) {
                NSBezierPath(roundedRect: key, xRadius: 0.5, yRadius: 0.5).fill()
            }
        }
    }

    private static func drawShell(_ rect: CGRect, radius: CGFloat, solid: Bool, color: NSColor) {
        color.set()
        if solid {
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
        } else {
            let outline = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: radius - 0.5, yRadius: radius - 0.5)
            outline.lineWidth = 1
            outline.stroke()
        }
    }

    /// One stroke across the whole mark, with a gap cut around it so it stays readable over the shapes.
    private static func slash(_ rect: CGRect, color: NSColor) {
        let line = NSBezierPath()
        line.move(to: CGPoint(x: rect.minX + 2, y: rect.maxY + 1))
        line.line(to: CGPoint(x: rect.maxX - 2, y: rect.minY - 1))
        line.lineCapStyle = .round
        if let context = NSGraphicsContext.current {
            context.saveGraphicsState()
            context.compositingOperation = .destinationOut
            NSColor.black.set()
            line.lineWidth = 3.5
            line.stroke()
            context.restoreGraphicsState()
        }
        color.set()
        line.lineWidth = 1.25
        line.stroke()
    }
}
