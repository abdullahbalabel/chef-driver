#!/usr/bin/env swift
// Draws the ChefDriver app icon into an .iconset folder.
//
//   swift scripts/make_icon.swift <output.iconset>
//   iconutil -c icns <output.iconset> -o AppIcon.icns
//
// The agent itself: the friendly rounded character (the same one that works on your screen) on a soft green tile,
// with a comic drop shadow and a small speech sparkle. Everything is drawn with CoreGraphics in a 1024-unit design
// space (y pointing down) and rendered separately at each size, so small sizes stay crisp.

import CoreGraphics
import Foundation
import ImageIO

let arguments = CommandLine.arguments
guard arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: swift make_icon.swift <output.iconset>\n".utf8))
    exit(2)
}
let outputDirectory = URL(fileURLWithPath: arguments[1], isDirectory: true)

guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
    FileHandle.standardError.write(Data("error: sRGB color space unavailable\n".utf8))
    exit(1)
}

func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha)
}

func gradient(_ colors: [CGColor], locations: [CGFloat]) -> CGGradient? {
    CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: locations)
}

// MARK: - Shapes (design space: 1024 x 1024, origin top-left)

/// The rounded square of the macOS icon grid: 824 units with a 100-unit margin for the shadow.
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tileRadius: CGFloat = 185

/// The character: a plump, rounded guitar-pick (a triangle with very round corners), tip towards the upper left.
let bodyPoints = [CGPoint(x: 395, y: 330), CGPoint(x: 735, y: 515), CGPoint(x: 465, y: 745)]
let bodyRounding: CGFloat = 105

func bodyPath(offset: CGPoint = .zero) -> CGPath {
    let path = CGMutablePath()
    path.addLines(between: bodyPoints.map { CGPoint(x: $0.x + offset.x, y: $0.y + offset.y) })
    path.closeSubpath()
    return path
}

/// Fills and strokes the same triangle with a round join, which rounds its corners.
func paintBody(_ context: CGContext, offset: CGPoint = .zero) {
    let path = bodyPath(offset: offset)
    context.addPath(path)
    context.setLineJoin(.round)
    context.setLineWidth(bodyRounding * 2)
    context.drawPath(using: .fillStroke)
}

// MARK: - Drawing

