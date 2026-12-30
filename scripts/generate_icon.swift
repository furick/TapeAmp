#!/usr/bin/env swift
import Foundation
import CoreGraphics
import ImageIO

// Generates TapeAmp's frameless vintage cassette .icns + switchable Day/Night & Easter Egg Dock PNGs:
// 1. Icon_CassetteDay.png       (macOS Light Mode — Traditional Translucent Clear-White Cassette)
// 2. Icon_CassetteNight.png     (macOS Dark Mode  — Classic Matte-Charcoal Cassette)
// 3. Icon_TapeGuyEasterEgg.png  (Beloved Easter Egg — Original Orange-Beanie Tape Guy!)
// Usage: generate_icon.swift <output_resources_dir> <assets_icons_dir>

let resourcesDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let assetsDir = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "Assets/Icons"

struct RawRGBA {
    let width: Int
    let height: Int
    let data: [UInt8]

    @inline(__always)
    func luma(_ x: Int, _ y: Int) -> Int {
        let i = (y * width + x) * 4
        return (Int(data[i]) * 299 + Int(data[i + 1]) * 587 + Int(data[i + 2]) * 114) / 1000
    }
}

func loadRGBA(at path: String) -> RawRGBA? {
    guard let fileData = try? Data(contentsOf: URL(fileURLWithPath: path)),
          let src = CGImageSourceCreateWithData(fileData as CFData, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
        return nil
    }
    let w = img.width
    let h = img.height
    var buf = [UInt8](repeating: 0, count: w * h * 4)
    let cs = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        return nil
    }
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    return RawRGBA(width: w, height: h, data: buf)
}

func encodePNG(_ cgImg: CGImage) -> Data? {
    let out = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(dest, cgImg, nil)
    guard CGImageDestinationFinalize(dest) else { return nil }
    return out as Data
}

