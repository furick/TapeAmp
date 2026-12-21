import Foundation
import AppKit
import ImageIO
import CryptoKit

/// Dominant RGB palette extracted from album artwork for Walkman translucent shells, Ambient Glow, and lyrics.
public struct DominantPalette: Sendable, Equatable, Codable {
    public let primaryR: Double
    public let primaryG: Double
    public let primaryB: Double
    public let secondaryR: Double
    public let secondaryG: Double
    public let secondaryB: Double
    public let accentR: Double
    public let accentG: Double
    public let accentB: Double

    public static let defaultPalette = DominantPalette(
        primaryR: 0.12, primaryG: 0.30, primaryB: 0.36,
        secondaryR: 0.05, secondaryG: 0.14, secondaryB: 0.18,
        accentR: 0.18, accentG: 0.83, accentB: 0.75
    )

    public init(
        primaryR: Double, primaryG: Double, primaryB: Double,
        secondaryR: Double, secondaryG: Double, secondaryB: Double,
        accentR: Double, accentG: Double, accentB: Double
    ) {
        self.primaryR = primaryR
        self.primaryG = primaryG
        self.primaryB = primaryB
        self.secondaryR = secondaryR
        self.secondaryG = secondaryG
        self.secondaryB = secondaryB
        self.accentR = accentR
        self.accentG = accentG
        self.accentB = accentB
    }

    public var primaryNSColor: NSColor {
        NSColor(srgbRed: primaryR, green: primaryG, blue: primaryB, alpha: 1)
    }

    public var secondaryNSColor: NSColor {
        NSColor(srgbRed: secondaryR, green: secondaryG, blue: secondaryB, alpha: 1)
    }

    public var accentNSColor: NSColor {
        NSColor(srgbRed: accentR, green: accentG, blue: accentB, alpha: 1)
    }
}

/// Strictly bounded artwork thumbnail cache upholding TapeAmp's <=120MB active / ~20-35MB background memory budget.
/// - Hardware-downsamples artwork directly via ImageIO (`CGImageSourceCreateThumbnailAtIndex`) in 2 buckets (280px / 600px)
/// - Native-resolution smart border trimmer: preserves 4-sided white-background art (e.g. 李宗盛《生命中的精灵》),
///   trims 2-sided white letterbox bars (e.g. 孙燕姿《是时候》) and 1-6px dark-art scanner fringes (e.g. 张学友《Private Corner》)
/// - Memory NSCache strictly capped at 24 MB; purges 100% of RAM cache when main window closes!
public final class ArtworkCache: @unchecked Sendable {
    public static let shared = ArtworkCache()

    public enum SizeBucket: Int, Sendable {
        case wall = 280       // Album wall, track list & cassette rack thumbnails (~310KB decoded RGBA)
        case player = 600     // Now playing, immersive view & cassette sticker (~1.4MB decoded RGBA)
    }

    private let memCache: NSCache<NSString, NSImage>
    private let paletteLock = NSLock()
    private var paletteCache: [String: DominantPalette] = [:]
    private var missingArtworkKeys: Set<String> = []
    private let diskDir: URL
    private let extractionLimiter = ArtworkExtractionLimiter(maxConcurrent: 4)

