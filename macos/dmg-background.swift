import AppKit

let destination = CommandLine.arguments.last!
let canvas = NSRect(x: 0, y: 0, width: 640, height: 640)
let image = NSImage(size: canvas.size)

image.lockFocus()

NSGradient(colors: [
    NSColor(calibratedRed: 0.91, green: 0.97, blue: 0.99, alpha: 1),
    NSColor(calibratedRed: 0.94, green: 0.93, blue: 0.99, alpha: 1),
])?.draw(in: canvas, angle: 38)

NSColor(calibratedRed: 0.32, green: 0.77, blue: 0.91, alpha: 0.20).setFill()
NSBezierPath(ovalIn: NSRect(x: -125, y: 380, width: 310, height: 310)).fill()

NSColor(calibratedRed: 0.55, green: 0.49, blue: 0.94, alpha: 0.16).setFill()
NSBezierPath(ovalIn: NSRect(x: 455, y: -125, width: 310, height: 310)).fill()

let eyebrow = NSAttributedString(
    string: "HOMEINTOSH  ·  PARA MAC INTEL",
    attributes: [
        .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
        .foregroundColor: NSColor(calibratedRed: 0.22, green: 0.43, blue: 0.62, alpha: 1),
        .kern: 2.2,
    ]
)
eyebrow.draw(in: NSRect(x: 70, y: 578, width: 500, height: 18))

let title = NSAttributedString(
    string: "Instala Homeintosh",
    attributes: [
        .font: NSFont.systemFont(ofSize: 29, weight: .bold),
        .foregroundColor: NSColor(calibratedRed: 0.10, green: 0.16, blue: 0.24, alpha: 1),
        .paragraphStyle: centeredParagraph(),
    ]
)
title.draw(in: NSRect(x: 54, y: 530, width: 532, height: 40))

let subtitle = NSAttributedString(
    string: "Arrastra la app a Aplicaciones para empezar",
    attributes: [
        .font: NSFont.systemFont(ofSize: 14, weight: .regular),
        .foregroundColor: NSColor(calibratedRed: 0.31, green: 0.38, blue: 0.47, alpha: 1),
        .paragraphStyle: centeredParagraph(),
    ]
)
subtitle.draw(in: NSRect(x: 50, y: 498, width: 540, height: 22))

let arrow = NSBezierPath()
arrow.move(to: NSPoint(x: 263, y: 350))
arrow.line(to: NSPoint(x: 370, y: 350))
arrow.move(to: NSPoint(x: 354, y: 366))
arrow.line(to: NSPoint(x: 370, y: 350))
arrow.line(to: NSPoint(x: 354, y: 334))
arrow.lineWidth = 5
arrow.lineCapStyle = .round
arrow.lineJoinStyle = .round
NSColor(calibratedRed: 0.20, green: 0.48, blue: 0.78, alpha: 0.82).setStroke()
arrow.stroke()

let hintRect = NSRect(x: 235, y: 288, width: 170, height: 34)
NSColor.white.withAlphaComponent(0.58).setFill()
NSBezierPath(roundedRect: hintRect, xRadius: 17, yRadius: 17).fill()
NSColor.white.withAlphaComponent(0.8).setStroke()
let hintBorder = NSBezierPath(roundedRect: hintRect, xRadius: 17, yRadius: 17)
hintBorder.lineWidth = 1
hintBorder.stroke()

let hint = NSAttributedString(
    string: "ARRASTRA AQUÍ",
    attributes: [
        .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
        .foregroundColor: NSColor(calibratedRed: 0.22, green: 0.39, blue: 0.58, alpha: 1),
        .kern: 1.5,
        .paragraphStyle: centeredParagraph(),
    ]
)
hint.draw(in: NSRect(x: hintRect.minX, y: hintRect.minY + 10, width: hintRect.width, height: 14))

image.unlockFocus()

guard
    let tiff = image.tiffRepresentation,
    let bitmap = NSBitmapImageRep(data: tiff),
    let png = bitmap.representation(using: .png, properties: [:])
else {
    fatalError("No se pudo generar el fondo del DMG")
}

try png.write(to: URL(fileURLWithPath: destination), options: .atomic)

func centeredParagraph() -> NSParagraphStyle {
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    return style
}
