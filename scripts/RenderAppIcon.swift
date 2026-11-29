import AppKit
import Foundation

/// Draw the built app's Finder icon and fail unless the Grok mark and the
/// usage-ring colors are actually in the picture.
let arguments = CommandLine.arguments
guard arguments.count == 3 else {
    fputs("Usage: RenderAppIcon.swift <App.app> <output.png>\n", stderr)
    exit(2)
}

let appURL = URL(fileURLWithPath: arguments[1])
let outURL = URL(fileURLWithPath: arguments[2])
let side = 1024
let icon = NSWorkspace.shared.icon(forFile: appURL.path)
icon.size = NSSize(width: side, height: side)

guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: side,
    pixelsHigh: side,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
) else {
    fputs("Could not allocate a bitmap.\n", stderr)
    exit(1)
}
rep.size = NSSize(width: side, height: side)

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSColor(calibratedWhite: 0.12, alpha: 1).setFill()
NSRect(x: 0, y: 0, width: side, height: side).fill()
icon.draw(
    in: NSRect(x: 0, y: 0, width: side, height: side),
    from: .zero,
    operation: .sourceOver,
    fraction: 1
)
NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else {
    fputs("Could not encode the icon as PNG.\n", stderr)
    exit(1)
}
do {
    try png.write(to: outURL)
} catch {
    fputs("Could not write \(outURL.path): \(error)\n", stderr)
    exit(1)
}

var white = 0
var blue = 0
var purple = 0
var orange = 0
var teal = 0
for y in 0..<rep.pixelsHigh {
    for x in 0..<rep.pixelsWide {
        guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
        let r = color.redComponent
        let g = color.greenComponent
        let b = color.blueComponent
        if r > 0.85 && g > 0.85 && b > 0.85 { white += 1 }
        if b > 0.75 && b > r + 0.35 && g > 0.30 && g < 0.75 { blue += 1 }
        if r > 0.45 && r < 0.85 && g > 0.25 && g < 0.60 && b > 0.70 && b > g { purple += 1 }
        if r > 0.75 && g > 0.35 && g < 0.75 && b < 0.45 && r > b { orange += 1 }
        if r < 0.45 && g > 0.55 && b > 0.45 && g + b > r * 2 { teal += 1 }
    }
}

let summary = "white=\(white) blue=\(blue) purple=\(purple) orange=\(orange) teal=\(teal)"
print(summary)
if white < 400 || blue < 80 || purple < 20 || orange < 10 || teal < 10 {
    fputs("Rendered icon is missing the mark or the usage ring (\(summary)).\n", stderr)
    exit(1)
}
print("Wrote \(outURL.path)")
