import SwiftUI
import AppKit

// ============================================================================
// SkinEngine Primitives: HardwarePlateCanvas & Unified Plate Calibration Kit
// - Upgrades `SkinPlateSupport.swift` with a single reusable sandwich plate canvas
//   supporting BOTH:
//     1) `.overlay` mode (HD plate at bottom -> dynamic LCD/CD on top -> glass + hotspots)
//     2) `.cutoutWindow` mode (recessed dynamic 3D cassette bay behind -> alpha-cutout
//        HD plate in middle -> glass + hotspots on top), enabling Walkman's real cutout window!
// - Consolidates the ⌥⌘D calibration controller, wireframe overlay, nudge toolbar,
//   live PNG hot-swap import, and Swift rect exporter into ONE shared engine primitive.
// ============================================================================

public enum HardwarePlateRenderMode: Sendable, Equatable {
    /// Static HD plate at bottom, dynamic LCD/disc layer on top, glass & hotspots above.
    case overlay
    /// Dynamic recessed mechanical bay behind, alpha-cutout HD shell in the middle, glass & hotspots above.
    case cutoutWindow
}

// MARK: - 1. Shared Plate Calibration Controller (⌥⌘D + Live PNG Hot-Swap)

@MainActor
public final class PlateCalibrationController: ObservableObject {
    public let plateAssetName: String

    @Published public var isActive: Bool = false
    @Published public var selectedID: String?
    @Published public var cursorNormalized: CGPoint?
    @Published public var fineNudgeStep: Bool = true
    @Published public private(set) var plateImage: NSImage?
    @Published public private(set) var plateSourceLabel: String = "占位底图"

    public init(plateAssetName: String, defaultSelectedID: String? = nil) {
        self.plateAssetName = plateAssetName
        self.selectedID = defaultSelectedID
    }

    public var currentNudgeDelta: CGFloat {
        fineNudgeStep ? 0.002 : 0.010
    }

    public func toggle() {
        withAnimation(.easeInOut(duration: 0.18)) {
            isActive.toggle()
        }
    }

    public func reloadPlate(force: Bool = false) {
        if let loaded = SkinPlateAssetLoader.shared.loadPlate(named: plateAssetName, forceReload: force) {
            plateImage = loaded.image
            if loaded.sourceURL.path.contains("Application Support") {
                plateSourceLabel = "热替换 PNG"
            } else {
                plateSourceLabel = "高清 PNG 底图"
            }
        } else {
            plateImage = nil
            plateSourceLabel = "占位底图 · ⌥⌘D 导入"
        }
    }

    @discardableResult
    public func importCustomPlate(store: TapeAmpStore? = nil) -> URL? {
        guard let url = SkinPlateAssetLoader.shared.importPlateInteractive(targetBaseName: plateAssetName) else {
            return nil
        }
        reloadPlate(force: true)
        store?.showTemporaryBanner("已加载自定义底图：\(url.lastPathComponent)")
        return url
    }

    public func copySwiftCode(_ code: String, label: String, store: TapeAmpStore? = nil) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(code, forType: .string)
        store?.showTemporaryBanner("已复制归一化坐标代码（\(label)）")
    }

    public func nudgeSelected(
        dx: CGFloat,
        dy: CGFloat,
        rects: [CalibrationRectItem],
        points: [CalibrationPointItem]
    ) {
        guard let selectedID else { return }
        if let rectItem = rects.first(where: { $0.id == selectedID }) {
            let cur = rectItem.getRect()
            rectItem.setRect(CGRect(x: cur.origin.x + dx, y: cur.origin.y + dy, width: cur.size.width, height: cur.size.height))
            return
        }
        if let ptItem = points.first(where: { $0.id == selectedID }) {
            let cur = ptItem.getPoint()
            ptItem.setPoint(CGPoint(x: cur.x + dx, y: cur.y + dy))
        }
    }

    public func resizeSelected(dw: CGFloat, dh: CGFloat, rects: [CalibrationRectItem]) {
        guard let selectedID,
              let rectItem = rects.first(where: { $0.id == selectedID }) else { return }
        let cur = rectItem.getRect()
        rectItem.setRect(CGRect(
            x: cur.origin.x,
            y: cur.origin.y,
            width: max(0.02, cur.size.width + dw),
            height: max(0.02, cur.size.height + dh)
        ))
    }
}

// MARK: - 2. Shared Calibration Overlay & Floating Inspector Toolbar

