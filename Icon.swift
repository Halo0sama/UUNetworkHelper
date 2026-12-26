import AppKit
let directory = URL(fileURLWithPath: CommandLine.arguments[1])
for size in [16,32,128,256,512] {
    for scale in 1...2 {
        let pixels = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let ratio = CGFloat(pixels) / 1024
        NSGraphicsContext.current!.cgContext.scaleBy(x: ratio, y: ratio)
        let path = NSBezierPath(roundedRect: NSRect(x: 92, y: 92, width: 840, height: 840), xRadius: 196, yRadius: 196)
        NSGradient(starting: NSColor(srgbRed: 0.02, green: 0.28, blue: 0.44, alpha: 1), ending: NSColor(srgbRed: 0.04, green: 0.82, blue: 0.72, alpha: 1))!.draw(in: path, angle: 60)
        NSColor.white.setStroke()
        for radius in [165.0, 267.0, 369.0] {
            let arc = NSBezierPath()
            arc.appendArc(withCenter: NSPoint(x: 512, y: 420), radius: radius, startAngle: 47, endAngle: 133)
            arc.lineWidth = 63
            arc.lineCapStyle = .round
            arc.stroke()
        }
        let arrows = NSBezierPath()
        arrows.move(to: NSPoint(x: 350,y: 420))
        arrows.line(to: NSPoint(x: 670,y: 420))
        arrows.line(to: NSPoint(x: 602,y: 488))
        arrows.move(to: NSPoint(x: 674,y: 290))
        arrows.line(to: NSPoint(x: 354,y: 290))
        arrows.line(to: NSPoint(x: 422,y: 222))
        arrows.lineCapStyle = .round
        arrows.lineJoinStyle = .round
        arrows.lineWidth = 52
        arrows.stroke()
        NSGraphicsContext.restoreGraphicsState()
        let filename = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(filename))
    }
}
