import SwiftUI
import AppKit
import QuartzCore
import TapeAmpAudio
import TapeAmpLibrary

// ============================================================================
// 1. AppKit CATransformLayer True 3D Walkman Cassette Bay (NSViewRepresentable)
//    - Real 6-face 28pt jewel-toned translucent polycarbonate 3D cassette prism (leaf opacity!)
//    - Clearly visible mechanical bay: Permalloy stereo head, copper coils, amber-ringed pinch rollers & tape ribbon
//    - 45°-chamfered album sticker with luminous flowing aurora & glow-bloomed harmonic silk waves
//    - Straight-rail 6-phase hinged-door swap animation + 240ms reel FF/REW zip
//    - Energy Hard Rules #1 & #2: CADisplayLink 0 Hz auto-pause + static offscreen rasterization
// ============================================================================

public struct WalkmanBay3DRepresentable: NSViewRepresentable {
    public let artwork: NSImage?
    public let palette: DominantPalette
    public let trackTitle: String
    public let subtitle: String
    public let specLine: String
    public let progress: Double
    public let isPlaying: Bool
    public let isDoorOpen: Bool
    public let isDayColorway: Bool
    public let shouldAnimate: Bool
    public let isWindowVisible: Bool
    public let meterSnapshot: AudioMeterSnapshot
    public let swapTrigger: UUID
    public let reelZipToken: Int
    public let reelZipDirection: Int

    public init(
        artwork: NSImage?,
        palette: DominantPalette,
        trackTitle: String,
        subtitle: String,
        specLine: String,
        progress: Double,
        isPlaying: Bool,
        isDoorOpen: Bool,
        isDayColorway: Bool,
        shouldAnimate: Bool,
        isWindowVisible: Bool = true,
        meterSnapshot: AudioMeterSnapshot,
        swapTrigger: UUID,
        reelZipToken: Int,
        reelZipDirection: Int
    ) {
        self.artwork = artwork
        self.palette = palette
        self.trackTitle = trackTitle
        self.subtitle = subtitle
        self.specLine = specLine
        self.progress = progress
        self.isPlaying = isPlaying
        self.isDoorOpen = isDoorOpen
        self.isDayColorway = isDayColorway
        self.shouldAnimate = shouldAnimate
        self.isWindowVisible = isWindowVisible
        self.meterSnapshot = meterSnapshot
        self.swapTrigger = swapTrigger
        self.reelZipToken = reelZipToken
        self.reelZipDirection = reelZipDirection
    }

    public func makeNSView(context: Context) -> WalkmanBay3DNSView {
        let view = WalkmanBay3DNSView()
        context.coordinator.lastSwapTrigger = swapTrigger
        context.coordinator.lastZipToken = reelZipToken
        view.applyState(
            artwork: artwork,
            palette: palette,
            trackTitle: trackTitle,
            subtitle: subtitle,
            specLine: specLine,
            progress: progress,
            isPlaying: isPlaying,
            isDoorOpen: isDoorOpen,
            isDayColorway: isDayColorway,
            shouldAnimate: shouldAnimate,
            isWindowVisible: isWindowVisible,
            meter: meterSnapshot
        )
        return view
    }

    public func updateNSView(_ nsView: WalkmanBay3DNSView, context: Context) {
        if context.coordinator.lastSwapTrigger != swapTrigger {
            context.coordinator.lastSwapTrigger = swapTrigger
            if isWindowVisible {
                nsView.triggerStraightRailSwap(
                    newArtwork: artwork,
                    newPalette: palette,
                    newTitle: trackTitle,
                    newSubtitle: subtitle,
                    newSpec: specLine
                )
            }
        }

        nsView.applyState(
            artwork: artwork,
            palette: palette,
            trackTitle: trackTitle,
            subtitle: subtitle,
            specLine: specLine,
            progress: progress,
            isPlaying: isPlaying,
            isDoorOpen: isDoorOpen,
            isDayColorway: isDayColorway,
            shouldAnimate: shouldAnimate,
            isWindowVisible: isWindowVisible,
            meter: meterSnapshot
        )

        if context.coordinator.lastZipToken != reelZipToken {
            context.coordinator.lastZipToken = reelZipToken
            if isWindowVisible {
                nsView.triggerReelZip(direction: reelZipDirection)
            }
        }
    }

    public func makeCoordinator() -> Coordinator { Coordinator() }

    public final class Coordinator {
        var lastSwapTrigger: UUID = UUID()
        var lastZipToken: Int = 0
    }
}

/// CoreAnimation 3D Scene View using CATransformLayer (true Z-depth, zero flattening under fade!).
public final class WalkmanBay3DNSView: NSView {
    public override var isFlipped: Bool { true }

    // Layers
    private let bezelFrameLayer = CALayer()
    private let interiorBayLayer = CALayer()
    private let headCarriageLayer = CALayer()
    private let leftPinchRoller = CAShapeLayer()
    private let rightPinchRoller = CAShapeLayer()
    private let doorTransformLayer = CATransformLayer()
    private let doorGlassLayer = CALayer()
    private let doorCheekLeft = CALayer()
    private let doorCheekRight = CALayer()

    // True 6-face 28pt-thick 3D Cassette Prism
    private let cassettePrismLayer = CATransformLayer()
    private let faceFront = CALayer()
    private let faceBack = CALayer()
    private let faceTop = CALayer()
    private let faceBottom = CALayer()
    private let faceLeft = CALayer()
    private let faceRight = CALayer()
    private var prismFaces: [CALayer] { [faceFront, faceBack, faceTop, faceBottom, faceLeft, faceRight] }

    // Front Cassette Face Sublayers
    private let shellGradient = CAGradientLayer()
    private let shellSpecGlare = CAGradientLayer()
    private let stickerLayer = CALayer()
    private let stickerMaskLayer = CAShapeLayer()
    private let auroraLayer = CAGradientLayer()
    private let silkWaveFill = CAShapeLayer()
    private let silkWaveBack = CAShapeLayer()
    private let silkWaveFront = CAShapeLayer()
    private let stickerCoverLayer = CALayer()
    private let titleTextLayer = CATextLayer()
    private let subtitleTextLayer = CATextLayer()
    private let specTextLayer = CATextLayer()
    private let sideBadgeLayer = CATextLayer()
    private let tapeWindowLayer = CALayer()
    private let tapeRibbonLayer = CAShapeLayer()
    private let leftTapeRoll = CAShapeLayer()
    private let rightTapeRoll = CAShapeLayer()
    private let leftSpoolHub = CAShapeLayer()
    private let rightSpoolHub = CAShapeLayer()
    private let progressTextLayer = CATextLayer()

    // Animation & Energy State
    private var displayLink: CADisplayLink?
    private var isPlayingState: Bool = false
    private var shouldAnimateState: Bool = false
    private var isWindowVisibleState: Bool = true
    private var hasAppliedInitialState: Bool = false
    private var targetDoorOpen: Bool = false
    private var doorAngleProgress: Double = 0.0   // 0 closed ... 1 open (40 deg)
    private var headEngageProgress: Double = 0.0  // 0 retracted ... 1 engaged
    private var reelAngleRad: Double = 0.0
    private var wavePhase: Double = 0.0
    private var currentProgress: Double = 0.35
    private var lastSpoolProgress: Double = -1.0
    private var lastAppliedProgressPct: Int = -1
    private var bassEnergy: Double = 0.0
    private var kickImpulse: Double = 0.0
    private var highEnergy: Double = 0.0
    private var currentPalette: DominantPalette = .defaultPalette
    private weak var lastAppliedArtwork: NSImage?
    private var hasAppliedArtwork: Bool = false
    private var lastAppliedArtworkWasNil: Bool = true
    private var lastAppliedTitle: String?
    private var lastAppliedSubtitle: String?
    private var lastAppliedSpec: String?

    // Straight-rail swap state machine (6 smooth phases, zero forced tilt!)
    private var swapStartTime: CFTimeInterval?
    private var swapAppliedPayload: Bool = false
    private var pendingArtwork: NSImage?
    private var pendingPalette: DominantPalette?
    private var pendingTitle: String?
    private var pendingSubtitle: String?
    private var pendingSpec: String?

    // 240ms Prev/Next reel FF/REW zip
    private var zipEndTime: CFTimeInterval = 0
    private var zipDirection: Double = 1.0

