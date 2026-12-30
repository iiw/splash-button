// Draws the background of the disk image window: swift background.swift <scale> <file.png> [notarized]
import AppKit

let size = NSSize(width: 640, height: 420)
let scale = Int(CommandLine.arguments[1])!
let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale,
                              bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                              colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
bitmap.size = size
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)

NSColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 1).setFill()
NSRect(origin: .zero, size: size).fill()

/// Centered text; y is the distance from the top of the window.
func write(_ text: String, y: CGFloat, size points: CGFloat, weight: NSFont.Weight = .regular, gray: CGFloat) {
    let string = NSAttributedString(string: text, attributes: [
        .font: NSFont.systemFont(ofSize: points, weight: weight), .foregroundColor: NSColor(white: gray, alpha: 1)])
    let box = string.size()
    string.draw(at: NSPoint(x: (size.width - box.width) / 2, y: size.height - y - box.height))
}

write("Drag Splash Button to Applications", y: 28, size: 20, weight: .semibold, gray: 0.15)

let arrow = NSBezierPath()
let y = size.height - 170
arrow.move(to: NSPoint(x: 272, y: y))
arrow.line(to: NSPoint(x: 366, y: y))
arrow.move(to: NSPoint(x: 346, y: y + 20))
arrow.line(to: NSPoint(x: 367, y: y))
arrow.line(to: NSPoint(x: 346, y: y - 20))
arrow.lineWidth = 7
arrow.lineCapStyle = .round
arrow.lineJoinStyle = .round
NSColor(white: 0.62, alpha: 1).setStroke()
arrow.stroke()

NSColor(white: 0.86, alpha: 1).setFill()
NSRect(x: 60, y: size.height - 291, width: size.width - 120, height: 1).fill()
if CommandLine.arguments.contains("notarized") {
    write("The first time, macOS asks whether to open the app. Click Open.", y: 330, size: 13, gray: 0.35)
} else {
    write("macOS blocks the first start, because the app is not notarized by Apple.", y: 306, size: 13, weight: .semibold, gray: 0.2)
    write("Close that message, then allow the app once:", y: 330, size: 13, gray: 0.35)
    write("System Settings  →  Privacy & Security  →  Open Anyway", y: 354, size: 13, weight: .medium, gray: 0.2)
}

try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