    public init(maxMemoryBytes: Int = 24 * 1024 * 1024, diskDirectory: URL? = nil) {
        let cache = NSCache<NSString, NSImage>()
        cache.totalCostLimit = maxMemoryBytes
        cache.countLimit = 120
        self.memCache = cache

        if let dir = diskDirectory {
            self.diskDir = dir
        } else {
            let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.diskDir = base.appendingPathComponent("TapeAmp/Covers", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: self.diskDir, withIntermediateDirectories: true)
    }

    public static func makeKey(for identifier: String) -> String {
        let digest = SHA256.hash(data: Data(identifier.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    /// Drops 100% of decoded NSImages from RAM (called on main window close for ~20-35MB background footprint).
    public func purgeMemory() {
        memCache.removeAllObjects()
        paletteLock.lock()
        paletteCache.removeAll(keepingCapacity: false)
        missingArtworkKeys.removeAll(keepingCapacity: false)
        paletteLock.unlock()
    }

    public func isKnownMissing(key: String) -> Bool {
        paletteLock.lock()
        defer { paletteLock.unlock() }
        return missingArtworkKeys.contains(key)
    }

    private func markMissing(key: String) {
        paletteLock.lock()
        if missingArtworkKeys.count > 2000 { missingArtworkKeys.removeAll(keepingCapacity: true) }
        missingArtworkKeys.insert(key)
        paletteLock.unlock()
    }

    public func hasKnownMissing(key: String) -> Bool {
        isKnownMissing(key: key)
    }

    public func invalidate(key: String) {
        guard !key.isEmpty else { return }
        memCache.removeObject(forKey: memKey(key: key, bucket: .wall))
        memCache.removeObject(forKey: memKey(key: key, bucket: .player))
        try? FileManager.default.removeItem(at: diskURL(key: key, bucket: .wall))
        try? FileManager.default.removeItem(at: diskURL(key: key, bucket: .player))
        try? FileManager.default.removeItem(at: paletteDiskURL(key: key))
        paletteLock.lock()
        missingArtworkKeys.remove(key)
        paletteCache.removeValue(forKey: key)
        paletteLock.unlock()
    }

    public func storeRawArtwork(_ rawData: Data, forKey key: String) {
        guard !rawData.isEmpty else { return }
        // Trim borders at native/high resolution once, extract dominant palette, then save strictly bounded 280px & 600px JPEGs
        if let playerCG = Self.smartProcessedCGImage(from: rawData, maxPixelSize: SizeBucket.player.rawValue) {
            let pal = Self.extractDominantPalette(from: playerCG)
            savePalette(pal, forKey: key)

            if let jpeg600 = Self.encodeJPEG(playerCG, quality: 0.86) {
                try? jpeg600.write(to: diskURL(key: key, bucket: .player), options: .atomic)
            }
            if let wallCG = Self.resizeCGImage(playerCG, maxPixelSize: SizeBucket.wall.rawValue),
               let jpeg280 = Self.encodeJPEG(wallCG, quality: 0.84) {
                try? jpeg280.write(to: diskURL(key: key, bucket: .wall), options: .atomic)
            }
        } else {
            for bucket in [SizeBucket.wall, SizeBucket.player] {
                if let jpeg = Self.downsampleToJPEG(rawData, maxPixelSize: bucket.rawValue, quality: 0.85) {
                    try? jpeg.write(to: diskURL(key: key, bucket: bucket), options: .atomic)
                }
            }
        }
        memCache.removeObject(forKey: memKey(key: key, bucket: .wall))
        memCache.removeObject(forKey: memKey(key: key, bucket: .player))
        paletteLock.lock()
        missingArtworkKeys.remove(key)
        paletteLock.unlock()
    }

    /// Fast lock-free RAM cache lookup so visible cells render instantaneously without flicker or async hops.
    public func cachedImageInMemory(key: String, bucket: SizeBucket = .wall) -> NSImage? {
        guard !key.isEmpty else { return nil }
        return memCache.object(forKey: memKey(key: key, bucket: bucket))
    }

    /// Loads thumbnail asynchronously: RAM -> Negative Cache -> Disk Thumbnail -> Bounded Lazy Local Extraction -> Optional Remote URL.
    public func loadImage(
        key: String,
        localAudioPath: String? = nil,
        remoteCoverURL: URL? = nil,
        bucket: SizeBucket = .wall
    ) async -> NSImage? {
        guard !key.isEmpty, !Task.isCancelled else { return nil }
        let mk = memKey(key: key, bucket: bucket)
        if let hit = memCache.object(forKey: mk) {
            return hit
        }
        if isKnownMissing(key: key) {
            return nil
        }

        // 1. Check Disk Cache OFF main actor (v2 smart border-trimmed thumbnails)
        let dURL = diskURL(key: key, bucket: bucket)
        let maxPx = bucket.rawValue
        let diskHit: NSImage? = await Task.detached(priority: .utility) {
            autoreleasepool {
                guard let data = try? Data(contentsOf: dURL) else { return nil }
                return Self.decodeDownsampledImage(data, maxPixelSize: maxPx)
            }
        }.value
        if let img = diskHit {
            let cost = bucket.rawValue * bucket.rawValue * 4
            memCache.setObject(img, forKey: mk, cost: cost)
            return img
        }
        guard !Task.isCancelled else { return nil }

        // 2. Lazy extraction from local audio file (bounded concurrency = 4 + key dedup so 4,000 rows scroll at 120fps!)
        if let path = localAudioPath, !path.isEmpty {
            await extractionLimiter.acquire()
            defer { Task { await extractionLimiter.release() } }
            guard !Task.isCancelled else { return nil }

            // Re-check RAM, Negative Cache & Disk cache after acquiring slot (sibling cell for the same album may have finished!)
            if let hit = memCache.object(forKey: mk) { return hit }
            if isKnownMissing(key: key) { return nil }
            let diskRecheck: NSImage? = await Task.detached(priority: .utility) {
                autoreleasepool {
                    guard let data = try? Data(contentsOf: dURL) else { return nil }
                    return Self.decodeDownsampledImage(data, maxPixelSize: maxPx)
                }
            }.value
            if let img = diskRecheck {
                memCache.setObject(img, forKey: mk, cost: bucket.rawValue * bucket.rawValue * 4)
                return img
            }
            guard !Task.isCancelled else { return nil }

            let extracted: Data? = await Task.detached(priority: .utility) {
                autoreleasepool {
                    NativeTagReaderWriter.extractArtworkData(localPath: path)
                }
            }.value
            if let raw = extracted {
                let processed: (NSImage?, DominantPalette?) = await Task.detached(priority: .utility) {
                    autoreleasepool {
                        self.storeRawArtwork(raw, forKey: key)
                        if let cachedData = try? Data(contentsOf: dURL),
                           let img = Self.decodeDownsampledImage(cachedData, maxPixelSize: bucket.rawValue) {
                            return (img, self.cachedPalette(forKey: key))
                        }
                        if let cg = Self.smartProcessedCGImage(from: raw, maxPixelSize: bucket.rawValue) {
                            let img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                            return (img, Self.extractDominantPalette(from: cg))
                        }
                        return (nil, nil)
                    }
                }.value
                if let pal = processed.1 {
                    savePalette(pal, forKey: key)
                }
                if let img = processed.0 {
                    let cost = bucket.rawValue * bucket.rawValue * 4
                    memCache.setObject(img, forKey: mk, cost: cost)
                    return img
                }
            } else {
                markMissing(key: key)
                return nil
            }
        }

        // 3. Optional remote artwork URL (Subsonic / Jellyfin / DLNA / Online Fetch)
        if let remoteURL = remoteCoverURL {
            if let (raw, _) = try? await URLSession.shared.data(from: remoteURL), !raw.isEmpty {
                storeRawArtwork(raw, forKey: key)
                if let cachedData = try? Data(contentsOf: dURL),
                   let img = Self.decodeDownsampledImage(cachedData, maxPixelSize: bucket.rawValue) {
                    let cost = bucket.rawValue * bucket.rawValue * 4
                    memCache.setObject(img, forKey: mk, cost: cost)
                    return img
                }
            }
        }

        return nil
    }

    public func loadPalette(key: String, localAudioPath: String? = nil) async -> DominantPalette {
        guard !key.isEmpty else { return .defaultPalette }
        if let hit = cachedPalette(forKey: key) {
            return hit
        }
        // Try disk palette JSON
        let pURL = paletteDiskURL(key: key)
        if let data = try? Data(contentsOf: pURL),
           let decoded = try? JSONDecoder().decode(DominantPalette.self, from: data) {
            setMemPalette(decoded, forKey: key)
            return decoded
        }
        // Trigger thumbnail load (which also extracts & persists palette)
        if let img = await loadImage(key: key, localAudioPath: localAudioPath, bucket: .wall) {
            if let hit = cachedPalette(forKey: key) { return hit }
            if let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                let pal = Self.extractDominantPalette(from: cg)
                savePalette(pal, forKey: key)
                return pal
            }
        }
        return .defaultPalette
    }

    public func cachedPalette(forKey key: String) -> DominantPalette? {
        paletteLock.lock()
        defer { paletteLock.unlock() }
        return paletteCache[key]
    }

    private func setMemPalette(_ pal: DominantPalette, forKey key: String) {
        paletteLock.lock()
        if paletteCache.count > 256 {
            paletteCache.removeAll(keepingCapacity: true)
        }
        paletteCache[key] = pal
        paletteLock.unlock()
    }

    private func savePalette(_ pal: DominantPalette, forKey key: String) {
        setMemPalette(pal, forKey: key)
        if let data = try? JSONEncoder().encode(pal) {
            try? data.write(to: paletteDiskURL(key: key), options: .atomic)
        }
    }

    public func loadArtworkData(key: String, localAudioPath: String? = nil) -> Data? {
        let dURL = diskURL(key: key, bucket: .player)
        if let d = try? Data(contentsOf: dURL) { return d }
        if let path = localAudioPath {
            return NativeTagReaderWriter.extractArtworkData(localPath: path)
        }
        return nil
    }

    /// Smart border-trimmed + ImageIO-downsampled CGImage pipeline (exposed for unit tests & UI).
    public static func smartProcessedCGImage(from data: Data, maxPixelSize: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        // Decode at a bounded inspection resolution (<= 640px) so 1-5px fringes stay sharp without wasting RAM
        let inspectMax = max(maxPixelSize, 520)
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: inspectMax,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: false
        ]
        guard let rawCG = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let trimmed = trimScannerWhiteBorders(from: rawCG)
        if max(trimmed.width, trimmed.height) > maxPixelSize {
            return resizeCGImage(trimmed, maxPixelSize: maxPixelSize) ?? trimmed
        }
        return trimmed
    }

    /// Native-resolution smart scanner/letterbox border trimmer:
    /// 1. 4-sided (or >=3-sided) white-background album art (e.g. 李宗盛《生命中的精灵》) -> preserved 100% untouched!
    /// 2. 2-sided opposite white letterbox bars (e.g. 孙燕姿《是时候》) -> cleanly trimmed!
    /// 3. 1-6px bright scanner edge fringes on dark/mid-tone covers (e.g. 张学友《Private Corner》) -> cleanly shaved!
    public static func trimScannerWhiteBorders(from cgImage: CGImage) -> CGImage {
        let w = cgImage.width
        let h = cgImage.height
        guard w >= 48, h >= 48 else { return cgImage }

        // Render into a flat RGBA8 buffer for O(W*H) deterministic scanning
        let bytesPerRow = w * 4
        var pixels = [UInt8](repeating: 0, count: h * bytesPerRow)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: &pixels,
                  width: w,
                  height: h,
                  bitsPerComponent: 8,
                  bytesPerRow: bytesPerRow,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return cgImage }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))

