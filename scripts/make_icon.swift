// Renders the EgePy app icon (1024x1024 PNG): a pale mint squircle with a
// small coiled snake. Usage: swift scripts/make_icon.swift out.png
import AppKit

let size: CGFloat = 1024

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

struct Cubic {
    let p0, p1, p2, p3: CGPoint
    func point(_ t: CGFloat) -> CGPoint {
        let u = 1 - t
        let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
        return CGPoint(x: a * p0.x + b * p1.x + c * p2.x + d * p3.x,
                       y: a * p0.y + b * p1.y + c * p2.y + d * p3.y)
    }
    func tangent(_ t: CGFloat) -> CGVector {
        let u = 1 - t
        let dx = 3 * u * u * (p1.x - p0.x) + 6 * u * t * (p2.x - p1.x) + 3 * t * t * (p3.x - p2.x)
        let dy = 3 * u * u * (p1.y - p0.y) + 6 * u * t * (p2.y - p1.y) + 3 * t * t * (p3.y - p2.y)
        return CGVector(dx: dx, dy: dy)
    }
}

// Snake spine: tail (lower left) -> S curve -> head (upper right).
let spine = [
    Cubic(p0: CGPoint(x: 318, y: 300), p1: CGPoint(x: 520, y: 205),
          p2: CGPoint(x: 735, y: 300), p3: CGPoint(x: 640, y: 455)),
    Cubic(p0: CGPoint(x: 640, y: 455), p1: CGPoint(x: 560, y: 585),
          p2: CGPoint(x: 330, y: 560), p3: CGPoint(x: 400, y: 690)),
    Cubic(p0: CGPoint(x: 400, y: 690), p1: CGPoint(x: 440, y: 762),
          p2: CGPoint(x: 545, y: 770), p3: CGPoint(x: 612, y: 730)),
]

let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext

// --- Background squircle (macOS icon grid: 824 pt body) ---------------------
let body = NSRect(x: 100, y: 100, width: 824, height: 824)
let squircle = NSBezierPath(roundedRect: body, xRadius: 186, yRadius: 186)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 26, color: rgb(0x1E4D33, 0.30).cgColor)
rgb(0xC9EBD3).setFill()
squircle.fill()
ctx.restoreGState()
ctx.saveGState()
squircle.addClip()
NSGradient(colors: [rgb(0xE6F7EA), rgb(0xBFE6CB), rgb(0xA6D9B6)],
           atLocations: [0, 0.55, 1], colorSpace: .sRGB)!.draw(in: body, angle: -90)
// soft top sheen
NSGradient(colors: [NSColor.white.withAlphaComponent(0.45), NSColor.white.withAlphaComponent(0)])!
    .draw(in: NSRect(x: 100, y: 600, width: 824, height: 324), angle: -90)
ctx.restoreGState()

// The snake is drawn smaller than its design grid ("a small snake").
let snakeScale: CGFloat = 0.74
ctx.saveGState()
ctx.translateBy(x: 512, y: 505)
ctx.scaleBy(x: snakeScale, y: snakeScale)
ctx.translateBy(x: -512, y: -480)
// faint ground shadow
rgb(0x2F7A4C, 0.12).setFill()
NSBezierPath(ovalIn: NSRect(x: 280, y: 215, width: 490, height: 80)).fill()

// --- Snake body: overlapping discs, tapering towards the tail ----------------
let samples = 240
var points: [(CGPoint, CGFloat, CGVector)] = []
for i in 0...samples {
    let g = CGFloat(i) / CGFloat(samples)              // 0 = tail, 1 = neck
    let seg = min(spine.count - 1, Int(g * CGFloat(spine.count)))
    let t = g * CGFloat(spine.count) - CGFloat(seg)
    let radius = 14 + 34 * pow(g, 0.55)                  // 14 pt tail -> 48 pt neck
    points.append((spine[seg].point(t), radius, spine[seg].tangent(t)))
}

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 14, color: rgb(0x0F3D22, 0.35).cgColor)
ctx.beginTransparencyLayer(auxiliaryInfo: nil)
for (p, r, _) in points {
    rgb(0x2E8A57).setFill()
    NSBezierPath(ovalIn: NSRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)).fill()
}
ctx.endTransparencyLayer()
ctx.restoreGState()

