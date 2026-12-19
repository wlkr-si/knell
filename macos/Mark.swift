import AppKit

enum Mark {
    private static func contour() -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 64, y: 29))
        path.addCurve(
            to: CGPoint(x: 39, y: 55), control1: CGPoint(x: 49, y: 29), control2: CGPoint(x: 40.5, y: 39))
        path.addCurve(
            to: CGPoint(x: 31, y: 77), control1: CGPoint(x: 38, y: 66), control2: CGPoint(x: 37, y: 70))
        path.addCurve(
            to: CGPoint(x: 35.5, y: 86), control1: CGPoint(x: 27.5, y: 81), control2: CGPoint(x: 30, y: 86))
        path.addLine(to: CGPoint(x: 92.5, y: 86))
        path.addCurve(
            to: CGPoint(x: 97, y: 77), control1: CGPoint(x: 98, y: 86), control2: CGPoint(x: 100.5, y: 81))
        path.addCurve(
            to: CGPoint(x: 89, y: 55), control1: CGPoint(x: 91, y: 70), control2: CGPoint(x: 90, y: 66))
        path.addCurve(
            to: CGPoint(x: 64, y: 29), control1: CGPoint(x: 87.5, y: 39), control2: CGPoint(x: 79, y: 29))
        path.closeSubpath()
        for x: Double in [51.5, 68.5] {
            path.addRoundedRect(
                in: CGRect(x: x, y: 51, width: 8, height: 17), cornerWidth: 4, cornerHeight: 4)
        }
        return path
    }

    private static func clapper() -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 53, y: 90))
        path.addLine(to: CGPoint(x: 75, y: 90))
        path.addCurve(
            to: CGPoint(x: 64, y: 100), control1: CGPoint(x: 74, y: 96.5), control2: CGPoint(x: 70, y: 100))
        path.addCurve(
            to: CGPoint(x: 53, y: 90), control1: CGPoint(x: 58, y: 100), control2: CGPoint(x: 54, y: 96.5))
        path.closeSubpath()
        return path
    }

    static func draw(in context: CGContext, side: CGFloat, template: Bool = false) {
        let scale = side / (template ? 82 : 128)
        context.saveGState()
        defer { context.restoreGState() }
        context.scaleBy(x: scale, y: scale)
        if template {
            context.translateBy(x: -23, y: -23)
            context.setFillColor(gray: 0, alpha: 1)
            context.addPath(contour())
            context.addPath(clapper())
            context.fillPath(using: .evenOdd)
            return
        }
        func color(_ hex: Int) -> CGColor {
            CGColor(
                srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        func shade(_ path: CGPath, _ values: [Int], _ from: CGPoint, _ to: CGPoint) {
            guard
                let gradient = CGGradient(
                    colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                    colors: values.map(color) as CFArray, locations: nil)
            else { return }
            context.saveGState()
            context.addPath(path)
            context.clip(using: .evenOdd)
            context.drawLinearGradient(
                gradient, start: from, end: to,
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            context.restoreGState()
        }
        let shell = CGPath(
            roundedRect: CGRect(x: 12, y: 12, width: 104, height: 104),
            cornerWidth: 24, cornerHeight: 24, transform: nil)
        context.saveGState()
        context.setShadow(
            offset: CGSize(width: 0, height: -2 * scale), blur: 4 * scale,
            color: CGColor(gray: 0, alpha: 0.35))
        context.setFillColor(gray: 0.08, alpha: 1)
        context.addPath(shell)
        context.fillPath()
        context.restoreGState()
        shade(shell, [0x828180, 0x262528, 0x101013], CGPoint(x: 64, y: 12), CGPoint(x: 64, y: 115))
        let face = CGPath(
            roundedRect: CGRect(x: 13.3, y: 13.5, width: 101.4, height: 100.5),
            cornerWidth: 23, cornerHeight: 23, transform: nil)
        shade(face, [0x434244, 0x262527, 0x131214], CGPoint(x: 51, y: 13), CGPoint(x: 69, y: 116))
        let bell = contour()
        context.saveGState()
        context.setShadow(
            offset: CGSize(width: 0, height: -2 * scale), blur: 3.5 * scale,
            color: CGColor(gray: 0, alpha: 0.58))
        context.setFillColor(color(0xACA9A5))
        context.translateBy(x: 0, y: 1.3)
        context.addPath(bell)
        context.fillPath(using: .evenOdd)
        context.restoreGState()
        shade(bell, [0xFFFFFF, 0xF6F5F2, 0xDAD9D6], CGPoint(x: 47, y: 30), CGPoint(x: 67, y: 86))
        context.setStrokeColor(gray: 1, alpha: 0.7)
        context.setLineWidth(0.7)
        context.addPath(bell)
        context.strokePath()
        shade(clapper(), [0xFFAA6A, 0xFF672F, 0xF34416], CGPoint(x: 62, y: 90), CGPoint(x: 65, y: 100))
    }

    static func image(size: CGFloat, template: Bool = false) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { frame in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            draw(in: context, side: frame.width, template: template)
            return true
        }
        image.isTemplate = template
        return image
    }
}
