#!/usr/bin/env swift
import Foundation
import CoreGraphics
import ImageIO

// Generates TapeAmp's flagship Direction C industrial .icns + all 3 switchable Dock icon PNGs:
// 1. Icon_IndustrialDark.png (Flagship Default — Teenage Engineering Dark Graphite & Braun Orange)
// 2. Icon_IndustrialSilver.png (Anodized Titanium Silver & Braun Orange)
// 3. Icon_TapeGuyEasterEgg.png (Beloved Easter Egg — Original Orange-Beanie Tape Guy!)
// Usage: generate_icon.swift <output_resources_dir> <assets_icons_dir>

let resourcesDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let assetsDir = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "Assets/Icons"

func loadCGImage(at path: String) -> CGImage? {
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
          let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(src, 0, nil)
}

/// Precisely detects the rendered squircle bounds inside a light studio-gray render by measuring
/// color distance from the outer backdrop along the horizontal & vertical centerlines (avoiding soft drop shadow!).
func cropRenderedSquircle(_ img: CGImage) -> CGImage {
    let w = img.width
    let h = img.height
    let bpr = w * 4
    var rgba = [UInt8](repeating: 0, count: h * bpr)
    let cs = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: &rgba, width: w, height: h, bitsPerComponent: 8, bytesPerRow: bpr, space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return img }
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))

    // Sample backdrop color from top-left corner (far from shadow)
    let bgR = Int(rgba[4 * (4 * w + 4)])
    let bgG = Int(rgba[4 * (4 * w + 4) + 1])
    let bgB = Int(rgba[4 * (4 * w + 4) + 2])

    func colorDist(_ x: Int, _ y: Int) -> Int {
        let i = (y * w + x) * 4
        return abs(Int(rgba[i]) - bgR) + abs(Int(rgba[i + 1]) - bgG) + abs(Int(rgba[i + 2]) - bgB)
    }

    // Key light is top-left, so top & left edges have ZERO drop shadow!
    // Detect exact top & left hardware rim, then mirror symmetrically around canvas center to eliminate bottom-right studio shadow completely!
    let midX = w / 2
    let midY = h / 2

    func luma(_ x: Int, _ y: Int) -> Int {
        let i = (y * w + x) * 4
        return (Int(rgba[i]) * 299 + Int(rgba[i + 1]) * 587 + Int(rgba[i + 2]) * 114) / 1000
    }

    var top = 0
    for y in 4..<(h / 2) {
        if colorDist(midX, y) > 75 && abs(luma(midX, y + 2) - luma(midX, y - 2)) > 16 { top = y; break }
    }
    var left = 0
    for x in 4..<(w / 2) {
        if colorDist(x, midY) > 75 && abs(luma(x + 2, midY) - luma(x - 2, midY)) > 16 { left = x; break }
    }

    let margin = max(top, left) + 4
    let side = max(32, min(w, h) - margin * 2)
    let cropRect = CGRect(
        x: (w - side) / 2,
        y: (h - side) / 2,
        width: side,
        height: side
    )
    return img.cropping(to: cropRect) ?? img
}

/// Renders a cropped square artwork into Apple's exact macOS Big Sur / Sequoia / Tahoe icon grid
/// (824x824 continuous squircle centered in 1024x1024 transparent canvas + authentic subtle drop shadow).
func renderMacOSIconFromPhoto(_ sourceSquare: CGImage, px: Int) -> Data? {
    let cs = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: px * 4, space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }
    ctx.interpolationQuality = .high

    let w = CGFloat(px)
    let pad = w * (100.0 / 1024.0) // Exact Apple 824/1024 icon grid margin
    let rect = CGRect(x: pad, y: pad, width: w - pad * 2, height: w - pad * 2)
    let corner = rect.width * 0.2237 // Apple continuous squircle corner proportion
    let squirclePath = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)

    // Authentic subtle macOS Dock icon drop shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -w * 0.014),
        blur: w * 0.032,
        color: CGColor(colorSpace: cs, components: [0, 0, 0, 0.34])!
    )
    ctx.setFillColor(CGColor(colorSpace: cs, components: [0.1, 0.1, 0.1, 1.0])!)
    ctx.addPath(squirclePath)
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle and draw cropped industrial render edge-to-edge (overscale 1.5% to guarantee 0 fringe)
    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.clip()
    let bleed = rect.width * 0.012
    let drawRect = rect.insetBy(dx: -bleed, dy: -bleed)
    ctx.draw(sourceSquare, in: drawRect)
    ctx.restoreGState()

    // Delicate inner glass specular bevel along outer rim
    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.setStrokeColor(CGColor(colorSpace: cs, components: [1, 1, 1, 0.16])!)
    ctx.setLineWidth(max(1.0, w * 0.005))
    ctx.strokePath()
    ctx.restoreGState()

    guard let cgImg = ctx.makeImage() else { return nil }
    let out = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(dest, cgImg, nil)
    guard CGImageDestinationFinalize(dest) else { return nil }
    return out as Data
}

