import Foundation
import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreText
import ImageIO
import UniformTypeIdentifiers
import Vision

// ============================================================================
// Native macOS EQ QR Code Codec (CoreImage Generator + Vision / CIDetector Scanner)
// Encodes compact `tapeamp-eq://v1/...` payloads into sharp high-contrast QR PNGs
// (pure matrix or labeled share card) and decodes QR images from files/screenshots.
// ============================================================================

public enum EQQRCodeCodec {
    private static func makeLightweightCIContext() -> CIContext {
        // Ephemeral software CIContext with zero intermediate caching prevents Metal/CoreImage from retaining ~130 MB RSS!
        CIContext(options: [.useSoftwareRenderer: true, .cacheIntermediates: false])
    }

    /// Generates a sharp, nearest-neighbor scaled QR `CGImage` with proper white quiet-zone padding.
    public static func generateQRCodeCGImage(
        from payload: String,
        pixelSize: Int = 560,
        quietZoneModules: Int = 4
    ) -> CGImage? {
        guard let data = payload.data(using: .utf8), !data.isEmpty else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = data
        // Use Medium error correction for normal presets; step down to Low only for very large composite payloads
        filter.correctionLevel = data.count > 900 ? "L" : "M"

        guard let outputImage = filter.outputImage else { return nil }
        let extent = outputImage.extent.integral
        guard extent.width > 0, extent.height > 0 else { return nil }
        guard let rawMatrix = makeLightweightCIContext().createCGImage(outputImage, from: extent) else { return nil }

        let modules = Int(extent.width)
        let totalModules = modules + quietZoneModules * 2
        let scale = max(2, pixelSize / max(1, totalModules))
        let canvasSide = totalModules * scale
        let qrDrawSide = modules * scale
        let offset = quietZoneModules * scale

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: canvasSide,
            height: canvasSide,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        // Pure white quiet zone background
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: canvasSide, height: canvasSide))

        // Crisp nearest-neighbor QR modules (zero blur!)
        ctx.interpolationQuality = .none
        ctx.draw(rawMatrix, in: CGRect(x: offset, y: offset, width: qrDrawSide, height: qrDrawSide))
        return ctx.makeImage()
    }

    /// Renders a clean shareable PNG card: white quiet-zone QR code + crisp preset title/summary caption below.
    public static func generateShareCardCGImage(
        payload: String,
        title: String,
        subtitle: String,
        qrPixelSize: Int = 560
    ) -> CGImage? {
        guard let qrCG = generateQRCodeCGImage(from: payload, pixelSize: qrPixelSize, quietZoneModules: 4) else {
            return nil
        }
        let qrW = qrCG.width
        let qrH = qrCG.height
        let padX = 32
        let padTop = 30
        let footerH = 88
        let totalW = qrW + padX * 2
        let totalH = padTop + qrH + footerH

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: totalW,
            height: totalH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return qrCG }

        // Crisp light card surface
        ctx.setFillColor(CGColor(red: 0.99, green: 0.99, blue: 0.995, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: totalW, height: totalH))

        // Draw QR at top (CoreGraphics origin is bottom-left!)
        ctx.interpolationQuality = .none
        ctx.draw(qrCG, in: CGRect(x: padX, y: footerH, width: qrW, height: qrH))

        // Subtle divider line between QR and footer caption
        ctx.setFillColor(CGColor(red: 0.88, green: 0.89, blue: 0.92, alpha: 1))
        ctx.fill(CGRect(x: padX + 12, y: footerH - 4, width: qrW - 24, height: 1))

        // Draw crisp preset title & subtitle using CoreText (zero AppKit dependency)
        drawCenteredText(
            title.isEmpty ? "TapeAmp EQ" : title,
            in: ctx,
            centerX: CGFloat(totalW) / 2.0,
            baselineY: CGFloat(footerH) - 36.0,
            maxWidth: CGFloat(totalW - padX * 2),
            fontSize: 22,
            weight: .semibold,
            color: CGColor(red: 0.08, green: 0.09, blue: 0.12, alpha: 1)
        )
        let cleanSub = subtitle.isEmpty ? "TapeAmp EQ · 导入扫描即可应用" : "TapeAmp EQ · \(subtitle)"
        drawCenteredText(
            cleanSub,
            in: ctx,
            centerX: CGFloat(totalW) / 2.0,
            baselineY: CGFloat(footerH) - 64.0,
            maxWidth: CGFloat(totalW - padX * 2),
            fontSize: 14,
            weight: .regular,
            color: CGColor(red: 0.42, green: 0.45, blue: 0.52, alpha: 1)
        )

        return ctx.makeImage()
    }

    /// Encodes a `CGImage` into lossless PNG `Data`.
    public static func pngData(from cgImage: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data as CFMutableData, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    /// Convenience helper returning PNG bytes for a pure QR code.
    public static func generateQRCodePNGData(from payload: String, pixelSize: Int = 560) -> Data? {
        guard let cg = generateQRCodeCGImage(from: payload, pixelSize: pixelSize) else { return nil }
        return pngData(from: cg)
    }

    /// Decodes all QR code string payloads found in a `CGImage`.
    /// Uses lightweight CoreImage `CIDetector` first (~2 MB RAM, instant on QR cards & screenshots),
    /// and falls back to `Vision` (`VNDetectBarcodesRequest`) only when needed for skewed/noisy photos.
    public static func decodeQRPayloads(from cgImage: CGImage) -> [String] {
        var found: [String] = []
        var seen: Set<String> = []

        // Engine 1: Lightweight CoreImage CIDetector (avoids loading ~135 MB Vision neural weights for standard QR images!)
        let ciImg = CIImage(cgImage: cgImage)
        let detectorCtx = makeLightweightCIContext()
        if let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: detectorCtx, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]) {
            for feat in detector.features(in: ciImg) {
                if let qr = feat as? CIQRCodeFeature,
                   let s = qr.messageString?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !s.isEmpty, !seen.contains(s) {
                    seen.insert(s)
                    found.append(s)
                }
            }
        }

        // Engine 2: Apple Vision fallback for heavily skewed, low-contrast, or cropped camera photos
        if found.isEmpty {
            let req = VNDetectBarcodesRequest()
            req.symbologies = [.qr]
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            if (try? handler.perform([req])) != nil, let obs = req.results {
                for item in obs {
                    if let s = item.payloadStringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !s.isEmpty, !seen.contains(s) {
                        seen.insert(s)
                        found.append(s)
                    }
                }
            }
        }
        return found
    }

    /// Decodes QR code payloads directly from encoded image data (PNG / JPEG / HEIC / TIFF / WebP).
    public static func decodeQRPayloads(from imageData: Data) -> [String] {
        guard let src = CGImageSourceCreateWithData(imageData as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            return []
        }
        return decodeQRPayloads(from: cg)
    }

    /// Scans an image for QR codes and auto-parses the embedded EQ payload (`tapeamp-eq://v1/...`, AutoEQ, Poweramp JSON).
    public static func decodeAndParseEQ(from cgImage: CGImage, fallbackName: String? = nil) -> Result<ParsedEQImport, EQImportError> {
        let payloads = decodeQRPayloads(from: cgImage)
        guard !payloads.isEmpty else { return .failure(.unrecognizedFormat) }
        for payload in payloads {
            if case .success(let parsed) = EQPresetCodec.detectAndParse(payload, fallbackName: fallbackName) {
                return .success(parsed)
            }
        }
        return .failure(.unrecognizedFormat)
    }

    public static func decodeAndParseEQ(from imageData: Data, fallbackName: String? = nil) -> Result<ParsedEQImport, EQImportError> {
        guard let src = CGImageSourceCreateWithData(imageData as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            return .failure(.unrecognizedFormat)
        }
        return decodeAndParseEQ(from: cg, fallbackName: fallbackName)
    }

    // MARK: - CoreText Helper

    private enum FontWeight { case regular, semibold }

    private static func drawCenteredText(
        _ text: String,
        in ctx: CGContext,
        centerX: CGFloat,
        baselineY: CGFloat,
        maxWidth: CGFloat,
        fontSize: CGFloat,
        weight: FontWeight,
        color: CGColor
    ) {
        let fontName: CFString = (weight == .semibold) ? "PingFangSC-Semibold" as CFString : "PingFangSC-Regular" as CFString
        let font = CTFontCreateWithName(fontName, fontSize, nil)
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(rawValue: kCTFontAttributeName as String): font,
            NSAttributedString.Key(rawValue: kCTForegroundColorAttributeName as String): color
        ]
        var display = text
        var attrStr = NSAttributedString(string: display, attributes: attrs)
        var line = CTLineCreateWithAttributedString(attrStr)
        var width = CTLineGetTypographicBounds(line, nil, nil, nil)
        while width > maxWidth && display.count > 6 {
            display = String(display.dropLast(2)) + "…"
            attrStr = NSAttributedString(string: display, attributes: attrs)
            line = CTLineCreateWithAttributedString(attrStr)
            width = CTLineGetTypographicBounds(line, nil, nil, nil)
        }
        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: centerX - CGFloat(width) / 2.0, y: baselineY)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }
}