        @inline(__always)
        func rowStats(_ y: Int) -> (whiteRatio: Double, meanLuma: Double) {
            let base = y * bytesPerRow
            var whiteCount = 0
            var lumaSum = 0.0
            for x in 0..<w {
                let o = base + x * 4
                let r = Double(pixels[o])
                let g = Double(pixels[o + 1])
                let b = Double(pixels[o + 2])
                if r > 232 && g > 232 && b > 232 { whiteCount += 1 }
                lumaSum += 0.299 * r + 0.587 * g + 0.114 * b
            }
            return (Double(whiteCount) / Double(w), lumaSum / Double(w))
        }

        @inline(__always)
        func colStats(_ x: Int) -> (whiteRatio: Double, meanLuma: Double) {
            var whiteCount = 0
            var lumaSum = 0.0
            for y in 0..<h {
                let o = y * bytesPerRow + x * 4
                let r = Double(pixels[o])
                let g = Double(pixels[o + 1])
                let b = Double(pixels[o + 2])
                if r > 232 && g > 232 && b > 232 { whiteCount += 1 }
                lumaSum += 0.299 * r + 0.587 * g + 0.114 * b
            }
            return (Double(whiteCount) / Double(h), lumaSum / Double(h))
        }

        // 1. Check whether the artwork itself is a white-background composition (>= 3 white sides)
        let probe = min(4, min(w, h) / 12)
        func edgeIsWhite(_ ratios: [Double]) -> Bool {
            guard !ratios.isEmpty else { return false }
            return (ratios.reduce(0, +) / Double(ratios.count)) > 0.72
        }