func drawIcon(in context: CGContext, pixels: Int) {
    let scale = CGFloat(pixels) / 1024
    context.translateBy(x: 0, y: CGFloat(pixels))
    context.scaleBy(x: scale, y: -scale)
    context.setShouldAntialias(true)
    context.interpolationQuality = .high

    let tilePath = CGPath(roundedRect: tile, cornerWidth: tileRadius, cornerHeight: tileRadius, transform: nil)

    // Shadow offset and blur ignore the transform, so they are given in device pixels
    // (y up: a negative offset falls downward).
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -12 * scale), blur: 28 * scale, color: color(0x000000, alpha: 0.35))
    context.addPath(tilePath)
    context.setFillColor(color(0x3E8F2F))
    context.fillPath()
    context.restoreGState()

    // Tile background: fresh green, lighter at the top.
    context.saveGState()
    context.addPath(tilePath)
    context.clip()
    if let background = gradient([color(0xB8F27A), color(0x62C84A), color(0x2F9A47)], locations: [0, 0.55, 1]) {
        context.drawLinearGradient(background, start: CGPoint(x: 400, y: tile.minY), end: CGPoint(x: 624, y: tile.maxY),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    // Soft light behind the character.
    if let glow = gradient([color(0xFFFFFF, alpha: 0.38), color(0xFFFFFF, alpha: 0)], locations: [0, 1]) {
        let center = CGPoint(x: 540, y: 520)
        context.drawRadialGradient(glow, startCenter: center, startRadius: 0, endCenter: center, endRadius: 400, options: [])
    }
    context.restoreGState()

    // Hairline highlight along the tile's edge.
    context.saveGState()
    context.addPath(CGPath(roundedRect: tile.insetBy(dx: 3, dy: 3), cornerWidth: tileRadius - 3, cornerHeight: tileRadius - 3, transform: nil))
    context.setStrokeColor(color(0xFFFFFF, alpha: 0.35))
    context.setLineWidth(5)
    context.strokePath()
    context.restoreGState()

    // The character: hard comic shadow first, then the body in a lime gradient with a pale outline.
    context.saveGState()
    context.setFillColor(color(0x1F5E2A, alpha: 0.85))
    context.setStrokeColor(color(0x1F5E2A, alpha: 0.85))
    paintBody(context, offset: CGPoint(x: 26, y: 30))
    context.restoreGState()

    context.saveGState()
    context.setFillColor(color(0xFFFFFF))
    context.setStrokeColor(color(0xFFFFFF))
    paintBody(context)
    context.restoreGState()

    // Body fill, slightly smaller than the white outline. A stroked path clips only a ring, so the ring and the
    // inside of the triangle are each filled with the same gradient.
    let inner = CGMutablePath()
    inner.addLines(between: bodyPoints)
    inner.closeSubpath()
    let bounds = CGRect(x: 250, y: 200, width: 600, height: 650)
    func shadeBody() {
        if let fill = gradient([color(0xE3FF8F), color(0xA8E34A), color(0x6FBF2E)], locations: [0, 0.5, 1]) {
            context.drawLinearGradient(fill, start: CGPoint(x: bounds.minX + 80, y: bounds.minY), end: CGPoint(x: bounds.maxX - 120, y: bounds.maxY),
                                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
    }
    context.saveGState()
    context.addPath(inner)
    context.setLineJoin(.round)
    context.setLineWidth((bodyRounding - 20) * 2)
    context.replacePathWithStrokedPath()
    context.clip()
    shadeBody()
    context.restoreGState()
    context.saveGState()
    context.addPath(inner)
    context.clip()
    shadeBody()
    context.restoreGState()
    // Gloss highlight.
    context.saveGState()
    context.setFillColor(color(0xFFFFFF, alpha: 0.35))
    context.fillEllipse(in: CGRect(x: 405, y: 330, width: 150, height: 72))
    context.restoreGState()

    // Face: two tall eyes with glints and a small smile, centred on the body.
    context.beginPath()
    let eyes = [CGPoint(x: 520, y: 540), CGPoint(x: 625, y: 585)]
    for eye in eyes {
        let rect = CGRect(x: eye.x - 27, y: eye.y - 46, width: 54, height: 92)
        context.setFillColor(color(0x1B2A14))
        context.fillEllipse(in: rect)
        context.setFillColor(color(0xFFFFFF))
        context.fillEllipse(in: CGRect(x: eye.x - 4, y: eye.y - 36, width: 22, height: 26))
    }
    context.saveGState()
    let smile = CGMutablePath()
    smile.move(to: CGPoint(x: 540, y: 660))
    smile.addQuadCurve(to: CGPoint(x: 625, y: 690), control: CGPoint(x: 585, y: 725))
    context.addPath(smile)
    context.setStrokeColor(color(0x1B2A14))
    context.setLineWidth(15)
    context.setLineCap(.round)
    context.strokePath()
    context.restoreGState()

    // A small sparkle, like the agents leave behind.
    func sparkle(center: CGPoint, radius: CGFloat) {
        let path = CGMutablePath()
        let inset = radius * 0.28
        path.move(to: CGPoint(x: center.x, y: center.y - radius))
        path.addQuadCurve(to: CGPoint(x: center.x + radius, y: center.y), control: CGPoint(x: center.x + inset, y: center.y - inset))
        path.addQuadCurve(to: CGPoint(x: center.x, y: center.y + radius), control: CGPoint(x: center.x + inset, y: center.y + inset))
        path.addQuadCurve(to: CGPoint(x: center.x - radius, y: center.y), control: CGPoint(x: center.x - inset, y: center.y + inset))
        path.addQuadCurve(to: CGPoint(x: center.x, y: center.y - radius), control: CGPoint(x: center.x - inset, y: center.y - inset))
        context.addPath(path)
        context.setFillColor(color(0xFFFFFF))
        context.fillPath()
    }
    sparkle(center: CGPoint(x: 748, y: 300), radius: 64)
    sparkle(center: CGPoint(x: 300, y: 690), radius: 34)
}

func writePNG(pixels: Int, to url: URL) throws {
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
    guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: colorSpace, bitmapInfo: bitmapInfo) else {
        throw IconError.message("could not create a \(pixels)x\(pixels) bitmap context")
    }
    drawIcon(in: context, pixels: pixels)
    guard let image = context.makeImage() else {
        throw IconError.message("could not render the \(pixels)x\(pixels) image")
    }
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
        throw IconError.message("could not create \(url.path)")
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        throw IconError.message("could not write \(url.path)")
    }
}

enum IconError: Error, CustomStringConvertible {
    case message(String)
    var description: String {
        switch self { case .message(let text): return text }
    }
}

// MARK: - Main

/// Every image an .iconset needs: (point size, scale).
let variants: [(points: Int, scale: Int)] = [
    (16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2),
]

do {
    try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
    for variant in variants {
        let suffix = variant.scale == 2 ? "@2x" : ""
        let name = "icon_\(variant.points)x\(variant.points)\(suffix).png"
        try writePNG(pixels: variant.points * variant.scale, to: outputDirectory.appendingPathComponent(name))
    }
    print("Wrote \(variants.count) icon images to \(outputDirectory.path)")
} catch {
    FileHandle.standardError.write(Data("error: \(error)\n".utf8))
    exit(1)
}
