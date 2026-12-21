import SwiftUI
import AppKit
import UniformTypeIdentifiers

// ============================================================================
// TapeAmp Retro Hardware Sandwich Support (Lightweight, Zero-Framework Helpers)
// - Multi-path HD PNG Plate Loader + Live User Hot-Swap + Memory Cache Cleanup
// - Normalized (0.0...1.0) Invisible Tactile Hotspot with Hover Tooltip & 1pt Press
// - Interactive Coordinate Calibration Debug Overlay (⌥⌘D) with Live Cursor,
//   Drag/Nudge Editing, Live PNG Import & Copy-Swift-Layout Export
// ============================================================================

@MainActor
public final class SkinPlateAssetLoader {
    public static let shared = SkinPlateAssetLoader()

    private var cache: [String: NSImage] = [:]

    private init() {}

    /// User hot-swap folder: ~/Library/Application Support/TapeAmp/Skins/
    public var userSkinsDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("TapeAmp/Skins", isDirectory: true)
    }

    /// Loads a static hardware skin plate PNG in strict priority order:
    /// 1) User hot-swap directory (`~/Library/Application Support/TapeAmp/Skins/<name>.png`)
    /// 2) Bundled app resources (`TapeAmp.app/Contents/Resources/Skins/<name>.png`)
    /// 3) Bundled app flat resources (`TapeAmp.app/Contents/Resources/<name>.png`)
    /// 4) Local workspace dev path (`Assets/Skins/<name>.png` relative to cwd or executable)
    public func loadPlate(named baseName: String, forceReload: Bool = false) -> (image: NSImage, sourceURL: URL)? {
        let exts = ["png", "webp", "jpg", "jpeg"]
        if !forceReload, let cached = cache[baseName], let src = resolvePlateURL(named: baseName, extensions: exts) {
            return (cached, src)
        }
        guard let url = resolvePlateURL(named: baseName, extensions: exts),
              let img = NSImage(contentsOf: url) else {
            cache.removeValue(forKey: baseName)
            return nil
        }
        cache[baseName] = img
        return (img, url)
    }

    public func clearCache() {
        cache.removeAll()
    }

    public func invalidate(named baseName: String) {
        cache.removeValue(forKey: baseName)
    }

    /// Presents a native macOS file picker to hot-swap a skin PNG right into the user skins folder.
    @discardableResult
    public func importPlateInteractive(targetBaseName: String) -> URL? {
        let panel = NSOpenPanel()
        panel.title = "选择高清皮肤底图 PNG (\(targetBaseName).png)"
        panel.allowedContentTypes = [.png, .jpeg, .webP]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let srcURL = panel.url else { return nil }

        let dir = userSkinsDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ext = srcURL.pathExtension.isEmpty ? "png" : srcURL.pathExtension.lowercased()
        let destURL = dir.appendingPathComponent("\(targetBaseName).\(ext)")

        // Clear any older extensions for the same base name
        for oldExt in ["png", "webp", "jpg", "jpeg"] {
            let old = dir.appendingPathComponent("\(targetBaseName).\(oldExt)")
            if FileManager.default.fileExists(atPath: old.path) {
                try? FileManager.default.removeItem(at: old)
            }
        }

        do {
            try FileManager.default.copyItem(at: srcURL, to: destURL)
            invalidate(named: targetBaseName)
            return destURL
        } catch {
            return nil
        }
    }

    private func resolvePlateURL(named baseName: String, extensions: [String]) -> URL? {
        let fm = FileManager.default

        // 1. User hot-swap directory
        for ext in extensions {
            let candidate = userSkinsDirectory.appendingPathComponent("\(baseName).\(ext)")
            if fm.fileExists(atPath: candidate.path) { return candidate }
        }

        // 2. Bundle.main Resources/Skins/
        for ext in extensions {
            if let url = Bundle.main.url(forResource: baseName, withExtension: ext, subdirectory: "Skins") {
                return url
            }
        }

        // 3. Bundle.main flat Resources/
        for ext in extensions {
            if let url = Bundle.main.url(forResource: baseName, withExtension: ext) {
                return url
            }
        }

        // 4. Local dev repo relative to current directory or executable ancestors (swift run)
        var roots: [URL] = [URL(fileURLWithPath: fm.currentDirectoryPath)]
        if let execURL = Bundle.main.executableURL {
            var cur = execURL.deletingLastPathComponent()
            for _ in 0..<5 {
                roots.append(cur)
                cur = cur.deletingLastPathComponent()
            }
        }
        for root in roots {
            let skinsDir = root.appendingPathComponent("Assets/Skins", isDirectory: true)
            for ext in extensions {
                let candidate = skinsDir.appendingPathComponent("\(baseName).\(ext)")
                if fm.fileExists(atPath: candidate.path) { return candidate }
            }
        }

        return nil
    }
}

