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
let bytesPerPixel = rep.samplesPerPixel
let alphaFirst = rep.bitmapFormat.contains(.alphaFirst)
if let bytes = rep.bitmapData {
    for y in 0..<height {
        for x in 0..<width {
            let index = y * rep.bytesPerRow + x * bytesPerPixel
            let r: Int
            let g: Int
            let b: Int
            if alphaFirst {
                r = Int(bytes[index + 1])
                g = Int(bytes[index + 2])
                b = Int(bytes[index + 3])
            } else {
                r = Int(bytes[index])
                g = Int(bytes[index + 1])
                b = Int(bytes[index + 2])
            }
            if r > 216 && g > 216 && b > 216 { white += 1 }
            if b > 180 && b > r + 40 && g > 60 && g < 200 { blue += 1 }
            if r > 110 && r < 220 && g > 60 && g < 170 && b > 170 { purple += 1 }
            if r > 190 && g > 90 && g < 190 && b < 120 { orange += 1 }
            if r < 120 && g > 150 && b > 130 { teal += 1 }
        }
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
