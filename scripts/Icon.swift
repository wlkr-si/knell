import AppKit

@main
enum Icon {
    static func main() throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        for size in [16, 32, 128, 256, 512] {
            for scale in 1...2 {
                let pixels = size * scale
                guard
                    let context = CGContext(
                        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                    )
                else { throw CocoaError(.fileWriteUnknown) }
                context.translateBy(x: 0, y: CGFloat(pixels))
                context.scaleBy(x: 1, y: -1)
                Mark.draw(in: context, side: CGFloat(pixels))
                guard let image = context.makeImage(),
                    let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
                else { throw CocoaError(.fileWriteUnknown) }
                let suffix = scale == 1 ? "" : "@2x"
                try data.write(to: directory.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
            }
        }
    }
}
