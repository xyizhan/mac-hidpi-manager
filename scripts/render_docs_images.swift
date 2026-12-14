import AppKit
import CoreGraphics
import Foundation

// High-resolution programmatic artwork generator for mac-hidpi-manager README.
// Zero external dependencies: uses native macOS AppKit / CoreGraphics / SF Pro / PingFang SC.

let outDirPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "docs/assets"
let outDir = URL(fileURLWithPath: outDirPath, isDirectory: true)
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

// MARK: - Drawing Primitives (Top-Left Flipped Coordinate System for Clean Layout)

func makeCanvas(width: Int, height: Int, draw: (CGContext, CGFloat, CGFloat) -> Void) -> Data? {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: width,
        pixelsHigh: height,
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
    // Flip coordinate system so (0, 0) is top-left!
    let flipped = NSGraphicsContext(cgContext: nsCtx.cgContext, flipped: true)
    NSGraphicsContext.current = flipped
    let cg = flipped.cgContext
    cg.translateBy(x: 0, y: CGFloat(height))
    cg.scaleBy(x: 1, y: -1)

    cg.setAllowsAntialiasing(true)
    cg.setShouldAntialias(true)
    cg.setAllowsFontSmoothing(true)
    cg.setShouldSmoothFonts(true)

    draw(cg, CGFloat(width), CGFloat(height))

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

func rgba(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> NSColor {
    NSColor(calibratedRed: r / 255.0, green: g / 255.0, blue: b / 255.0, alpha: a)
}

func fillRoundedRect(
    _ cg: CGContext,
    _ rect: CGRect,
    radius: CGFloat,
    color: NSColor,
    stroke: NSColor? = nil,
    lineWidth: CGFloat = 1.5,
    shadow: (color: NSColor, blur: CGFloat, offsetY: CGFloat)? = nil
) {
    let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    cg.saveGState()
    if let sh = shadow {
        cg.setShadow(offset: CGSize(width: 0, height: -sh.offsetY), blur: sh.blur, color: sh.color.cgColor)
    }
    cg.setFillColor(color.cgColor)
    cg.addPath(path)
    cg.fillPath()
    cg.restoreGState()

    if let stroke {
        cg.saveGState()
        cg.setStrokeColor(stroke.cgColor)
        cg.setLineWidth(lineWidth)
        cg.addPath(path)
        cg.strokePath()
        cg.restoreGState()
    }
}

func fillLinearGradient(
    _ cg: CGContext,
    _ rect: CGRect,
    radius: CGFloat,
    colors: [NSColor],
    start: CGPoint,
    end: CGPoint
) {
    let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    cg.saveGState()
    cg.addPath(path)
    cg.clip()
    let cfColors = colors.map { $0.cgColor } as CFArray
    if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: cfColors, locations: nil) {
        cg.drawLinearGradient(grad, start: start, end: end, options: [])
    }
    cg.restoreGState()
}

func drawGlow(_ cg: CGContext, center: CGPoint, radius: CGFloat, color: NSColor) {
    cg.saveGState()
    let colors = [color.cgColor, color.withAlphaComponent(0).cgColor] as CFArray
    if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
        cg.drawRadialGradient(grad, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
    }
    cg.restoreGState()
}

func drawSubtleGrid(_ cg: CGContext, width: CGFloat, height: CGFloat, step: CGFloat = 64, alpha: CGFloat = 0.045) {
    cg.saveGState()
    cg.setStrokeColor(NSColor.white.withAlphaComponent(alpha).cgColor)
    cg.setLineWidth(1)
    var x: CGFloat = 0
    while x <= width {
        cg.move(to: CGPoint(x: x, y: 0))
        cg.addLine(to: CGPoint(x: x, y: height))
        x += step
    }
    var y: CGFloat = 0
    while y <= height {
        cg.move(to: CGPoint(x: 0, y: y))
        cg.addLine(to: CGPoint(x: width, y: y))
        y += step
    }
    cg.strokePath()
    cg.restoreGState()
}

@discardableResult
func drawText(
    _ text: String,
    at point: CGPoint,
    size: CGFloat,
    weight: NSFont.Weight = .regular,
    color: NSColor = .white,
    mono: Bool = false,
    maxWidth: CGFloat? = nil,
    align: NSTextAlignment = .left,
    lineSpacing: CGFloat = 4
) -> CGSize {
    let font = mono
        ? NSFont.monospacedSystemFont(ofSize: size, weight: weight)
        : NSFont.systemFont(ofSize: size, weight: weight)
    let para = NSMutableParagraphStyle()
    para.alignment = align
    para.lineSpacing = lineSpacing
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color,
        .paragraphStyle: para,
    ]
    let attr = NSAttributedString(string: text, attributes: attrs)
    if let maxWidth {
        let rect = CGRect(x: point.x, y: point.y, width: maxWidth, height: 1000)
        attr.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading])
        return attr.boundingRect(with: CGSize(width: maxWidth, height: 1000), options: [.usesLineFragmentOrigin, .usesFontLeading]).size
    } else {
        attr.draw(at: point)
        return attr.size()
    }
}

func drawPill(
    _ cg: CGContext,
    text: String,
    x: CGFloat,
    y: CGFloat,
    fontSize: CGFloat,
    textColor: NSColor,
    bgColor: NSColor,
    borderColor: NSColor? = nil,
    padH: CGFloat = 18,
    padV: CGFloat = 8
) -> CGFloat {
    let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
    let size = (text as NSString).size(withAttributes: [.font: font])
    let rect = CGRect(x: x, y: y, width: size.width + padH * 2, height: size.height + padV * 2)
    fillRoundedRect(cg, rect, radius: rect.height / 2, color: bgColor, stroke: borderColor, lineWidth: 1.5)
    drawText(text, at: CGPoint(x: x + padH, y: y + padV - 1), size: fontSize, weight: .semibold, color: textColor)
    return rect.width
}

