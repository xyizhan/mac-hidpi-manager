import AppKit
import Foundation

/// Generate a macOS-style rounded-square app iconset programmatically using AppKit/CoreGraphics.
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/tmp/AppIcon.iconset"
try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

func renderIcon(px: Int) -> Data? {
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
    guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext

    let s = CGFloat(px)
    let margin = s * 0.08
    let cardRect = CGRect(x: margin, y: margin, width: s - margin * 2, height: s - margin * 2)
    let radius = cardRect.width * 0.225

    let bgPath = CGPath(roundedRect: cardRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    cg.saveGState()
    cg.addPath(bgPath)
    cg.clip()

    let colors = [
        NSColor(calibratedRed: 0.11, green: 0.36, blue: 0.92, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.36, green: 0.22, blue: 0.88, alpha: 1.0).cgColor,
    ] as CFArray
    if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 1.0]) {
        cg.drawLinearGradient(
            grad,
            start: CGPoint(x: cardRect.minX, y: cardRect.maxY),
            end: CGPoint(x: cardRect.maxX, y: cardRect.minY),
            options: []
        )
    }

    let glowColors = [
        NSColor.white.withAlphaComponent(0.24).cgColor,
        NSColor.white.withAlphaComponent(0.0).cgColor,
    ] as CFArray
    if let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: glowColors, locations: [0.0, 1.0]) {
        cg.drawRadialGradient(
            glow,
            startCenter: CGPoint(x: s * 0.35, y: s * 0.78),
            startRadius: 0,
            endCenter: CGPoint(x: s * 0.35, y: s * 0.78),
            endRadius: s * 0.55,
            options: []
        )
    }
    cg.restoreGState()

    let monW = s * 0.62
    let monH = s * 0.42
    let monX = (s - monW) / 2
    let monY = s * 0.34
    let monRect = CGRect(x: monX, y: monY, width: monW, height: monH)
    let monPath = CGPath(roundedRect: monRect, cornerWidth: s * 0.045, cornerHeight: s * 0.045, transform: nil)

    cg.setFillColor(NSColor.white.withAlphaComponent(0.16).cgColor)
    cg.addPath(monPath)
    cg.fillPath()

    cg.setStrokeColor(NSColor.white.withAlphaComponent(0.95).cgColor)
    cg.setLineWidth(max(1.5, s * 0.032))
    cg.addPath(monPath)
    cg.strokePath()

    let standW = s * 0.14
    let standH = s * 0.09
    cg.setFillColor(NSColor.white.withAlphaComponent(0.92).cgColor)
    cg.fill(CGRect(x: (s - standW) / 2, y: monY - standH, width: standW, height: standH))

    let baseW = s * 0.30
    let baseH = max(2.0, s * 0.032)
    let baseRect = CGRect(x: (s - baseW) / 2, y: monY - standH - baseH * 0.6, width: baseW, height: baseH)
    let basePath = CGPath(roundedRect: baseRect, cornerWidth: baseH / 2, cornerHeight: baseH / 2, transform: nil)
    cg.addPath(basePath)
    cg.fillPath()

    let font = NSFont.systemFont(ofSize: s * 0.21, weight: .bold)
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: NSColor.white,
    ]
    let label = NSAttributedString(string: "2x", attributes: attrs)
    let tSize = label.size()
    let tPoint = CGPoint(
        x: monRect.midX - tSize.width / 2,
        y: monRect.midY - tSize.height / 2 + s * 0.005
    )
    label.draw(at: tPoint)

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

let specs: [(String, Int)] = [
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

for (name, px) in specs {
    if let png = renderIcon(px: px) {
        try png.write(to: URL(fileURLWithPath: outDir).appendingPathComponent(name))
    }
}
print("Iconset generated at \(outDir)")
