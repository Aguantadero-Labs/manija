// Builds Resources/AppIcon.icns and Resources/logo.png from Resources/manija-source.jpg.
// Run from the repo root: swift scripts/make-icon.swift
import AppKit

let source = NSImage(contentsOfFile: "Resources/manija-source.jpg")!
let cg = source.cgImage(forProposedRect: nil, context: nil, hints: nil)!
// The handle, cropped square out of the 1000x600 product shot.
let handle = cg.cropping(to: CGRect(x: 215, y: 5, width: 590, height: 590))!

/// `inset`: transparent margin around the rounded tile, as a share of the side.
func render(side: Int, inset: CGFloat, radius: CGFloat) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.interpolationQuality = .high
    let s = CGFloat(side)
    let tile = CGRect(x: 0, y: 0, width: s, height: s).insetBy(dx: s * inset, dy: s * inset)
    let path = CGPath(roundedRect: tile, cornerWidth: tile.width * radius, cornerHeight: tile.width * radius, transform: nil)
    if inset > 0 {
        ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.01), blur: s * 0.02, color: NSColor.black.withAlphaComponent(0.3).cgColor)
        ctx.addPath(path); ctx.setFillColor(NSColor.white.cgColor); ctx.fillPath()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
    }
    ctx.addPath(path); ctx.clip()
    ctx.setFillColor(NSColor.white.cgColor); ctx.fill(tile)
    ctx.draw(handle, in: tile)
    NSGraphicsContext.current = nil
    return rep.representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let iconset = "build/AppIcon.iconset"
try? fm.removeItem(atPath: iconset)
try fm.createDirectory(atPath: iconset, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try render(side: points * scale, inset: 100.0 / 1024, radius: 0.225).write(to: URL(fileURLWithPath: "\(iconset)/\(name)"))
    }
}
try render(side: 128, inset: 0, radius: 0).write(to: URL(fileURLWithPath: "Resources/logo.png"))

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset, "-o", "Resources/AppIcon.icns"]
try iconutil.run(); iconutil.waitUntilExit()
print("wrote Resources/AppIcon.icns, Resources/logo.png")
