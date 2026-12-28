// Zeichnet das App-Symbol: swift make-icon.swift <Zielordner.iconset>
import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

func draw(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(pixels) / 1024
    let plate = NSBezierPath(roundedRect: NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s), xRadius: 185 * s, yRadius: 185 * s)
    NSColor(srgbRed: 0.09, green: 0.11, blue: 0.15, alpha: 1).setFill()
    plate.fill()
    // 4×4 Felder stehen für die Texturblöcke, aus denen HAP-Bilder bestehen.
    for row in 0..<4 {
        for column in 0..<4 {
            let t = CGFloat(row + column) / 6
            NSColor(hue: 0.47 - 0.36 * t, saturation: 0.72, brightness: 0.93, alpha: 1).setFill()
            let r = NSRect(x: (232 + 144 * CGFloat(column)) * s, y: (232 + 144 * CGFloat(row)) * s, width: 128 * s, height: 128 * s)
            NSBezierPath(roundedRect: r, xRadius: 22 * s, yRadius: 22 * s).fill()
        }
    }
    let play = NSBezierPath()
    play.move(to: NSPoint(x: 410 * s, y: 330 * s))
    play.line(to: NSPoint(x: 410 * s, y: 694 * s))
    play.line(to: NSPoint(x: 700 * s, y: 512 * s))
    play.close()
    play.lineJoinStyle = .round
    play.lineWidth = 50 * s
    NSColor.white.set()
    play.stroke(); play.fill()
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: folder.appendingPathComponent("icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: folder.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
