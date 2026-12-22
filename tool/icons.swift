// Build the launcher icons and the in-app mark using the same vector paths.
import AppKit
import Foundation

func icon(_ size: Int) -> Data {
    let pixels = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: pixels)
    let context = NSGraphicsContext.current!.cgContext
    context.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    let ground = NSBezierPath(roundedRect: NSRect(x: 72, y: 72, width: 880, height: 880), xRadius: 212, yRadius: 212)
    NSGradient(starting: NSColor(srgbRed: 0.045, green: 0.27, blue: 0.29, alpha: 1),
               ending: NSColor(srgbRed: 0.005, green: 0.59, blue: 0.51, alpha: 1))!.draw(in: ground, angle: 75)
    let center = CGPoint(x: 496, y: 512)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.setLineWidth(66)
    context.setStrokeColor(NSColor(srgbRed: 0.59, green: 0.99, blue: 0.84, alpha: 1).cgColor)
    context.addArc(center: center, radius: 309, startAngle: -0.82, endAngle: 0.18, clockwise: true)
    context.strokePath()
    context.setStrokeColor(NSColor.white.cgColor)
    context.addArc(center: center, radius: 167, startAngle: -0.89, endAngle: 0, clockwise: true)
    context.addLine(to: CGPoint(x: 487, y: 512))
    context.strokePath()
    context.setFillColor(NSColor.white.cgColor)
    context.fillEllipse(in: CGRect(x: 719, y: 365, width: 81, height: 81))
    NSGraphicsContext.restoreGraphicsState()
    return pixels.representation(using: .png, properties: [:])!
}
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
for n in [16,32,64,128,256,512,1024] {
    let data = icon(n)
    try data.write(to: root.appendingPathComponent("macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_\(n).png"))
    if n == 128 { try data.write(to: root.appendingPathComponent("assets/mark.png")) }
}
let sizes = [16, 24, 32, 48, 64, 128, 256]
var header = Data([0, 0, 1, 0, UInt8(sizes.count), 0])
var images = Data()
func le(_ n:Int) -> [UInt8] { (0..<4).map{UInt8(truncatingIfNeeded:n >> ($0 * 8))} }
for size in sizes {
    let png = icon(size)
    let width = UInt8(truncatingIfNeeded: size)
    header.append(contentsOf:[width,width,0,0,1,0,32,0]+le(png.count)+le(6+sizes.count*16+images.count))
    images.append(png)
}
try (header+images).write(to: root.appendingPathComponent("windows/runner/resources/app_icon.ico"))