    private let cassetteThickness: CGFloat = 28.0
    private var lastLayoutSize: CGSize = .zero

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        setupScene()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        setupScene()
    }

    deinit {
        displayLink?.invalidate()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        displayLink?.invalidate()
        displayLink = nil
        if window != nil {
            let link = self.displayLink(target: self, selector: #selector(onDisplayLinkTick(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            link.add(to: .main, forMode: .common)
            displayLink = link
            updateDisplayLinkPauseState()
        }
    }

    public override func layout() {
        super.layout()
        guard bounds.size != lastLayoutSize, bounds.width > 40, bounds.height > 40 else { return }
        lastLayoutSize = bounds.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layoutScene(in: bounds)
        CATransaction.commit()
    }

    // MARK: - Scene Construction (Offscreen Static Rasterization + True 3D Prism)

    private func setupScene() {
        guard let root = self.layer else { return }
        root.masksToBounds = false
        let scale = NSScreen.main?.backingScaleFactor ?? 2.0

        var persp = CATransform3DIdentity
        persp.m34 = -1.0 / 820.0
        root.sublayerTransform = persp

        // 0. Glossy Black Recessed Bay Outer Bezel (Matches PRD's iconic dark cassette door surround)
        bezelFrameLayer.cornerRadius = 14
        bezelFrameLayer.backgroundColor = NSColor(srgbRed: 0.03, green: 0.04, blue: 0.055, alpha: 1).cgColor
        bezelFrameLayer.borderWidth = 2.0
        bezelFrameLayer.borderColor = NSColor(white: 0.0, alpha: 0.96).cgColor
        bezelFrameLayer.shadowColor = NSColor.black.cgColor
        bezelFrameLayer.shadowOpacity = 0.55
        bezelFrameLayer.shadowRadius = 6
        bezelFrameLayer.shadowOffset = CGSize(width: 0, height: -2)
        bezelFrameLayer.shouldRasterize = true
        bezelFrameLayer.rasterizationScale = scale
        root.addSublayer(bezelFrameLayer)

        // 1. Interior Mechanical Bay (Static brushed gunmetal + brass flywheel + spindles, rasterized offscreen!)
        interiorBayLayer.cornerRadius = 10
        interiorBayLayer.masksToBounds = true
        interiorBayLayer.backgroundColor = NSColor(srgbRed: 0.055, green: 0.068, blue: 0.088, alpha: 1).cgColor
        interiorBayLayer.borderWidth = 1.2
        interiorBayLayer.borderColor = NSColor(white: 0.25, alpha: 0.45).cgColor
        interiorBayLayer.shouldRasterize = true
        interiorBayLayer.rasterizationScale = scale
        root.addSublayer(interiorBayLayer)

        // 2. Articulated Permalloy Stereo Magnetic Head + Copper Coils + Pinch Rollers
        //    Visible cleanly beneath the cassette's lower opening!
        headCarriageLayer.masksToBounds = false
        headCarriageLayer.zPosition = 2
        root.addSublayer(headCarriageLayer)

        // 3. Hinged 3D Door Transform Layer (anchor at bottom hinge)
        doorTransformLayer.anchorPoint = CGPoint(x: 0.5, y: 1.0)
        doorTransformLayer.masksToBounds = false
        doorTransformLayer.zPosition = 12
        root.addSublayer(doorTransformLayer)

        // Metal 3D door cheeks
        for cheek in [doorCheekLeft, doorCheekRight] {
            cheek.backgroundColor = NSColor(white: 0.78, alpha: 0.88).cgColor
            cheek.borderWidth = 0.8
            cheek.borderColor = NSColor(white: 0.28, alpha: 0.85).cgColor
            doorTransformLayer.addSublayer(cheek)
        }

        // 4. True 6-Face 28pt Jewel-Toned Translucent Polycarbonate Cassette Prism
        cassettePrismLayer.masksToBounds = false
        doorTransformLayer.addSublayer(cassettePrismLayer)

        for face in prismFaces {
            face.isDoubleSided = true
            face.masksToBounds = true
            cassettePrismLayer.addSublayer(face)
        }
        faceFront.cornerRadius = 10
        faceBack.cornerRadius = 10
        faceFront.borderWidth = 1.2
        faceBack.borderWidth = 1.0

        // Shell polycarbonate translucent gradient + subtle molded specular glare on front face
        shellGradient.startPoint = CGPoint(x: 0.05, y: 0.0)
        shellGradient.endPoint = CGPoint(x: 0.95, y: 1.0)
        faceFront.addSublayer(shellGradient)

        shellSpecGlare.colors = [
            NSColor(white: 1.0, alpha: 0.16).cgColor,
            NSColor(white: 1.0, alpha: 0.02).cgColor,
            NSColor(white: 0.0, alpha: 0.14).cgColor
        ]
        shellSpecGlare.locations = [0.0, 0.35, 1.0]
        shellSpecGlare.startPoint = CGPoint(x: 0, y: 0)
        shellSpecGlare.endPoint = CGPoint(x: 0.6, y: 1)
        faceFront.addSublayer(shellSpecGlare)

        // 45°-chamfered album sticker with real cover + luminous beat-reactive aurora & glow-bloomed silk wave
        stickerLayer.masksToBounds = true
        stickerLayer.mask = stickerMaskLayer
        faceFront.addSublayer(stickerLayer)

        auroraLayer.startPoint = CGPoint(x: 0.0, y: 0.0)
        auroraLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        auroraLayer.opacity = 0.88
        stickerLayer.addSublayer(auroraLayer)

        // Translucent ribbon glow fill under primary wave
        silkWaveFill.strokeColor = nil
        silkWaveFill.opacity = 0.24
        stickerLayer.addSublayer(silkWaveFill)

        // Glow-bloomed dual-layer harmonic silk waves!
        silkWaveBack.fillColor = nil
        silkWaveBack.lineWidth = 2.0
        silkWaveBack.lineCap = .round
        silkWaveBack.shadowOffset = .zero
        silkWaveBack.shadowRadius = 4.5
        silkWaveBack.shadowOpacity = 0.85
        stickerLayer.addSublayer(silkWaveBack)

        silkWaveFront.fillColor = nil
        silkWaveFront.lineWidth = 2.4
        silkWaveFront.lineCap = .round
        silkWaveFront.shadowOffset = .zero
        silkWaveFront.shadowRadius = 6.0
        silkWaveFront.shadowOpacity = 0.92
        stickerLayer.addSublayer(silkWaveFront)

        stickerCoverLayer.contentsGravity = .resizeAspectFill
        stickerCoverLayer.masksToBounds = true
        stickerCoverLayer.cornerRadius = 6
        stickerCoverLayer.borderWidth = 1.2
        stickerCoverLayer.borderColor = NSColor(white: 1.0, alpha: 0.48).cgColor
        stickerLayer.addSublayer(stickerCoverLayer)

        for tl in [titleTextLayer, subtitleTextLayer, specTextLayer, sideBadgeLayer, progressTextLayer] {
            tl.contentsScale = scale
            tl.truncationMode = .end
        }
        titleTextLayer.font = NSFont.systemFont(ofSize: 14, weight: .bold)
        titleTextLayer.fontSize = 14
        titleTextLayer.foregroundColor = NSColor.white.cgColor
        titleTextLayer.shadowColor = NSColor.black.cgColor
        titleTextLayer.shadowOpacity = 0.55
        titleTextLayer.shadowRadius = 2
        titleTextLayer.shadowOffset = CGSize(width: 0, height: -1)
        stickerLayer.addSublayer(titleTextLayer)

        subtitleTextLayer.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        subtitleTextLayer.fontSize = 11
        subtitleTextLayer.foregroundColor = NSColor(white: 1.0, alpha: 0.88).cgColor
        stickerLayer.addSublayer(subtitleTextLayer)

        specTextLayer.font = NSFont.monospacedSystemFont(ofSize: 9.2, weight: .semibold)
        specTextLayer.fontSize = 9.2
        specTextLayer.foregroundColor = NSColor(white: 1.0, alpha: 0.78).cgColor
        stickerLayer.addSublayer(specTextLayer)

        sideBadgeLayer.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .heavy)
        sideBadgeLayer.fontSize = 11
        sideBadgeLayer.alignmentMode = .center
        sideBadgeLayer.foregroundColor = NSColor.white.cgColor
        sideBadgeLayer.backgroundColor = NSColor(white: 0.04, alpha: 0.52).cgColor
        sideBadgeLayer.cornerRadius = 4
        sideBadgeLayer.borderWidth = 0.6
        sideBadgeLayer.borderColor = NSColor(white: 1.0, alpha: 0.25).cgColor
        sideBadgeLayer.string = "A"
        stickerLayer.addSublayer(sideBadgeLayer)

        // Central smoked acrylic tape viewing window
        tapeWindowLayer.backgroundColor = NSColor(srgbRed: 0.035, green: 0.045, blue: 0.06, alpha: 0.86).cgColor
        tapeWindowLayer.cornerRadius = 18
        tapeWindowLayer.borderWidth = 1.2
        tapeWindowLayer.borderColor = NSColor(white: 1.0, alpha: 0.22).cgColor
        tapeWindowLayer.masksToBounds = true
        faceFront.addSublayer(tapeWindowLayer)

        // Continuous brown ferric-oxide magnetic tape ribbon running between the two spools!
        tapeRibbonLayer.fillColor = nil
        tapeRibbonLayer.strokeColor = NSColor(srgbRed: 0.45, green: 0.27, blue: 0.14, alpha: 0.92).cgColor
        tapeRibbonLayer.lineWidth = 2.6
        tapeWindowLayer.addSublayer(tapeRibbonLayer)

        // Constant-area ferric-oxide brown magnetic tape rolls
        for roll in [leftTapeRoll, rightTapeRoll] {
            roll.fillColor = NSColor(srgbRed: 0.21, green: 0.12, blue: 0.07, alpha: 0.98).cgColor
            roll.strokeColor = NSColor(srgbRed: 0.46, green: 0.29, blue: 0.17, alpha: 0.92).cgColor
            roll.lineWidth = 1.6
            tapeWindowLayer.addSublayer(roll)
        }

        // Spinning 6-tooth drive hubs
        for hub in [leftSpoolHub, rightSpoolHub] {
            hub.fillColor = NSColor(white: 0.95, alpha: 0.98).cgColor
            hub.strokeColor = NSColor(white: 0.22, alpha: 0.92).cgColor
            hub.lineWidth = 1.0
            tapeWindowLayer.addSublayer(hub)
        }

        progressTextLayer.font = NSFont.monospacedSystemFont(ofSize: 9.5, weight: .bold)
        progressTextLayer.fontSize = 9.5
        progressTextLayer.alignmentMode = .center
        tapeWindowLayer.addSublayer(progressTextLayer)

        // Front acrylic door glass sheen (static, rasterized offscreen!)
        doorGlassLayer.cornerRadius = 11
        doorGlassLayer.borderWidth = 1.6
        doorGlassLayer.borderColor = NSColor(white: 0.92, alpha: 0.35).cgColor
        doorGlassLayer.backgroundColor = NSColor(white: 1.0, alpha: 0.025).cgColor
        doorGlassLayer.shouldRasterize = true
        doorGlassLayer.rasterizationScale = scale
        let glassGlare = CAGradientLayer()
        glassGlare.name = "glare"
        glassGlare.colors = [
            NSColor(white: 1.0, alpha: 0.22).cgColor,
            NSColor(white: 1.0, alpha: 0.01).cgColor,
            NSColor(white: 1.0, alpha: 0.07).cgColor
        ]
        glassGlare.locations = [0.0, 0.42, 1.0]
        glassGlare.startPoint = CGPoint(x: 0, y: 0)
        glassGlare.endPoint = CGPoint(x: 0.85, y: 1)
        doorGlassLayer.addSublayer(glassGlare)
        doorTransformLayer.addSublayer(doorGlassLayer)

        applyPaletteColors(currentPalette)
    }

    private func layoutScene(in rect: CGRect) {
        let scale = NSScreen.main?.backingScaleFactor ?? 2.0
        bezelFrameLayer.frame = rect
        let bayRect = rect.insetBy(dx: 7, dy: 7)
        interiorBayLayer.frame = bayRect
        rebuildStaticInteriorWell(in: bayRect.size, scale: scale)

        // Head carriage sits visibly along the lower 44pt of the bay window!
        let carriageH: CGFloat = 46
        headCarriageLayer.frame = CGRect(
            x: bayRect.minX + 18,
            y: bayRect.maxY - carriageH - 3,
            width: bayRect.width - 36,
            height: carriageH
        )
        rebuildHeadCarriage(in: headCarriageLayer.bounds, scale: scale)

        // Hinged door layer (anchorPoint = (0.5, 1.0))
        doorTransformLayer.bounds = CGRect(origin: .zero, size: bayRect.size)
        doorTransformLayer.position = CGPoint(x: bayRect.midX, y: bayRect.maxY)

        // Door glass at front plane z = +16
        doorGlassLayer.frame = CGRect(origin: .zero, size: bayRect.size)
        doorGlassLayer.transform = CATransform3DMakeTranslation(0, 0, 16)
        doorGlassLayer.sublayers?.first?.frame = doorGlassLayer.bounds

        // Left & right 3D metal cheeks of the door
        let cheekDepth: CGFloat = 24
        doorCheekLeft.bounds = CGRect(x: 0, y: 0, width: cheekDepth, height: bayRect.height - 16)
        doorCheekLeft.position = CGPoint(x: 1, y: bayRect.height * 0.5)
        doorCheekLeft.transform = CATransform3DRotate(CATransform3DMakeTranslation(0, 0, 4), -.pi / 2, 0, 1, 0)

        doorCheekRight.bounds = CGRect(x: 0, y: 0, width: cheekDepth, height: bayRect.height - 16)
        doorCheekRight.position = CGPoint(x: bayRect.width - 1, y: bayRect.height * 0.5)
        doorCheekRight.transform = CATransform3DRotate(CATransform3DMakeTranslation(0, 0, 4), .pi / 2, 0, 1, 0)

        // 6-Face 28pt Cassette Prism positioned slightly higher so the glowing Permalloy head & pinch rollers peek out below!
        let cw = bayRect.width - 24
        let ch = bayRect.height - 46
        let halfD = cassetteThickness / 2.0

        cassettePrismLayer.bounds = CGRect(x: 0, y: 0, width: cw, height: ch)
        cassettePrismLayer.position = CGPoint(x: bayRect.width * 0.5, y: 12 + ch * 0.5)

        faceFront.bounds = CGRect(x: 0, y: 0, width: cw, height: ch)
        faceFront.position = CGPoint(x: cw / 2, y: ch / 2)
        faceFront.transform = CATransform3DMakeTranslation(0, 0, halfD)

        faceBack.bounds = CGRect(x: 0, y: 0, width: cw, height: ch)
        faceBack.position = CGPoint(x: cw / 2, y: ch / 2)
        faceBack.transform = CATransform3DRotate(CATransform3DMakeTranslation(0, 0, -halfD), .pi, 0, 1, 0)

        faceTop.bounds = CGRect(x: 0, y: 0, width: cw - 6, height: cassetteThickness)
        faceTop.position = CGPoint(x: cw / 2, y: 0)
        faceTop.transform = CATransform3DRotate(CATransform3DIdentity, .pi / 2, 1, 0, 0)

        faceBottom.bounds = CGRect(x: 0, y: 0, width: cw - 6, height: cassetteThickness)
        faceBottom.position = CGPoint(x: cw / 2, y: ch)
        faceBottom.transform = CATransform3DRotate(CATransform3DIdentity, -.pi / 2, 1, 0, 0)

        faceLeft.bounds = CGRect(x: 0, y: 0, width: cassetteThickness, height: ch - 6)
        faceLeft.position = CGPoint(x: 0, y: ch / 2)
        faceLeft.transform = CATransform3DRotate(CATransform3DIdentity, -.pi / 2, 0, 1, 0)

        faceRight.bounds = CGRect(x: 0, y: 0, width: cassetteThickness, height: ch - 6)
        faceRight.position = CGPoint(x: cw, y: ch / 2)
        faceRight.transform = CATransform3DRotate(CATransform3DIdentity, .pi / 2, 0, 1, 0)

        // Layout Front Cassette Face details
        shellGradient.frame = faceFront.bounds
        shellSpecGlare.frame = faceFront.bounds
        rebuildCassetteStaticDecor(in: faceFront.bounds, scale: scale)

        // 45°-chamfered top-corner album sticker!
        let padX: CGFloat = 14
        let stickerH = ch * 0.40
        stickerLayer.frame = CGRect(x: padX, y: 11, width: cw - padX * 2, height: stickerH)
        stickerMaskLayer.frame = stickerLayer.bounds
        stickerMaskLayer.path = Self.makeChamferedStickerPath(in: stickerLayer.bounds, chamfer: 10)
        auroraLayer.frame = stickerLayer.bounds
        silkWaveFill.frame = stickerLayer.bounds
        silkWaveBack.frame = stickerLayer.bounds
        silkWaveFront.frame = stickerLayer.bounds

        let coverSz = max(40, stickerH - 16)
        stickerCoverLayer.frame = CGRect(x: 10, y: (stickerH - coverSz) / 2, width: coverSz, height: coverSz)

        let textX = stickerCoverLayer.frame.maxX + 11
        let textW = max(60, stickerLayer.bounds.width - textX - 34)
        titleTextLayer.frame = CGRect(x: textX, y: 9, width: textW, height: 19)
        subtitleTextLayer.frame = CGRect(x: textX, y: 29, width: textW, height: 15)
        specTextLayer.frame = CGRect(x: textX, y: stickerH - 19, width: textW, height: 13)
        sideBadgeLayer.frame = CGRect(x: stickerLayer.bounds.width - 28, y: 9, width: 20, height: 19)

        // Central smoked acrylic tape window
        let winY = stickerLayer.frame.maxY + 8
        let winH = ch * 0.37
        tapeWindowLayer.frame = CGRect(x: 22, y: winY, width: cw - 44, height: winH)
        rebuildGaugeRuler(in: tapeWindowLayer.bounds, scale: scale)

        let spoolCy = tapeWindowLayer.bounds.height * 0.52
        let leftCx = tapeWindowLayer.bounds.width * 0.25
        let rightCx = tapeWindowLayer.bounds.width * 0.75

        leftTapeRoll.position = CGPoint(x: leftCx, y: spoolCy)
        rightTapeRoll.position = CGPoint(x: rightCx, y: spoolCy)

        leftSpoolHub.bounds = CGRect(x: -15, y: -15, width: 30, height: 30)
        leftSpoolHub.position = CGPoint(x: leftCx, y: spoolCy)
        leftSpoolHub.path = Self.makeSixToothHubPath(radius: 14)

        rightSpoolHub.bounds = CGRect(x: -15, y: -15, width: 30, height: 30)
        rightSpoolHub.position = CGPoint(x: rightCx, y: spoolCy)
        rightSpoolHub.path = Self.makeSixToothHubPath(radius: 14)

        progressTextLayer.frame = CGRect(x: tapeWindowLayer.bounds.width * 0.38, y: tapeWindowLayer.bounds.height - 16, width: tapeWindowLayer.bounds.width * 0.24, height: 13)

        updateSpoolTapeRadii()
        updateTransformsAndWaves()
    }

    private static func makeChamferedStickerPath(in rect: CGRect, chamfer: CGFloat) -> CGPath {
        let p = CGMutablePath()
        let c = min(chamfer, min(rect.width, rect.height) * 0.25)
        p.move(to: CGPoint(x: c, y: 0))
        p.addLine(to: CGPoint(x: rect.width - c, y: 0))
        p.addLine(to: CGPoint(x: rect.width, y: c))
        p.addLine(to: CGPoint(x: rect.width, y: rect.height - 4))
        p.addQuadCurve(to: CGPoint(x: rect.width - 4, y: rect.height), control: CGPoint(x: rect.width, y: rect.height))
        p.addLine(to: CGPoint(x: 4, y: rect.height))
        p.addQuadCurve(to: CGPoint(x: 0, y: rect.height - 4), control: CGPoint(x: 0, y: rect.height))
        p.addLine(to: CGPoint(x: 0, y: c))
        p.closeSubpath()
        return p
    }

    private func rebuildStaticInteriorWell(in size: CGSize, scale: CGFloat) {
        interiorBayLayer.sublayers?.removeAll()

        let bgGrad = CAGradientLayer()
        bgGrad.frame = CGRect(origin: .zero, size: size)
        bgGrad.colors = [
            NSColor(srgbRed: 0.055, green: 0.065, blue: 0.085, alpha: 1).cgColor,
            NSColor(srgbRed: 0.11, green: 0.13, blue: 0.16, alpha: 1).cgColor,
            NSColor(srgbRed: 0.04, green: 0.048, blue: 0.062, alpha: 1).cgColor
        ]
        interiorBayLayer.addSublayer(bgGrad)

        // Subtle machined vertical rails inside bay
        for xPos in [14.0, size.width - 18.0] {
            let rail = CALayer()
            rail.frame = CGRect(x: xPos, y: 12, width: 4, height: size.height - 24)
            rail.backgroundColor = NSColor(white: 0.55, alpha: 0.25).cgColor
            rail.cornerRadius = 2
            interiorBayLayer.addSublayer(rail)
        }

        // Brass flywheel behind right spindle
        let flywheel = CAShapeLayer()
        let fwR: CGFloat = 38
        flywheel.path = CGPath(ellipseIn: CGRect(x: size.width * 0.72 - fwR, y: size.height * 0.52 - fwR, width: fwR * 2, height: fwR * 2), transform: nil)
        flywheel.fillColor = NSColor(srgbRed: 0.52, green: 0.40, blue: 0.18, alpha: 0.28).cgColor
        flywheel.strokeColor = NSColor(srgbRed: 0.80, green: 0.65, blue: 0.32, alpha: 0.45).cgColor
        flywheel.lineWidth = 2
        interiorBayLayer.addSublayer(flywheel)

        // Twin stainless steel drive spindles
        for fracX in [0.28, 0.72] as [CGFloat] {
            let cx = size.width * fracX
            let cy = size.height * 0.52
            let ring = CAShapeLayer()
            ring.path = CGPath(ellipseIn: CGRect(x: cx - 18, y: cy - 18, width: 36, height: 36), transform: nil)
            ring.fillColor = NSColor(white: 0.14, alpha: 0.95).cgColor
            ring.strokeColor = NSColor(white: 0.62, alpha: 0.55).cgColor
            ring.lineWidth = 1.6
            interiorBayLayer.addSublayer(ring)

            let shaft = CAShapeLayer()
            shaft.path = CGPath(ellipseIn: CGRect(x: cx - 6, y: cy - 6, width: 12, height: 12), transform: nil)
            shaft.fillColor = NSColor(white: 0.82, alpha: 0.95).cgColor
            interiorBayLayer.addSublayer(shaft)
        }

        // Crisp AMORPHOUS HEAD dark pill badge (matches PRD bottom right of bay!)
        let badgeBg = CALayer()
        badgeBg.frame = CGRect(x: size.width - 114, y: size.height - 20, width: 104, height: 15)
        badgeBg.backgroundColor = NSColor(white: 0.02, alpha: 0.78).cgColor
        badgeBg.cornerRadius = 3
        badgeBg.borderWidth = 0.6
        badgeBg.borderColor = NSColor(white: 1.0, alpha: 0.16).cgColor
        interiorBayLayer.addSublayer(badgeBg)

        let label = CATextLayer()
        label.contentsScale = scale
        label.string = "AMORPHOUS HEAD"
        label.font = NSFont.monospacedSystemFont(ofSize: 8.2, weight: .bold)
        label.fontSize = 8.2
        label.alignmentMode = .center
        label.foregroundColor = NSColor(white: 0.85, alpha: 0.82).cgColor
        label.frame = CGRect(x: 0, y: 2, width: 104, height: 12)
        badgeBg.addSublayer(label)
    }

    private func rebuildHeadCarriage(in bounds: CGRect, scale: CGFloat) {
        headCarriageLayer.sublayers?.removeAll()

        // Base brushed steel carriage bar
        let bar = CAGradientLayer()
        bar.frame = CGRect(x: 4, y: 20, width: bounds.width - 8, height: 22)
        bar.colors = [
            NSColor(white: 0.34, alpha: 0.96).cgColor,
            NSColor(white: 0.18, alpha: 0.98).cgColor
        ]
        bar.cornerRadius = 5
        bar.borderWidth = 1
        bar.borderColor = NSColor(white: 0.65, alpha: 0.55).cgColor
        headCarriageLayer.addSublayer(bar)

        // Center Permalloy Stereo Magnetic Head with glowing copper induction coils!
        let headW: CGFloat = 54
        let headX = (bounds.width - headW) / 2
        let headBlock = CAGradientLayer()
        headBlock.frame = CGRect(x: headX, y: 3, width: headW, height: 26)
        headBlock.colors = [
            NSColor(white: 0.92, alpha: 0.98).cgColor,
            NSColor(white: 0.68, alpha: 0.98).cgColor,
            NSColor(white: 0.42, alpha: 0.98).cgColor
        ]
        headBlock.cornerRadius = 5
        headBlock.borderWidth = 1.2
        headBlock.borderColor = NSColor(white: 0.28, alpha: 0.95).cgColor
        headCarriageLayer.addSublayer(headBlock)

        // Twin bright copper induction coil windings
        for coilX in [headX + 6, headX + headW - 15] {
            let coil = CAGradientLayer()
            coil.frame = CGRect(x: coilX, y: 12, width: 9, height: 13)
            coil.colors = [
                NSColor(srgbRed: 0.96, green: 0.62, blue: 0.24, alpha: 0.98).cgColor,
                NSColor(srgbRed: 0.72, green: 0.34, blue: 0.10, alpha: 0.98).cgColor
            ]
            coil.cornerRadius = 1.8
            headCarriageLayer.addSublayer(coil)
        }

        // Precision center magnetic gap
        let gap = CALayer()
        gap.frame = CGRect(x: bounds.width / 2 - 1.2, y: 3, width: 2.4, height: 13)
        gap.backgroundColor = NSColor(white: 0.08, alpha: 1).cgColor
        headCarriageLayer.addSublayer(gap)

        // Erase head (left of main head)
        let eraseHead = CALayer()
        eraseHead.frame = CGRect(x: headX - 34, y: 9, width: 18, height: 16)
        eraseHead.backgroundColor = NSColor(srgbRed: 0.16, green: 0.18, blue: 0.22, alpha: 0.98).cgColor
        eraseHead.cornerRadius = 3
        eraseHead.borderWidth = 1.1
        eraseHead.borderColor = NSColor(white: 0.72, alpha: 0.78).cgColor
        headCarriageLayer.addSublayer(eraseHead)

        // Twin Rotating Rubber Pinch Rollers with Gold/Amber Inner Rings & Chrome Capstan shafts!
        let rollerR: CGFloat = 12
        for (idx, roller) in [leftPinchRoller, rightPinchRoller].enumerated() {
            let cx = idx == 0 ? bounds.width * 0.19 : bounds.width * 0.81
            roller.bounds = CGRect(x: -rollerR, y: -rollerR, width: rollerR * 2, height: rollerR * 2)
            roller.position = CGPoint(x: cx, y: 16)
            let p = CGMutablePath()
            p.addEllipse(in: CGRect(x: -rollerR, y: -rollerR, width: rollerR * 2, height: rollerR * 2))
            p.move(to: CGPoint(x: -rollerR + 3, y: 0))
            p.addLine(to: CGPoint(x: rollerR - 3, y: 0))
            roller.path = p
            roller.fillColor = NSColor(white: 0.12, alpha: 0.98).cgColor
            roller.strokeColor = NSColor(srgbRed: 0.92, green: 0.68, blue: 0.20, alpha: 0.92).cgColor
            roller.lineWidth = 2.0
            headCarriageLayer.addSublayer(roller)

            let capstan = CAShapeLayer()
            capstan.path = CGPath(ellipseIn: CGRect(x: cx - 4, y: 12, width: 8, height: 8), transform: nil)
            capstan.fillColor = NSColor(white: 0.88, alpha: 0.98).cgColor
            capstan.strokeColor = NSColor(white: 0.3, alpha: 0.9).cgColor
            capstan.lineWidth = 0.8
            headCarriageLayer.addSublayer(capstan)
        }
    }

    private func rebuildCassetteStaticDecor(in bounds: CGRect, scale: CGFloat) {
        faceFront.sublayers?.removeAll(where: { $0.name == "staticDecor" })

        // Molded horizontal grip grooves on left & right shell edges
        let grip = CAShapeLayer()
        grip.name = "staticDecor"
        let gp = CGMutablePath()
        for row in 0..<5 {
            let y = bounds.height * 0.50 + CGFloat(row) * 5.0
            gp.move(to: CGPoint(x: 4, y: y)); gp.addLine(to: CGPoint(x: 14, y: y))
            gp.move(to: CGPoint(x: bounds.width - 14, y: y)); gp.addLine(to: CGPoint(x: bounds.width - 4, y: y))
        }
        grip.path = gp
        grip.strokeColor = NSColor(white: 1.0, alpha: 0.22).cgColor
        grip.lineWidth = 1.0
        faceFront.addSublayer(grip)

        // Bottom trapezoidal bridge with recessed tape-head opening
        let bridge = CAShapeLayer()
        bridge.name = "staticDecor"
        let bw = bounds.width * 0.66
        let bh: CGFloat = 24
        let bx = (bounds.width - bw) / 2
        let by = bounds.height - bh - 1
        let path = CGMutablePath()
        path.move(to: CGPoint(x: bx + 11, y: by))
        path.addLine(to: CGPoint(x: bx + bw - 11, y: by))
        path.addLine(to: CGPoint(x: bx + bw, y: by + bh))
        path.addLine(to: CGPoint(x: bx, y: by + bh))
        path.closeSubpath()
        bridge.path = path
        bridge.fillColor = NSColor(white: 0.03, alpha: 0.45).cgColor
        bridge.strokeColor = NSColor(white: 1.0, alpha: 0.24).cgColor
        bridge.lineWidth = 1.0
        faceFront.addSublayer(bridge)

        // 5 machined silver screws (4 corners + 5th center bottom screw)
        let screwPts: [CGPoint] = [
            CGPoint(x: 9, y: 9),
            CGPoint(x: bounds.width - 9, y: 9),
            CGPoint(x: 9, y: bounds.height - 9),
            CGPoint(x: bounds.width - 9, y: bounds.height - 9),
            CGPoint(x: bounds.width / 2, y: by + 9)
        ]
        for pt in screwPts {
            let s = CAShapeLayer()
            s.name = "staticDecor"
            s.path = CGPath(ellipseIn: CGRect(x: pt.x - 3.6, y: pt.y - 3.6, width: 7.2, height: 7.2), transform: nil)
            s.fillColor = NSColor(white: 0.80, alpha: 0.92).cgColor
            s.strokeColor = NSColor(white: 0.14, alpha: 0.95).cgColor
            s.lineWidth = 0.9
            faceFront.addSublayer(s)
        }

        // Bottom capstan guide holes
        for gx in [bx + 24, bx + bw - 24] {
            let hole = CAShapeLayer()
            hole.name = "staticDecor"
            hole.path = CGPath(ellipseIn: CGRect(x: gx - 4.2, y: by + 12, width: 8.4, height: 8.4), transform: nil)
            hole.fillColor = NSColor(white: 0.02, alpha: 0.92).cgColor
            hole.strokeColor = NSColor(white: 1.0, alpha: 0.25).cgColor
            hole.lineWidth = 0.8
            faceFront.addSublayer(hole)
        }
    }

    private func rebuildGaugeRuler(in bounds: CGRect, scale: CGFloat) {
        tapeWindowLayer.sublayers?.removeAll(where: { $0.name == "gaugeRuler" })
        let ruler = CAShapeLayer()
        ruler.name = "gaugeRuler"
        let p = CGMutablePath()
        let x0 = bounds.width * 0.35
        let x1 = bounds.width * 0.65
        let yTop: CGFloat = 8
        for i in 0...6 {
            let x = x0 + (x1 - x0) * CGFloat(i) / 6.0
            let h: CGFloat = (i % 3 == 0) ? 7.5 : 4.0
            p.move(to: CGPoint(x: x, y: yTop))
            p.addLine(to: CGPoint(x: x, y: yTop + h))
        }
        ruler.path = p
        ruler.strokeColor = NSColor(white: 1.0, alpha: 0.5).cgColor
        ruler.lineWidth = 1.0
        tapeWindowLayer.addSublayer(ruler)

        for (lbl, frac) in [("100", 0.35), ("50", 0.50), ("0", 0.65)] as [(String, CGFloat)] {
            let tl = CATextLayer()
            tl.name = "gaugeRuler"
            tl.contentsScale = scale
            tl.string = lbl
            tl.font = NSFont.monospacedSystemFont(ofSize: 7.5, weight: .semibold)
            tl.fontSize = 7.5
            tl.alignmentMode = .center
            tl.foregroundColor = NSColor(white: 1.0, alpha: 0.55).cgColor
            tl.frame = CGRect(x: bounds.width * frac - 12, y: yTop + 8.5, width: 24, height: 10)
            tapeWindowLayer.addSublayer(tl)
        }
    }

    private static func makeSixToothHubPath(radius: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.addEllipse(in: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2))
        let innerR = radius * 0.50
        p.addEllipse(in: CGRect(x: -innerR, y: -innerR, width: innerR * 2, height: innerR * 2))
        for i in 0..<6 {
            let a = Double(i) * (.pi / 3.0)
            let x0 = CGFloat(cos(a)) * (innerR * 0.68)
            let y0 = CGFloat(sin(a)) * (innerR * 0.68)
            let x1 = CGFloat(cos(a)) * (radius * 0.90)
            let y1 = CGFloat(sin(a)) * (radius * 0.90)
            p.move(to: CGPoint(x: x0, y: y0))
            p.addLine(to: CGPoint(x: x1, y: y1))
        }
        return p
    }

    // MARK: - Public State Sync & Trigger APIs

    public func applyState(
        artwork: NSImage?,
        palette: DominantPalette,
        trackTitle: String,
        subtitle: String,
        specLine: String,
        progress: Double,
        isPlaying: Bool,
        isDoorOpen: Bool,
        isDayColorway: Bool,
        shouldAnimate: Bool,
        isWindowVisible: Bool = true,
        meter: AudioMeterSnapshot
    ) {
        self.isPlayingState = isPlaying
        self.targetDoorOpen = isDoorOpen
        self.shouldAnimateState = shouldAnimate
        self.isWindowVisibleState = isWindowVisible
        let clampedProgress = max(0, min(1, progress))
        self.currentProgress = clampedProgress
        self.bassEnergy = shouldAnimate ? Double(meter.bassEnergy) : 0.0
        self.kickImpulse = shouldAnimate ? Double(meter.kickImpulse) : 0.0
        self.highEnergy = shouldAnimate ? Double(meter.highEnergy) : 0.0

        var needsImmediateTransformCommit = false
        if !hasAppliedInitialState {
            hasAppliedInitialState = true
            doorAngleProgress = isDoorOpen ? 1.0 : 0.0
            headEngageProgress = (isPlaying && !isDoorOpen) ? 1.0 : 0.0
            needsImmediateTransformCommit = true
        }

        if !isWindowVisible {
            // Hard 0 Hz when hidden/minimized/occluded: settle any pending swap or door motion silently.
            if swapStartTime != nil {
                swapStartTime = nil
                swapAppliedPayload = true
            }
            zipEndTime = 0
            doorAngleProgress = isDoorOpen ? 1.0 : 0.0
            headEngageProgress = (isPlaying && !isDoorOpen) ? 1.0 : 0.0
            applyVisualPayload(artwork: artwork, palette: palette, title: trackTitle, subtitle: subtitle, spec: specLine)
            needsImmediateTransformCommit = true
        } else if swapStartTime != nil && !swapAppliedPayload {
            pendingArtwork = artwork
            pendingPalette = palette
            pendingTitle = trackTitle
            pendingSubtitle = subtitle
            pendingSpec = specLine
        } else {
            applyVisualPayload(artwork: artwork, palette: palette, title: trackTitle, subtitle: subtitle, spec: specLine)
        }

        let pct = Int((clampedProgress * 100).rounded())
        let spoolChanged = lastSpoolProgress < 0 || abs(clampedProgress - lastSpoolProgress) > 0.0005
        let pctChanged = pct != lastAppliedProgressPct
        if spoolChanged || pctChanged || needsImmediateTransformCommit {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if spoolChanged {
                lastSpoolProgress = clampedProgress
                updateSpoolTapeRadii()
            }
            if pctChanged {
                lastAppliedProgressPct = pct
                progressTextLayer.string = "\(pct)%"
            }
            if needsImmediateTransformCommit {
                updateTransformsAndWaves()
            }
            CATransaction.commit()
        }

        updateDisplayLinkPauseState()
    }

    public func triggerStraightRailSwap(
        newArtwork: NSImage?,
        newPalette: DominantPalette,
        newTitle: String,
        newSubtitle: String,
        newSpec: String
    ) {
        pendingArtwork = newArtwork
        pendingPalette = newPalette
        pendingTitle = newTitle
        pendingSubtitle = newSubtitle
        pendingSpec = newSpec
        swapAppliedPayload = false
        swapStartTime = CACurrentMediaTime()
        updateDisplayLinkPauseState()
    }

    public func triggerReelZip(direction: Int) {
        zipDirection = direction >= 0 ? 1.0 : -1.0
        zipEndTime = CACurrentMediaTime() + 0.24
        updateDisplayLinkPauseState()
    }

    private func applyVisualPayload(artwork: NSImage?, palette: DominantPalette, title: String, subtitle: String, spec: String) {
        let resolvedTitle = title.isEmpty ? "TapeAmp 无损音频" : title
        let paletteChanged = palette != currentPalette
        let artworkChanged = !hasAppliedArtwork || (artwork == nil) != lastAppliedArtworkWasNil || (artwork !== lastAppliedArtwork)
        let titleChanged = resolvedTitle != lastAppliedTitle
        let subtitleChanged = subtitle != lastAppliedSubtitle
        let specChanged = spec != lastAppliedSpec

        guard paletteChanged || artworkChanged || titleChanged || subtitleChanged || specChanged else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if paletteChanged {
            currentPalette = palette
            applyPaletteColors(palette)
        }
        if artworkChanged {
            hasAppliedArtwork = true
            lastAppliedArtwork = artwork
            lastAppliedArtworkWasNil = (artwork == nil)
            stickerCoverLayer.contents = artwork?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        if titleChanged {
            lastAppliedTitle = resolvedTitle
            titleTextLayer.string = resolvedTitle
        }
        if subtitleChanged {
            lastAppliedSubtitle = subtitle
            subtitleTextLayer.string = subtitle
        }
        if specChanged {
            lastAppliedSpec = spec
            specTextLayer.string = spec
        }
        CATransaction.commit()
    }

    private func applyPaletteColors(_ pal: DominantPalette) {
        let p = pal.primaryNSColor
        let s = pal.secondaryNSColor
        let a = pal.accentNSColor

        // Vibrant jewel-toned translucent polycarbonate cassette shell!
        shellGradient.colors = [
            p.blended(withFraction: 0.22, of: a)?.withAlphaComponent(0.80).cgColor ?? p.withAlphaComponent(0.80).cgColor,
            p.withAlphaComponent(0.76).cgColor,
            s.withAlphaComponent(0.84).cgColor
        ]
        faceFront.borderColor = a.blended(withFraction: 0.45, of: .white)?.withAlphaComponent(0.55).cgColor ?? a.cgColor
        faceBack.backgroundColor = s.withAlphaComponent(0.84).cgColor
        faceBack.borderColor = a.withAlphaComponent(0.38).cgColor

        let edgeColor = p.blended(withFraction: 0.35, of: a)?.withAlphaComponent(0.88).cgColor ?? p.cgColor
        for side in [faceTop, faceBottom, faceLeft, faceRight] {
            side.backgroundColor = edgeColor
            side.borderWidth = 0.8
            side.borderColor = NSColor(white: 1.0, alpha: 0.34).cgColor
        }

        stickerLayer.backgroundColor = s.blended(withFraction: 0.32, of: .black)?.withAlphaComponent(0.92).cgColor
        let glowMid = a.blended(withFraction: 0.35, of: .white) ?? a
        auroraLayer.colors = [
            p.withAlphaComponent(0.95).cgColor,
            a.withAlphaComponent(0.72).cgColor,
            glowMid.withAlphaComponent(0.45).cgColor,
            s.withAlphaComponent(0.95).cgColor
        ]
        silkWaveFill.fillColor = a.cgColor
        silkWaveBack.strokeColor = a.withAlphaComponent(0.72).cgColor
        silkWaveBack.shadowColor = a.cgColor
        silkWaveFront.strokeColor = NSColor.white.withAlphaComponent(0.88).cgColor
        silkWaveFront.shadowColor = glowMid.cgColor
        progressTextLayer.foregroundColor = glowMid.cgColor
    }

    private func updateSpoolTapeRadii() {
        let minR: CGFloat = 16.5
        let maxR: CGFloat = 31.5
        let areaSpan = maxR * maxR - minR * minR
        let leftR = sqrt(minR * minR + areaSpan * CGFloat(1.0 - currentProgress))
        let rightR = sqrt(minR * minR + areaSpan * CGFloat(currentProgress))

        leftTapeRoll.path = CGPath(ellipseIn: CGRect(x: -leftR, y: -leftR, width: leftR * 2, height: leftR * 2), transform: nil)
        rightTapeRoll.path = CGPath(ellipseIn: CGRect(x: -rightR, y: -rightR, width: rightR * 2, height: rightR * 2), transform: nil)

        // Update continuous ferric-oxide tape ribbon tangent from left spool -> bottom guide -> right spool!
        let wb = tapeWindowLayer.bounds
        guard wb.width > 40 else { return }
        let lPos = leftTapeRoll.position
        let rPos = rightTapeRoll.position
        let ribbon = CGMutablePath()
        ribbon.move(to: CGPoint(x: lPos.x, y: lPos.y + leftR - 1))
        ribbon.addLine(to: CGPoint(x: wb.width * 0.34, y: wb.height - 2))
        ribbon.addLine(to: CGPoint(x: wb.width * 0.66, y: wb.height - 2))
        ribbon.addLine(to: CGPoint(x: rPos.x, y: rPos.y + rightR - 1))
        tapeRibbonLayer.path = ribbon
    }

    // MARK: - 60fps CADisplayLink Tick + Energy Hard Rule #1 (0 Hz Auto-Stop!)

    private func updateDisplayLinkPauseState() {
        guard isWindowVisibleState else {
            displayLink?.isPaused = true
            return
        }
        let now = CACurrentMediaTime()
        let doorMoving = abs(doorAngleProgress - (targetDoorOpen ? 1.0 : 0.0)) > 0.004
        let headTarget = (isPlayingState && !targetDoorOpen && swapStartTime == nil) ? 1.0 : 0.0
        let headMoving = abs(headEngageProgress - headTarget) > 0.004
        let swapping = swapStartTime != nil
        let zipping = now < zipEndTime

        let allowContinuous = shouldAnimateState && isPlayingState
        let allowTransient = doorMoving || headMoving || swapping || zipping
        displayLink?.isPaused = !(allowContinuous || allowTransient)
    }

    @objc private func onDisplayLinkTick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        let dt = min(0.05, max(0.008, link.targetTimestamp - link.timestamp))

        var slideY: CGFloat = 0
        var leafOpacity: Float = 1.0

        if let t0 = swapStartTime {
            let elapsed = now - t0
            if elapsed < 0.18 {
                let p = easeInOutSine(elapsed / 0.18)
                headEngageProgress = 1.0 - p
                doorAngleProgress = 0.0
            } else if elapsed < 0.50 {
                let p = easeInOutCubic((elapsed - 0.18) / 0.32)
                headEngageProgress = 0.0
                doorAngleProgress = p
            } else if elapsed < 0.92 {
                let p = easeInOutSine((elapsed - 0.50) / 0.42)
                headEngageProgress = 0.0
                doorAngleProgress = 1.0
                slideY = -CGFloat(p) * 142.0
                leafOpacity = Float(max(0.0, 1.0 - easeInOutSine(min(1.0, p * 1.15))))
            } else if elapsed < 1.34 {
                if !swapAppliedPayload {
                    swapAppliedPayload = true
                    applyVisualPayload(
                        artwork: pendingArtwork,
                        palette: pendingPalette ?? currentPalette,
                        title: pendingTitle ?? (titleTextLayer.string as? String ?? ""),
                        subtitle: pendingSubtitle ?? (subtitleTextLayer.string as? String ?? ""),
                        spec: pendingSpec ?? (specTextLayer.string as? String ?? "")
                    )
                }
                let p = easeInOutSine((elapsed - 0.92) / 0.42)
                headEngageProgress = 0.0
                doorAngleProgress = 1.0
                slideY = -CGFloat(1.0 - p) * 142.0
                leafOpacity = Float(min(1.0, easeInOutSine(min(1.0, p * 1.15))))
            } else if elapsed < 1.70 {
                let p = easeInOutCubic((elapsed - 1.34) / 0.36)
                headEngageProgress = 0.0
                doorAngleProgress = 1.0 - p
                slideY = 0
                leafOpacity = 1.0
            } else if elapsed < 1.88 {
                let p = easeInOutSine((elapsed - 1.70) / 0.18)
                doorAngleProgress = 0.0
                headEngageProgress = isPlayingState ? p : 0.0
                slideY = 0
                leafOpacity = 1.0
            } else {
                swapStartTime = nil
                doorAngleProgress = targetDoorOpen ? 1.0 : 0.0
                headEngageProgress = (isPlayingState && !targetDoorOpen) ? 1.0 : 0.0
                slideY = 0
                leafOpacity = 1.0
            }
        } else {
            let doorTarget = targetDoorOpen ? 1.0 : 0.0
            doorAngleProgress += (doorTarget - doorAngleProgress) * min(1.0, dt * 11.0)
            if abs(doorTarget - doorAngleProgress) <= 0.004 {
                doorAngleProgress = doorTarget
            }
            let headTarget = (isPlayingState && !targetDoorOpen) ? 1.0 : 0.0
            headEngageProgress += (headTarget - headEngageProgress) * min(1.0, dt * 14.0)
            if abs(headTarget - headEngageProgress) <= 0.004 {
                headEngageProgress = headTarget
            }
        }

        if now < zipEndTime {
            reelAngleRad += dt * 16.5 * zipDirection
        } else if isPlayingState && doorAngleProgress < 0.15 && headEngageProgress > 0.45 {
            reelAngleRad += dt * 2.25
            wavePhase += dt * (3.0 + bassEnergy * 3.2)
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        updateTransformsAndWaves(slideY: slideY, leafOpacity: leafOpacity)
        CATransaction.commit()

        updateDisplayLinkPauseState()
    }

    private func updateTransformsAndWaves(slideY: CGFloat = 0, leafOpacity: Float = 1.0) {
        let angleRad = -CGFloat(doorAngleProgress) * (40.0 * .pi / 180.0)
        doorTransformLayer.transform = CATransform3DMakeRotation(angleRad, 1, 0, 0)
        cassettePrismLayer.transform = CATransform3DMakeTranslation(0, slideY, 0)

        for face in prismFaces {
            face.opacity = leafOpacity
        }

        // Articulated Permalloy head & pinch rollers slide up cleanly to kiss the magnetic tape!
        let headTravelY = CGFloat(1.0 - headEngageProgress) * 10.0
        headCarriageLayer.transform = CATransform3DMakeTranslation(0, headTravelY, 0)
        leftPinchRoller.transform = CATransform3DMakeRotation(CGFloat(reelAngleRad * 1.45), 0, 0, 1)
        rightPinchRoller.transform = CATransform3DMakeRotation(CGFloat(reelAngleRad * 1.45), 0, 0, 1)

        let spoolRot = CATransform3DMakeRotation(CGFloat(reelAngleRad), 0, 0, 1)
        leftSpoolHub.transform = spoolRot
        rightSpoolHub.transform = spoolRot

        // Alive shifting fluid aurora + glow-bloomed harmonic silk ribbon wave!
        let sb = stickerLayer.bounds
        guard sb.width > 40, sb.height > 20 else { return }

        let shift = CGFloat(sin(wavePhase * 0.45) * 0.25)
        auroraLayer.startPoint = CGPoint(x: max(0, 0.05 + shift), y: 0.0)
        auroraLayer.endPoint = CGPoint(x: min(1, 0.95 - shift), y: 1.0)
        auroraLayer.opacity = Float(0.76 + kickImpulse * 0.24 + bassEnergy * 0.14)

        let baseAmp: Double = isPlayingState ? 6.5 : 2.5
        let amp = CGFloat(baseAmp + bassEnergy * 11.5 + kickImpulse * 8.5)
        let midY = sb.height * 0.62
        let startX = stickerCoverLayer.frame.maxX + 6
        let endX = sb.width - 8

        let pBack = CGMutablePath()
        let pFront = CGMutablePath()
        let pFill = CGMutablePath()
        let steps = 32
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let x = startX + (endX - startX) * t
            let env = sin(t * .pi)
            let y1 = midY + sin(t * 7.2 + CGFloat(wavePhase)) * amp * env
            let y2 = midY + cos(t * 10.5 - CGFloat(wavePhase * 1.42)) * (amp * 0.68 + CGFloat(highEnergy * 6.0)) * env
            if i == 0 {
                pBack.move(to: CGPoint(x: x, y: y1))
                pFront.move(to: CGPoint(x: x, y: y2))
                pFill.move(to: CGPoint(x: x, y: sb.height))
                pFill.addLine(to: CGPoint(x: x, y: y1))
            } else {
                pBack.addLine(to: CGPoint(x: x, y: y1))
                pFront.addLine(to: CGPoint(x: x, y: y2))
                pFill.addLine(to: CGPoint(x: x, y: y1))
            }
        }
        pFill.addLine(to: CGPoint(x: endX, y: sb.height))
        pFill.closeSubpath()

        silkWaveBack.path = pBack
        silkWaveFront.path = pFront
        silkWaveFill.path = pFill
        silkWaveFill.opacity = Float(0.18 + bassEnergy * 0.22 + kickImpulse * 0.18)
    }

    private func easeInOutSine(_ x: Double) -> Double {
        let t = max(0, min(1, x))
        return -(cos(.pi * t) - 1.0) / 2.0
    }

    private func easeInOutCubic(_ x: Double) -> Double {
        let t = max(0, min(1, x))
        return t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
    }
}

