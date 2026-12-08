import AppKit

let destination = CommandLine.arguments[1]
let canvas = NSSize(width: 1024, height: 1024)
let image = NSImage(size: canvas)
image.lockFocus()

let rect = NSRect(origin: .zero, size: canvas)
let rounded = NSBezierPath(roundedRect: rect.insetBy(dx: 42, dy: 42), xRadius: 220, yRadius: 220)
NSGradient(colors: [NSColor(calibratedRed: 0.25, green: 0.78, blue: 0.94, alpha: 1), NSColor(calibratedRed: 0.13, green: 0.42, blue: 0.91, alpha: 1)])!.draw(in: rounded, angle: -45)

if let symbol = NSImage(systemSymbolName: "shippingbox.fill", accessibilityDescription: "Homeintosh") {
    let config = NSImage.SymbolConfiguration(pointSize: 440, weight: .medium)
    let glyph = symbol.withSymbolConfiguration(config)!
    glyph.isTemplate = true
    NSColor.white.set()
    glyph.draw(in: NSRect(x: 260, y: 260, width: 504, height: 504))
}

image.unlockFocus()
guard let tiff = image.tiffRepresentation,
      let bitmap = NSBitmapImageRep(data: tiff),
      let png = bitmap.representation(using: .png, properties: [:]) else {
    fatalError("Could not render Homeintosh icon")
}
try png.write(to: URL(fileURLWithPath: destination))
