// Gera o icone do app (sem arquivo externo): quadrado arredondado estilo macOS, gradiente, camadas empilhadas + check.
// Uso: swift scripts/make_icon.swift <pasta.iconset>   (depois: iconutil -c icns <pasta.iconset>)
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "build/AppIcon.iconset")
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    // Area util do icone macOS: ~80% do quadro, cantos ~22%.
    let inset = s * 0.1, box = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let shape = NSBezierPath(roundedRect: box, xRadius: box.width * 0.225, yRadius: box.width * 0.225)
    NSGraphicsContext.current?.saveGraphicsState()
    let shadow = NSShadow(); shadow.shadowColor = .black.withAlphaComponent(0.25); shadow.shadowBlurRadius = s * 0.02; shadow.shadowOffset = NSSize(width: 0, height: -s * 0.01)
    shadow.set()
    NSGradient(starting: NSColor(calibratedRed: 0.20, green: 0.33, blue: 0.95, alpha: 1), ending: NSColor(calibratedRed: 0.10, green: 0.72, blue: 0.78, alpha: 1))!
        .draw(in: shape, angle: -60)
    NSGraphicsContext.current?.restoreGraphicsState()
    // Tres "cartoes" empilhados (as skills)
    let cw = box.width * 0.52, ch = box.width * 0.13
    for i in 0..<3 {
        let r = NSRect(x: box.midX - cw / 2 + CGFloat(i) * s * 0.025, y: box.minY + box.height * (0.26 + CGFloat(i) * 0.16), width: cw, height: ch)
        NSColor.white.withAlphaComponent(0.55 + CGFloat(i) * 0.2).setFill()
        NSBezierPath(roundedRect: r, xRadius: ch * 0.3, yRadius: ch * 0.3).fill()
    }
    // Check (gerenciado / saudavel)
    let c = NSBezierPath()
    c.lineWidth = s * 0.045; c.lineCapStyle = .round; c.lineJoinStyle = .round
    c.move(to: NSPoint(x: box.minX + box.width * 0.60, y: box.minY + box.height * 0.36))
    c.line(to: NSPoint(x: box.minX + box.width * 0.69, y: box.minY + box.height * 0.27))
    c.line(to: NSPoint(x: box.minX + box.width * 0.86, y: box.minY + box.height * 0.46))
    NSColor(calibratedRed: 0.15, green: 0.85, blue: 0.45, alpha: 1).setStroke()
    c.stroke()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256),
                   ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try render(px).write(to: out.appendingPathComponent("icon_\(name).png"))
}
print("ok: \(out.path)")
