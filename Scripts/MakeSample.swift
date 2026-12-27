#!/usr/bin/env swift
// Public example image for the in-app OCR walkthrough.
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Packaging")
let context = CGContext(data: nil, width: 1120, height: 224, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
context.setFillColor(CGColor(gray: 0.974, alpha: 1))
context.fill(.init(x: 0, y: 0, width: 1120, height: 224))
let sentence = "The library opens at nine."
let attributes: [NSAttributedString.Key: Any] = [
    .init(kCTFontAttributeName as String): CTFontCreateWithName("HelveticaNeue-Medium" as CFString, 75, nil),
    .init(kCTForegroundColorAttributeName as String): CGColor(gray: 0.115, alpha: 1)
]
let line = CTLineCreateWithAttributedString(NSAttributedString(string: sentence, attributes: attributes))
let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
context.textPosition = .init(x: (1120 - bounds.width) / 2 - bounds.minX, y: (224 - bounds.height) / 2 - bounds.minY)
CTLineDraw(line, context)
let file = folder.appendingPathComponent("OCR-Sample.png")
let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(destination, context.makeImage()!, nil)
guard CGImageDestinationFinalize(destination) else { exit(1) }