        let topWhite = edgeIsWhite((0..<probe).map { rowStats($0).whiteRatio })
        let botWhite = edgeIsWhite(((h - probe)..<h).map { rowStats($0).whiteRatio })
        let leftWhite = edgeIsWhite((0..<probe).map { colStats($0).whiteRatio })
        let rightWhite = edgeIsWhite(((w - probe)..<w).map { colStats($0).whiteRatio })

        let whiteSideCount = [topWhite, botWhite, leftWhite, rightWhite].filter { $0 }.count
        if whiteSideCount >= 3 {
            // Intentional white-background album art (e.g. 李宗盛《生命中的精灵》) — ZERO crop!
            return cgImage
        }

        var topCrop = 0
        var botCrop = 0
        var leftCrop = 0
        var rightCrop = 0

        let maxLetterboxH = Int(Double(h) * 0.18)
        let maxLetterboxW = Int(Double(w) * 0.18)

        // 2. Opposite-pair white letterbox trimming (e.g. 孙燕姿《是时候》 left+right white bars)
        if leftWhite && rightWhite && !topWhite && !botWhite {
            while leftCrop < maxLetterboxW && colStats(leftCrop).whiteRatio > 0.65 { leftCrop += 1 }
            while rightCrop < maxLetterboxW && colStats(w - 1 - rightCrop).whiteRatio > 0.65 { rightCrop += 1 }
            if leftCrop > 0 { leftCrop = min(maxLetterboxW, leftCrop + 1) }
            if rightCrop > 0 { rightCrop = min(maxLetterboxW, rightCrop + 1) }
        } else if topWhite && botWhite && !leftWhite && !rightWhite {
            while topCrop < maxLetterboxH && rowStats(topCrop).whiteRatio > 0.65 { topCrop += 1 }
            while botCrop < maxLetterboxH && rowStats(h - 1 - botCrop).whiteRatio > 0.65 { botCrop += 1 }
            if topCrop > 0 { topCrop = min(maxLetterboxH, topCrop + 1) }
            if botCrop > 0 { botCrop = min(maxLetterboxH, botCrop + 1) }
        }