/// Renders the beloved original Easter Egg "Orange-Beanie Tape Guy" icon!
func renderEasterEggTapeGuyPNGData(px: Int) -> Data? {
    let cs = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: px * 4, space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    let w = CGFloat(px)
    let h = CGFloat(px)
    let pad = w * (100.0 / 1024.0)
    let rect = CGRect(x: pad, y: pad, width: w - pad * 2, height: h - pad * 2)
    let corner = rect.width * 0.2237
    let bgPath = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)

    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()

    let colors = [
        CGColor(colorSpace: cs, components: [0.14, 0.16, 0.20, 1.0])!,
        CGColor(colorSpace: cs, components: [0.07, 0.08, 0.10, 1.0])!
    ] as CFArray
    if let grad = CGGradient(colorsSpace: cs, colors: colors, locations: [0, 1]) {
        ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: h), end: CGPoint(x: w, y: 0), options: [])
    }

    let bandRect = CGRect(x: rect.minX, y: rect.maxY - rect.height * 0.26, width: rect.width, height: rect.height * 0.26)
    ctx.setFillColor(CGColor(colorSpace: cs, components: [0.95, 0.48, 0.18, 0.94])!)
    ctx.fill(bandRect)

    let winW = rect.width * 0.72
    let winH = rect.height * 0.34
    let winRect = CGRect(x: rect.midX - winW / 2, y: rect.midY - winH / 2 - rect.height * 0.04, width: winW, height: winH)
    let winPath = CGPath(roundedRect: winRect, cornerWidth: w * 0.05, cornerHeight: w * 0.05, transform: nil)
    ctx.setFillColor(CGColor(colorSpace: cs, components: [0.04, 0.05, 0.06, 0.95])!)
    ctx.addPath(winPath)
    ctx.fillPath()

    let leftC = CGPoint(x: winRect.minX + winW * 0.28, y: winRect.midY)
    let rightC = CGPoint(x: winRect.minX + winW * 0.72, y: winRect.midY)
    let packL = winH * 0.42
    let packR = winH * 0.34
    let hubR = winH * 0.22

    ctx.setFillColor(CGColor(colorSpace: cs, components: [0.30, 0.20, 0.14, 1.0])!)
    ctx.fillEllipse(in: CGRect(x: leftC.x - packL, y: leftC.y - packL, width: packL * 2, height: packL * 2))
    ctx.fillEllipse(in: CGRect(x: rightC.x - packR, y: rightC.y - packR, width: packR * 2, height: packR * 2))

    ctx.setFillColor(CGColor(colorSpace: cs, components: [0.95, 0.93, 0.88, 1.0])!)
    ctx.fillEllipse(in: CGRect(x: leftC.x - hubR, y: leftC.y - hubR, width: hubR * 2, height: hubR * 2))
    ctx.fillEllipse(in: CGRect(x: rightC.x - hubR, y: rightC.y - hubR, width: hubR * 2, height: hubR * 2))

    let holeR = hubR * 0.52
    ctx.setFillColor(CGColor(colorSpace: cs, components: [0.08, 0.09, 0.11, 1.0])!)
    ctx.fillEllipse(in: CGRect(x: leftC.x - holeR, y: leftC.y - holeR, width: holeR * 2, height: holeR * 2))
    ctx.fillEllipse(in: CGRect(x: rightC.x - holeR, y: rightC.y - holeR, width: holeR * 2, height: holeR * 2))

    let bars: [CGFloat] = [0.28, 0.58, 0.88, 1.0, 0.74, 0.94, 0.62, 0.36]
    let barSpacing = w * 0.022
    let barW = w * 0.028
    let totalBarW = CGFloat(bars.count) * barW + CGFloat(bars.count - 1) * barSpacing
    let startX = rect.midX - totalBarW / 2
    let baseY = rect.minY + rect.height * 0.12
    ctx.setFillColor(CGColor(colorSpace: cs, components: [0.96, 0.78, 0.22, 1.0])!)
    for (i, amp) in bars.enumerated() {
        let bh = max(1, rect.height * 0.12 * amp)
        let bx = startX + CGFloat(i) * (barW + barSpacing)
        let bPath = CGPath(roundedRect: CGRect(x: bx, y: baseY, width: barW, height: bh), cornerWidth: barW / 2, cornerHeight: barW / 2, transform: nil)
        ctx.addPath(bPath)
        ctx.fillPath()
    }
    ctx.restoreGState()

    ctx.setStrokeColor(CGColor(colorSpace: cs, components: [1, 1, 1, 0.22])!)
    ctx.setLineWidth(max(1.0, w * 0.012))
    ctx.addPath(bgPath)
    ctx.strokePath()

    guard let cgImg = ctx.makeImage() else { return nil }
    let out = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(dest, cgImg, nil)
    guard CGImageDestinationFinalize(dest) else { return nil }
    return out as Data
}