// ============================================================================
// Normalized Geometry Math Helpers (0.0 ... 1.0 -> Rendered Plate Pixels)
// ============================================================================

public extension CGRect {
    /// Converts a normalized rect (`0.0...1.0`) into absolute coordinates inside a plate of `plateSize`.
    func denormalized(in plateSize: CGSize) -> CGRect {
        CGRect(
            x: origin.x * plateSize.width,
            y: origin.y * plateSize.height,
            width: size.width * plateSize.width,
            height: size.height * plateSize.height
        )
    }

    var centerPoint: CGPoint {
        CGPoint(x: midX, y: midY)
    }
}

public extension CGPoint {
    func denormalized(in plateSize: CGSize) -> CGPoint {
        CGPoint(x: x * plateSize.width, y: y * plateSize.height)
    }
}

// ============================================================================
// Invisible Tactile Hardware Hotspot (Zero Printed Labels + Hover Bubble + 1pt Press)
// ============================================================================

public enum HotspotMaskShape: Sendable {
    case capsule
    case circle
    case roundedRect(CGFloat)
}

public struct NormalizedHotspotButton: View {
    public let normalizedRect: CGRect
    public let plateSize: CGSize
    public let tooltip: String
    public let shape: HotspotMaskShape
    public let isEnabled: Bool
    public let action: () -> Void

    @State private var isHovered: Bool = false
    @State private var isPressed: Bool = false

    public init(
        normalizedRect: CGRect,
        plateSize: CGSize,
        tooltip: String,
        shape: HotspotMaskShape = .roundedRect(6),
        isEnabled: Bool = true,
        action: @escaping () -> Void
    ) {
        self.normalizedRect = normalizedRect
        self.plateSize = plateSize
        self.tooltip = tooltip
        self.shape = shape
        self.isEnabled = isEnabled
        self.action = action
    }

    public var body: some View {
        let frame = normalizedRect.denormalized(in: plateSize)

        ZStack {
            // Invisible hit region with subtle hover rim & physical 1pt dark press mask
            hotspotShapeView
                .fill(isPressed ? Color.black.opacity(0.28) : (isHovered ? Color.white.opacity(0.08) : Color.clear))
                .overlay(
                    hotspotShapeView
                        .stroke(isHovered ? Color.white.opacity(0.26) : Color.clear, lineWidth: 1)
                )
                .shadow(color: isPressed ? Color.black.opacity(0.45) : .clear, radius: 1.5, y: 1)
                .offset(y: isPressed ? 1.0 : 0.0)
                .contentShape(hotspotShapeView)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard isEnabled else { return }
                            let inside = CGRect(origin: .zero, size: frame.size).insetBy(dx: -8, dy: -8).contains(value.location)
                            if isPressed != inside {
                                isPressed = inside
                            }
                        }
                        .onEnded { value in
                            let wasPressed = isPressed
                            isPressed = false
                            guard isEnabled, wasPressed else { return }
                            let inside = CGRect(origin: .zero, size: frame.size).insetBy(dx: -8, dy: -8).contains(value.location)
                            if inside {
                                action()
                            }
                        }
                )
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.12)) {
                        isHovered = hovering
                    }
                    if hovering && isEnabled {
                        NSCursor.pointingHand.push()
                    } else {
                        NSCursor.pop()
                    }
                }
        }
        .frame(width: max(8, frame.width), height: max(8, frame.height))
        .overlay(alignment: .top) {
            if isHovered && isEnabled && !tooltip.isEmpty {
                Text(tooltip)
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundColor(.white)
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(
                        Capsule()
                            .fill(Color.black.opacity(0.84))
                            .overlay(Capsule().stroke(Color.white.opacity(0.22), lineWidth: 0.7))
                    )
                    .shadow(color: .black.opacity(0.42), radius: 5, y: 2)
                    .offset(y: -26)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .position(frame.centerPoint)
        .zIndex(isHovered ? 40 : 10)
    }

    private var hotspotShapeView: AnyShape {
        switch shape {
        case .capsule:
            return AnyShape(Capsule())
        case .circle:
            return AnyShape(Circle())
        case .roundedRect(let r):
            return AnyShape(RoundedRectangle(cornerRadius: r, style: .continuous))
        }
    }
}