func drawTrafficLights(_ cg: CGContext, x: CGFloat, y: CGFloat, r: CGFloat = 8, spacing: CGFloat = 26) {
    let cols = [rgba(255, 95, 86), rgba(255, 189, 46), rgba(39, 201, 63)]
    for (i, c) in cols.enumerated() {
        let cx = x + CGFloat(i) * spacing
        cg.setFillColor(c.cgColor)
        cg.fillEllipse(in: CGRect(x: cx - r, y: y - r, width: r * 2, height: r * 2))
    }
}

func drawAppIcon(_ cg: CGContext, rect: CGRect) {
    let radius = rect.width * 0.225
    fillLinearGradient(
        cg, rect, radius: radius,
        colors: [rgba(28, 92, 235), rgba(92, 56, 224)],
        start: CGPoint(x: rect.minX, y: rect.minY),
        end: CGPoint(x: rect.maxX, y: rect.maxY)
    )
    // Inner monitor outline
    let s = rect.width
    let monW = s * 0.62
    let monH = s * 0.42
    let monRect = CGRect(
        x: rect.minX + (s - monW) / 2,
        y: rect.minY + s * 0.22,
        width: monW,
        height: monH
    )
    fillRoundedRect(
        cg, monRect, radius: s * 0.05,
        color: NSColor.white.withAlphaComponent(0.18),
        stroke: NSColor.white.withAlphaComponent(0.95),
        lineWidth: max(2.0, s * 0.036)
    )
    // Stand
    let standW = s * 0.14
    let standH = s * 0.09
    cg.setFillColor(NSColor.white.withAlphaComponent(0.92).cgColor)
    cg.fill(CGRect(x: rect.midX - standW / 2, y: monRect.maxY, width: standW, height: standH))
    let baseW = s * 0.30
    let baseH = max(3.0, s * 0.034)
    fillRoundedRect(
        cg,
        CGRect(x: rect.midX - baseW / 2, y: monRect.maxY + standH - 1, width: baseW, height: baseH),
        radius: baseH / 2,
        color: NSColor.white.withAlphaComponent(0.92)
    )
    // "2x" text centered in monitor
    let font = NSFont.systemFont(ofSize: s * 0.22, weight: .bold)
    let str = "2x"
    let ts = (str as NSString).size(withAttributes: [.font: font])
    drawText(str, at: CGPoint(x: monRect.midX - ts.width / 2, y: monRect.midY - ts.height / 2 - 1), size: s * 0.22, weight: .bold, color: .white)
}

func drawCheckCircle(_ cg: CGContext, center: CGPoint, radius: CGFloat, bg: NSColor, checkColor: NSColor) {
    cg.saveGState()
    cg.setFillColor(bg.cgColor)
    cg.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    cg.setStrokeColor(checkColor.cgColor)
    cg.setLineWidth(radius * 0.28)
    cg.setLineCap(.round)
    cg.setLineJoin(.round)
    cg.move(to: CGPoint(x: center.x - radius * 0.38, y: center.y + radius * 0.02))
    cg.addLine(to: CGPoint(x: center.x - radius * 0.08, y: center.y + radius * 0.32))
    cg.addLine(to: CGPoint(x: center.x + radius * 0.42, y: center.y - radius * 0.28))
    cg.strokePath()
    cg.restoreGState()
}

// MARK: - 1. Hero Banner (2400 x 1260)