// ============================================================================
// 2. Borderless Bare Walkman Chassis (4 Brushed-Metal Colorways, Machined Side +/−,
//    Custom Glowing Faders — Option 2A 492 × 516 Bare Silhouette beside 12pt Gap
//    + Full-Height 516pt Companion Console!)
// ============================================================================

public struct WalkmanFullWindowView: View {
    @ObservedObject var store: TapeAmpStore

    public init(store: TapeAmpStore) {
        self.store = store
    }

    private var isDay: Bool { store.walkmanColorway.isDay }

    private func openWalkmanLibraryFromHardware() {
        withAnimation(.easeInOut(duration: 0.22)) {
            if store.isHardwarePeripheralHidden {
                store.isHardwarePeripheralHidden = false
            }
            if !store.isHardwareLibraryExpanded {
                store.isHardwareLibraryExpanded = true
            }
        }
    }

    private func toggleWalkmanLibraryFromHardware() {
        withAnimation(.easeInOut(duration: 0.22)) {
            if store.isHardwarePeripheralHidden {
                store.isHardwarePeripheralHidden = false
                store.isHardwareLibraryExpanded = true
            } else {
                store.isHardwareLibraryExpanded.toggle()
            }
        }
    }

    public var body: some View {
        HStack(alignment: .center, spacing: -1) {
            // Pure Borderless Walkman Hardware Unit (475 × 516, flush top/bottom with 516pt companion console)
            walkmanHardwareChassis
                .frame(width: 475, height: 516)
                .zIndex(1)

            // Right-Edge Machined Aluminum + / − Volume Rocker Keys (18pt, tucked 1pt into bezel -> 492pt exact;
            // positioned at upper-right body y = 105...187pt, clear of the center Solo hover pull-tab y = 202...314pt!)
            walkmanSideVolumeKeys
                .offset(y: -112)
                .zIndex(0)
        }
        .frame(width: 492, height: 516, alignment: .center)
        .contextMenu {
            Button(store.isHardwareLibraryExpanded && !store.isHardwarePeripheralHidden ? "收起磁带库 (⌘L)" : "打开磁带库 (⌘L)") {
                toggleWalkmanLibraryFromHardware()
            }
            Button(store.isHardwarePeripheralHidden ? "展开右侧外设" : "收起右侧外设") {
                withAnimation(.easeInOut(duration: 0.2)) {
                    store.isHardwarePeripheralHidden.toggle()
                }
            }
            Button(store.isWalkmanDoorOpen ? "合上磁带仓盖" : "打开磁带仓盖") {
                store.isWalkmanDoorOpen.toggle()
            }

            Divider()

            ForEach(WalkmanColorway.allCases) { cw in
                Button(store.walkmanColorway == cw ? "✓ \(cw.badgeLabel)" : cw.badgeLabel) {
                    store.walkmanColorway = cw
                }
            }

            Divider()

            Button("切换播放模式（\(store.combinedPlaybackModeLabel)）") {
                store.cycleCombinedPlaybackMode()
            }
            Button("切换皮肤外观 (⌘⇧T)") {
                if store.isHardwarePeripheralHidden {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        store.isHardwarePeripheralHidden = false
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        store.librarySkinPopoverToggleToken &+= 1
                    }
                } else {
                    store.librarySkinPopoverToggleToken &+= 1
                }
            }
            Button("掌上迷你磁带机 (⌘⇧M)") {
                DispatchQueue.main.async {
                    store.onToggleMiniPlayer?()
                }
            }

            Divider()

            Button("关闭窗口") {
                store.onCloseMainWindow?()
            }
        }
        .background(Color.clear)
    }

    // MARK: - Brushed Anodized Metal Walkman Chassis (Static Surface Offscreen Cached, Shadow OUTSIDE!)

    private var walkmanHardwareChassis: some View {
        let cw = store.walkmanColorway
        let topGradColors: [Color] = {
            switch cw {
            case .dayBlueSilver: return [Color(hex: "#f8fafc"), Color(hex: "#e2e8f0"), Color(hex: "#cbd5e1")]
            case .daySilver: return [Color(hex: "#ffffff"), Color(hex: "#e5eaf0"), Color(hex: "#cfd8e3")]
            case .nightBlackGold: return [Color(hex: "#2d3039"), Color(hex: "#1c1e24"), Color(hex: "#13151a")]
            case .nightTranslucent: return [Color(hex: "#303847").opacity(0.95), Color(hex: "#191f2a").opacity(0.96)]
            }
        }()
        let bodyGradColors: [Color] = {
            switch cw {
            case .dayBlueSilver: return [Color(hex: "#2b59a8"), Color(hex: "#1d3f7a"), Color(hex: "#132952")]
            case .daySilver: return [Color(hex: "#e4eaf2"), Color(hex: "#cfd8e3"), Color(hex: "#b5c2d3")]
            case .nightBlackGold: return [Color(hex: "#20232b"), Color(hex: "#13151b"), Color(hex: "#0b0d11")]
            case .nightTranslucent: return [Color(hex: "#1e2a3f").opacity(0.92), Color(hex: "#0e1726").opacity(0.96)]
            }
        }()
        let topTextColor: Color = cw.isDay ? Color(hex: "#1e293b") : Color(hex: "#e2e8f0")
        let goldAccent = (cw == .nightBlackGold) ? Color(hex: "#eab308") : Color(hex: "#2dd4bf")

        return ZStack {
            // Static Brushed Anodized Metal Shell + 4 Corner Screws (Cached offscreen via .drawingGroup() — Energy Hard Rule #2!)
            ZStack {
                VStack(spacing: 0) {
                    LinearGradient(colors: topGradColors, startPoint: .top, endPoint: .bottom)
                        .frame(height: 86)
                    // Deep machined chassis seam bevel
                    Rectangle().fill(Color.black.opacity(0.45)).frame(height: 1.5)
                    Rectangle().fill(Color.white.opacity(cw.isDay ? 0.35 : 0.14)).frame(height: 1)
                    LinearGradient(colors: bodyGradColors, startPoint: .top, endPoint: .bottom)
                }

                // Micro brushed-metal horizontal grain lines
                Canvas { ctx, size in
                    for y in stride(from: 2.0, to: size.height, by: 3.0) {
                        var line = Path()
                        line.move(to: CGPoint(x: 0, y: y))
                        line.addLine(to: CGPoint(x: size.width, y: y))
                        let alpha = (Int(y) % 6 == 0) ? 0.035 : 0.018
                        ctx.stroke(line, with: .color(Color.white.opacity(alpha)), lineWidth: 0.7)
                    }
                }
                .allowsHitTesting(false)

                // 4 Precision Corner Philips Cross-Head Screws
                VStack {
                    HStack {
                        hardwareScrewView
                        Spacer()
                        hardwareScrewView
                    }
                    .padding(.horizontal, 11)
                    .padding(.top, 61)
                    Spacer()
                    HStack {
                        hardwareScrewView
                        Spacer()
                        hardwareScrewView
                    }
                    .padding(.horizontal, 11)
                    .padding(.bottom, 14)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(cw.isDay ? 0.92 : 0.28), Color.black.opacity(0.5)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.5
                    )
            )
            .drawingGroup()
            // Dual-layer desktop shadow placed OUTSIDE .drawingGroup() (matches Option 2A 16pt margin + companion console elevation!)
            .shadow(color: .black.opacity(cw.isDay ? 0.22 : 0.44), radius: 15, x: 0, y: 8)
            .shadow(color: .black.opacity(cw.isDay ? 0.12 : 0.22), radius: 4, x: 0, y: 2)

            VStack(spacing: 0) {
                // Top Mechanical Deck Bar: 3.5mm Jacks + DIRECT Button + Recessed Aluminum Transport Keys
                HStack(spacing: 10) {
                    HStack(spacing: 6) {
                        Circle().fill(Color.black).frame(width: 11, height: 11)
                            .overlay(Circle().stroke(Color(hex: "#f59e0b"), lineWidth: 2))
                        Circle().fill(Color.black).frame(width: 11, height: 11)
                            .overlay(Circle().stroke(Color.gray.opacity(0.75), lineWidth: 1.8))
                        Text("PHONES")
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .foregroundColor(topTextColor.opacity(0.65))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.black.opacity(cw.isDay ? 0.07 : 0.38))
                    .cornerRadius(6)

                    Button(action: { store.togglePureDirectBypass() }) {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(store.dspConfig.isPureDirectBypass ? Color.white : Color.white.opacity(0.35))
                                .frame(width: 5, height: 5)
                            Text("DIRECT")
                                .font(.system(size: 9.5, weight: .heavy, design: .monospaced))
                                .foregroundColor(.white)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            LinearGradient(
                                colors: store.dspConfig.isPureDirectBypass
                                    ? [Color(hex: "#fb923c"), Color(hex: "#ea580c")]
                                    : [Color(hex: "#475569"), Color(hex: "#334155")],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .cornerRadius(12)
                        .shadow(color: .black.opacity(0.3), radius: 3, y: 1.5)
                    }
                    .buttonStyle(.plain)
                    .help("一键开关均衡器（EQ）")

                    Spacer(minLength: 8)

                    HStack(spacing: 2) {
                        mechanicalTransportKey(
                            symbol: "eject.fill",
                            width: 38,
                            isOrange: true,
                            isPressed: store.isWalkmanDoorOpen,
                            help: store.isWalkmanDoorOpen ? "合上磁带仓盖" : "开仓换带并展开磁带库"
                        ) {
                            let nextOpen = !store.isWalkmanDoorOpen
                            store.isWalkmanDoorOpen = nextOpen
                            if nextOpen {
                                openWalkmanLibraryFromHardware()
                            }
                        }
                        mechanicalTransportKey(symbol: "backward.fill", width: 36, help: "上一曲（本盘快退）") {
                            store.playPreviousTrack()
                        }
                        mechanicalTransportKey(
                            symbol: store.playbackState == .playing ? "pause.fill" : "play.fill",
                            width: 50,
                            accentDot: store.playbackState == .playing,
                            help: "播放 / 暂停"
                        ) {
                            store.togglePlayPause()
                        }
                        mechanicalTransportKey(symbol: "forward.fill", width: 36, help: "下一曲（本盘快进）") {
                            store.playNextTrack()
                        }
                    }
                    .padding(3)
                    .background(Color.black.opacity(0.92))
                    .cornerRadius(7)
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)

                // TapeAmp Engraving Strip (ZERO SONY BRANDING!)
                HStack(spacing: 8) {
                    Circle()
                        .fill(store.playbackState == .playing ? Color(hex: "#ef4444") : Color(hex: "#7f1d1d"))
                        .frame(width: 7, height: 7)
                        .shadow(color: store.playbackState == .playing ? Color.red.opacity(0.85) : .clear, radius: 4)
                    Text("BATT / OPR")
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundColor(topTextColor.opacity(0.65))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 4)
                    Text("T A P E A M P")
                        .font(.system(size: 12, weight: .black, design: .rounded))
                        .foregroundColor(cw == .nightBlackGold ? Color(hex: "#facc15") : topTextColor)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Text(cw.modelCode)
                        .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.black.opacity(cw.isDay ? 0.08 : 0.35))
                        .foregroundColor(topTextColor.opacity(0.75))
                        .cornerRadius(4)
                    Spacer(minLength: 4)
                    HStack(spacing: 6) {
                        Button(action: {
                            if let track = store.currentTrack {
                                store.toggleFavorite(for: track)
                            }
                        }) {
                            let isFav = store.currentTrack?.isFavorite ?? false
                            Image(systemName: isFav ? "heart.fill" : "heart")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(isFav ? Color(hex: "#f43f5e") : topTextColor.opacity(0.72))
                                .frame(width: 24, height: 22)
                                .background(Color.black.opacity(cw.isDay ? 0.08 : 0.34))
                                .cornerRadius(5)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(store.currentTrack == nil)
                        .help(store.currentTrack?.isFavorite == true ? "取消红心收藏" : "红心收藏当前歌曲")

                        Button(action: { store.showAudioSettingsSheet = true }) {
                            HStack(spacing: 3.5) {
                                Image(systemName: "slider.horizontal.3")
                                    .font(.system(size: 9.5, weight: .bold))
                                Text(store.isEQEnabled ? "EQ·\(store.activeEQShortLabel)" : "EQ/DAC")
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3.5)
                            .background(store.isEQEnabled ? Color(hex: "#2563eb").opacity(0.24) : Color.black.opacity(cw.isDay ? 0.09 : 0.34))
                            .foregroundColor(store.isEQEnabled ? (cw.isDay ? Color(hex: "#1d4ed8") : Color(hex: "#93c5fd")) : topTextColor.opacity(0.88))
                            .cornerRadius(5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("打开均衡器 (EQ)、声道平衡与 DAC 设置 (⌘,)")
                    }
                }
                .padding(.horizontal, 26)
                .padding(.top, 10)
                .padding(.bottom, 15)

                // CENTER + OLED LCD + Progress Fader isolated into clock-observing subview (Option 2A companion console & library stay at 0 Hz!)
                WalkmanLiveBayAndLCDSection(
                    store: store,
                    clock: store.clock,
                    cw: cw,
                    goldAccent: goldAccent
                )

                Spacer(minLength: 0)

                // Bottom Chassis Stencil + Micro Tactile Shuffle / Repeat Hardware Switches
                let activeSwitchTint: Color = (cw == .daySilver) ? Color(hex: "#1d4ed8") : goldAccent
                let idleSwitchTint: Color = (cw == .daySilver) ? Color(hex: "#475569") : Color.white.opacity(0.55)
                HStack(spacing: 8) {
                    Text("STEREO CASSETTE PLAYER")
                        .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(cw == .daySilver ? Color(hex: "#475569") : Color.white.opacity(0.55))
                        .lineLimit(1)

                    Spacer()

                    HStack(spacing: 5) {
                        Button(action: { store.isShuffled.toggle() }) {
                            Image(systemName: "shuffle")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundColor(store.isShuffled ? activeSwitchTint : idleSwitchTint)
                                .frame(width: 22, height: 17)
                                .background(
                                    store.isShuffled
                                        ? activeSwitchTint.opacity(cw == .daySilver ? 0.16 : 0.20)
                                        : Color.black.opacity(cw == .daySilver ? 0.08 : 0.28)
                                )
                                .cornerRadius(4)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(store.isShuffled ? "关闭随机播放" : "开启随机播放")

                        Button(action: { store.cycleRepeatMode() }) {
                            Image(systemName: store.repeatMode.icon)
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundColor(store.repeatMode == .off ? idleSwitchTint : activeSwitchTint)
                                .frame(width: 22, height: 17)
                                .background(
                                    store.repeatMode == .off
                                        ? Color.black.opacity(cw == .daySilver ? 0.08 : 0.28)
                                        : activeSwitchTint.opacity(cw == .daySilver ? 0.16 : 0.20)
                                )
                                .cornerRadius(4)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("循环模式：\(store.repeatMode.rawValue)（点击切换）")
                    }

                    HStack(spacing: 4) {
                        Circle().fill(goldAccent).frame(width: 5, height: 5)
                        Text("LOSSLESS")
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .foregroundColor(cw == .daySilver ? Color(hex: "#1e293b") : Color.white.opacity(0.85))
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 26)
                .padding(.top, 4)
                .padding(.bottom, 12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private var hardwareScrewView: some View {
        ZStack {
            Circle()
                .fill(LinearGradient(colors: [Color(hex: "#e2e8f0"), Color(hex: "#64748b")], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 8.5, height: 8.5)
                .overlay(Circle().stroke(Color.black.opacity(0.45), lineWidth: 0.6))
            Rectangle().fill(Color.black.opacity(0.5)).frame(width: 4.5, height: 0.9)
            Rectangle().fill(Color.black.opacity(0.5)).frame(width: 0.9, height: 4.5)
        }
    }

    private func mechanicalTransportKey(
        symbol: String,
        width: CGFloat,
        isOrange: Bool = false,
        isPressed: Bool = false,
        accentDot: Bool = false,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 4)
                    .fill(
                        LinearGradient(
                            colors: isOrange
                                ? [Color(hex: "#fb923c"), Color(hex: "#ea580c")]
                                : [Color(hex: "#f8fafc"), Color(hex: "#cbd5e1"), Color(hex: "#94a3b8")],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 4)
                            .stroke(Color.white.opacity(isOrange ? 0.45 : 0.85), lineWidth: 0.8)
                    )
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(isOrange ? .white : (accentDot ? Color(hex: "#15803d") : Color(hex: "#1e293b")))
            }
            .frame(width: width, height: 24)
            .offset(y: isPressed ? 1.5 : 0)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private var walkmanSideVolumeKeys: some View {
        let cw = store.walkmanColorway
        let rockerShape = UnevenRoundedRectangle(
            topLeadingRadius: 0,
            bottomLeadingRadius: 0,
            bottomTrailingRadius: 5,
            topTrailingRadius: 5,
            style: .continuous
        )
        return VStack(spacing: 2) {
            Button(action: { store.stepVolume(0.05) }) {
                ZStack {
                    RoundedRectangle(cornerRadius: 3.5)
                        .fill(LinearGradient(colors: [Color(hex: "#f8fafc"), Color(hex: "#cbd5e1"), Color(hex: "#94a3b8")], startPoint: .leading, endPoint: .trailing))
                        .overlay(RoundedRectangle(cornerRadius: 3.5).stroke(Color.white.opacity(0.85), lineWidth: 0.7))
                    Image(systemName: "plus")
                        .font(.system(size: 8.5, weight: .heavy))
                        .foregroundColor(Color(hex: "#1e293b"))
                }
                .frame(width: 14, height: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("增大音量 (+5%)")

            Button(action: { store.stepVolume(-0.05) }) {
                ZStack {
                    RoundedRectangle(cornerRadius: 3.5)
                        .fill(LinearGradient(colors: [Color(hex: "#f8fafc"), Color(hex: "#cbd5e1"), Color(hex: "#94a3b8")], startPoint: .leading, endPoint: .trailing))
                        .overlay(RoundedRectangle(cornerRadius: 3.5).stroke(Color.white.opacity(0.85), lineWidth: 0.7))
                    Image(systemName: "minus")
                        .font(.system(size: 8.5, weight: .heavy))
                        .foregroundColor(Color(hex: "#1e293b"))
                }
                .frame(width: 14, height: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("减小音量 (-5%)")

            Text("VOL")
                .font(.system(size: 6.5, weight: .bold, design: .monospaced))
                .foregroundColor(cw == .nightBlackGold ? Color(hex: "#facc15").opacity(0.85) : .white.opacity(0.72))
                .padding(.top, 1)
        }
        .padding(.leading, 2.5)
        .padding(.trailing, 1.5)
        .padding(.vertical, 3)
        .frame(width: 18)
        .background(Color.black.opacity(0.90))
        .clipShape(rockerShape)
        .overlay(
            rockerShape.stroke(Color.white.opacity(isDay ? 0.22 : 0.14), lineWidth: 0.6)
        )
        .shadow(color: .black.opacity(isDay ? 0.20 : 0.40), radius: 8, x: 1, y: 4)
    }
}

/// Custom precision glowing Walkman hardware fader (full-travel 1:1 knob, never drags borderless window).
private struct WalkmanHardwareFader: View {
    @Binding var value: Double
    let fillColor: Color

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let clamped = max(0, min(1, value))
            let knobD: CGFloat = 13
            let travel = max(1, w - knobD)
            let knobX = clamped * travel
            let fillW: CGFloat = clamped <= 0.001 ? 0 : (clamped >= 0.999 ? w : knobX + knobD * 0.5)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.black.opacity(0.42))
                    .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 0.7))
                    .frame(height: 5)
                if fillW > 0 {
                    Capsule()
                        .fill(fillColor)
                        .frame(width: fillW, height: 5)
                        .shadow(color: fillColor.opacity(0.55), radius: 3)
                }
                Circle()
                    .fill(fillColor)
                    .frame(width: knobD, height: knobD)
                    .overlay(Circle().stroke(Color.white.opacity(0.75), lineWidth: 1.2))
                    .shadow(color: fillColor.opacity(0.65), radius: 4)
                    .offset(x: knobX)
            }
            .frame(maxHeight: .infinity)
            .overlay(
                NonWindowDraggableHorizontalSliderOverlay(
                    inset: knobD * 0.5,
                    onChange: { ratio in
                        value = ratio
                    }
                )
            )
        }
        .frame(height: 18)
    }
}

// ============================================================================
// 3. Palm Walkman Mini Cassette Window View (Skin-Adaptive Mini Player!)
// ============================================================================

public struct PalmWalkmanMiniView: View {
    @ObservedObject var store: TapeAmpStore
    private var accent: Color {
        Color(red: store.currentDominantPalette.accentR, green: store.currentDominantPalette.accentG, blue: store.currentDominantPalette.accentB)
    }

    public var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Text("TAPEAMP · MINI WALKMAN")
                    .font(.system(size: 9, weight: .black, design: .monospaced))
                    .foregroundColor(.white.opacity(0.72))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(store.currentTrack?.specBadge ?? "LOSSLESS")
                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                    .foregroundColor(accent)
                    .lineLimit(1)
                Button(action: { store.onToggleLibraryWindow?() }) {
                    Image(systemName: store.isLibraryWindowVisible ? "books.vertical.fill" : "books.vertical")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(store.isLibraryWindowVisible ? accent : .white.opacity(0.75))
                        .frame(width: 20, height: 20)
                        .background(Color.white.opacity(0.12))
                        .cornerRadius(5)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("打开 / 隐藏独立曲库管理 (⌘L)")

                Button(action: { store.onToggleMiniPlayer?() }) {
                    Image(systemName: "pip.exit")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(.white.opacity(0.78))
                        .frame(width: 20, height: 20)
                        .background(Color.white.opacity(0.12))
                        .cornerRadius(5)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("还原主窗口 (⌘⇧M)")
            }

            HStack(spacing: 10) {
                if let img = store.currentArtworkImage {
                    Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
                        .frame(width: 56, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                } else {
                    RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.08))
                        .frame(width: 56, height: 56)
                        .overlay(Image(systemName: "recordingtape").foregroundColor(.white.opacity(0.5)))
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(store.currentTrack?.title ?? "TapeAmp")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Text(store.currentTrack?.artist ?? "")
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.68))
                        .lineLimit(1)
                    PalmWalkmanProgressBar(clock: store.clock, accent: accent) { target in
                        store.seek(to: target)
                    }
                }
            }
            .padding(9)
            .background(
                LinearGradient(
                    colors: [
                        Color(red: store.currentDominantPalette.primaryR, green: store.currentDominantPalette.primaryG, blue: store.currentDominantPalette.primaryB).opacity(0.85),
                        Color(red: store.currentDominantPalette.secondaryR, green: store.currentDominantPalette.secondaryG, blue: store.currentDominantPalette.secondaryB).opacity(0.92)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(accent.opacity(0.45), lineWidth: 1))
            .cornerRadius(10)

            HStack(spacing: 12) {
                if let track = store.currentTrack {
                    Button(action: { store.toggleFavorite(for: track) }) {
                        Image(systemName: track.isFavorite ? "heart.fill" : "heart")
                            .font(.system(size: 12))
                            .foregroundColor(track.isFavorite ? Color(hex: "#f43f5e") : .white.opacity(0.65))
                    }
                    .buttonStyle(.plain)
                    .help(track.isFavorite ? "取消红心收藏" : "红心收藏")
                }

                Button(action: { store.playPreviousTrack() }) {
                    Image(systemName: "backward.fill").font(.system(size: 12.5)).foregroundColor(.white)
                }.buttonStyle(.plain)

                Button(action: { store.togglePlayPause() }) {
                    Image(systemName: store.playbackState == .playing ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 27)).foregroundColor(Color(hex: "#fb923c"))
                }.buttonStyle(.plain)

                Button(action: { store.playNextTrack() }) {
                    Image(systemName: "forward.fill").font(.system(size: 12.5)).foregroundColor(.white)
                }.buttonStyle(.plain)

                Spacer(minLength: 4)

                DesktopLyricsBadgeButton(
                    store: store,
                    accent: Color(hex: "#fb923c"),
                    secondaryText: .white.opacity(0.72)
                )

                HStack(spacing: 4) {
                    Button(action: { store.stepVolume(-0.08) }) {
                        Image(systemName: "minus").font(.system(size: 9, weight: .bold)).foregroundColor(.white)
                            .frame(width: 20, height: 20).background(Color.white.opacity(0.14)).cornerRadius(5)
                    }.buttonStyle(.plain)
                    Button(action: { store.stepVolume(0.08) }) {
                        Image(systemName: "plus").font(.system(size: 9, weight: .bold)).foregroundColor(.white)
                            .frame(width: 20, height: 20).background(Color.white.opacity(0.14)).cornerRadius(5)
                    }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 4)
        }
        .padding(13)
        .background(
            LinearGradient(
                colors: [Color(hex: "#1c2536"), Color(hex: "#0f1520")],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }
}

/// Isolated 30 Hz Walkman 3D Bay + Recessed OLED LCD + Progress Fader subview.
/// Keeps the Option 2A companion console & dual-column library at 0 Hz during playback!
private struct WalkmanLiveBayAndLCDSection: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject var clock: PlaybackClockStore
    let cw: WalkmanColorway
    let goldAccent: Color

    var body: some View {
        let isMainVisible = store.isMainWindowVisible && !store.isWindowOccluded && !store.isMiniPlayerVisible
        let liveMeter: AudioMeterSnapshot = store.shouldAnimateVisuals ? clock.meterSnapshot : .silent

        return VStack(spacing: 0) {
            // CENTER: True 3D CATransformLayer Hinged Cassette Bay (with clearly visible magnetic head!)
            WalkmanBay3DRepresentable(
                artwork: store.currentArtworkImage,
                palette: store.currentDominantPalette,
                trackTitle: store.currentTrack?.title ?? "等待装入无损磁带",
                subtitle: store.currentTrack.map { "\($0.artist) · \($0.album)" } ?? "点击 ⏏ 或 曲库 ⌘L 装入磁带专辑",
                specLine: store.currentTrack.map { $0.specBadge } ?? "TAPEAMP LOSSLESS",
                progress: clock.duration > 0 ? clock.currentTime / clock.duration : 0.35,
                isPlaying: store.playbackState == .playing,
                isDoorOpen: store.isWalkmanDoorOpen,
                isDayColorway: cw.isDay,
                shouldAnimate: store.shouldAnimateVisuals,
                isWindowVisible: isMainVisible,
                meterSnapshot: liveMeter,
                swapTrigger: store.walkmanSwapTrigger,
                reelZipToken: store.walkmanReelZipToken,
                reelZipDirection: store.walkmanReelZipDirection
            )
            .frame(height: 294)
            .padding(.horizontal, 18)
            .allowsHitTesting(false)

            // Recessed OLED Status LCD (Time + Format + Live L/R Peak & Beat LEDs)
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(formatClock(clock.currentTime))
                            .font(.system(size: 14, weight: .bold, design: .monospaced))
                            .monospacedDigit()
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundColor(Color(hex: "#fb923c"))
                        Text("/ \(formatClock(clock.duration))")
                            .font(.system(size: 11, design: .monospaced))
                            .monospacedDigit()
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundColor(Color.white.opacity(0.55))
                        Circle()
                            .fill(store.playbackState == .playing ? goldAccent : Color.gray)
                            .frame(width: 6, height: 6)
                    }
                    Text(store.currentTrack.map { "\($0.specBadge) · 节奏同步" } ?? "待机就绪")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(Color.white.opacity(0.68))
                        .lineLimit(1)
                }
                Spacer(minLength: 8)

                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .trailing, spacing: 4) {
                        Text("L/R PEAK")
                            .font(.system(size: 8, weight: .bold, design: .monospaced))
                            .foregroundColor(.white.opacity(0.5))
                            .lineLimit(1)
                        VStack(spacing: 2.5) {
                            walkmanPeakRow(level: liveMeter.leftRMS)
                            walkmanPeakRow(level: liveMeter.rightRMS)
                        }
                    }

                    VStack(alignment: .center, spacing: 4) {
                        Text("BEAT")
                            .font(.system(size: 8, weight: .bold, design: .monospaced))
                            .foregroundColor(.white.opacity(0.5))
                            .lineLimit(1)
                        Circle()
                            .fill(liveMeter.kickImpulse > 0.30 ? Color(hex: "#fb923c") : Color.white.opacity(0.16))
                            .frame(width: 9, height: 9)
                            .shadow(color: liveMeter.kickImpulse > 0.30 ? Color(hex: "#fb923c") : .clear, radius: 4)
                            .frame(height: 10.5)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(Color(red: 0.035, green: 0.045, blue: 0.065))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.18), lineWidth: 1))
            .cornerRadius(8)
            .padding(.horizontal, 18)
            .padding(.top, 10)

            // Custom Glowing Hardware Faders (Matching Concept 02 sleek cyan progress + orange volume!)
            HStack(spacing: 12) {
                HStack(spacing: 7) {
                    let pct = clock.duration > 0 ? Int((clock.currentTime / clock.duration * 100).rounded()) : 0
                    Text("\(pct)%")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .lineLimit(1)
                        .foregroundColor(cw == .daySilver ? Color(hex: "#334155") : Color.white.opacity(0.82))
                        .frame(width: 32, alignment: .leading)
                    WalkmanHardwareFader(
                        value: Binding(
                            get: { clock.duration > 0 ? clock.currentTime / clock.duration : 0 },
                            set: { store.seek(to: $0 * clock.duration) }
                        ),
                        fillColor: goldAccent
                    )
                }

                Rectangle()
                    .fill(cw == .daySilver ? Color.black.opacity(0.18) : Color.white.opacity(0.22))
                    .frame(width: 1, height: 14)

                HStack(spacing: 6) {
                    Button(action: { store.toggleMute() }) {
                        Image(systemName: store.volume <= 0.001 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 11))
                            .foregroundColor(cw == .daySilver ? Color(hex: "#334155") : Color.white.opacity(0.85))
                            .frame(width: 16, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(store.volume <= 0.001 ? "恢复音量" : "点击静音")
                    WalkmanHardwareFader(
                        value: Binding(get: { Double(store.volume) }, set: { store.setVolume(Float($0)) }),
                        fillColor: Color(hex: "#f97316")
                    )
                    .frame(width: 82)
                    Text("\(Int((store.volume * 100).rounded()))%")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .lineLimit(1)
                        .foregroundColor(cw == .daySilver ? Color(hex: "#1e293b") : Color.white.opacity(0.88))
                        .frame(width: 34, alignment: .trailing)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
        }
    }

    private func walkmanPeakRow(level: Float) -> some View {
        HStack(spacing: 2) {
            ForEach(0..<12, id: \.self) { i in
                let thresh = Float(i + 1) / 12.0
                let lit = level >= thresh * 0.85
                let col: Color = i >= 9 ? Color(hex: "#ef4444") : (i >= 7 ? Color(hex: "#f59e0b") : Color(hex: "#2dd4bf"))
                RoundedRectangle(cornerRadius: 1)
                    .fill(lit ? col : Color.white.opacity(0.12))
                    .frame(width: 5.5, height: 4)
            }
        }
    }
}

private struct PalmWalkmanProgressBar: View {
    @ObservedObject var clock: PlaybackClockStore
    let accent: Color
    let onSeek: (Double) -> Void

    var body: some View {
        GeometryReader { geo in
            let frac = clock.duration > 0 ? max(0, min(1, clock.currentTime / clock.duration)) : 0
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.20))
                    .frame(height: 4)
                Capsule()
                    .fill(accent)
                    .frame(width: geo.size.width * frac, height: 4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(
                NonWindowDraggableHorizontalSliderOverlay(
                    inset: 0,
                    onChange: { ratio in
                        guard clock.duration > 0 else { return }
                        onSeek(ratio * clock.duration)
                    }
                )
            )
        }
        .frame(height: 12)
    }
}