// ============================================================================
// Interactive Coordinate Calibration Debug Overlay (⌥⌘D)
// ============================================================================

public enum CalibrationTargetKind: Sendable {
    case screen
    case button
    case cartridge
    case indicatorPoint
}

public struct CalibrationRectItem: Identifiable {
    public let id: String
    public let label: String
    public let kind: CalibrationTargetKind
    public let getRect: () -> CGRect
    public let setRect: (CGRect) -> Void

    public init(
        id: String,
        label: String,
        kind: CalibrationTargetKind,
        getRect: @escaping () -> CGRect,
        setRect: @escaping (CGRect) -> Void
    ) {
        self.id = id
        self.label = label
        self.kind = kind
        self.getRect = getRect
        self.setRect = setRect
    }

    public var strokeColor: Color {
        switch kind {
        case .screen: return Color(hex: "#22c55e")
        case .button: return Color(hex: "#ef4444")
        case .cartridge: return Color(hex: "#38bdf8")
        case .indicatorPoint: return Color(hex: "#f59e0b")
        }
    }
}

public struct CalibrationPointItem: Identifiable {
    public let id: String
    public let label: String
    public let getPoint: () -> CGPoint
    public let setPoint: (CGPoint) -> Void

    public init(
        id: String,
        label: String,
        getPoint: @escaping () -> CGPoint,
        setPoint: @escaping (CGPoint) -> Void
    ) {
        self.id = id
        self.label = label
        self.getPoint = getPoint
        self.setPoint = setPoint
    }
}

public struct SkinCalibrationDebugOverlay: View {
    public let plateSize: CGSize
    public let rectItems: [CalibrationRectItem]
    public let pointItems: [CalibrationPointItem]
    @Binding public var selectedID: String?
    @Binding public var cursorNormalized: CGPoint?

    @State private var dragInitialRect: CGRect?
    @State private var dragInitialPoint: CGPoint?
    @State private var resizeInitialRect: CGRect?

    public init(
        plateSize: CGSize,
        rectItems: [CalibrationRectItem],
        pointItems: [CalibrationPointItem],
        selectedID: Binding<String?>,
        cursorNormalized: Binding<CGPoint?>
    ) {
        self.plateSize = plateSize
        self.rectItems = rectItems
        self.pointItems = pointItems
        self._selectedID = selectedID
        self._cursorNormalized = cursorNormalized
    }

