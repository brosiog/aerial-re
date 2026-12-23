// Renders the placeholder app icon PNG (arg 1 = output path).
import AppKit

let size = 1024
let img = NSImage(size: NSSize(width: size, height: size))
img.lockFocus()
let rect = NSRect(x: 0, y: 0, width: size, height: size)
let path = NSBezierPath(roundedRect: rect.insetBy(dx: 40, dy: 40), xRadius: 180, yRadius: 180)
let grad = NSGradient(colors: [
    NSColor(calibratedRed: 0.05, green: 0.13, blue: 0.24, alpha: 1),
    NSColor(calibratedRed: 0.0, green: 0.02, blue: 0.07, alpha: 1),
])!
grad.draw(in: path, angle: -90)
NSColor.white.setStroke()
let ring = NSBezierPath(ovalIn: NSRect(x: 262, y: 262, width: 500, height: 500))
ring.lineWidth = 44
ring.stroke()
NSColor.white.setFill()
NSBezierPath(ovalIn: NSRect(x: 472, y: 472, width: 80, height: 80)).fill()
img.unlockFocus()
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try rep.representation(using: .png, properties: [:])!.write(
    to: URL(fileURLWithPath: CommandLine.arguments[1]))