let heroData = makeCanvas(width: 2400, height: 1260) { cg, W, H in
    // Background gradient + ambient glows + subtle grid
    fillLinearGradient(
        cg, CGRect(x: 0, y: 0, width: W, height: H), radius: 0,
        colors: [rgba(10, 14, 28), rgba(16, 22, 46), rgba(11, 16, 32)],
        start: CGPoint(x: 0, y: 0), end: CGPoint(x: W, y: H)
    )
    drawGlow(cg, center: CGPoint(x: 420, y: 260), radius: 700, color: rgba(46, 120, 255, 0.26))
    drawGlow(cg, center: CGPoint(x: 1850, y: 780), radius: 760, color: rgba(112, 68, 255, 0.24))
    drawGlow(cg, center: CGPoint(x: 1450, y: 220), radius: 520, color: rgba(34, 211, 238, 0.14))
    drawSubtleGrid(cg, width: W, height: H, step: 72, alpha: 0.04)

    // Left Hero Column
    let lx: CGFloat = 120
    drawAppIcon(cg, rect: CGRect(x: lx, y: 150, width: 132, height: 132))
    _ = drawPill(
        cg,
        text: "OPEN SOURCE · MIT LICENSE",
        x: lx + 162, y: 194,
        fontSize: 22,
        textColor: rgba(125, 211, 252),
        bgColor: rgba(56, 189, 248, 0.14),
        borderColor: rgba(56, 189, 248, 0.35),
        padH: 22, padV: 10
    )

    drawText("HiDPI Manager", at: CGPoint(x: lx, y: 326), size: 96, weight: .bold, color: .white)
    drawText(
        "Crisp Retina Scaling for 2K & Ultrawide Displays on macOS",
        at: CGPoint(x: lx, y: 454),
        size: 38, weight: .medium,
        color: rgba(203, 213, 225),
        maxWidth: 980, lineSpacing: 8
    )
    drawText(
        "零第三方依赖 · 原生 macOS 外接屏视网膜缩放管理器与 CLI",
        at: CGPoint(x: lx, y: 576),
        size: 32, weight: .regular,
        color: rgba(148, 163, 184),
        maxWidth: 980
    )

    // Feature Pills (2 rows x 2)
    let pillY1: CGFloat = 690
    let w1 = drawPill(
        cg, text: "Apple Silicon & Intel Universal",
        x: lx, y: pillY1, fontSize: 24,
        textColor: rgba(226, 232, 240),
        bgColor: rgba(255, 255, 255, 0.07),
        borderColor: rgba(255, 255, 255, 0.16),
        padH: 24, padV: 14
    )
    _ = drawPill(
        cg, text: "1.9 MB Native SwiftUI",
        x: lx + w1 + 20, y: pillY1, fontSize: 24,
        textColor: rgba(226, 232, 240),
        bgColor: rgba(255, 255, 255, 0.07),
        borderColor: rgba(255, 255, 255, 0.16),
        padH: 24, padV: 14
    )

    let pillY2: CGFloat = 772
    let w3 = drawPill(
        cg, text: "100% Free · No Subscription",
        x: lx, y: pillY2, fontSize: 24,
        textColor: rgba(134, 239, 172),
        bgColor: rgba(34, 197, 94, 0.14),
        borderColor: rgba(34, 197, 94, 0.35),
        padH: 24, padV: 14
    )
    _ = drawPill(
        cg, text: "Persists Without App Running",
        x: lx + w3 + 20, y: pillY2, fontSize: 24,
        textColor: rgba(196, 181, 253),
        bgColor: rgba(139, 92, 246, 0.16),
        borderColor: rgba(139, 92, 246, 0.38),
        padH: 24, padV: 14
    )

    // Quick Stats Row at bottom-left
    let statY: CGFloat = 940
    let stats: [(String, String)] = [
        ("0", "Third-Party Deps"),
        ("80+", "Smooth HiDPI Steps"),
        ("2×", "Retina Supersampling"),
    ]
    for (idx, item) in stats.enumerated() {
        let sx = lx + CGFloat(idx) * 320
        fillRoundedRect(
            cg, CGRect(x: sx, y: statY, width: 292, height: 156), radius: 22,
            color: rgba(255, 255, 255, 0.045),
            stroke: rgba(255, 255, 255, 0.11),
            lineWidth: 1.5
        )
        drawText(item.0, at: CGPoint(x: sx + 28, y: statY + 24), size: 54, weight: .bold, color: .white)
        drawText(item.1, at: CGPoint(x: sx + 28, y: statY + 98), size: 22, weight: .medium, color: rgba(148, 163, 184))
    }

    // Right Column: High-Fidelity Native macOS Window Mockup
    let winRect = CGRect(x: 1210, y: 105, width: 1070, height: 1050)
    fillRoundedRect(
        cg, winRect, radius: 28,
        color: rgba(26, 30, 42, 0.96),
        stroke: rgba(255, 255, 255, 0.16),
        lineWidth: 2,
        shadow: (rgba(0, 0, 0, 0.55), 54, 24)
    )

    // Window Titlebar
    let titleBar = CGRect(x: winRect.minX, y: winRect.minY, width: winRect.width, height: 76)
    fillRoundedRect(cg, titleBar, radius: 28, color: rgba(36, 42, 58, 0.88))
    cg.setFillColor(rgba(36, 42, 58, 0.88).cgColor)
    cg.fill(CGRect(x: winRect.minX, y: winRect.minY + 40, width: winRect.width, height: 36))
    drawTrafficLights(cg, x: winRect.minX + 38, y: winRect.minY + 38, r: 10, spacing: 32)
    drawText("HiDPI Manager", at: CGPoint(x: winRect.midX - 102, y: winRect.minY + 22), size: 26, weight: .semibold, color: rgba(226, 232, 240))
    // Divider
    cg.setFillColor(rgba(255, 255, 255, 0.08).cgColor)
    cg.fill(CGRect(x: winRect.minX, y: winRect.minY + 76, width: winRect.width, height: 1.5))

    let innerX = winRect.minX + 36
    let innerW = winRect.width - 72

    // Display Status Card
    let card1 = CGRect(x: innerX, y: winRect.minY + 110, width: innerW, height: 224)
    fillRoundedRect(cg, card1, radius: 20, color: rgba(38, 44, 60), stroke: rgba(255, 255, 255, 0.09), lineWidth: 1.5)
    drawText("24\" QHD 2K Display", at: CGPoint(x: card1.minX + 30, y: card1.minY + 28), size: 36, weight: .bold, color: .white)
    _ = drawPill(cg, text: "主屏", x: card1.minX + 390, y: card1.minY + 32, fontSize: 19, textColor: rgba(147, 197, 253), bgColor: rgba(59, 130, 246, 0.22), padH: 14, padV: 6)
    _ = drawPill(cg, text: "外接屏", x: card1.minX + 474, y: card1.minY + 32, fontSize: 19, textColor: rgba(203, 213, 225), bgColor: rgba(255, 255, 255, 0.1), padH: 14, padV: 6)
    drawText("约 24.0 英寸 (531×300mm)  ·  可用 HiDPI: 80 档", at: CGPoint(x: card1.minX + 30, y: card1.minY + 86), size: 22, weight: .regular, color: rgba(148, 163, 184))

    // Right side HiDPI Badge in card (pixel-aligned to right margin)
    let badgeText = "HiDPI 2x 已开启"
    let badgeFont = NSFont.systemFont(ofSize: 21, weight: .semibold)
    let badgeW = (badgeText as NSString).size(withAttributes: [.font: badgeFont]).width + 36
    _ = drawPill(
        cg, text: badgeText,
        x: card1.maxX - 28 - badgeW, y: card1.minY + 26,
        fontSize: 21,
        textColor: rgba(74, 222, 128),
        bgColor: rgba(34, 197, 94, 0.18),
        borderColor: rgba(34, 197, 94, 0.4),
        padH: 18, padV: 8
    )
    drawText(
        "UI 2048 × 1152 · 60Hz",
        at: CGPoint(x: card1.maxX - 428, y: card1.minY + 78),
        size: 24, weight: .semibold, color: .white, mono: true,
        maxWidth: 400, align: .right
    )
    drawText(
        "渲染画布 4096 × 2304",
        at: CGPoint(x: card1.maxX - 428, y: card1.minY + 114),
        size: 19, weight: .regular, color: rgba(148, 163, 184), mono: true,
        maxWidth: 400, align: .right
    )

    cg.setFillColor(rgba(255, 255, 255, 0.08).cgColor)
    cg.fill(CGRect(x: card1.minX + 26, y: card1.minY + 158, width: card1.width - 52, height: 1.5))
    drawCheckCircle(cg, center: CGPoint(x: card1.minX + 44, y: card1.minY + 191), radius: 13, bg: rgba(34, 197, 94), checkColor: rgba(15, 23, 42))
    drawText("系统原生 Override 已就绪 · 脱离软件永久生效", at: CGPoint(x: card1.minX + 68, y: card1.minY + 177), size: 22, weight: .medium, color: rgba(74, 222, 128))

    // Quick Presets Section
    let sec2Y = card1.maxY + 34
    drawText("一键快捷档位", at: CGPoint(x: innerX, y: sec2Y), size: 26, weight: .semibold, color: rgba(226, 232, 240))
    let presets: [(String, String, Bool, Bool)] = [
        ("1712 × 963", "★ 已收藏 · 超大字省眼", false, true),
        ("2048 × 1152", "均衡推荐 HiDPI", true, false),
        ("1920 × 1080", "大字省眼 HiDPI", false, false),
        ("2240 × 1260", "更多空间 HiDPI", false, false),
    ]
    let btnW = (innerW - 22) / 2
    let btnH: CGFloat = 112
    for (idx, p) in presets.enumerated() {
        let col = idx % 2
        let row = idx / 2
        let bx = innerX + CGFloat(col) * (btnW + 22)
        let by = sec2Y + 46 + CGFloat(row) * (btnH + 18)
        let br = CGRect(x: bx, y: by, width: btnW, height: btnH)
        if p.2 {
            fillLinearGradient(
                cg, br, radius: 18,
                colors: [rgba(37, 99, 235), rgba(59, 130, 246)],
                start: CGPoint(x: br.minX, y: br.minY),
                end: CGPoint(x: br.maxX, y: br.maxY)
            )
            drawCheckCircle(cg, center: CGPoint(x: br.maxX - 42, y: br.midY), radius: 18, bg: .white, checkColor: rgba(37, 99, 235))
        } else {
            fillRoundedRect(cg, br, radius: 18, color: rgba(38, 44, 60), stroke: rgba(255, 255, 255, 0.1), lineWidth: 1.5)
        }
        drawText(p.0, at: CGPoint(x: br.minX + 26, y: br.minY + 22), size: 30, weight: .bold, color: .white, mono: true)
        drawText(
            p.1,
            at: CGPoint(x: br.minX + 26, y: br.minY + 66),
            size: 21, weight: .medium,
            color: p.2 ? rgba(219, 234, 254) : (p.3 ? rgba(251, 191, 36) : rgba(148, 163, 184))
        )
    }

    // Slider Section
    let sec3Y = sec2Y + 46 + (btnH + 18) * 2 + 18
    drawText("HiDPI 精细调节滑块", at: CGPoint(x: innerX, y: sec3Y), size: 26, weight: .semibold, color: rgba(226, 232, 240))
    drawText("2048 × 1152 (画布 4096 × 2304)", at: CGPoint(x: innerX + innerW - 390, y: sec3Y + 4), size: 21, weight: .regular, color: rgba(148, 163, 184), mono: true)

    let sliderBox = CGRect(x: innerX, y: sec3Y + 44, width: innerW, height: 84)
    fillRoundedRect(cg, sliderBox, radius: 18, color: rgba(38, 44, 60), stroke: rgba(255, 255, 255, 0.08), lineWidth: 1.5)
    drawText("字更大", at: CGPoint(x: sliderBox.minX + 24, y: sliderBox.minY + 29), size: 21, weight: .medium, color: rgba(148, 163, 184))
    drawText("内容更多", at: CGPoint(x: sliderBox.maxX - 112, y: sliderBox.minY + 29), size: 21, weight: .medium, color: rgba(148, 163, 184))

    let trackX = sliderBox.minX + 112
    let trackW = sliderBox.width - 246
    let trackY = sliderBox.midY - 5
    fillRoundedRect(cg, CGRect(x: trackX, y: trackY, width: trackW, height: 10), radius: 5, color: rgba(71, 85, 105))
    let thumbPos = trackX + trackW * 0.56
    fillRoundedRect(cg, CGRect(x: trackX, y: trackY, width: thumbPos - trackX, height: 10), radius: 5, color: rgba(59, 130, 246))
    // Thumb circle
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -2), blur: 10, color: rgba(0, 0, 0, 0.45).cgColor)
    cg.setFillColor(NSColor.white.cgColor)
    cg.fillEllipse(in: CGRect(x: thumbPos - 18, y: sliderBox.midY - 18, width: 36, height: 36))
    cg.restoreGState()

    // Bottom System Override Action Bar
    let sec4Y = sliderBox.maxY + 28
    let actBox = CGRect(x: innerX, y: sec4Y, width: innerW, height: 96)
    fillRoundedRect(cg, actBox, radius: 18, color: rgba(38, 44, 60), stroke: rgba(255, 255, 255, 0.08), lineWidth: 1.5)
    let actButtons: [(String, Bool)] = [
        ("✦ 生成并安装配置", true),
        ("备份当前配置", false),
        ("从备份恢复", false),
        ("恢复系统默认", false),
    ]
    var curX = actBox.minX + 24
    for (title, primary) in actButtons {
        let bw = drawPill(
            cg, text: title,
            x: curX, y: actBox.minY + 24,
            fontSize: 21,
            textColor: primary ? .white : rgba(226, 232, 240),
            bgColor: primary ? rgba(37, 99, 235) : rgba(255, 255, 255, 0.08),
            borderColor: primary ? rgba(96, 165, 250, 0.5) : rgba(255, 255, 255, 0.14),
            padH: 22, padV: 11
        )
        curX += bw + 16
    }

    // Status Footer inside window
    let footerY = winRect.maxY - 56
    cg.setFillColor(rgba(255, 255, 255, 0.08).cgColor)
    cg.fill(CGRect(x: winRect.minX, y: footerY, width: winRect.width, height: 1.5))
    cg.setFillColor(rgba(34, 197, 94).cgColor)
    cg.fillEllipse(in: CGRect(x: innerX, y: footerY + 22, width: 12, height: 12))
    drawText("已切换 24\" QHD 2K Display → 2048 × 1152 60Hz [HiDPI]", at: CGPoint(x: innerX + 24, y: footerY + 15), size: 20, weight: .regular, color: rgba(148, 163, 184))
}