        // 3. 1-6px bright scanner edge hairline detection on dark/mid-tone covers (e.g. 张学友《Private Corner》)
        let maxFringe = min(6, min(w, h) / 25)
        let refDepth = min(10, min(w, h) / 10)

        if topCrop == 0 {
            let refLuma = (refDepth..<min(h, refDepth + 4)).map { rowStats($0).meanLuma }.reduce(0, +) / 4.0
            if refLuma < 175 {
                var c = 0
                while c < maxFringe {
                    let s = rowStats(c)
                    if s.meanLuma > refLuma + 30 || s.whiteRatio > 0.45 { c += 1 } else { break }
                }
                if c > 0 { topCrop = min(maxFringe + 1, c + 1) }
            }
        }
        if botCrop == 0 {
            let start = max(0, h - refDepth - 4)
            let end = max(start + 1, h - refDepth)
            let refLuma = (start..<end).map { rowStats($0).meanLuma }.reduce(0, +) / Double(end - start)
            if refLuma < 175 {
                var c = 0
                while c < maxFringe {
                    let s = rowStats(h - 1 - c)
                    if s.meanLuma > refLuma + 30 || s.whiteRatio > 0.45 { c += 1 } else { break }
                }
                if c > 0 { botCrop = min(maxFringe + 1, c + 1) }
            }
        }
        if leftCrop == 0 {
            let refLuma = (refDepth..<min(w, refDepth + 4)).map { colStats($0).meanLuma }.reduce(0, +) / 4.0
            if refLuma < 175 {
                var c = 0
                while c < maxFringe {
                    let s = colStats(c)
                    if s.meanLuma > refLuma + 30 || s.whiteRatio > 0.45 { c += 1 } else { break }
                }
                if c > 0 { leftCrop = min(maxFringe + 1, c + 1) }
            }
        }
        if rightCrop == 0 {
            let start = max(0, w - refDepth - 4)
            let end = max(start + 1, w - refDepth)
            let refLuma = (start..<end).map { colStats($0).meanLuma }.reduce(0, +) / Double(end - start)
            if refLuma < 175 {
                var c = 0
                while c < maxFringe {
                    let s = colStats(w - 1 - c)
                    if s.meanLuma > refLuma + 30 || s.whiteRatio > 0.45 { c += 1 } else { break }
                }
                if c > 0 { rightCrop = min(maxFringe + 1, c + 1) }
            }
        }

