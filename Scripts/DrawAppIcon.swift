#!/usr/bin/env swift
// From the package root, run `swift Scripts/DrawAppIcon.swift`.
// All artwork, including the two glyphs, is drawn from paths in this file.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let files = FileManager.default
let root = URL(fileURLWithPath: files.currentDirectoryPath, isDirectory: true)
let work = root.appendingPathComponent(".work/icon", isDirectory: true)
let iconset = work.appendingPathComponent("AppIcon.iconset", isDirectory: true)
let destination = root.appendingPathComponent("Packaging/AppIcon.icns")
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!

func gray(_ value: CGFloat, _ alpha: CGFloat = 1) -> CGColor {
    let channel = value / 255
    return CGColor(colorSpace: rgb, components: [channel, channel, channel, alpha])!
}

func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

/// Continuous corners on the frosted base. Both cards sit inside the
/// conventional macOS 824 × 824 point artwork area on a 1024 point canvas.
func tile(inset: CGFloat) -> CGPath {
    let p = CGMutablePath()
    let a = 100 + inset, b = 1024 - a, r = 221 - inset
    let t = 0.345 * r
    p.move(to: point(a + r, a))
    p.addLine(to: point(b - r, a))
    p.addCurve(to: point(b, a + r), control1: point(b - t, a), control2: point(b, a + t))
    p.addLine(to: point(b, b - r))
    p.addCurve(to: point(b - r, b), control1: point(b, b - t), control2: point(b - t, b))
    p.addLine(to: point(a + r, b))
    p.addCurve(to: point(a, b - r), control1: point(a + t, b), control2: point(a, b - t))
    p.addLine(to: point(a, a + r))
    p.addCurve(to: point(a + r, a), control1: point(a, a + t), control2: point(a + t, a))
    p.closeSubpath()
    return p
}

struct Icon {
    let pixels: Int
    let amount: CGFloat
    let context: CGContext

    init(pixels: Int) {
        self.pixels = pixels
        // Supersample small variants so subpixel edge glints remain smooth.
        let renderedSide = pixels < 256 ? pixels * 4 : pixels
        amount = CGFloat(renderedSide) / 1024
        context = CGContext(data: nil, width: renderedSide, height: renderedSide, bitsPerComponent: 8,
                            bytesPerRow: 0, space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.scaleBy(x: amount, y: amount)
        context.setShouldAntialias(true)
        context.setLineJoin(.round)
        context.setLineCap(.round)
    }

    private func gradient(_ path: CGPath, _ colors: [CGColor], _ from: CGPoint, _ to: CGPoint) {
        context.saveGState()
        context.addPath(path)
        context.clip()
        let fill = CGGradient(colorsSpace: rgb, colors: colors as CFArray, locations: nil)!
        context.drawLinearGradient(fill, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.restoreGState()
    }

    private func shadow(_ path: CGPath, color tint: CGColor, dy: CGFloat, blur: CGFloat, base: CGColor) {
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: dy * amount), blur: blur * amount, color: tint)
        context.setFillColor(base)
        context.addPath(path)
        context.fillPath()
        context.restoreGState()
    }

    private func outline(_ path: CGPath, _ tint: CGColor, width: CGFloat) {
        context.setStrokeColor(tint)
        context.setLineWidth(width)
        context.addPath(path)
        context.strokePath()
    }

    /// Only paint the shadow outside a translucent sheet. This leaves the
    /// layers below visible through the glass, including the two-card overlap.
    private func cast(_ path: CGPath, opacity: CGFloat, dy: CGFloat, blur: CGFloat) {
        context.saveGState()
        context.addRect(path.boundingBox.insetBy(dx: -120, dy: -120))
        context.addPath(path)
        context.clip(using: .evenOdd)
        shadow(path, color: gray(0, opacity), dy: dy, blur: blur, base: gray(0))
        context.restoreGState()
    }

    private func softLight(at center: CGPoint, radius: CGFloat, intensity: CGFloat) {
        let stops = [gray(255, intensity), gray(255, intensity * 0.27), gray(255, 0)]
        let light = CGGradient(colorsSpace: rgb, colors: stops as CFArray, locations: nil)!
        context.drawRadialGradient(light, startCenter: center, startRadius: 0,
                                   endCenter: center, endRadius: radius, options: [])
    }

