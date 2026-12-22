import AppKit

let output = CommandLine.arguments[1]
let side = 1024
let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
let ctx = NSGraphicsContext.current!.cgContext
ctx.clear(CGRect(x: 0, y: 0, width: side, height: side))
func color(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}
let tile = NSBezierPath(roundedRect: NSRect(x: 88, y: 88, width: 848, height: 848), xRadius: 191, yRadius: 191)
NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowColor = color(0x07080A, alpha: 0.55)
shadow.shadowBlurRadius = 32
shadow.shadowOffset = NSSize(width: 0, height: -22)
shadow.set()
color(0x121519).setFill()
tile.fill()
NSGraphicsContext.restoreGraphicsState()
NSGradient(starting: color(0x252B30), ending: color(0x101216))!.draw(in: tile, angle: -90)
color(0x41484C, alpha: 0.65).setStroke()
tile.lineWidth = 5
tile.stroke()
let inset = NSBezierPath(roundedRect: NSRect(x: 111, y: 111, width: 802, height: 802), xRadius: 171, yRadius: 171)
color(0xFFFFFF, alpha: 0.055).setStroke()
inset.lineWidth = 2
inset.stroke()

// A branching graph with a strong, simple silhouette at Dock sizes.
let accent = color(0x26E6A0)
let glow = color(0x26E6A0, alpha: 0.26)
func branchPath() -> NSBezierPath {
    let path = NSBezierPath()
    path.move(to: NSPoint(x: 512, y: 280))
    path.line(to: NSPoint(x: 512, y: 477))
    path.curve(to: NSPoint(x: 350, y: 691), controlPoint1: NSPoint(x: 512, y: 585), controlPoint2: NSPoint(x: 350, y: 555))
    path.move(to: NSPoint(x: 512, y: 456))
    path.curve(to: NSPoint(x: 674, y: 691), controlPoint1: NSPoint(x: 512, y: 567), controlPoint2: NSPoint(x: 674, y: 555))
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
    return path
}
NSGraphicsContext.saveGraphicsState()
let light = NSShadow()
light.shadowColor = glow
light.shadowBlurRadius = 27
light.shadowOffset = .zero
light.set()
let path = branchPath()
accent.setStroke()
path.lineWidth = 48
path.stroke()
for center in [NSPoint(x: 512, y: 280), NSPoint(x: 350, y: 691), NSPoint(x: 674, y: 691)] {
    let node = NSBezierPath(ovalIn: NSRect(x: center.x - 61, y: center.y - 61, width: 122, height: 122))
    color(0x171C20).setFill(); node.fill()
    accent.setStroke(); node.lineWidth = 35; node.stroke()
}
NSGraphicsContext.restoreGraphicsState()
NSGraphicsContext.restoreGraphicsState()
try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
