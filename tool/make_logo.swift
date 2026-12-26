// Regenerate: swift tool/make_logo.swift icon.png 1024 full 1.3   (iPhone icon; see README)
// Draws the Pulldown logo on a 108-unit grid (same as the Android adaptive icon).
// usage: swift logo.swift <out.png> <pixels> <background: full|none>
import AppKit
let args = CommandLine.arguments
let out = args[1], px = CGFloat(Double(args[2])!), withBackground = args[3] == "full"
let cs = CGColorSpaceCreateDeviceRGB()
let ctx = CGContext(data: nil, width: Int(px), height: Int(px), bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                    bitmapInfo: (withBackground ? CGImageAlphaInfo.noneSkipLast : CGImageAlphaInfo.premultipliedLast).rawValue)!
ctx.translateBy(x: 0, y: px); ctx.scaleBy(x: px / 108, y: -px / 108)   // top-left origin, 108 units
func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
  CGColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
}
let scale = CGFloat(Double(args.count > 4 ? args[4] : "1")!)
if withBackground {
  let g = CGGradient(colorsSpace: cs, colors: [rgb(0x15806C), rgb(0x0E5A50), rgb(0x0A443D)] as CFArray, locations: [0, 0.55, 1])!
  ctx.drawLinearGradient(g, start: CGPoint(x: 20, y: 0), end: CGPoint(x: 88, y: 108), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}
ctx.translateBy(x: 54, y: 56); ctx.scaleBy(x: scale, y: scale); ctx.translateBy(x: -54, y: -56)
// The shade being pulled down.
ctx.setFillColor(rgb(0xFFFFFF))
ctx.addPath(CGPath(roundedRect: CGRect(x: 30, y: 29, width: 48, height: 8), cornerWidth: 4, cornerHeight: 4, transform: nil)); ctx.fillPath()
// The cord from the shade, then the arrow.
ctx.setFillColor(rgb(0xF0A202))
let arrow = CGMutablePath()
arrow.move(to: CGPoint(x: 48.5, y: 42)); arrow.addLine(to: CGPoint(x: 59.5, y: 42))
arrow.addLine(to: CGPoint(x: 59.5, y: 57)); arrow.addLine(to: CGPoint(x: 69, y: 57))
arrow.addLine(to: CGPoint(x: 54, y: 74)); arrow.addLine(to: CGPoint(x: 39, y: 57))
arrow.addLine(to: CGPoint(x: 48.5, y: 57)); arrow.closeSubpath()
ctx.addPath(arrow); ctx.setLineJoin(.round); ctx.setLineWidth(3); ctx.setStrokeColor(rgb(0xF0A202))
ctx.drawPath(using: .fillStroke)
// Where it lands.
ctx.setFillColor(rgb(0xFFFFFF, 0.55))
ctx.addPath(CGPath(roundedRect: CGRect(x: 38, y: 79, width: 32, height: 4), cornerWidth: 2, cornerHeight: 2, transform: nil)); ctx.fillPath()
let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