    func render() -> CGImage {
        let shell = tile(inset: 0)
        shadow(shell, color: gray(0, 0.20), dy: -12, blur: 25, base: gray(238))
        shadow(shell, color: gray(0, 0.10), dy: -2, blur: 5, base: gray(238))
        gradient(shell, [gray(255), gray(223), gray(180)], point(450, 923), point(570, 100))
        gradient(tile(inset: 6), [gray(250), gray(236), gray(218)], point(335, 875), point(698, 110))
        outline(tile(inset: 6), gray(255, 0.68), width: 3)
        context.saveGState()
        context.addPath(shell)
        context.clip()
        softLight(at: point(210, 810), radius: 610, intensity: 0.75)
        softLight(at: point(870, 99), radius: 460, intensity: 0.32)
        paper(front: false)
        paper(front: true)
        context.restoreGState()
        let full = context.makeImage()!
        guard pixels != full.width else { return full }
        let reduced = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                                bytesPerRow: 0, space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        reduced.interpolationQuality = .high
        reduced.draw(full, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        return reduced.makeImage()!
    }

    private func paper(front: Bool) {
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: front ? 385 : 639, y: front ? 389 : 635)
        context.rotate(by: (front ? 11 : -7) * .pi / 180)
        let edge: CGFloat = 204, flap: CGFloat = 83, radius: CGFloat = 69
        let card = CGMutablePath()
        card.move(to: point(-edge + radius, -edge))
        if front {
            card.addLine(to: point(edge - flap - 10, -edge))
            card.addQuadCurve(to: point(edge - flap + 7, -edge + 7), control: point(edge - flap, -edge))
            card.addLine(to: point(edge - 7, -edge + flap - 7))
            card.addQuadCurve(to: point(edge, -edge + flap + 10), control: point(edge, -edge + flap))
        } else {
            card.addArc(tangent1End: point(edge, -edge), tangent2End: point(edge, edge), radius: radius)
        }
        card.addArc(tangent1End: point(edge, edge), tangent2End: point(-edge, edge), radius: radius)
        card.addArc(tangent1End: point(-edge, edge), tangent2End: point(-edge, -edge), radius: radius)
        card.addArc(tangent1End: point(-edge, -edge), tangent2End: point(edge, -edge), radius: radius)
        card.closeSubpath()

        cast(card, opacity: front ? 0.29 : 0.21, dy: -15, blur: 30)
        cast(card, opacity: front ? 0.20 : 0.13, dy: -4, blur: 7)
        let shades = front
            ? [gray(55, 0.94), gray(39, 0.95), gray(24, 0.96)]
            : [gray(210, 0.66), gray(185, 0.71), gray(160, 0.73)]
        gradient(card, shades, point(-135, 210), point(140, -208))
        outline(card, gray(0, 0.16), width: 2)
        context.addPath(card)
        context.clip()
        // Broad diffused highlights on the faces and a narrow directional
        // specular line on the polished edges mimic a single overhead light.
        softLight(at: point(-178, 204), radius: 306, intensity: front ? 0.18 : 0.48)
        softLight(at: point(180, -207), radius: 186, intensity: front ? 0.085 : 0.24)
        let reflection = CGMutablePath()
        reflection.move(to: point(-215, -58))
        reflection.addCurve(to: point(215, 144), control1: point(-60, 49), control2: point(88, 78))
        reflection.addLine(to: point(215, 216))
        reflection.addLine(to: point(-215, 216))
        reflection.closeSubpath()
        gradient(reflection, [gray(255, front ? 0.084 : 0.18), gray(255, 0)], point(-200, 99), point(165, 147))
        let rim = card.copy(strokingWithWidth: 13, lineCap: .round, lineJoin: .round, miterLimit: 1)
        gradient(rim, [gray(255, 0.22), gray(255, 0.03), gray(0, 0.12)], point(-93, 215), point(109, -212))
        let edgeLight = card.copy(strokingWithWidth: 5, lineCap: .round, lineJoin: .round, miterLimit: 1)
        gradient(edgeLight, [gray(255, 0.90), gray(255, 0.37), gray(255, 0.12), gray(255, 0.56)],
                 point(-132, 200), point(103, -204))
        if front {
            let turn = CGMutablePath()
            turn.move(to: point(edge - flap - 10, -edge))
            turn.addQuadCurve(to: point(edge - flap, -edge + 10), control: point(edge - flap, -edge))
            turn.addLine(to: point(edge - flap, -edge + 39))
            turn.addQuadCurve(to: point(edge - 39, -edge + flap), control: point(edge - flap, -edge + flap))
            turn.addLine(to: point(edge - 10, -edge + flap))
            turn.addQuadCurve(to: point(edge, -edge + flap + 10), control: point(edge, -edge + flap))
            turn.addLine(to: point(edge + 2, -edge - 2))
            turn.closeSubpath()
            shadow(turn, color: gray(0, 0.3), dy: 3, blur: 11, base: gray(163))
            gradient(turn, [gray(239), gray(184), gray(102)], point(125, -126), point(174, -180))
        }
        glyph(front: front)
    }