// darker underside + light back stripe for volume
for (p, r, v) in points {
    let len = max(0.001, hypot(v.dx, v.dy))
    let n = CGVector(dx: -v.dy / len, dy: v.dx / len)    // left normal
    let shade = CGPoint(x: p.x - n.dx * r * 0.42, y: p.y - n.dy * r * 0.42)
    rgb(0x23714A).setFill()
    let rs = r * 0.55
    NSBezierPath(ovalIn: NSRect(x: shade.x - rs, y: shade.y - rs, width: 2 * rs, height: 2 * rs)).fill()
}
for (p, r, v) in points {
    let len = max(0.001, hypot(v.dx, v.dy))
    let n = CGVector(dx: -v.dy / len, dy: v.dx / len)
    let hi = CGPoint(x: p.x + n.dx * r * 0.38, y: p.y + n.dy * r * 0.38)
    rgb(0x74CC93).setFill()
    let rh = r * 0.2
    NSBezierPath(ovalIn: NSRect(x: hi.x - rh, y: hi.y - rh, width: 2 * rh, height: 2 * rh)).fill()
}
// a few pale scale dots along the back
for k in stride(from: 60, to: samples - 20, by: 45) {
    let (p, r, v) = points[k]
    let len = max(0.001, hypot(v.dx, v.dy))
    let n = CGVector(dx: -v.dy / len, dy: v.dx / len)
    let c = CGPoint(x: p.x + n.dx * r * 0.05, y: p.y + n.dy * r * 0.05)
    rgb(0xE4F8EA, 0.9).setFill()
    let rd = r * 0.12
    NSBezierPath(ovalIn: NSRect(x: c.x - rd, y: c.y - rd, width: 2 * rd, height: 2 * rd)).fill()
}

// --- Head --------------------------------------------------------------------
let neck = points.last!
let dir = atan2(neck.2.dy, neck.2.dx)
let headCenter = CGPoint(x: neck.0.x + cos(dir) * 34, y: neck.0.y + sin(dir) * 34)
ctx.saveGState()
ctx.translateBy(x: headCenter.x, y: headCenter.y)
ctx.rotate(by: dir)
// tongue (behind the head)
let tongue = NSBezierPath()
tongue.lineWidth = 9
tongue.lineCapStyle = .round
tongue.lineJoinStyle = .round
tongue.move(to: NSPoint(x: 50, y: -2))
tongue.line(to: NSPoint(x: 104, y: -2))
tongue.line(to: NSPoint(x: 126, y: 14))
tongue.move(to: NSPoint(x: 104, y: -2))
tongue.line(to: NSPoint(x: 126, y: -20))
rgb(0xE5484D).setStroke()
tongue.stroke()
// head shape
ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 12, color: rgb(0x0F3D22, 0.3).cgColor)
rgb(0x2E8A57).setFill()
NSBezierPath(ovalIn: NSRect(x: -58, y: -50, width: 128, height: 98)).fill()
ctx.setShadow(offset: .zero, blur: 0, color: nil)
rgb(0x7BD39A).setFill()
NSBezierPath(ovalIn: NSRect(x: -30, y: 14, width: 64, height: 22)).fill()
// eye (on the upper side of the head)
NSColor.white.setFill()
NSBezierPath(ovalIn: NSRect(x: 8, y: 2, width: 30, height: 30)).fill()
rgb(0x10301E).setFill()
NSBezierPath(ovalIn: NSRect(x: 19, y: 9, width: 16, height: 18)).fill()
NSColor.white.setFill()
NSBezierPath(ovalIn: NSRect(x: 26, y: 20, width: 6, height: 6)).fill()
// smile line
let smile = NSBezierPath()
smile.lineWidth = 4
smile.lineCapStyle = .round
smile.move(to: NSPoint(x: 30, y: -24))
smile.curve(to: NSPoint(x: 62, y: -14), controlPoint1: NSPoint(x: 42, y: -30), controlPoint2: NSPoint(x: 54, y: -24))
rgb(0x1C5E3A).setStroke()
smile.stroke()
ctx.restoreGState()
ctx.restoreGState()   // snake scale

image.unlockFocus()

let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