/// Builds a shared, horizontally symmetrical frameless alpha silhouette + spindle hole mask from the
/// high-contrast Matte-Charcoal cassette render (both Day & Night renders are 1:1 pixel-aligned).
func buildCassetteAlphaMasks(from night: RawRGBA) -> (alpha: [Float], spindleHole: [Bool]) {
    let w = night.width
    let h = night.height
    let total = w * h

    // 1. Exterior BFS flood-fill from all 4 outer borders (removes white backdrop & baked contact shadow).
    var exterior = [Bool](repeating: false, count: total)
    var queue = [Int]()
    queue.reserveCapacity(total / 2)

    @inline(__always)
    func trySeed(_ x: Int, _ y: Int) {
        let idx = y * w + x
        if !exterior[idx] && night.luma(x, y) >= 180 {
            exterior[idx] = true
            queue.append(idx)
        }
    }
    for x in 0..<w {
        trySeed(x, 0)
        trySeed(x, h - 1)
    }
    for y in 0..<h {
        trySeed(0, y)
        trySeed(w - 1, y)
    }

    var head = 0
    while head < queue.count {
        let idx = queue[head]
        head += 1
        let x = idx % w
        let y = idx / w
        if x > 0 {
            let ni = idx - 1
            if !exterior[ni] && night.luma(x - 1, y) >= 180 {
                exterior[ni] = true
                queue.append(ni)
            }
        }
        if x + 1 < w {
            let ni = idx + 1
            if !exterior[ni] && night.luma(x + 1, y) >= 180 {
                exterior[ni] = true
                queue.append(ni)
            }
        }
        if y > 0 {
            let ni = idx - w
            if !exterior[ni] && night.luma(x, y - 1) >= 180 {
                exterior[ni] = true
                queue.append(ni)
            }
        }
        if y + 1 < h {
            let ni = idx + w
            if !exterior[ni] && night.luma(x, y + 1) >= 180 {
                exterior[ni] = true
                queue.append(ni)
            }
        }
    }

    // 2. Enforce exact horizontal symmetry so top-left lighting cleanly trims any bottom-right shadow tail.
    var alphaMask = [Float](repeating: 1.0, count: total)
    for y in 0..<h {
        let rowOffset = y * w
        for x in 0..<w {
            let idx = rowOffset + x
            let mirrorIdx = rowOffset + (w - 1 - x)
            if exterior[idx] || exterior[mirrorIdx] {
                alphaMask[idx] = 0.0
            }
        }
    }

    // 3. Detect the 2 central 6-tooth spindle holes (centered at ~334/1024, 688/1024, y ~508/1024).
    var spindleHole = [Bool](repeating: false, count: total)
    let holeSeeds = [
        (Int((Double(w) * (334.0 / 1024.0)).rounded()), Int((Double(h) * (508.0 / 1024.0)).rounded())),
        (Int((Double(w) * (688.0 / 1024.0)).rounded()), Int((Double(h) * (508.0 / 1024.0)).rounded()))
    ]
    let maxHoleRadius = max(8, Int((Double(w) * (43.0 / 1024.0)).rounded()))
    for (seedX, seedY) in holeSeeds {
        var visited = Set<Int>()
        var q = [(seedX, seedY)]
        visited.insert(seedY * w + seedX)
        var hi = 0
        while hi < q.count {
            let (x, y) = q[hi]
            hi += 1
            let idx = y * w + x
            alphaMask[idx] = 0.0
            spindleHole[idx] = true
            for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] {
                let nx = x + dx
                let ny = y + dy
                if abs(nx - seedX) <= maxHoleRadius && abs(ny - seedY) <= maxHoleRadius {
                    let ni = ny * w + nx
                    if !visited.contains(ni) && night.luma(nx, ny) >= 236 {
                        visited.insert(ni)
                        q.append((nx, ny))
                    }
                }
            }
        }
    }

    // 4. Anti-alias 1px boundary pixels with slight inward feather to eliminate white halo fringe.
    var smoothAlpha = alphaMask
    for y in 1..<(h - 1) {
        for x in 1..<(w - 1) {
            let idx = y * w + x
            var hasZero = false
            var hasOne = false
            var sum: Float = 0
            for dy in -1...1 {
                for dx in -1...1 {
                    let a = alphaMask[(y + dy) * w + (x + dx)]
                    if a == 0 { hasZero = true }
                    if a == 1 { hasOne = true }
                    let weight: Float = (dx == 0 && dy == 0) ? 4 : ((dx == 0 || dy == 0) ? 2 : 1)
                    sum += a * weight
                }
            }
            if hasZero && hasOne {
                let avg = sum / 16.0
                smoothAlpha[idx] = max(0, min(1, (avg - 0.16) / 0.74))
            }
        }
    }

    return (smoothAlpha, spindleHole)
}

func makeCutoutCGImage(
    from raw: RawRGBA,
    alpha: [Float],
    spindleHole: [Bool],
    defringeWhite: Bool,
    spindleSmokeAlpha: Float
) -> CGImage? {
    let w = raw.width
    let h = raw.height
    var out = [UInt8](repeating: 0, count: w * h * 4)
    for i in 0..<(w * h) {
        if spindleHole[i] && spindleSmokeAlpha > 0 {
            // Subtle cool-slate translucent recess inside the spindle hole so the 6 white teeth stay crisp on Light Docks.
            let a = spindleSmokeAlpha
            out[i * 4]     = UInt8((36.0 * a).rounded())
            out[i * 4 + 1] = UInt8((42.0 * a).rounded())
            out[i * 4 + 2] = UInt8((54.0 * a).rounded())
            out[i * 4 + 3] = UInt8((255.0 * a).rounded())
            continue
        }
        let a = alpha[i]
        if a <= 0.004 { continue }
        var r = Float(raw.data[i * 4])
        var g = Float(raw.data[i * 4 + 1])
        var b = Float(raw.data[i * 4 + 2])
        if defringeWhite && a < 0.99 {
            let effA = max(a, 0.25)
            r = max(0, min(255, (r - (1.0 - effA) * 255.0) / effA))
            g = max(0, min(255, (g - (1.0 - effA) * 255.0) / effA))
            b = max(0, min(255, (b - (1.0 - effA) * 255.0) / effA))
        }
        out[i * 4]     = UInt8(max(0, min(255, (r * a).rounded())))
        out[i * 4 + 1] = UInt8(max(0, min(255, (g * a).rounded())))
        out[i * 4 + 2] = UInt8(max(0, min(255, (b * a).rounded())))
        out[i * 4 + 3] = UInt8(max(0, min(255, (a * 255.0).rounded())))
    }
    let cs = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: &out, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }
    return ctx.makeImage()
}