        if topCrop == 0 && botCrop == 0 && leftCrop == 0 && rightCrop == 0 {
            return cgImage
        }

        let newW = w - leftCrop - rightCrop
        let newH = h - topCrop - botCrop
        guard newW >= 48, newH >= 48 else { return cgImage }

        // Note: CGContext has origin at bottom-left, CGImage.cropping uses top-left coordinates!
        // Because ctx.draw flips image vertically into our `pixels` where row 0 is TOP of cgImage,
        // wait: in CoreGraphics CGBitmapContext, row 0 in memory is the TOP row of the drawn image!
        let cropRect = CGRect(x: leftCrop, y: topCrop, width: newW, height: newH)
        return cgImage.cropping(to: cropRect) ?? cgImage
    }

    /// Extracts an album-matched palette (translucent shell primary/secondary + vibrant accent) from a 32x32 sample.
    public static func extractDominantPalette(from cgImage: CGImage) -> DominantPalette {
        let size = 32
        let bytesPerRow = size * 4
        var pixels = [UInt8](repeating: 0, count: size * bytesPerRow)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: &pixels,
                  width: size,
                  height: size,
                  bitsPerComponent: 8,
                  bytesPerRow: bytesPerRow,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return .defaultPalette }

        ctx.interpolationQuality = .medium
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: size, height: size))

        // 12 hue buckets weighted by saturation & mid-range brightness
        var bucketWeight = [Double](repeating: 0, count: 12)
        var bucketR = [Double](repeating: 0, count: 12)
        var bucketG = [Double](repeating: 0, count: 12)
        var bucketB = [Double](repeating: 0, count: 12)

        var fallbackR = 0.0, fallbackG = 0.0, fallbackB = 0.0, fallbackN = 0.0

        for i in 0..<(size * size) {
            let o = i * 4
            let r = Double(pixels[o]) / 255.0
            let g = Double(pixels[o + 1]) / 255.0
            let b = Double(pixels[o + 2]) / 255.0
            let maxC = max(r, max(g, b))
            let minC = min(r, min(g, b))
            let delta = maxC - minC
            let sat = maxC > 0.001 ? (delta / maxC) : 0
            let luma = 0.299 * r + 0.587 * g + 0.114 * b

            fallbackR += r; fallbackG += g; fallbackB += b; fallbackN += 1

            guard sat > 0.18, luma > 0.10, luma < 0.90 else { continue }
            var hue: Double = 0
            if delta > 0.0001 {
                if maxC == r { hue = ((g - b) / delta).truncatingRemainder(dividingBy: 6) }
                else if maxC == g { hue = ((b - r) / delta) + 2 }
                else { hue = ((r - g) / delta) + 4 }
                hue *= 60
                if hue < 0 { hue += 360 }
            }
            let idx = min(11, max(0, Int(hue / 30.0)))
            let w = sat * sat * (1.0 - abs(luma - 0.5) * 0.9)
            bucketWeight[idx] += w
            bucketR[idx] += r * w
            bucketG[idx] += g * w
            bucketB[idx] += b * w
        }

        let bestIdx = bucketWeight.indices.max(by: { bucketWeight[$0] < bucketWeight[$1] }) ?? 0
        let baseR: Double
        let baseG: Double
        let baseB: Double
        if bucketWeight[bestIdx] > 0.5 {
            baseR = bucketR[bestIdx] / bucketWeight[bestIdx]
            baseG = bucketG[bestIdx] / bucketWeight[bestIdx]
            baseB = bucketB[bestIdx] / bucketWeight[bestIdx]
        } else if fallbackN > 0 {
            // Monochrome or dark cover: give a luminous smoked ocean-teal / sapphire polycarbonate tint (never muddy gray!)
            let m = (fallbackR + fallbackG + fallbackB) / (3.0 * fallbackN)
            baseR = min(0.42, max(0.18, m * 0.35 + 0.14))
            baseG = min(0.76, max(0.46, m * 0.45 + 0.44))
            baseB = min(0.84, max(0.56, m * 0.45 + 0.52))
        } else {
            return .defaultPalette
        }

        // Convert to vibrant jewel-toned translucent polycarbonate shell + luminous accent
        let primR = min(0.62, max(0.11, baseR * 0.72))
        let primG = min(0.62, max(0.14, baseG * 0.72))
        let primB = min(0.66, max(0.18, baseB * 0.74))

        let secR = primR * 0.48
        let secG = primG * 0.48
        let secB = primB * 0.48

        // Boost accent saturation/brightness so progress bars & aurora pop cleanly
        let maxBase = max(0.01, max(baseR, max(baseG, baseB)))
        let lift = min(1.35, 0.88 / maxBase)
        let accR = min(0.98, max(0.22, baseR * lift))
        let accG = min(0.98, max(0.22, baseG * lift))
        let accB = min(0.98, max(0.26, baseB * lift))

        return DominantPalette(
            primaryR: primR, primaryG: primG, primaryB: primB,
            secondaryR: secR, secondaryG: secG, secondaryB: secB,
            accentR: accR, accentG: accG, accentB: accB
        )
    }

    /// Compresses/resizes arbitrary cover artwork (used by MusicTag batch scraper to keep embedded covers lean).
    public static func downsampleToJPEG(_ data: Data, maxPixelSize: Int = 1000, quality: CGFloat = 0.88) -> Data? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: false
        ]
        guard let cgImg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return encodeJPEG(cgImg, quality: quality)
    }

    private static func resizeCGImage(_ cgImage: CGImage, maxPixelSize: Int) -> CGImage? {
        let w = cgImage.width
        let h = cgImage.height
        let longest = max(w, h)
        guard longest > maxPixelSize, longest > 0 else { return cgImage }
        let scale = Double(maxPixelSize) / Double(longest)
        let nw = max(1, Int((Double(w) * scale).rounded()))
        let nh = max(1, Int((Double(h) * scale).rounded()))
        guard let cs = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil, width: nw, height: nh, bitsPerComponent: 8,
                  bytesPerRow: 0, space: cs,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return cgImage }
        ctx.interpolationQuality = .high
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: nw, height: nh))
        return ctx.makeImage()
    }

    private static func encodeJPEG(_ cgImg: CGImage, quality: CGFloat) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, cgImg, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }

    private static func decodeDownsampledImage(_ data: Data, maxPixelSize: Int) -> NSImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    private func memKey(key: String, bucket: SizeBucket) -> NSString {
        "\(key)_v2_\(bucket.rawValue)" as NSString
    }

    private func diskURL(key: String, bucket: SizeBucket) -> URL {
        diskDir.appendingPathComponent("\(key)_v2_\(bucket.rawValue).jpg")
    }

    private func paletteDiskURL(key: String) -> URL {
        diskDir.appendingPathComponent("\(key)_v2_pal.json")
    }
}

/// Async bounded concurrency limiter keeping lazy cover extraction silky smooth at 60fps across large libraries.
private actor ArtworkExtractionLimiter {
    private let maxConcurrent: Int
    private var running: Int = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(maxConcurrent: Int) {
        self.maxConcurrent = max(1, maxConcurrent)
    }

    func acquire() async {
        if running < maxConcurrent {
            running += 1
            return
        }
        await withCheckedContinuation { cont in
            waiters.append(cont)
        }
    }

    func release() {
        if let next = waiters.first {
            waiters.removeFirst()
            next.resume()
        } else {
            running = max(0, running - 1)
        }
    }
}
