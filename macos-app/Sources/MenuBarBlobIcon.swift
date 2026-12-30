import AppKit

enum MenuBarBlobIcon {
    static let idle: NSImage = makeIcon(recording: false)
    static let recording: NSImage = makeIcon(recording: true)

    private static func makeIcon(recording: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }

            let center = CGPoint(x: rect.midX, y: rect.midY)
            let baseRadius: CGFloat = 7.4
            let lobes = 8
            let depth: CGFloat = 0.11
            let samples = 128

            let blobPath = CGMutablePath()
            for i in 0..<samples {
                let angle = (CGFloat(i) / CGFloat(samples)) * 2.0 * .pi
                let r = baseRadius * (1.0 - depth + depth * cos(CGFloat(lobes) * angle))
                let pt = CGPoint(x: center.x + r * cos(angle), y: center.y + r * sin(angle))
                if i == 0 {
                    blobPath.move(to: pt)
                } else {
                    blobPath.addLine(to: pt)
                }
            }
            blobPath.closeSubpath()

            if recording {
                ctx.saveGState()
                ctx.addPath(blobPath)
                ctx.clip()

                let colors = [
                    NSColor(red: 0.0, green: 0.78, blue: 0.94, alpha: 1.0).cgColor,
                    NSColor(red: 0.0, green: 0.44, blue: 0.96, alpha: 1.0).cgColor,
                ] as CFArray
                let space = CGColorSpaceCreateDeviceRGB()
                if let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0.0, 1.0]) {
                    ctx.drawLinearGradient(
                        gradient,
                        start: CGPoint(x: rect.minX, y: rect.maxY),
                        end: CGPoint(x: rect.maxX, y: rect.minY),
                        options: []
                    )
                }
                ctx.restoreGState()

                // Deep navy cute face
                let ink = NSColor(red: 0.05, green: 0.11, blue: 0.28, alpha: 0.95)
                ctx.setFillColor(ink.cgColor)
                ctx.setStrokeColor(ink.cgColor)

                // Eyes (rounded pills)
                drawPill(in: ctx, center: CGPoint(x: center.x - 2.6, y: center.y + 1.0), width: 2.0, height: 2.4)
                drawPill(in: ctx, center: CGPoint(x: center.x + 2.6, y: center.y + 1.0), width: 2.0, height: 2.4)

                // Cute open talking mouth
                drawPill(in: ctx, center: CGPoint(x: center.x, y: center.y - 2.3), width: 3.0, height: 2.6)
            } else {
                // Template silhouette with knocked-out cute face
                ctx.saveGState()
                ctx.addPath(blobPath)
                ctx.setFillColor(NSColor.black.cgColor)
                ctx.fillPath()

                ctx.setBlendMode(.clear)
                ctx.setFillColor(NSColor.black.cgColor)
                ctx.setStrokeColor(NSColor.black.cgColor)

                // Sleepy-happy pill eyes matching the blob reference
                drawPill(in: ctx, center: CGPoint(x: center.x - 2.7, y: center.y + 0.9), width: 2.4, height: 1.5)
                drawPill(in: ctx, center: CGPoint(x: center.x + 2.7, y: center.y + 0.9), width: 2.4, height: 1.5)

                // Cute curved smile
                let smile = CGMutablePath()
                smile.move(to: CGPoint(x: center.x - 2.4, y: center.y - 1.3))
                smile.addQuadCurve(
                    to: CGPoint(x: center.x + 2.4, y: center.y - 1.3),
                    control: CGPoint(x: center.x, y: center.y - 3.6)
                )
                ctx.addPath(smile)
                ctx.setLineWidth(1.35)
                ctx.setLineCap(.round)
                ctx.strokePath()
                ctx.restoreGState()
            }

            return true
        }

        image.isTemplate = !recording
        return image
    }

    private static func drawPill(in ctx: CGContext, center: CGPoint, width: CGFloat, height: CGFloat) {
        let rect = CGRect(
            x: center.x - width / 2,
            y: center.y - height / 2,
            width: width,
            height: height
        )
        let path = CGPath(roundedRect: rect, cornerWidth: min(width, height) / 2, cornerHeight: min(width, height) / 2, transform: nil)
        ctx.addPath(path)
        ctx.fillPath()
    }
}