/// Renders the frameless cassette cutout at optical macOS Dock scale (1.09x, vertically centered)
/// with a clean transparent CoreGraphics drop shadow (no outer tray/squircle coaster).
/// IMPORTANT: Keep `cassetteOpticalScale` and `cassetteCenterShiftY` synchronized with `DockIconAnimator` hub coordinates!
func renderFramelessCassettePNG(_ cutout: CGImage, px: Int, shadowOpacity: CGFloat) -> Data? {
    let cs = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: px * 4, space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }
    ctx.interpolationQuality = .high

    let side = CGFloat(px)
    let opticalScale: CGFloat = 1.09
    let drawW = side * opticalScale
    let drawH = side * opticalScale
    let offsetY = (9.0 / 1024.0) * drawH
    let drawRect = CGRect(
        x: (side - drawW) * 0.5,
        y: (side - drawH) * 0.5 + offsetY,
        width: drawW,
        height: drawH
    )

    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -side * 0.016),
        blur: side * 0.036,
        color: CGColor(colorSpace: cs, components: [0, 0, 0, shadowOpacity])!
    )
    ctx.draw(cutout, in: drawRect)
    ctx.restoreGState()

    guard let cgImg = ctx.makeImage() else { return nil }
    return encodePNG(cgImg)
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
    return encodePNG(cgImg)
}

func appendU32BE(_ d: inout Data, _ v: UInt32) {
    d.append(UInt8((v >> 24) & 0xFF))
    d.append(UInt8((v >> 16) & 0xFF))
    d.append(UInt8((v >> 8) & 0xFF))
    d.append(UInt8(v & 0xFF))
}

let nightRaw = loadRGBA(at: "\(assetsDir)/cassette_night_dark_raw.jpg")
let dayRaw = loadRGBA(at: "\(assetsDir)/cassette_day_clear_raw.jpg")

var nightCutout: CGImage?
var dayCutout: CGImage?

if let night = nightRaw {
    let masks = buildCassetteAlphaMasks(from: night)
    nightCutout = makeCutoutCGImage(
        from: night,
        alpha: masks.alpha,
        spindleHole: masks.spindleHole,
        defringeWhite: true,
        spindleSmokeAlpha: 0.14
    )
    if let day = dayRaw, day.width == night.width, day.height == night.height {
        dayCutout = makeCutoutCGImage(
            from: day,
            alpha: masks.alpha,
            spindleHole: masks.spindleHole,
            defringeWhite: false,
            spindleSmokeAlpha: 0.22
        )
    }
}

// 1. Export all 3 switchable 512px transparent Dock PNGs into Resources/
if let day = dayCutout, let png = renderFramelessCassettePNG(day, px: 512, shadowOpacity: 0.32) {
    try png.write(to: URL(fileURLWithPath: "\(resourcesDir)/Icon_CassetteDay.png"))
}
if let night = nightCutout, let png = renderFramelessCassettePNG(night, px: 512, shadowOpacity: 0.36) {
    try png.write(to: URL(fileURLWithPath: "\(resourcesDir)/Icon_CassetteNight.png"))
}
if let eggPng = renderEasterEggTapeGuyPNGData(px: 512) {
    try eggPng.write(to: URL(fileURLWithPath: "\(resourcesDir)/Icon_TapeGuyEasterEgg.png"))
}

// 2. Build multi-resolution TapeAmp.icns from frameless Matte-Charcoal Cassette (high contrast on both Light & Dark Finder/Dock)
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
    if let night = nightCutout {
        png = renderFramelessCassettePNG(night, px: px, shadowOpacity: 0.36)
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
print("Generated frameless TapeAmp.icns (\(icns.count) bytes) + Day/Night cassette & Easter Egg Dock PNGs in \(resourcesDir)")