    private func glyph(front: Bool) {
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: front ? -9 : 35, y: front ? 5 : 34)
        let opticalScale: CGFloat = pixels <= 32 ? (front ? 1.14 : 1.09) : (pixels <= 64 ? 1.05 : 1)
        let size = front ? opticalScale : 0.94 * opticalScale
        context.scaleBy(x: size, y: size)
        let path = CGMutablePath()
        if front {
            path.move(to: point(-91, -100))
            path.addLine(to: point(-9, 97))
            path.addQuadCurve(to: point(9, 97), control: point(0, 117))
            path.addLine(to: point(91, -100))
            path.move(to: point(-63, -39))
            path.addLine(to: point(63, -39))
        } else {
            path.move(to: point(-9, 110))
            path.addLine(to: point(7, 85))
            path.move(to: point(-103, 58))
            path.addLine(to: point(103, 58))
            path.move(to: point(59, 49))
            path.addCurve(to: point(-93, -96), control1: point(36, -30), control2: point(-16, -73))
            path.move(to: point(-60, 28))
            path.addCurve(to: point(98, -96), control1: point(-26, -41), control2: point(22, -76))
        }
        let width: CGFloat = front ? 41 : 29
        let shape = path.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 1)
        if front {
            shadow(shape, color: gray(0, 0.24), dy: -3, blur: 7, base: gray(255))
            gradient(shape, [gray(255), gray(242)], point(0, 84), point(0, -120))
        } else {
            shadow(shape, color: gray(255, 0.35), dy: -2, blur: 3, base: gray(42))
            gradient(shape, [gray(46), gray(35)], point(0, 110), point(0, -105))
        }
    }
}

enum DrawingError: Error { case png }
func savePNG(_ image: CGImage, at url: URL) throws {
    guard let file = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw DrawingError.png
    }
    CGImageDestinationAddImage(file, image, nil)
    guard CGImageDestinationFinalize(file) else { throw DrawingError.png }
}

try files.createDirectory(at: iconset, withIntermediateDirectories: true)
try files.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
for side in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let icon = Icon(pixels: side * scale).render()
        let suffix = scale == 1 ? "" : "@2x"
        let file = iconset.appendingPathComponent("icon_\(side)x\(side)\(suffix).png")
        try savePNG(icon, at: file)
        if side == 512, scale == 1 { try savePNG(icon, at: work.appendingPathComponent("preview.png")) }
    }
}
if CommandLine.arguments.contains("--png-only") { exit(EXIT_SUCCESS) }
let command = Process()
command.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
command.arguments = ["--convert", "icns", "--output", destination.path, iconset.path]
try command.run()
command.waitUntilExit()
guard command.terminationStatus == 0 else {
    FileHandle.standardError.write(Data("iconutil could not compile AppIcon.iconset.\n".utf8))
    exit(EXIT_FAILURE)
}
print("Generated \(destination.path)")