if let heroData {
    try heroData.write(to: outDir.appendingPathComponent("hero-banner.png"))
}

// MARK: - 2. Before vs After Visual Comparison (2400 x 1220)

let compData = makeCanvas(width: 2400, height: 1220) { cg, W, H in
    fillLinearGradient(
        cg, CGRect(x: 0, y: 0, width: W, height: H), radius: 0,
        colors: [rgba(12, 16, 30), rgba(18, 24, 44)],
        start: CGPoint(x: 0, y: 0), end: CGPoint(x: W, y: H)
    )
    drawGlow(cg, center: CGPoint(x: 580, y: 500), radius: 620, color: rgba(239, 68, 68, 0.14))
    drawGlow(cg, center: CGPoint(x: 1820, y: 500), radius: 660, color: rgba(34, 197, 94, 0.16))
    drawSubtleGrid(cg, width: W, height: H, step: 72, alpha: 0.035)

    // Top Header
    drawText("Why HiDPI Matters on 2K External Monitors", at: CGPoint(x: 0, y: 56), size: 54, weight: .bold, color: .white, maxWidth: W, align: .center)
    drawText("24\" / 27\" 2K (2560×1440) 显示器在 macOS 下的默认痛点 vs 开启原生 HiDPI 对比", at: CGPoint(x: 0, y: 128), size: 28, weight: .regular, color: rgba(148, 163, 184), maxWidth: W, align: .center)

    let cardY: CGFloat = 204
    let cardW: CGFloat = 1040
    let cardH: CGFloat = 760

    // LEFT CARD: BEFORE (LoDPI)
    let leftCard = CGRect(x: 110, y: cardY, width: cardW, height: cardH)
    fillRoundedRect(cg, leftCard, radius: 26, color: rgba(24, 28, 40, 0.96), stroke: rgba(248, 113, 113, 0.38), lineWidth: 2, shadow: (rgba(0, 0, 0, 0.45), 36, 16))
    _ = drawPill(cg, text: "BEFORE · 默认原生 LoDPI 1x", x: leftCard.minX + 34, y: leftCard.minY + 30, fontSize: 22, textColor: rgba(252, 165, 165), bgColor: rgba(239, 68, 68, 0.18), borderColor: rgba(239, 68, 68, 0.45), padH: 20, padV: 8)
    drawText(
        "2560 × 1440 (1x)  ·  无视网膜缩放",
        at: CGPoint(x: leftCard.maxX - 514, y: leftCard.minY + 38),
        size: 22, weight: .medium, color: rgba(148, 163, 184), mono: true,
        maxWidth: 480, align: .right
    )

    // Simulated Tiny macOS Desktop inside Left Card
    let leftScreen = CGRect(x: leftCard.minX + 34, y: leftCard.minY + 98, width: cardW - 68, height: 470)
    fillRoundedRect(cg, leftScreen, radius: 16, color: rgba(18, 22, 32), stroke: rgba(255, 255, 255, 0.1), lineWidth: 1.5)
    // Tiny top menu bar
    fillRoundedRect(cg, CGRect(x: leftScreen.minX, y: leftScreen.minY, width: leftScreen.width, height: 22), radius: 6, color: rgba(34, 40, 56))
    drawText("  Finder   File   Edit   View   Window   Help", at: CGPoint(x: leftScreen.minX + 12, y: leftScreen.minY + 4), size: 11, weight: .regular, color: rgba(180, 190, 205))
    drawText("Sun 10:45 PM", at: CGPoint(x: leftScreen.maxX - 82, y: leftScreen.minY + 4), size: 11, weight: .regular, color: rgba(180, 190, 205))

    // Tiny cramped app window inside left screen
    let tinyWin = CGRect(x: leftScreen.minX + 52, y: leftScreen.minY + 52, width: 520, height: 290)
    fillRoundedRect(cg, tinyWin, radius: 10, color: rgba(30, 35, 48), stroke: rgba(255, 255, 255, 0.12), lineWidth: 1)
    drawTrafficLights(cg, x: tinyWin.minX + 16, y: tinyWin.minY + 14, r: 4.5, spacing: 13)
    drawText("Documents — Project Notes.md", at: CGPoint(x: tinyWin.minX + 165, y: tinyWin.minY + 7), size: 11, weight: .medium, color: rgba(160, 174, 192))
    drawText("Quarterly Engineering Review", at: CGPoint(x: tinyWin.minX + 20, y: tinyWin.minY + 44), size: 15, weight: .semibold, color: rgba(210, 218, 230))
    drawText(
        "At native 1x LoDPI on a 24-inch 2K panel (~123 PPI), system menus, code editors,\nand browser fonts render physically too small with thin, aliased strokes.\n\n在 24 寸 2K 屏上 1:1 点对点显示，字体图标过小、笔画发细锯齿；\n如果在系统设置里直接选 1080p LoDPI，又会被低清拉伸导致整屏发糊。",
        at: CGPoint(x: tinyWin.minX + 20, y: tinyWin.minY + 76),
        size: 12.5, weight: .light, color: rgba(160, 174, 192),
        maxWidth: 480, lineSpacing: 5
    )

    // Blurry Loupe inset on bottom-right of leftScreen
    let loupeL = CGRect(x: leftScreen.maxX - 340, y: leftScreen.maxY - 196, width: 310, height: 170)
    fillRoundedRect(cg, loupeL, radius: 16, color: rgba(36, 26, 34), stroke: rgba(248, 113, 113, 0.7), lineWidth: 2, shadow: (rgba(0, 0, 0, 0.5), 18, 8))
    drawText("1x LoDPI 字体边缘放大示意", at: CGPoint(x: loupeL.minX + 18, y: loupeL.minY + 14), size: 17, weight: .semibold, color: rgba(252, 165, 165))
    // Simulate jagged/thin/ghosted font
    drawText("Aa 清晰度", at: CGPoint(x: loupeL.minX + 22, y: loupeL.minY + 54), size: 54, weight: .ultraLight, color: rgba(226, 232, 240, 0.45))
    drawText("Aa 清晰度", at: CGPoint(x: loupeL.minX + 24, y: loupeL.minY + 54), size: 54, weight: .ultraLight, color: rgba(252, 165, 165, 0.35))
    drawText("笔画偏细 / 锯齿感 / 调低则发糊", at: CGPoint(x: loupeL.minX + 18, y: loupeL.minY + 130), size: 17, weight: .regular, color: rgba(203, 213, 225))

    // Left bullet points
    drawText("✕  UI 与图标比标准 macOS 缩小约 12%~20%，久看累眼", at: CGPoint(x: leftCard.minX + 38, y: leftScreen.maxY + 34), size: 25, weight: .medium, color: rgba(252, 165, 165))
    drawText("✕  系统默认 0 个 HiDPI 选项，调低分辨率直接变模糊", at: CGPoint(x: leftCard.minX + 38, y: leftScreen.maxY + 82), size: 25, weight: .medium, color: rgba(252, 165, 165))
    drawText("✕  商业软件高级缩放功能通常需要付费买断或订阅", at: CGPoint(x: leftCard.minX + 38, y: leftScreen.maxY + 130), size: 25, weight: .medium, color: rgba(203, 213, 225))

    // RIGHT CARD: AFTER (HiDPI 2x)
    let rightCard = CGRect(x: 1250, y: cardY, width: cardW, height: cardH)
    fillRoundedRect(cg, rightCard, radius: 26, color: rgba(24, 30, 44, 0.96), stroke: rgba(74, 222, 128, 0.48), lineWidth: 2.2, shadow: (rgba(0, 0, 0, 0.45), 36, 16))
    _ = drawPill(cg, text: "AFTER · HiDPI Manager 2x", x: rightCard.minX + 34, y: rightCard.minY + 30, fontSize: 22, textColor: rgba(134, 239, 172), bgColor: rgba(34, 197, 94, 0.18), borderColor: rgba(34, 197, 94, 0.48), padH: 20, padV: 8)
    drawText(
        "UI 2048×1152 · Canvas 4096×2304",
        at: CGPoint(x: rightCard.maxX - 514, y: rightCard.minY + 38),
        size: 22, weight: .medium, color: rgba(134, 239, 172), mono: true,
        maxWidth: 480, align: .right
    )

    // Simulated Crisp Retina macOS Desktop inside Right Card
    let rightScreen = CGRect(x: rightCard.minX + 34, y: rightCard.minY + 98, width: cardW - 68, height: 470)
    fillRoundedRect(cg, rightScreen, radius: 16, color: rgba(18, 24, 38), stroke: rgba(74, 222, 128, 0.22), lineWidth: 1.5)
    // Comfortable scaled menu bar
    fillRoundedRect(cg, CGRect(x: rightScreen.minX, y: rightScreen.minY, width: rightScreen.width, height: 34), radius: 8, color: rgba(36, 44, 64))
    drawText("   Finder    File    Edit    View    Window", at: CGPoint(x: rightScreen.minX + 18, y: rightScreen.minY + 7), size: 17, weight: .medium, color: .white)
    drawText("HiDPI 2x  ·  10:45 PM", at: CGPoint(x: rightScreen.maxX - 200, y: rightScreen.minY + 7), size: 17, weight: .medium, color: rgba(134, 239, 172))

    // Comfortable crisp window inside right screen
    let niceWin = CGRect(x: rightScreen.minX + 38, y: rightScreen.minY + 56, width: 690, height: 356)
    fillRoundedRect(cg, niceWin, radius: 14, color: rgba(34, 41, 58), stroke: rgba(255, 255, 255, 0.16), lineWidth: 1.5, shadow: (rgba(0, 0, 0, 0.4), 18, 8))
    drawTrafficLights(cg, x: niceWin.minX + 24, y: niceWin.minY + 22, r: 7, spacing: 22)
    drawText("Documents — Project Notes.md", at: CGPoint(x: niceWin.minX + 210, y: niceWin.minY + 12), size: 17, weight: .semibold, color: rgba(226, 232, 240))
    drawText("Quarterly Engineering Review", at: CGPoint(x: niceWin.minX + 28, y: niceWin.minY + 62), size: 28, weight: .bold, color: .white)
    drawText(
        "True 2× HiDPI supersampling renders UI at 4096×2304 internally\nand downscales cleanly to your 2K panel.\n\n文字比例自然舒展、笔画饱满锐利，同时可按需自由拖动滑块\n微调至 1712×963 / 1920×1080 / 2048×1152 等舒适档位。",
        at: CGPoint(x: niceWin.minX + 28, y: niceWin.minY + 114),
        size: 20, weight: .regular, color: rgba(226, 232, 240),
        maxWidth: 630, lineSpacing: 8
    )

    // Crisp Loupe inset on bottom-right of rightScreen
    let loupeR = CGRect(x: rightScreen.maxX - 340, y: rightScreen.maxY - 196, width: 310, height: 170)
    fillRoundedRect(cg, loupeR, radius: 16, color: rgba(20, 40, 38), stroke: rgba(74, 222, 128, 0.8), lineWidth: 2, shadow: (rgba(0, 0, 0, 0.5), 18, 8))
    drawText("2x HiDPI 视网膜渲染示意", at: CGPoint(x: loupeR.minX + 18, y: loupeR.minY + 14), size: 17, weight: .semibold, color: rgba(134, 239, 172))
    drawText("Aa 清晰度", at: CGPoint(x: loupeR.minX + 22, y: loupeR.minY + 52), size: 54, weight: .semibold, color: .white)
    drawText("饱满锐利 · 舒适比例 · 原生抗锯齿", at: CGPoint(x: loupeR.minX + 18, y: loupeR.minY + 130), size: 17, weight: .medium, color: rgba(187, 247, 208))

    // Right bullet points
    drawText("✓  解锁 80+ 连续 HiDPI 档位，滑块一拉即刻调到最护眼比例", at: CGPoint(x: rightCard.minX + 38, y: rightScreen.maxY + 34), size: 25, weight: .medium, color: rgba(134, 239, 172))
    drawText("✓  写入 macOS 原生系统配置，退出软件甚至卸载后依然永久生效", at: CGPoint(x: rightCard.minX + 38, y: rightScreen.maxY + 82), size: 25, weight: .medium, color: rgba(134, 239, 172))
    drawText("✓  100% 开源免费（MIT），零后台常驻负担，支持一键还原默认", at: CGPoint(x: rightCard.minX + 38, y: rightScreen.maxY + 130), size: 25, weight: .medium, color: rgba(226, 232, 240))

    // Bottom Pipeline Strip
    let strip = CGRect(x: 110, y: 1018, width: 2180, height: 140)
    fillRoundedRect(cg, strip, radius: 22, color: rgba(255, 255, 255, 0.045), stroke: rgba(255, 255, 255, 0.1), lineWidth: 1.5)
    let steps: [(String, String)] = [
        ("1. Generate Plist", "标准 Display Overrides 配置"),
        ("2. 2× Retina Canvas", "内部按 4096×2304 超采样渲染"),
        ("3. CoreGraphics API", "公开原生接口切换与持久化"),
        ("4. Always Active", "无需关 SIP · 脱离软件永久保留"),
    ]
    for (i, st) in steps.enumerated() {
        let sx = strip.minX + 46 + CGFloat(i) * 535
        drawText(st.0, at: CGPoint(x: sx, y: strip.minY + 30), size: 28, weight: .bold, color: rgba(125, 211, 252))
        drawText(st.1, at: CGPoint(x: sx, y: strip.minY + 78), size: 23, weight: .regular, color: rgba(203, 213, 225))
        if i < steps.count - 1 {
            drawText("→", at: CGPoint(x: sx + 455, y: strip.minY + 46), size: 38, weight: .bold, color: rgba(100, 116, 139))
        }
    }
}