    public var body: some View {
        ZStack {
            // Subtle 10% normalized ruler grid
            Canvas { ctx, size in
                for step in 1..<10 {
                    let frac = CGFloat(step) / 10.0
                    let isHalf = (step == 5)
                    let col = isHalf ? Color.cyan.opacity(0.32) : Color.white.opacity(0.11)

                    var vPath = Path()
                    vPath.move(to: CGPoint(x: size.width * frac, y: 0))
                    vPath.addLine(to: CGPoint(x: size.width * frac, y: size.height))
                    ctx.stroke(vPath, with: .color(col), style: StrokeStyle(lineWidth: isHalf ? 0.9 : 0.5, dash: [3, 3]))

                    var hPath = Path()
                    hPath.move(to: CGPoint(x: 0, y: size.height * frac))
                    hPath.addLine(to: CGPoint(x: size.width, y: size.height * frac))
                    ctx.stroke(hPath, with: .color(col), style: StrokeStyle(lineWidth: isHalf ? 0.9 : 0.5, dash: [3, 3]))
                }
            }
            .allowsHitTesting(false)

            // Live mouse tracker layer
            Color.clear
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let loc):
                        let nx = max(0, min(1, loc.x / max(1, plateSize.width)))
                        let ny = max(0, min(1, loc.y / max(1, plateSize.height)))
                        cursorNormalized = CGPoint(x: nx, y: ny)
                    case .ended:
                        cursorNormalized = nil
                    }
                }
                .allowsHitTesting(false)

            // Draggable normalized rects (screen, cartridge, buttons)
            ForEach(rectItems) { item in
                let norm = item.getRect()
                let px = norm.denormalized(in: plateSize)
                let isSelected = selectedID == item.id

                ZStack(alignment: .topLeading) {
                    Rectangle()
                        .fill(item.strokeColor.opacity(isSelected ? 0.24 : 0.12))
                        .overlay(
                            Rectangle()
                                .strokeBorder(
                                    item.strokeColor,
                                    style: StrokeStyle(
                                        lineWidth: isSelected ? 2.0 : 1.2,
                                        dash: item.kind == .cartridge ? [5, 3] : []
                                    )
                                )
                        )

                    // Compact normalized coordinate readout badge
                    Text(String(format: "%@ (%.3f,%.3f %.3f×%.3f)", item.label, norm.origin.x, norm.origin.y, norm.size.width, norm.size.height))
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundColor(.white)
                        .padding(.horizontal, 3.5)
                        .padding(.vertical, 1)
                        .background(item.strokeColor.opacity(0.88))
                        .fixedSize()
                        .offset(y: -14)
                        .allowsHitTesting(false)

                    // Bottom-right resize handle for quick visual alignment
                    if isSelected {
                        Circle()
                            .fill(Color.white)
                            .overlay(Circle().stroke(item.strokeColor, lineWidth: 2))
                            .frame(width: 11, height: 11)
                            .position(x: px.width, y: px.height)
                            .gesture(
                                DragGesture(minimumDistance: 1)
                                    .onChanged { val in
                                        if resizeInitialRect == nil {
                                            resizeInitialRect = item.getRect()
                                        }
                                        guard let start = resizeInitialRect else { return }
                                        let dw = val.translation.width / max(1, plateSize.width)
                                        let dh = val.translation.height / max(1, plateSize.height)
                                        let updated = CGRect(
                                            x: start.origin.x,
                                            y: start.origin.y,
                                            width: max(0.02, start.size.width + dw),
                                            height: max(0.02, start.size.height + dh)
                                        )
                                        item.setRect(updated)
                                    }
                                    .onEnded { _ in
                                        resizeInitialRect = nil
                                    }
                            )
                    }
                }
                .frame(width: max(6, px.width), height: max(6, px.height))
                .position(px.centerPoint)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { val in
                            selectedID = item.id
                            if dragInitialRect == nil {
                                dragInitialRect = item.getRect()
                            }
                            guard let start = dragInitialRect else { return }
                            let dx = val.translation.width / max(1, plateSize.width)
                            let dy = val.translation.height / max(1, plateSize.height)
                            let updated = CGRect(
                                x: start.origin.x + dx,
                                y: start.origin.y + dy,
                                width: start.size.width,
                                height: start.size.height
                            )
                            item.setRect(updated)
                        }
                        .onEnded { _ in
                            dragInitialRect = nil
                        }
                )
            }

            // Draggable point targets (e.g., power LED center / turntable spindle center)
            ForEach(pointItems) { ptItem in
                let norm = ptItem.getPoint()
                let px = norm.denormalized(in: plateSize)
                let isSelected = selectedID == ptItem.id

                ZStack {
                    Path { p in
                        p.move(to: CGPoint(x: 0, y: 10)); p.addLine(to: CGPoint(x: 20, y: 10))
                        p.move(to: CGPoint(x: 10, y: 0)); p.addLine(to: CGPoint(x: 10, y: 20))
                    }
                    .stroke(Color(hex: "#f59e0b"), lineWidth: isSelected ? 2 : 1.3)
                    Circle()
                        .stroke(Color(hex: "#f59e0b"), lineWidth: isSelected ? 2 : 1.2)
                        .frame(width: 12, height: 12)
                    Text(String(format: "%@ (%.3f,%.3f)", ptItem.label, norm.x, norm.y))
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundColor(.black)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Color(hex: "#fbbf24").opacity(0.95))
                        .fixedSize()
                        .offset(y: -17)
                        .allowsHitTesting(false)
                }
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
                .position(px)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { val in
                            selectedID = ptItem.id
                            if dragInitialPoint == nil {
                                dragInitialPoint = ptItem.getPoint()
                            }
                            guard let start = dragInitialPoint else { return }
                            let dx = val.translation.width / max(1, plateSize.width)
                            let dy = val.translation.height / max(1, plateSize.height)
                            ptItem.setPoint(CGPoint(x: start.x + dx, y: start.y + dy))
                        }
                        .onEnded { _ in
                            dragInitialPoint = nil
                        }
                )
            }
        }
        .frame(width: plateSize.width, height: plateSize.height)
    }
}