/// Renders normalized 10% ruler grid, draggable/resizable rect wireframes, and crosshair points.
public struct SkinCalibrationOverlay: View {
    public let plateSize: CGSize
    @ObservedObject public var controller: PlateCalibrationController
    public let rectItems: [CalibrationRectItem]
    public let pointItems: [CalibrationPointItem]

    public init(
        plateSize: CGSize,
        controller: PlateCalibrationController,
        rectItems: [CalibrationRectItem],
        pointItems: [CalibrationPointItem] = []
    ) {
        self.plateSize = plateSize
        self.controller = controller
        self.rectItems = rectItems
        self.pointItems = pointItems
    }

    public var body: some View {
        SkinCalibrationDebugOverlay(
            plateSize: plateSize,
            rectItems: rectItems,
            pointItems: pointItems,
            selectedID: $controller.selectedID,
            cursorNormalized: $controller.cursorNormalized
        )
    }
}

/// Shared floating calibration toolbar replacing per-skin duplicated 150-line toolbars.
public struct PlateCalibrationToolbar: View {
    @ObservedObject public var controller: PlateCalibrationController
    public var store: TapeAmpStore?
    public var accentColor: Color
    public var rectItems: [CalibrationRectItem]
    public var pointItems: [CalibrationPointItem]
    public var exportLabel: String
    public var onReset: () -> Void
    public var exportSwiftCode: () -> String

    public init(
        controller: PlateCalibrationController,
        store: TapeAmpStore? = nil,
        accentColor: Color = Color(hex: "#22c55e"),
        rectItems: [CalibrationRectItem] = [],
        pointItems: [CalibrationPointItem] = [],
        exportLabel: String = "Layout",
        onReset: @escaping () -> Void,
        exportSwiftCode: @escaping () -> String
    ) {
        self.controller = controller
        self.store = store
        self.accentColor = accentColor
        self.rectItems = rectItems
        self.pointItems = pointItems
        self.exportLabel = exportLabel
        self.onReset = onReset
        self.exportSwiftCode = exportSwiftCode
    }

    public var body: some View {
        let step = controller.currentNudgeDelta

        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Label("坐标校准", systemImage: "viewfinder.circle.fill")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundColor(Color(hex: "#86efac"))
                    .lineLimit(1)

                if let pt = controller.cursorNormalized {
                    Text(String(format: "(%.3f, %.3f)", pt.x, pt.y))
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(Color(hex: "#38bdf8"))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Color.black.opacity(0.45))
                        .cornerRadius(4)
                }

                Spacer(minLength: 2)

                if !rectItems.isEmpty || !pointItems.isEmpty {
                    HStack(spacing: 2) {
                        Button(controller.fineNudgeStep ? "0.002" : "0.010") {
                            controller.fineNudgeStep.toggle()
                        }
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundColor(Color(hex: "#fbbf24"))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1.5)
                        .background(Color.white.opacity(0.08))
                        .cornerRadius(4)
                        .buttonStyle(.plain)
                        .help("切换微调步进（细 0.002 / 粗 0.010）")

                        nudgeButton("arrow.left") { controller.nudgeSelected(dx: -step, dy: 0, rects: rectItems, points: pointItems) }
                        nudgeButton("arrow.up") { controller.nudgeSelected(dx: 0, dy: -step, rects: rectItems, points: pointItems) }
                        nudgeButton("arrow.down") { controller.nudgeSelected(dx: 0, dy: step, rects: rectItems, points: pointItems) }
                        nudgeButton("arrow.right") { controller.nudgeSelected(dx: step, dy: 0, rects: rectItems, points: pointItems) }
                    }
                }

                Button {
                    controller.toggle()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.72))
                }
                .buttonStyle(.plain)
                .help("退出坐标校准模式 (⌥⌘D)")
            }

            HStack(spacing: 5) {
                Button("导入 PNG…") {
                    controller.importCustomPlate(store: store)
                }
                .font(.system(size: 10, weight: .semibold))
                .buttonStyle(.borderedProminent)
                .tint(accentColor)
                .controlSize(.mini)

                Button("重载") {
                    controller.reloadPlate(force: true)
                    store?.showTemporaryBanner("已重新检测底图资源：\(controller.plateSourceLabel)")
                }
                .font(.system(size: 10))
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Button("重置") {
                    onReset()
                }
                .font(.system(size: 10))
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Spacer(minLength: 2)

                Button("复制坐标") {
                    controller.copySwiftCode(exportSwiftCode(), label: exportLabel, store: store)
                }
                .font(.system(size: 10, weight: .semibold))
                .buttonStyle(.borderedProminent)
                .tint(Color(hex: "#16a34a"))
                .controlSize(.mini)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.black.opacity(0.80))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color(hex: "#22c55e").opacity(0.48), lineWidth: 1)
        )
        .cornerRadius(10)
    }

    private func nudgeButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 8.5, weight: .bold))
                .foregroundColor(.white.opacity(0.86))
                .frame(width: 16, height: 16)
                .background(Color.white.opacity(0.10))
                .cornerRadius(3.5)
        }
        .buttonStyle(.plain)
    }
}