if let compData {
    try compData.write(to: outDir.appendingPathComponent("before-after-comparison.png"))
}

// MARK: - 3. Dual Mode Showcase: Native App + Zero-Dep CLI (2400 x 980)

let archData = makeCanvas(width: 2400, height: 980) { cg, W, H in
    fillLinearGradient(
        cg, CGRect(x: 0, y: 0, width: W, height: H), radius: 0,
        colors: [rgba(11, 15, 28), rgba(17, 23, 42)],
        start: CGPoint(x: 0, y: 0), end: CGPoint(x: W, y: H)
    )
    drawGlow(cg, center: CGPoint(x: 600, y: 500), radius: 580, color: rgba(59, 130, 246, 0.18))
    drawGlow(cg, center: CGPoint(x: 1800, y: 500), radius: 580, color: rgba(168, 85, 247, 0.16))
    drawSubtleGrid(cg, width: W, height: H, step: 72, alpha: 0.035)

    drawText("Native GUI App  +  Zero-Dependency CLI", at: CGPoint(x: 0, y: 52), size: 52, weight: .bold, color: .white, maxWidth: W, align: .center)
    drawText("桌面图形化交互与极客命令行双形态，均不依赖任何第三方库", at: CGPoint(x: 0, y: 122), size: 27, weight: .regular, color: rgba(148, 163, 184), maxWidth: W, align: .center)

    // Left Card: Menu Bar & App Features Bento
    let c1 = CGRect(x: 110, y: 196, width: 1050, height: 700)
    fillRoundedRect(cg, c1, radius: 24, color: rgba(24, 30, 44, 0.96), stroke: rgba(96, 165, 250, 0.35), lineWidth: 2, shadow: (rgba(0, 0, 0, 0.45), 32, 14))
    _ = drawPill(cg, text: "SwiftUI + AppKit", x: c1.minX + 34, y: c1.minY + 32, fontSize: 21, textColor: rgba(147, 197, 253), bgColor: rgba(59, 130, 246, 0.2), borderColor: rgba(59, 130, 246, 0.45), padH: 18, padV: 7)
    drawText("桌面 App 与顶部菜单栏快切", at: CGPoint(x: c1.minX + 34, y: c1.minY + 90), size: 38, weight: .bold, color: .white)

    let features: [(String, String, String)] = [
        ("✦ 一键生成原生 HiDPI 配置", "自动识别显示器 Vendor/Product ID 与 16:9 / 16:10 / 21:9 / 32:9 比例，支持精细多档与自定义分辨率。", "原生管理员弹窗写入"),
        ("★ 收藏常用档位 & 精细滑块", "拖动滑块秒切 80+ 档 HiDPI，点击星标固定最顺手的分辨率，重启自动记住。", "CoreGraphics 秒级生效"),
        ("↺ 备份 · 恢复 · 一键还原默认", "随时备份系统 Override plist，误删或系统升级后一键恢复，也支持彻底恢复出厂默认。", "完整后悔药机制"),
        ("⌘ 常驻菜单栏 & 开机自启", "关闭主窗后自动退居顶部菜单栏显示器图标，随时点一下快切；内置原生 SMAppService 自启开关。", "仅 1.9 MB 双架构"),
    ]
    for (i, f) in features.enumerated() {
        let fy = c1.minY + 168 + CGFloat(i) * 124
        let fr = CGRect(x: c1.minX + 34, y: fy, width: c1.width - 68, height: 108)
        fillRoundedRect(cg, fr, radius: 16, color: rgba(36, 43, 62, 0.92), stroke: rgba(255, 255, 255, 0.08), lineWidth: 1.5)
        drawText(f.0, at: CGPoint(x: fr.minX + 22, y: fr.minY + 16), size: 25, weight: .semibold, color: .white)
        let tagFont = NSFont.systemFont(ofSize: 17, weight: .semibold)
        let tagW = (f.2 as NSString).size(withAttributes: [.font: tagFont]).width + 28
        _ = drawPill(cg, text: f.2, x: fr.maxX - 22 - tagW, y: fr.minY + 14, fontSize: 17, textColor: rgba(134, 239, 172), bgColor: rgba(34, 197, 94, 0.14), padH: 14, padV: 5)
        drawText(f.1, at: CGPoint(x: fr.minX + 22, y: fr.minY + 56), size: 19, weight: .regular, color: rgba(148, 163, 184), maxWidth: fr.width - 44)
    }

    // Right Card: Terminal CLI Window
    let c2 = CGRect(x: 1210, y: 196, width: 1080, height: 700)
    fillRoundedRect(cg, c2, radius: 24, color: rgba(16, 20, 30, 0.98), stroke: rgba(167, 139, 250, 0.4), lineWidth: 2, shadow: (rgba(0, 0, 0, 0.5), 36, 16))

    // Terminal title bar
    let tbar = CGRect(x: c2.minX, y: c2.minY, width: c2.width, height: 64)
    fillRoundedRect(cg, tbar, radius: 24, color: rgba(30, 36, 52))
    cg.setFillColor(rgba(30, 36, 52).cgColor)
    cg.fill(CGRect(x: c2.minX, y: c2.minY + 32, width: c2.width, height: 32))
    drawTrafficLights(cg, x: c2.minX + 34, y: c2.minY + 32, r: 9, spacing: 28)
    drawText("Terminal — python3 cli/hidpi.py", at: CGPoint(x: c2.midX - 185, y: c2.minY + 19), size: 22, weight: .medium, color: rgba(203, 213, 225), mono: true)

    let tx = c2.minX + 36
    var ty = c2.minY + 96
    let lines: [(String, NSColor, NSFont.Weight)] = [
        ("$ python3 cli/hidpi.py status", rgba(125, 211, 252), .semibold),
        ("[3] 24\" QHD External Display (主屏, 外接屏)", rgba(226, 232, 240), .regular),
        ("    VendorID / ProductID : 0x10ac / 0xa0b1", rgba(148, 163, 184), .regular),
        ("    当前逻辑分辨率       : 2048 × 1152 @ 60Hz [HiDPI 2x]", rgba(134, 239, 172), .medium),
        ("    实际渲染画布像素     : 4096 × 2304", rgba(148, 163, 184), .regular),
        ("    系统原生 Override    : 已存在 (/Library/Displays/...)", rgba(134, 239, 172), .regular),
        ("", .clear, .regular),
        ("$ python3 cli/hidpi.py generate --smooth --install", rgba(125, 211, 252), .semibold),
        ("已生成 macOS 原生 HiDPI 配置文件 (16:9 精细平滑, 81 档)", rgba(226, 232, 240), .regular),
        ("已安装到 /Library/Displays/Contents/Resources/Overrides/", rgba(196, 181, 253), .regular),
        ("", .clear, .regular),
        ("$ python3 cli/hidpi.py set 1712x963", rgba(125, 211, 252), .semibold),
        ("已切换 -> 1712x963 @60Hz [HiDPI]", rgba(134, 239, 172), .medium),
        ("回读确认: UI 1712x963 @60Hz [HiDPI] (画布 3424x1926)", rgba(148, 163, 184), .regular),
        ("", .clear, .regular),
        ("$ python3 cli/hidpi.py backup && python3 cli/hidpi.py restore", rgba(125, 211, 252), .semibold),
        ("备份完成: ~/.config/mac-hidpi-manager/backups/latest", rgba(251, 191, 36), .regular),
    ]
    for (line, color, weight) in lines {
        if !line.isEmpty {
            drawText(line, at: CGPoint(x: tx, y: ty), size: 21, weight: weight, color: color, mono: true)
        }
        ty += line.isEmpty ? 18 : 34
    }
}

if let archData {
    try archData.write(to: outDir.appendingPathComponent("app-and-cli-overview.png"))
}

print("Generated 3 README artwork PNGs in \(outDir.path)")
