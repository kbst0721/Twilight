// Renders the Twilight app icon (1024x1024 PNG). Usage: swift make_icon.swift <out.png>
// A quiet dot globe at dusk: lit softly from the right, one small orange point.
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"
let canvas = NSSize(width: 1024, height: 1024)

let image = NSImage(size: canvas, flipped: false) { rect in
    let body = rect.insetBy(dx: 100, dy: 100)
    let shape = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)

    // Shadow
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.30)
    shadow.shadowBlurRadius = 28
    shadow.shadowOffset = NSSize(width: 0, height: -12)
    shadow.set()
    NSColor.black.setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.saveGraphicsState()
    shape.addClip()

    // Dusk sky: deep blue above, muted plum near the horizon.
    NSGradient(colors: [
        NSColor(red: 0.10, green: 0.11, blue: 0.19, alpha: 1),
        NSColor(red: 0.20, green: 0.16, blue: 0.25, alpha: 1),
        NSColor(red: 0.36, green: 0.22, blue: 0.24, alpha: 1)
    ])?.draw(in: body, angle: -90)

    // Faint warm glow low on the right, where the sun has just set.
    NSGradient(colors: [
        NSColor(red: 1.00, green: 0.58, blue: 0.20, alpha: 0.22),
        NSColor(red: 1.00, green: 0.58, blue: 0.20, alpha: 0.0)
    ])?.draw(fromCenter: NSPoint(x: body.maxX - 140, y: body.minY + 90), radius: 0,
             toCenter: NSPoint(x: body.maxX - 140, y: body.minY + 90), radius: 520, options: [])

    // Dot globe (orthographic), lit from the right.
    let center = NSPoint(x: rect.midX, y: rect.midY + 6)
    let radius: CGFloat = 292
    let rad = Double.pi / 180
    let light = (x: 0.72, y: 0.22, z: 0.66)
    let rotation = 18.0 * rad

    for latDeg in stride(from: -78.0, through: 78.0, by: 7.8) {
        let lat = latDeg * rad
        let ring = max(1, Int((44.0 * cos(lat)).rounded()))
        for k in 0..<ring {
            let lon = Double(k) / Double(ring) * 2 * Double.pi + rotation
            let x = cos(lat) * sin(lon)
            let y = sin(lat)
            let z = cos(lat) * cos(lon)
            guard z > 0.04 else { continue }

            let lit = max(0, x * light.x + y * light.y + z * light.z)
            let alpha = 0.14 + 0.70 * lit
            let size = CGFloat(6 + 9 * z)
            let p = NSPoint(x: center.x + CGFloat(x) * radius, y: center.y + CGFloat(y) * radius)
            NSColor(red: 1.0, green: 0.94, blue: 0.88, alpha: CGFloat(alpha)).setFill()
            NSBezierPath(ovalIn: NSRect(x: p.x - size / 2, y: p.y - size / 2, width: size, height: size)).fill()
        }
    }

    // One orange point with a very soft halo.
    let lat = 24.0 * rad, lon = 52.0 * rad + rotation
    let px = center.x + CGFloat(cos(lat) * sin(lon)) * radius
    let py = center.y + CGFloat(sin(lat)) * radius
    NSColor(red: 1.0, green: 0.58, blue: 0.20, alpha: 0.22).setFill()
    NSBezierPath(ovalIn: NSRect(x: px - 26, y: py - 26, width: 52, height: 52)).fill()
    NSColor(red: 1.0, green: 0.58, blue: 0.20, alpha: 1).setFill()
    NSBezierPath(ovalIn: NSRect(x: px - 11, y: py - 11, width: 22, height: 22)).fill()

    NSGraphicsContext.restoreGraphicsState()

    // Hairline rim
    NSColor.white.withAlphaComponent(0.08).setStroke()
    shape.lineWidth = 2
    shape.stroke()
    return true
}

guard let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else {
    FileHandle.standardError.write(Data("icon render failed\n".utf8))
    exit(1)
}
try png.write(to: URL(fileURLWithPath: out))