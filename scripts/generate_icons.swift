#!/usr/bin/env swift
import AppKit
import Foundation

// Generates crisp monochrome template icons for macOS Menu Bar Input Source switcher.
// Output: 18x18 (@1x) and 36x36 (@2x) PNGs in Sources/TransKeyApp/Resources/

func renderMenuBarIcon(label: String, size: CGFloat, scale: CGFloat, outputPath: String) throws {
    let pixelWidth = Int(size * scale)
    let pixelHeight = Int(size * scale)

    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelWidth,
        pixelsHigh: pixelHeight,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw NSError(domain: "IconGen", code: 1)
    }

    rep.size = NSSize(width: size, height: size)

    NSGraphicsContext.saveGraphicsState()
    guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
        throw NSError(domain: "IconGen", code: 2)
    }
    NSGraphicsContext.current = ctx
    ctx.cgContext.setAllowsAntialiasing(true)
    ctx.cgContext.setShouldAntialias(true)

    // Clear transparent background
    NSColor.clear.setFill()
    NSRect(x: 0, y: 0, width: size, height: size).fill()

    // Draw sleek rounded pill border (template black — macOS automatically tints for Light/Dark menu bar)
    let inset: CGFloat = 1.25
    let rect = NSRect(x: inset, y: inset + 0.5, width: size - inset * 2, height: size - inset * 2 - 1.0)
    let path = NSBezierPath(roundedRect: rect, xRadius: 4.0, yRadius: 4.0)
    NSColor.black.setStroke()
    path.lineWidth = 1.35
    path.stroke()

    // Draw crisp centered glyph/text
    let fontSize: CGFloat = label.count == 1 ? 10.5 : 8.2
    let font = NSFont.systemFont(ofSize: fontSize, weight: .bold)
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: NSColor.black
    ]
    let str = NSAttributedString(string: label, attributes: attrs)
    let textSize = str.size()
    let textPoint = NSPoint(
        x: (size - textSize.width) / 2.0,
        y: (size - textSize.height) / 2.0 + 0.3
    )
    str.draw(at: textPoint)

    NSGraphicsContext.restoreGraphicsState()

    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "IconGen", code: 3)
    }
    try pngData.write(to: URL(fileURLWithPath: outputPath))
}

let resDir = FileManager.default.currentDirectoryPath + "/Sources/TransKeyApp/Resources"
try FileManager.default.createDirectory(atPath: resDir, withIntermediateDirectories: true)

let specs: [(name: String, label: String)] = [
    ("TransKeyMenuIcon", "译"),
    ("TransKeyMenuIconEN", "EN"),
    ("TransKeyMenuIconJA", "日")
]

for spec in specs {
    try renderMenuBarIcon(label: spec.label, size: 18, scale: 1, outputPath: "\(resDir)/\(spec.name).png")
    try renderMenuBarIcon(label: spec.label, size: 18, scale: 2, outputPath: "\(resDir)/\(spec.name)@2x.png")
}

print("Generated menu bar template icons in \(resDir)")