/// Reusable context-menu buttons for plate calibration + PNG import (pass into `.deckContextMenu(store:) { ... }`).
public struct PlateCalibrationMenuItems: View {
    @ObservedObject public var controller: PlateCalibrationController
    public var store: TapeAmpStore?

    public init(controller: PlateCalibrationController, store: TapeAmpStore? = nil) {
        self.controller = controller
        self.store = store
    }

    public var body: some View {
        Button(controller.isActive ? "退出坐标校准模式 (⌥⌘D)" : "坐标校准模式 (⌥⌘D)") {
            controller.toggle()
        }
        Button("导入自定义 PNG 底图…") {
            controller.importCustomPlate(store: store)
        }
    }
}

/// ViewModifier wiring `⌥⌘D`, initial plate load, and floating `PlateCalibrationToolbar`.
public struct PlateCalibrationSupportModifier: ViewModifier {
    @ObservedObject public var controller: PlateCalibrationController
    public var store: TapeAmpStore?
    public var accentColor: Color
    public var rectItems: [CalibrationRectItem]
    public var pointItems: [CalibrationPointItem]
    public var exportLabel: String
    public var onReset: () -> Void
    public var exportSwiftCode: () -> String

    public func body(content: Content) -> some View {
        ZStack(alignment: .bottom) {
            content

            if controller.isActive {
                PlateCalibrationToolbar(
                    controller: controller,
                    store: store,
                    accentColor: accentColor,
                    rectItems: rectItems,
                    pointItems: pointItems,
                    exportLabel: exportLabel,
                    onReset: onReset,
                    exportSwiftCode: exportSwiftCode
                )
                .padding(.horizontal, 8)
                .padding(.bottom, 6)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(90)
            }
        }
        .background(
            Button("") {
                controller.toggle()
            }
            .keyboardShortcut("d", modifiers: [.option, .command])
            .opacity(0)
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
        )
        .onAppear {
            DispatchQueue.main.async {
                controller.reloadPlate(force: false)
            }
        }
    }
}

public extension View {
    func plateCalibrationSupport(
        controller: PlateCalibrationController,
        store: TapeAmpStore? = nil,
        accentColor: Color = Color(hex: "#22c55e"),
        rectItems: [CalibrationRectItem] = [],
        pointItems: [CalibrationPointItem] = [],
        exportLabel: String = "Layout",
        onReset: @escaping () -> Void,
        exportSwiftCode: @escaping () -> String
    ) -> some View {
        modifier(
            PlateCalibrationSupportModifier(
                controller: controller,
                store: store,
                accentColor: accentColor,
                rectItems: rectItems,
                pointItems: pointItems,
                exportLabel: exportLabel,
                onReset: onReset,
                exportSwiftCode: exportSwiftCode
            )
        )
    }
}

// MARK: - 3. Unified HardwarePlateCanvas (Overlay & Cutout-Window Sandwich Architecture)

/// Unified normalized-coordinate sandwich hardware canvas.
/// - Computes exact aspect-fitted `plateSize` from the loaded HD PNG (or `fallbackAspectRatio`).
/// - `.overlay`: Static Plate (bottom, 0 Hz) -> Dynamic Layer -> Glass & Hotspots -> Calibration.
/// - `.cutoutWindow`: Dynamic Recessed Bay (behind) -> Alpha-Cutout Plate (middle, 0 Hz) -> Glass & Hotspots -> Calibration.
public struct HardwarePlateCanvas<DynamicLayer: View, OverlayLayer: View, FallbackPlate: View>: View {
    public let plateImage: NSImage?
    public let fallbackAspectRatio: CGFloat
    public let mode: HardwarePlateRenderMode
    public var calibration: PlateCalibrationController?
    public var calibrationRects: [CalibrationRectItem]
    public var calibrationPoints: [CalibrationPointItem]

