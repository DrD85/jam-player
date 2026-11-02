// Draws the app icon (1024x1024 PNG): the dark rounded square of the Nano Cortex Editor's icon with a record on it,
// its label in the editor's green.   swift make-icon.swift icon-1024.png
import AppKit

let size: CGFloat = 1024
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()

// Background squircle with subtle vertical gradient.
let inset: CGFloat = 100
let bgRect = NSRect(x: inset, y: inset, width: size - 2 * inset, height: size - 2 * inset)
let bg = NSBezierPath(roundedRect: bgRect, xRadius: 185, yRadius: 185)
NSGraphicsContext.saveGraphicsState()
bg.addClip()
NSGradient(starting: NSColor(white: 0.17, alpha: 1), ending: NSColor(white: 0.03, alpha: 1))!.draw(in: bgRect, angle: -90)
NSGraphicsContext.restoreGraphicsState()
NSColor(white: 1, alpha: 0.08).setStroke()
bg.lineWidth = 4
bg.stroke()

let center = CGPoint(x: size / 2 - 18, y: size / 2 - 6)
func disc(_ r: CGFloat) -> NSBezierPath { NSBezierPath(ovalIn: NSRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r)) }

// The record with its grooves and a light across it.
NSColor(white: 0.05, alpha: 1).setFill()
disc(310).fill()
for i in 0..<34 {
  let r = 300 - CGFloat(i) * 5.4
  NSColor(white: i % 2 == 0 ? 0.11 : 0.07, alpha: 1).setStroke()
  let groove = disc(r)
  groove.lineWidth = 2
  groove.stroke()
}
NSGraphicsContext.saveGraphicsState()
disc(306).addClip()
let light = NSBezierPath()
light.move(to: center)
light.appendArc(withCenter: center, radius: 330, startAngle: 30, endAngle: 52)
light.close()
NSColor(white: 1, alpha: 0.10).setFill()
light.fill()
let light2 = NSBezierPath()
light2.move(to: center)
light2.appendArc(withCenter: center, radius: 330, startAngle: 210, endAngle: 228)
light2.close()
NSColor(white: 1, alpha: 0.07).setFill()
light2.fill()
NSGraphicsContext.restoreGraphicsState()

// Label: the editor's green, a darker ring, the hole.
NSGradient(starting: NSColor(red: 0.36, green: 1.0, blue: 0.47, alpha: 1), ending: NSColor(red: 0.16, green: 0.72, blue: 0.27, alpha: 1))!.draw(in: disc(112), angle: -90)
NSColor(red: 0.10, green: 0.45, blue: 0.17, alpha: 0.6).setStroke()
let ring = disc(78)
ring.lineWidth = 4
ring.stroke()
NSColor(white: 0.92, alpha: 1).setFill()
disc(13).fill()

// Tonearm from the top right.
let arm = NSBezierPath()
arm.move(to: CGPoint(x: 770, y: 790))
arm.line(to: CGPoint(x: 760, y: 470))
arm.curve(to: CGPoint(x: 690, y: 360), controlPoint1: CGPoint(x: 758, y: 420), controlPoint2: CGPoint(x: 730, y: 390))
arm.lineWidth = 22
arm.lineCapStyle = .round
NSColor(white: 0.85, alpha: 1).setStroke()
arm.stroke()
NSColor(white: 0.22, alpha: 1).setFill()
NSBezierPath(ovalIn: NSRect(x: 725, y: 745, width: 90, height: 90)).fill()
NSColor(white: 0.6, alpha: 1).setFill()
NSBezierPath(ovalIn: NSRect(x: 755, y: 775, width: 30, height: 30)).fill()
let head = NSBezierPath(roundedRect: NSRect(x: -26, y: -40, width: 52, height: 80), xRadius: 8, yRadius: 8)
var transform = AffineTransform(translationByX: 680, byY: 345)
transform.rotate(byDegrees: -35)
head.transform(using: transform)
NSColor(white: 0.25, alpha: 1).setFill()
head.fill()

image.unlockFocus()
let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
