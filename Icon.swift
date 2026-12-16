import AppKit

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let n = size * scale
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let c = NSGraphicsContext.current!.cgContext
        c.scaleBy(x: CGFloat(n) / 1024, y: CGFloat(n) / 1024)
        let base = NSBezierPath(roundedRect: NSRect(x: 88, y: 88, width: 848, height: 848), xRadius: 204, yRadius: 204)
        NSGradient(
            starting: NSColor(srgbRed: 0.13, green: 0.08, blue: 0.40, alpha: 1),
            ending: NSColor(srgbRed: 0.53, green: 0.40, blue: 1, alpha: 1))!.draw(in: base, angle: 60)
        func wing(_ color: NSColor, _ points: [(Int, Int)]) {
            let path = NSBezierPath()
            for (i, p) in points.enumerated() {
                let q = NSPoint(x: p.0, y: p.1)
                if i == 0 { path.move(to: q) } else { path.line(to: q) }
            }
            path.close()
            path.lineJoinStyle = .round
            path.lineWidth = 22
            color.set()
            path.fill()
            path.stroke()
        }
        wing(.init(srgbRed: 0.79, green: 0.74, blue: 1, alpha: 1), [(246, 535), (776, 772), (455, 455)])
        wing(.init(srgbRed: 0.42, green: 0.92, blue: 0.94, alpha: 1), [(455, 455), (776, 772), (482, 327)])
        wing(.white, [(535, 416), (776, 772), (659, 238)])
        NSGraphicsContext.current = nil
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try rep.representation(using: .png, properties: [:])!.write(
            to: URL(fileURLWithPath: ".build/Glide.iconset/\(name)"))
    }
}
