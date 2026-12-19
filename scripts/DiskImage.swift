import AppKit

@main
enum DiskImage {
    static func main() throws {
        let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        for scale in 1...2 {
            let size = NSSize(width: 600, height: 288)
            guard
                let bitmap = NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: 600 * scale, pixelsHigh: 288 * scale,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
            else { throw CocoaError(.fileWriteUnknown) }
            bitmap.size = size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            let frame = NSRect(origin: .zero, size: size)
            NSGradient(
                starting: NSColor(white: 0.995, alpha: 1),
                ending: NSColor(srgbRed: 0.93, green: 0.925, blue: 0.92, alpha: 1)
            )?.draw(in: frame, angle: -90)

            let line = NSAttributedString(
                string: "Drag Knell to Applications",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 19, weight: .medium),
                    .foregroundColor: NSColor(white: 0.15, alpha: 1),
                    .kern: -0.35,
                ])
            line.draw(at: NSPoint(x: (size.width - line.size().width) / 2, y: 221))
            let arrow = NSBezierPath()
            arrow.lineWidth = 3.5
            arrow.lineCapStyle = .round
            arrow.lineJoinStyle = .round
            arrow.move(to: NSPoint(x: 277, y: 138))
            arrow.line(to: NSPoint(x: 323, y: 138))
            arrow.move(to: NSPoint(x: 310, y: 151))
            arrow.line(to: NSPoint(x: 323, y: 138))
            arrow.line(to: NSPoint(x: 310, y: 125))
            NSColor(srgbRed: 0.94, green: 0.31, blue: 0.09, alpha: 1).setStroke()
            arrow.stroke()
            NSGraphicsContext.restoreGraphicsState()

            guard let data = bitmap.representation(using: .png, properties: [:]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            let name = scale == 1 ? "Install.png" : "Install@2x.png"
            try data.write(to: output.appendingPathComponent(name))
        }
    }
}
