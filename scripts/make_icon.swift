// Renders the app icon (1024x1024 PNG). Usage: swift scripts/make_icon.swift out.png
import AppKit

let size: CGFloat = 1024
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext

// macOS icon grid: 824pt body centred on a 1024 canvas.
let body = NSRect(x: 100, y: 100, width: 824, height: 824)
let path = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: NSColor.black.withAlphaComponent(0.35).cgColor)
NSColor.black.setFill(); path.fill()
ctx.restoreGState()
path.addClip()
NSGradient(colors: [NSColor(srgbRed: 0.10, green: 0.16, blue: 0.32, alpha: 1),
                    NSColor(srgbRed: 0.16, green: 0.33, blue: 0.62, alpha: 1)])!.draw(in: body, angle: 90)

// Code lines
let lines: [(CGFloat, CGFloat, NSColor)] = [
    (230, 360, NSColor(srgbRed: 1.0, green: 0.83, blue: 0.27, alpha: 1)),
    (290, 300, NSColor.white.withAlphaComponent(0.85)),
    (290, 420, NSColor.white.withAlphaComponent(0.55)),
    (230, 250, NSColor(srgbRed: 0.45, green: 0.75, blue: 1.0, alpha: 1)),
]
for (i, (x, w, color)) in lines.enumerated() {
    color.setFill()
    NSBezierPath(roundedRect: NSRect(x: x, y: 700 - CGFloat(i) * 92, width: w, height: 46), xRadius: 23, yRadius: 23).fill()
}
// Play button
let play = NSBezierPath()
play.move(to: NSPoint(x: 560, y: 190)); play.line(to: NSPoint(x: 560, y: 450)); play.line(to: NSPoint(x: 790, y: 320)); play.close()
NSColor(srgbRed: 0.30, green: 0.85, blue: 0.45, alpha: 1).setFill()
play.lineJoinStyle = .round; play.lineWidth = 40
NSColor(srgbRed: 0.30, green: 0.85, blue: 0.45, alpha: 1).setStroke()
play.fill(); play.stroke()
image.unlockFocus()

let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
