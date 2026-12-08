import AppKit

/// Home Internet logo: a house outline with three rising usage bars inside.
enum Logo {
    /// Draws the mark inside `r` (AppKit coordinates, y up).
    static func draw(in r: NSRect, color: NSColor, lineWidth: CGFloat) {
        func p(_ px: CGFloat, _ py: CGFloat) -> NSPoint { NSPoint(x: r.minX + px * r.width, y: r.minY + py * r.height) }
        color.setStroke()
        color.setFill()

        let roof = NSBezierPath()
        roof.move(to: p(0.06, 0.50)); roof.line(to: p(0.50, 0.92)); roof.line(to: p(0.94, 0.50))
        let walls = NSBezierPath()
        walls.move(to: p(0.19, 0.62)); walls.line(to: p(0.19, 0.08)); walls.line(to: p(0.81, 0.08)); walls.line(to: p(0.81, 0.62))
        for path in [roof, walls] {
            path.lineWidth = lineWidth
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.stroke()
        }

        let bw = 0.105 * r.width
        for (i, h) in [0.13, 0.23, 0.34].enumerated() {
            let x = r.minX + (0.30 + CGFloat(i) * 0.148) * r.width
            let rect = NSRect(x: x, y: r.minY + 0.19 * r.height, width: bw, height: h * r.height)
            NSBezierPath(roundedRect: rect, xRadius: bw / 2, yRadius: bw / 2).fill()
        }
    }

    /// Monochrome template image for the menu bar (adapts to light/dark).
    static func menuBarImage() -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { r in
            draw(in: r.insetBy(dx: 1, dy: 1.5), color: .black, lineWidth: 1.7)
            return true
        }
        img.isTemplate = true
        return img
    }

    /// White mark only (for drawing on our own coloured tile in SwiftUI).
    static func markImage(points: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: points, height: points), flipped: false) { r in
            draw(in: r, color: .white, lineWidth: points * 0.085)
            return true
        }
    }

    static let top = NSColor(srgbRed: 0.36, green: 0.55, blue: 1.00, alpha: 1)      // bright blue
    static let bottom = NSColor(srgbRed: 0.18, green: 0.22, blue: 0.78, alpha: 1)   // deep indigo

    /// Full-colour app icon on the macOS icon grid (824/1024 body, soft shadow).
    static func appIcon(pixels: Int) -> NSBitmapImageRep {
        let s = CGFloat(pixels)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let body = NSRect(x: s * 100 / 1024, y: s * 100 / 1024, width: s * 824 / 1024, height: s * 824 / 1024)
        let radius = body.width * 0.225
        let squircle = NSBezierPath(roundedRect: body, xRadius: radius, yRadius: radius)

        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.30)
        shadow.shadowBlurRadius = s * 0.03
        shadow.shadowOffset = NSSize(width: 0, height: -s * 0.012)
        shadow.set()
        top.setFill()
        squircle.fill()
        NSGraphicsContext.restoreGraphicsState()

        NSGradient(starting: top, ending: bottom)!.draw(in: squircle, angle: -90)
        // soft glow from the top
        NSGradient(starting: NSColor.white.withAlphaComponent(0.28), ending: NSColor.white.withAlphaComponent(0))!
            .draw(in: squircle, relativeCenterPosition: NSPoint(x: -0.3, y: 0.9))

        let mark = body.insetBy(dx: body.width * 0.21, dy: body.height * 0.21)
        draw(in: mark, color: .white, lineWidth: body.width * 0.055)
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    /// Writes an .iconset folder (for `iconutil -c icns`).
    static func writeIconset(to dir: String) throws {
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        for base in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
                let data = appIcon(pixels: base * scale).representation(using: .png, properties: [:])!
                try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
            }
        }
    }
}
