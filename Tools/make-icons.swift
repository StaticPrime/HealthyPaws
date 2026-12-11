#!/usr/bin/env swift
// Renders the HealthyPaws app icon at every size macOS needs.
// Usage: swift Tools/make-icons.swift Shared/Assets.xcassets/AppIcon.appiconset
import AppKit

let arguments = Array(CommandLine.arguments.dropFirst())
let outputFolder = URL(fileURLWithPath: arguments.first ?? ".")

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

/// The body's gradient (top, bottom), its base fill and the shade its shadows take: a pale mint.
let body = (top: UInt32(0xEAFBE4), bottom: UInt32(0xB9E8AA), base: UInt32(0xD2F2C8), shade: UInt32(0x0F4D06))
/// The heart's gradient (top, bottom): HealthyPaws' green, as on the logo.
let heartColors = (top: UInt32(0x45B82C), bottom: UInt32(0x14720B))

func shadow(_ hex: UInt32, _ alpha: CGFloat, blur: CGFloat, y: CGFloat) -> NSShadow {
    let shadow = NSShadow()
    shadow.shadowColor = color(hex, alpha)
    shadow.shadowBlurRadius = blur
    shadow.shadowOffset = NSSize(width: 0, height: y)
    return shadow
}

/// A heart fitted to `rect`, whose top is at its smallest y.
func heartPath(in rect: NSRect) -> NSBezierPath {
    func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
        NSPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
    }
    let path = NSBezierPath()
    path.move(to: point(0.5, 0.2))
    path.curve(to: point(0.76, 0), controlPoint1: point(0.54, 0.08), controlPoint2: point(0.63, 0))
    path.curve(to: point(1, 0.31), controlPoint1: point(0.91, 0), controlPoint2: point(1, 0.13))
    path.curve(to: point(0.5, 1), controlPoint1: point(1, 0.6), controlPoint2: point(0.72, 0.81))
    path.curve(to: point(0, 0.31), controlPoint1: point(0.28, 0.81), controlPoint2: point(0, 0.6))
    path.curve(to: point(0.24, 0), controlPoint1: point(0, 0.13), controlPoint2: point(0.09, 0))
    path.curve(to: point(0.5, 0.2), controlPoint1: point(0.37, 0), controlPoint2: point(0.46, 0.08))
    path.close()
    return path
}

/// Draws the icon in a 1024x1024 design space with a top-left origin. `detailed` adds what only shows at large sizes.
func drawIcon(detailed: Bool) {
    // Body: a light rounded square on the macOS icon grid (824pt body, 100pt margin).
    let bodyRect = NSRect(x: 100, y: 100, width: 824, height: 824)
    let bodyPath = NSBezierPath(roundedRect: bodyRect, xRadius: 186, yRadius: 186)
    NSGraphicsContext.saveGraphicsState()
    shadow(body.shade, 0.30, blur: 22, y: -10).set()
    color(body.base).setFill()
    bodyPath.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: color(body.top), ending: color(body.bottom))!.draw(in: bodyPath, angle: 90)

    // The heart.
    let heartRect = NSRect(x: 216, y: 226, width: 592, height: 560)
    let heart = heartPath(in: heartRect)
    NSGraphicsContext.saveGraphicsState()
    shadow(body.shade, 0.34, blur: 24, y: -12).set()
    color(heartColors.bottom).setFill()
    heart.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: color(heartColors.top), ending: color(heartColors.bottom))!.draw(in: heart, angle: 90)

    // A heartbeat across it: all is well.
    let beat = NSBezierPath()
    beat.move(to: NSPoint(x: 292, y: 468))
    for (x, y) in [(414, 468), (458, 392), (528, 566), (582, 420), (618, 468), (732, 468)] {
        beat.line(to: NSPoint(x: x, y: y))
    }
    beat.lineWidth = detailed ? 38 : 54
    beat.lineCapStyle = .round
    beat.lineJoinStyle = .round
    NSColor.white.setStroke()
    beat.stroke()

    // Paw print badge on the left, overlapping the heart's lower-left side, as on every PuggleSoft icon.
    let center = NSPoint(x: 322, y: 724)
    let pads: [NSRect] = [
        NSRect(x: center.x - 92, y: center.y - 30, width: 184, height: 150),
        NSRect(x: center.x - 152, y: center.y - 112, width: 70, height: 88),
        NSRect(x: center.x - 82, y: center.y - 168, width: 72, height: 92),
        NSRect(x: center.x + 10, y: center.y - 168, width: 72, height: 92),
        NSRect(x: center.x + 82, y: center.y - 112, width: 70, height: 88),
    ]
    NSGraphicsContext.saveGraphicsState()
    shadow(0x7C2D12, 0.25, blur: 12, y: -6).set()
    NSColor.white.setFill()
    for pad in pads { NSBezierPath(ovalIn: pad.insetBy(dx: -18, dy: -18)).fill() }
    NSGraphicsContext.restoreGraphicsState()
    color(0xFFB020).setFill()
    for pad in pads { NSBezierPath(ovalIn: pad).fill() }
}

func render(size: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    let transform = NSAffineTransform()
    transform.translateX(by: 0, yBy: CGFloat(size))
    transform.scaleX(by: CGFloat(size) / 1024, yBy: -CGFloat(size) / 1024)
    transform.concat()
    drawIcon(detailed: size >= 128)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

try! FileManager.default.createDirectory(at: outputFolder, withIntermediateDirectories: true)
let sizes: [(points: Int, scale: Int)] = [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)]
var images: [[String: String]] = []
for (points, scale) in sizes {
    let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
    try! render(size: points * scale).write(to: outputFolder.appendingPathComponent(name))
    images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": name])
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
let json = try! JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
try! json.write(to: outputFolder.appendingPathComponent("Contents.json"))
print("Wrote \(sizes.count) icons to \(outputFolder.path)")
