#!/usr/bin/env swift  // Generates the original OpenCapture AppIcon set from code (no copied assets).
//
// Design: a full-bleed diagonal gradient in the product blue family, a white
// viewfinder ring with crosshair ticks, and a small accent dot. macOS applies
// the icon shape mask, so the base image is square full-bleed.
//
// Usage: xcrun swift Tools/generate-app-icon.swift
// Writes App/Assets.xcassets/AppIcon.appiconset/ (1024 base + sips scales).
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let setDir: String = {
    let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    return here.deletingLastPathComponent()
        .appendingPathComponent("App/Assets.xcassets/AppIcon.appiconset").path
}()

func fail(_ message: String) -> Never {
    fputs("generate-app-icon: \(message)\n", stderr)
    exit(1)
}

/// Draws the background diagonal gradient and upper-left inner glow.
func drawBackground(in context: CGContext, space: CGColorSpace, side: CGFloat) -> Bool {
    let top = CGColor(srgbRed: 0.11, green: 0.24, blue: 0.75, alpha: 1)
    let bottom = CGColor(srgbRed: 0.05, green: 0.10, blue: 0.38, alpha: 1)
    guard let gradient = CGGradient(colorsSpace: space, colors: [top, bottom] as CFArray, locations: [0, 1]) else {
        return false
    }
    context.drawLinearGradient(
        gradient,
        start: CGPoint(x: 0, y: side),
        end: CGPoint(x: side, y: 0),
        options: [])

    let glow = CGColor(srgbRed: 0.45, green: 0.60, blue: 1.0, alpha: 0.35)
    guard
        let glowGradient = CGGradient(
            colorsSpace: space,
            colors: [glow, CGColor(srgbRed: 0.45, green: 0.60, blue: 1.0, alpha: 0)] as CFArray,
            locations: [0, 1])
    else {
        return false
    }
    let glowCenter = CGPoint(x: side * 0.32, y: side * 0.68)
    context.drawRadialGradient(
        glowGradient,
        startCenter: glowCenter,
        startRadius: 0,
        endCenter: glowCenter,
        endRadius: side * 0.55,
        options: [])
    return true
}

/// Draws the viewfinder ring, diagonal crosshair ticks, and flash accent dot.
func drawViewfinder(in context: CGContext, side: CGFloat) {
    let center = CGPoint(x: side / 2, y: side / 2)
    let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    context.setStrokeColor(white)
    context.setLineCap(.round)

    let ringRadius = side * 0.30
    context.setLineWidth(side * 0.052)
    context.strokeEllipse(
        in: CGRect(
            x: center.x - ringRadius,
            y: center.y - ringRadius,
            width: ringRadius * 2,
            height: ringRadius * 2))

    context.setLineWidth(side * 0.030)
    let tickInner = ringRadius * 0.42
    let tickOuter = ringRadius * 0.74
    for angle in [45.0, 135.0, 225.0, 315.0] {
        let radians = angle * .pi / 180
        let direction = CGVector(dx: cos(radians), dy: sin(radians))
        context.move(
            to: CGPoint(
                x: center.x + direction.dx * tickInner,
                y: center.y + direction.dy * tickInner))
        context.addLine(
            to: CGPoint(
                x: center.x + direction.dx * tickOuter,
                y: center.y + direction.dy * tickOuter))
        context.strokePath()
    }

    let dotCenter = CGPoint(
        x: center.x + ringRadius * 0.78,
        y: center.y - ringRadius * 0.78)
    let dotRadius = side * 0.055
    let dotRect = CGRect(
        x: dotCenter.x - dotRadius,
        y: dotCenter.y - dotRadius,
        width: dotRadius * 2,
        height: dotRadius * 2)
    context.setFillColor(CGColor(srgbRed: 0.35, green: 0.70, blue: 1.0, alpha: 1))
    context.fillEllipse(in: dotRect)
    context.setStrokeColor(white)
    context.setLineWidth(side * 0.016)
    context.strokeEllipse(in: dotRect)
}

/// Renders the 1024 base icon.
func renderBaseIcon(size: Int) -> CGImage? {
    let side = CGFloat(size)
    let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    guard
        let context = CGContext(
            data: nil,
            width: size,
            height: size,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else {
        return nil
    }
    guard drawBackground(in: context, space: space, side: side) else {
        return nil
    }
    drawViewfinder(in: context, side: side)
    return context.makeImage()
}

func writePNG(_ image: CGImage, to path: String) {
    let url = URL(fileURLWithPath: path)
    guard
        let destination = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else {
        fail("cannot create PNG destination at \(path)")
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        fail("cannot write PNG at \(path)")
    }
}

func run(_ launchPath: String, _ arguments: [String]) {
    let task = Process()
    task.launchPath = launchPath
    task.arguments = arguments
    let pipe = Pipe()
    task.standardError = pipe
    task.launch()
    task.waitUntilExit()
    if task.terminationStatus != 0 {
        let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        fail("\(launchPath) \(arguments.joined(separator: " ")) failed: \(output)")
    }
}

let fileManager = FileManager.default
do {
    try fileManager.createDirectory(atPath: setDir, withIntermediateDirectories: true)
} catch {
    fail("cannot create \(setDir): \(error)")
}

guard let baseIcon = renderBaseIcon(size: 1024) else {
    fail("base icon render failed")
}
writePNG(baseIcon, to: "\(setDir)/icon-1024.png")
for pixels in [16, 32, 64, 128, 256, 512] {
    run(
        "/usr/bin/sips",
        [
            "-z", "\(pixels)", "\(pixels)", "\(setDir)/icon-1024.png",
            "--out", "\(setDir)/icon-\(pixels).png",
        ])
}

let contents = """
    {
      "images" : [
        {
          "filename" : "icon-16.png",
          "idiom" : "mac",
          "scale" : "1x",
          "size" : "16x16"
        },
        {
          "filename" : "icon-32.png",
          "idiom" : "mac",
          "scale" : "1x",
          "size" : "32x32"
        },
        {
          "filename" : "icon-32.png",
          "idiom" : "mac",
          "scale" : "2x",
          "size" : "16x16"
        },
        {
          "filename" : "icon-64.png",
          "idiom" : "mac",
          "scale" : "2x",
          "size" : "32x32"
        },
        {
          "filename" : "icon-128.png",
          "idiom" : "mac",
          "scale" : "1x",
          "size" : "128x128"
        },
        {
          "filename" : "icon-256.png",
          "idiom" : "mac",
          "scale" : "2x",
          "size" : "128x128"
        },
        {
          "filename" : "icon-256.png",
          "idiom" : "mac",
          "scale" : "1x",
          "size" : "256x256"
        },
        {
          "filename" : "icon-512.png",
          "idiom" : "mac",
          "scale" : "2x",
          "size" : "256x256"
        },
        {
          "filename" : "icon-512.png",
          "idiom" : "mac",
          "scale" : "1x",
          "size" : "512x512"
        },
        {
          "filename" : "icon-1024.png",
          "idiom" : "mac",
          "scale" : "2x",
          "size" : "512x512"
        }
      ],
      "info" : {
        "author" : "xcode",
        "version" : 1
      }
    }
    """
do {
    try contents.write(toFile: "\(setDir)/Contents.json", atomically: true, encoding: .utf8)
} catch {
    fail("cannot write Contents.json: \(error)")
}
print("generate-app-icon: wrote \(setDir)")
