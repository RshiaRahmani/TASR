#!/usr/bin/env swift
import AppKit

let outputDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let iconsetDir = "\(outputDir)/AppIcon.iconset"
let fm = FileManager.default
try? fm.removeItem(atPath: iconsetDir)
try fm.createDirectory(atPath: iconsetDir, withIntermediateDirectories: true)

func renderIcon(size px: Int) -> Data? {
    let s = CGFloat(px)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }

    NSGraphicsContext.saveGraphicsState()
    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext

    let rect = CGRect(x: 0, y: 0, width: s, height: s)
    let pad = s * 0.088
    let squircleRect = rect.insetBy(dx: pad, dy: pad)
    let cornerRadius = squircleRect.width * 0.225
    let bgPath = CGPath(roundedRect: squircleRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Soft outer drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.015), blur: s * 0.032, color: NSColor.black.withAlphaComponent(0.32).cgColor)
    ctx.addPath(bgPath)
    ctx.setFillColor(NSColor(red: 0.05, green: 0.07, blue: 0.14, alpha: 1.0).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle for rich layered Liquid Glass dark background
    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()

    let space = CGColorSpaceCreateDeviceRGB()
    // Base deep glass gradient
    let bgColors = [
        NSColor(red: 0.09, green: 0.13, blue: 0.25, alpha: 1.0).cgColor,
        NSColor(red: 0.03, green: 0.05, blue: 0.11, alpha: 1.0).cgColor,
    ] as CFArray
    if let bgGrad = CGGradient(colorsSpace: space, colors: bgColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            bgGrad,
            start: CGPoint(x: s * 0.5, y: squircleRect.maxY),
            end: CGPoint(x: s * 0.5, y: squircleRect.minY),
            options: []
        )
    }

    // Subtle ambient cyan/blue halo behind orb
    let haloColors = [
        NSColor(red: 0.0, green: 0.72, blue: 0.96, alpha: 0.42).cgColor,
        NSColor(red: 0.0, green: 0.42, blue: 0.95, alpha: 0.16).cgColor,
        NSColor(red: 0.0, green: 0.30, blue: 0.80, alpha: 0.0).cgColor,
    ] as CFArray
    if let haloGrad = CGGradient(colorsSpace: space, colors: haloColors, locations: [0.0, 0.5, 1.0]) {
        ctx.drawRadialGradient(
            haloGrad,
            startCenter: CGPoint(x: s * 0.5, y: s * 0.5),
            startRadius: s * 0.06,
            endCenter: CGPoint(x: s * 0.5, y: s * 0.5),
            endRadius: s * 0.44,
            options: []
        )
    }

    // Scalloped 8-lobe cyan-to-blue orb
    let center = CGPoint(x: s * 0.5, y: s * 0.5)
    let baseRadius = s * 0.295
    let lobes = 8
    let depth: CGFloat = 0.105
    let samples = 256
    let orbPath = CGMutablePath()
    for i in 0..<samples {
        let angle = (CGFloat(i) / CGFloat(samples)) * 2.0 * .pi
        let r = baseRadius * (1.0 - depth + depth * cos(CGFloat(lobes) * angle))
        let pt = CGPoint(x: center.x + r * cos(angle), y: center.y + r * sin(angle))
        if i == 0 {
            orbPath.move(to: pt)
        } else {
            orbPath.addLine(to: pt)
        }
    }
    orbPath.closeSubpath()

    // Orb glow shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.065, color: NSColor(red: 0.0, green: 0.72, blue: 1.0, alpha: 0.55).cgColor)
    ctx.addPath(orbPath)
    ctx.setFillColor(NSColor(red: 0.0, green: 0.58, blue: 0.95, alpha: 1.0).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Orb gradient fill
    ctx.saveGState()
    ctx.addPath(orbPath)
    ctx.clip()
    let orbColors = [
        NSColor(red: 0.08, green: 0.86, blue: 0.98, alpha: 1.0).cgColor,
        NSColor(red: 0.0, green: 0.56, blue: 0.98, alpha: 1.0).cgColor,
        NSColor(red: 0.02, green: 0.36, blue: 0.88, alpha: 1.0).cgColor,
    ] as CFArray
    if let orbGrad = CGGradient(colorsSpace: space, colors: orbColors, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(
            orbGrad,
            start: CGPoint(x: s * 0.25, y: s * 0.78),
            end: CGPoint(x: s * 0.78, y: s * 0.22),
            options: []
        )
    }
    // Glossy inner top highlight (Liquid Glass feel)
    let sheenColors = [
        NSColor.white.withAlphaComponent(0.32).cgColor,
        NSColor.white.withAlphaComponent(0.0).cgColor,
    ] as CFArray
    if let sheen = CGGradient(colorsSpace: space, colors: sheenColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            sheen,
            startCenter: CGPoint(x: s * 0.42, y: s * 0.68),
            startRadius: 0,
            endCenter: CGPoint(x: s * 0.45, y: s * 0.62),
            endRadius: s * 0.24,
            options: []
        )
    }
    ctx.restoreGState()

    // Crisp rim highlight on orb
    ctx.saveGState()
    ctx.addPath(orbPath)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.30).cgColor)
    ctx.setLineWidth(s * 0.008)
    ctx.strokePath()
    ctx.restoreGState()

    // Cute wide-open friendly eyes with glossy catchlights
    let ink = NSColor(red: 0.05, green: 0.11, blue: 0.28, alpha: 0.95).cgColor
    let eyeW = s * 0.068
    let eyeH = s * 0.092
    let eyeOffsetX = s * 0.088
    let eyeY = center.y + s * 0.032

    for sign in [-1.0, 1.0] {
        let ex = center.x + CGFloat(sign) * eyeOffsetX
        let eyeRect = CGRect(x: ex - eyeW / 2, y: eyeY - eyeH / 2, width: eyeW, height: eyeH)
        let eyePath = CGPath(ellipseIn: eyeRect, transform: nil)
        ctx.addPath(eyePath)
        ctx.setFillColor(ink)
        ctx.fillPath()

        // Bright glossy catchlight dot
        let catchR = s * 0.017
        let catchRect = CGRect(
            x: ex - eyeW * 0.16 - catchR / 2,
            y: eyeY + eyeH * 0.18 - catchR / 2,
            width: catchR,
            height: catchR
        )
        ctx.addPath(CGPath(ellipseIn: catchRect, transform: nil))
        ctx.setFillColor(NSColor.white.withAlphaComponent(0.88).cgColor)
        ctx.fillPath()
    }

    // Gentle happy smile
    let smile = CGMutablePath()
    smile.move(to: CGPoint(x: center.x - s * 0.068, y: center.y - s * 0.048))
    smile.addQuadCurve(
        to: CGPoint(x: center.x + s * 0.068, y: center.y - s * 0.048),
        control: CGPoint(x: center.x, y: center.y - s * 0.118)
    )
    ctx.addPath(smile)
    ctx.setStrokeColor(ink)
    ctx.setLineWidth(s * 0.025)
    ctx.setLineCap(.round)
    ctx.strokePath()

    // Liquid Glass specular border around the squircle
    ctx.addPath(bgPath)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.22).cgColor)
    ctx.setLineWidth(s * 0.010)
    ctx.strokePath()

    ctx.restoreGState()
    NSGraphicsContext.restoreGraphicsState()

    return rep.representation(using: .png, properties: [:])
}

let sizes: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for (name, px) in sizes {
    if let data = renderIcon(size: px) {
        try data.write(to: URL(fileURLWithPath: "\(iconsetDir)/\(name)"))
    }
}
print("Generated iconset at \(iconsetDir)")
