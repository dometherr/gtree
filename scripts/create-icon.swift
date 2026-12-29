import AppKit

let output = CommandLine.arguments[1]
let side = 1024
let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
                              bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                              colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
NSGraphicsContext.current!.cgContext.clear(CGRect(x: 0, y: 0, width: side, height: side))
let scale = CGFloat(side) / 100
NSAffineTransform(transform: AffineTransform(scaleByX: scale, byY: scale)).concat()

func color(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

let tile = NSBezierPath(roundedRect: NSRect(x: 8, y: 8, width: 84, height: 84), xRadius: 20, yRadius: 20)
NSGradient(starting: color(0x141C23), ending: color(0x2B333B))!.draw(in: tile, angle: 90)
color(0x43545B).setStroke()
tile.lineWidth = 0.65
tile.stroke()

let inset = NSBezierPath(roundedRect: NSRect(x: 10, y: 10, width: 80, height: 80), xRadius: 18, yRadius: 18)
color(0xFFFFFF, alpha: 0.07).setStroke()
inset.lineWidth = 0.45
inset.stroke()

let canopy = NSBezierPath()
canopy.move(to: NSPoint(x: 50, y: 26))
canopy.line(to: NSPoint(x: 50, y: 73))
canopy.move(to: NSPoint(x: 50, y: 42))
canopy.curve(to: NSPoint(x: 28, y: 59), controlPoint1: NSPoint(x: 40, y: 42), controlPoint2: NSPoint(x: 34, y: 50))
canopy.move(to: NSPoint(x: 50, y: 42))
canopy.curve(to: NSPoint(x: 72, y: 59), controlPoint1: NSPoint(x: 60, y: 42), controlPoint2: NSPoint(x: 66, y: 50))
canopy.lineJoinStyle = .round
canopy.lineCapStyle = .round
canopy.lineWidth = 6.8
color(0x22E6A0).setStroke()
canopy.stroke()

for (x, y, tint) in [(CGFloat(28), CGFloat(59), UInt32(0x71EFBF)), (50, 73, 0xA5F6D9), (72, 59, 0x71EFBF)] {
    let radius: CGFloat = 4.65
    color(tint).setFill()
    NSBezierPath(ovalIn: NSRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)).fill()
}

NSGraphicsContext.restoreGraphicsState()
try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