    @ViewBuilder public let fallbackPlate: (CGSize) -> FallbackPlate
    @ViewBuilder public let dynamicLayer: (CGSize) -> DynamicLayer
    @ViewBuilder public let overlayLayer: (CGSize) -> OverlayLayer

    public init(
        plateImage: NSImage?,
        fallbackAspectRatio: CGFloat,
        mode: HardwarePlateRenderMode = .overlay,
        calibration: PlateCalibrationController? = nil,
        calibrationRects: [CalibrationRectItem] = [],
        calibrationPoints: [CalibrationPointItem] = [],
        @ViewBuilder fallbackPlate: @escaping (CGSize) -> FallbackPlate,
        @ViewBuilder dynamicLayer: @escaping (CGSize) -> DynamicLayer,
        @ViewBuilder overlayLayer: @escaping (CGSize) -> OverlayLayer
    ) {
        self.plateImage = plateImage
        self.fallbackAspectRatio = fallbackAspectRatio
        self.mode = mode
        self.calibration = calibration
        self.calibrationRects = calibrationRects
        self.calibrationPoints = calibrationPoints
        self.fallbackPlate = fallbackPlate
        self.dynamicLayer = dynamicLayer
        self.overlayLayer = overlayLayer
    }

    private var effectiveAspectRatio: CGFloat {
        if let img = plateImage, img.size.height > 1 {
            return img.size.width / img.size.height
        }
        return max(0.2, fallbackAspectRatio)
    }

    private func fittedPlateSize(in container: CGSize) -> CGSize {
        let w = max(1, container.width)
        let h = max(1, container.height)
        let aspect = effectiveAspectRatio
        if w / h > aspect {
            let fittedH = h
            return CGSize(width: fittedH * aspect, height: fittedH)
        } else {
            let fittedW = w
            return CGSize(width: fittedW, height: fittedW / aspect)
        }
    }

    @ViewBuilder
    private func plateSurface(size: CGSize) -> some View {
        // CRITICAL: Never put `.allowsHitTesting(false)` on the chassis plate inside a transparent
        // `BorderlessKeyableWindow`! Without a hit-testable surface, clicks on non-button areas of
        // the solid aluminum/plastic shell pass through to the desktop wallpaper and trigger macOS's
        // "Click wallpaper to reveal desktop" (sweeping TapeAmp off-screen like an unintended minimize).
        // Transparent outer corners around rounded silhouettes remain naturally click-through via
        // WindowServer alpha compositing.
        if let img = plateImage {
            Image(nsImage: img)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size.width, height: size.height)
                .contentShape(Rectangle())
        } else {
            fallbackPlate(size)
                .frame(width: size.width, height: size.height)
                .contentShape(Rectangle())
        }
    }

    public var body: some View {
        GeometryReader { geo in
            let plateSize = fittedPlateSize(in: geo.size)

            ZStack {
                switch mode {
                case .overlay:
                    plateSurface(size: plateSize)
                        .zIndex(1)

                    dynamicLayer(plateSize)
                        .frame(width: plateSize.width, height: plateSize.height)
                        .zIndex(2)

                    overlayLayer(plateSize)
                        .frame(width: plateSize.width, height: plateSize.height)
                        .zIndex(3)

                case .cutoutWindow:
                    dynamicLayer(plateSize)
                        .frame(width: plateSize.width, height: plateSize.height)
                        .zIndex(1)

                    plateSurface(size: plateSize)
                        .zIndex(2)

                    overlayLayer(plateSize)
                        .frame(width: plateSize.width, height: plateSize.height)
                        .zIndex(3)
                }

                if let calibration {
                    ObservedCalibrationLayer(
                        plateSize: plateSize,
                        controller: calibration,
                        rectItems: calibrationRects,
                        pointItems: calibrationPoints
                    )
                    .zIndex(50)
                }
            }
            .frame(width: plateSize.width, height: plateSize.height)
            .position(x: geo.size.width * 0.5, y: geo.size.height * 0.5)
        }
    }
}

private struct ObservedCalibrationLayer: View {
    let plateSize: CGSize
    @ObservedObject var controller: PlateCalibrationController
    let rectItems: [CalibrationRectItem]
    let pointItems: [CalibrationPointItem]

    var body: some View {
        if controller.isActive {
            SkinCalibrationOverlay(
                plateSize: plateSize,
                controller: controller,
                rectItems: rectItems,
                pointItems: pointItems
            )
        }
    }
}