func appendU32BE(_ d: inout Data, _ v: UInt32) {
    d.append(UInt8((v >> 24) & 0xFF))
    d.append(UInt8((v >> 16) & 0xFF))
    d.append(UInt8((v >> 8) & 0xFF))
    d.append(UInt8(v & 0xFF))
}

let darkCropped = loadCGImage(at: "\(assetsDir)/industrial_dark_raw.jpg").map(cropRenderedSquircle)
let silverCropped = loadCGImage(at: "\(assetsDir)/industrial_silver_raw.jpg").map(cropRenderedSquircle)

// 1. Export all 3 switchable Dock Icon 512px PNGs into Resources/
if let dark = darkCropped, let png = renderMacOSIconFromPhoto(dark, px: 512) {
    try png.write(to: URL(fileURLWithPath: "\(resourcesDir)/Icon_IndustrialDark.png"))
}
if let silver = silverCropped, let png = renderMacOSIconFromPhoto(silver, px: 512) {
    try png.write(to: URL(fileURLWithPath: "\(resourcesDir)/Icon_IndustrialSilver.png"))
}
if let eggPng = renderEasterEggTapeGuyPNGData(px: 512) {
    try eggPng.write(to: URL(fileURLWithPath: "\(resourcesDir)/Icon_TapeGuyEasterEgg.png"))
}

// 2. Build multi-resolution TapeAmp.icns from Flagship Direction C Industrial Dark!
let chunksSpec: [(String, Int)] = [
    ("icp4", 16),
    ("icp5", 32),
    ("icp6", 64),
    ("ic07", 128),
    ("ic08", 256),
    ("ic09", 512),
    ("ic10", 1024)
]

var body = Data()
for (fourCC, px) in chunksSpec {
    let png: Data?
    if let dark = darkCropped {
        png = renderMacOSIconFromPhoto(dark, px: px)
    } else {
        png = renderEasterEggTapeGuyPNGData(px: px)
    }
    guard let data = png else {
        fputs("Failed to render \(px)px icon\n", stderr)
        exit(1)
    }
    body.append(Data(fourCC.utf8))
    appendU32BE(&body, UInt32(8 + data.count))
    body.append(data)
}

var icns = Data("icns".utf8)
appendU32BE(&icns, UInt32(8 + body.count))
icns.append(body)
let icnsOut = "\(resourcesDir)/TapeAmp.icns"
try icns.write(to: URL(fileURLWithPath: icnsOut))
print("Generated TapeAmp.icns (\(icns.count) bytes) + 3 switchable Dock PNGs in \(resourcesDir)")
