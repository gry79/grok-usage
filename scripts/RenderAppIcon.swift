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
let side: CGFloat = 1024
let icon = NSWorkspace.shared.icon(forFile: appURL.path)
icon.size = NSSize(width: side, height: side)

let canvas = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
    NSColor(calibratedWhite: 0.12, alpha: 1).setFill()
    rect.fill()
    icon.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
    return true
}

guard let tiff = canvas.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else {
    fputs("Could not render the Finder icon.\n", stderr)
    exit(1)
}
do {
    try FileManager.default.createDirectory(
        at: outURL.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    try png.write(to: outURL)
} catch {
    fputs("Could not write \(outURL.path): \(error)\n", stderr)
    exit(1)
}

func sample(_ x: Int, _ y: Int) -> String {
    guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else {
        return "\(x),\(y)=nil"
    }
    return String(
        format: "%d,%d=%.2f,%.2f,%.2f",
        x, y, color.redComponent, color.greenComponent, color.blueComponent
    )
}

let width = rep.pixelsWide
let height = rep.pixelsHigh
var white = 0
var blue = 0
var purple = 0
var orange = 0
var teal = 0
for y in 0..<height {
    for x in 0..<width {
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

let summary = "pixels=\(width)x\(height) white=\(white) blue=\(blue) purple=\(purple) orange=\(orange) teal=\(teal)"
print(summary)
print(
    [
        sample(width / 2, height / 2),
        sample(width / 2, height / 5),
        sample(width * 3 / 4, height / 3),
        sample(width / 8, height / 8),
    ].joined(separator: " ")
)
if white < 400 || blue < 80 || purple < 20 || orange < 10 || teal < 10 {
    fputs("Rendered icon is missing the mark or the usage ring (\(summary)).\n", stderr)
    exit(1)
}
print("Wrote \(outURL.path)")
