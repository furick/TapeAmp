import SwiftUI
import AppKit
import UniformTypeIdentifiers
import TapeAmpLibrary
import TapeAmpSources

/// Lightweight internal drag-and-drop payload encoding track IDs for Drag-to-Playlist.
enum TrackDragPayload {
    static let prefix = "tapeamp-track-ids:"

    static func encode(_ trackIDs: [String]) -> String {
        prefix + trackIDs.joined(separator: "\n")
    }

    static func decode(_ string: String) -> [String]? {
        guard string.hasPrefix(prefix) else { return nil }
        let body = String(string.dropFirst(prefix.count))
        let ids = body
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return ids.isEmpty ? nil : ids
    }
}

/// Lazily loads strictly ImageIO-downsampled (280px/600px) & smart border-trimmed thumbnails via ArtworkCache.
/// Upholds <= 24 MB RAM cap even across 4,000+ albums.
public struct AsyncArtworkView: View {
    public let artworkKey: String
    public let localAudioPath: String?
    public let remoteCoverURL: URL?
    public let size: CGFloat
    public var cornerRadius: CGFloat = 10
    public var bucket: ArtworkCache.SizeBucket = .wall

    @State private var image: NSImage?
    @State private var loadedKey: String = ""

    public init(
        artworkKey: String,
        localAudioPath: String? = nil,
        remoteCoverURL: URL? = nil,
        size: CGFloat,
        cornerRadius: CGFloat = 10,
        bucket: ArtworkCache.SizeBucket = .wall
    ) {
        self.artworkKey = artworkKey
        self.localAudioPath = localAudioPath
        self.remoteCoverURL = remoteCoverURL
        self.size = size
        self.cornerRadius = cornerRadius
        self.bucket = bucket
    }

    public var body: some View {
        let memHit = ArtworkCache.shared.cachedImageInMemory(key: artworkKey, bucket: bucket)
        let displayImg = memHit ?? (loadedKey == artworkKey ? image : nil)
        Group {
            if let displayImg {
                Image(nsImage: displayImg)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    LinearGradient(
                        colors: [Color.white.opacity(0.08), Color.white.opacity(0.03)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Image(systemName: "music.note")
                        .font(.system(size: max(12, size * 0.32), weight: .light))
                        .foregroundColor(.secondary.opacity(0.45))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .task(id: artworkKey) {
            if ArtworkCache.shared.cachedImageInMemory(key: artworkKey, bucket: bucket) != nil {
                // Already rendered synchronously via `memHit`; avoid redundant `@State` churn inside LazyVStack cells.
                return
            }
            if ArtworkCache.shared.isKnownMissing(key: artworkKey) {
                return
            }
            // Brief cancellation-aware debounce on RAM-cache misses so rapid scrollbar drags across
            // 6,790+ tracks cancel transient rows before hitting disk/header extraction.
            try? await Task.sleep(nanoseconds: 45_000_000)
            guard !Task.isCancelled else { return }
            let loaded = await ArtworkCache.shared.loadImage(
                key: artworkKey,
                localAudioPath: localAudioPath,
                remoteCoverURL: remoteCoverURL,
                bucket: bucket
            )
            if !Task.isCancelled, let loaded {
                loadedKey = artworkKey
                image = loaded
            }
        }
    }
}

/// Zero-overhead AppKit `NSScrollView` observer & restorer placed inside SwiftUI `ScrollView` content:
/// - Persists exact vertical `offsetFromTop` (handling both flipped & non-flipped `documentView`) into
///   `LibrarySessionController` without triggering SwiftUI `@Published` updates (0 Hz when idle).
/// - Restores exact scroll offset on remount (e.g., returning from Album Detail / Artist Detail) with
///   `ScrollViewProxy` fallback for unrealized `LazyVGrid` regions, yielding immediately on user live scroll.
/// - Optionally reports `NSClipView.bounds.width` so table headers stay pixel-aligned with scrollbar styles
///   without attaching a `GeometryReader` to a 6,790-row `LazyVStack`.
public struct ScrollViewPersistenceBridge: NSViewRepresentable {
    public let session: LibrarySessionController?
    public let scrollKey: String?
    public let orderSignature: String
    public var onFallbackScrollToID: ((String) -> Void)? = nil
    public var onViewportWidthChange: ((CGFloat) -> Void)? = nil
    public var onViewportChange: ((CGFloat, CGFloat) -> Void)? = nil
    public var jumpTargetOffset: CGFloat? = nil
    public var jumpRequestToken: UInt64 = 0

    public init(
        session: LibrarySessionController?,
        scrollKey: String?,
        orderSignature: String,
        onFallbackScrollToID: ((String) -> Void)? = nil,
        onViewportWidthChange: ((CGFloat) -> Void)? = nil,
        onViewportChange: ((CGFloat, CGFloat) -> Void)? = nil,
        jumpTargetOffset: CGFloat? = nil,
        jumpRequestToken: UInt64 = 0
    ) {
        self.session = session
        self.scrollKey = scrollKey
        self.orderSignature = orderSignature
        self.onFallbackScrollToID = onFallbackScrollToID
        self.onViewportWidthChange = onViewportWidthChange
        self.onViewportChange = onViewportChange
        self.jumpTargetOffset = jumpTargetOffset
        self.jumpRequestToken = jumpRequestToken
    }

    public func makeNSView(context: Context) -> BridgeNSView {
        let view = BridgeNSView()
        view.configure(
            session: session,
            scrollKey: scrollKey,
            orderSignature: orderSignature,
            onFallbackScrollToID: onFallbackScrollToID,
            onViewportWidthChange: onViewportWidthChange,
            onViewportChange: onViewportChange,
            jumpTargetOffset: jumpTargetOffset,
            jumpRequestToken: jumpRequestToken
        )
        return view
    }

    public func updateNSView(_ nsView: BridgeNSView, context: Context) {
        nsView.configure(
            session: session,
            scrollKey: scrollKey,
            orderSignature: orderSignature,
            onFallbackScrollToID: onFallbackScrollToID,
            onViewportWidthChange: onViewportWidthChange,
            onViewportChange: onViewportChange,
            jumpTargetOffset: jumpTargetOffset,
            jumpRequestToken: jumpRequestToken
        )
    }

    public final class BridgeNSView: NSView {
        private weak var session: LibrarySessionController?
        private var scrollKey: String?
        private var orderSignature: String = ""
        private var onFallbackScrollToID: ((String) -> Void)?
        private var onViewportWidthChange: ((CGFloat) -> Void)?
        private var onViewportChange: ((CGFloat, CGFloat) -> Void)?
        private var lastJumpToken: UInt64 = 0

        private weak var observedScrollView: NSScrollView?
        private var boundsObserver: NSObjectProtocol?
        private var frameObserver: NSObjectProtocol?
        private var liveScrollObserver: NSObjectProtocol?

        private var isRestoring: Bool = false
        private var isTearingDown: Bool = false
        private var restoredForKeySig: String = ""
        private var restoreGeneration: UInt64 = 0
        private var lastReportedViewportWidth: CGFloat = 0
        private var lastReportedOffset: CGFloat = -1
        private var lastReportedHeight: CGFloat = -1
        private var viewportDispatchPending: Bool = false

        public override func hitTest(_ point: NSPoint) -> NSView? { nil }

        deinit {
            detachObservers()
        }

        func configure(
            session: LibrarySessionController?,
            scrollKey: String?,
            orderSignature: String,
            onFallbackScrollToID: ((String) -> Void)?,
            onViewportWidthChange: ((CGFloat) -> Void)?,
            onViewportChange: ((CGFloat, CGFloat) -> Void)?,
            jumpTargetOffset: CGFloat?,
            jumpRequestToken: UInt64
        ) {
            let keySig = "\(scrollKey ?? "")|\(orderSignature)"
            let changedKeySig = (restoredForKeySig != keySig)
            self.session = session
            self.scrollKey = scrollKey
            self.orderSignature = orderSignature
            self.onFallbackScrollToID = onFallbackScrollToID
            self.onViewportWidthChange = onViewportWidthChange
            self.onViewportChange = onViewportChange

            if window != nil {
                isTearingDown = false
                attachToEnclosingScrollViewIfNeeded(forceRestoreCheck: changedKeySig)
                if jumpRequestToken != lastJumpToken {
                    lastJumpToken = jumpRequestToken
                    if let target = jumpTargetOffset, let sv = observedScrollView {
                        restoreGeneration &+= 1
                        isRestoring = false
                        Self.scrollToOffsetFromTop(target, in: sv)
                        scheduleViewportReport()
                    }
                }
            }
        }

        public override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            if newWindow == nil {
                // Capture latest offset cleanly BEFORE AppKit tears down the scroll view, then freeze writes.
                captureCurrentOffsetIfValid()
                isTearingDown = true
                restoreGeneration &+= 1
                isRestoring = false
                detachObservers()
            } else {
                isTearingDown = false
            }
        }

        public override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            isTearingDown = false
            attachToEnclosingScrollViewIfNeeded(forceRestoreCheck: true)
        }

        public override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            guard window != nil else { return }
            attachToEnclosingScrollViewIfNeeded(forceRestoreCheck: false)
        }

        private func attachToEnclosingScrollViewIfNeeded(forceRestoreCheck: Bool) {
            guard let sv = findEnclosingScrollView() else { return }
            let changedScrollView = (observedScrollView !== sv)
            if changedScrollView {
                detachObservers()
                observedScrollView = sv
                sv.contentView.postsBoundsChangedNotifications = true
                sv.contentView.postsFrameChangedNotifications = true

                boundsObserver = NotificationCenter.default.addObserver(
                    forName: NSView.boundsDidChangeNotification,
                    object: sv.contentView,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.handleBoundsDidChange()
                    }
                }

                frameObserver = NotificationCenter.default.addObserver(
                    forName: NSView.frameDidChangeNotification,
                    object: sv.contentView,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.reportViewportWidthIfNeeded()
                        self?.scheduleViewportReport()
                    }
                }

                liveScrollObserver = NotificationCenter.default.addObserver(
                    forName: NSScrollView.willStartLiveScrollNotification,
                    object: sv,
                    queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        // Immediately yield to user scrolling so restoration never fights gestures.
                        self.restoreGeneration &+= 1
                        self.isRestoring = false
                    }
                }

                reportViewportWidthIfNeeded()
                scheduleViewportReport()
            }

            if changedScrollView || forceRestoreCheck {
                scheduleRestoreIfNeeded(for: sv)
            }
        }

        private func findEnclosingScrollView() -> NSScrollView? {
            if let sv = enclosingScrollView { return sv }
            var cur = superview
            while let v = cur {
                if let sv = v as? NSScrollView { return sv }
                cur = v.superview
            }
            return nil
        }

        private func detachObservers() {
            if let obs = boundsObserver { NotificationCenter.default.removeObserver(obs) }
            if let obs = frameObserver { NotificationCenter.default.removeObserver(obs) }
            if let obs = liveScrollObserver { NotificationCenter.default.removeObserver(obs) }
            boundsObserver = nil
            frameObserver = nil
            liveScrollObserver = nil
            observedScrollView = nil
        }

        @MainActor
        private func reportViewportWidthIfNeeded() {
            guard let sv = observedScrollView, let callback = onViewportWidthChange else { return }
            let width = sv.contentView.bounds.width
            guard width > 1, abs(width - lastReportedViewportWidth) > 0.5 else { return }
            lastReportedViewportWidth = width
            DispatchQueue.main.async {
                callback(width)
            }
        }

        @MainActor
        private func scheduleViewportReport() {
            guard onViewportChange != nil, !viewportDispatchPending else { return }
            viewportDispatchPending = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.viewportDispatchPending = false
                guard !self.isTearingDown,
                      let sv = self.observedScrollView,
                      let callback = self.onViewportChange else { return }
                let height = sv.contentView.bounds.height
                guard height > 1 else { return }
                let offset = Self.currentOffsetFromTop(in: sv)
                guard abs(offset - self.lastReportedOffset) > 0.5 || abs(height - self.lastReportedHeight) > 0.5 else {
                    return
                }
                self.lastReportedOffset = offset
                self.lastReportedHeight = height
                callback(offset, height)
            }
        }

        @MainActor
        private func handleBoundsDidChange() {
            reportViewportWidthIfNeeded()
            scheduleViewportReport()
            captureCurrentOffsetIfValid()
        }

        @MainActor
        private func captureCurrentOffsetIfValid() {
            guard !isRestoring, !isTearingDown, window != nil,
                  let sv = observedScrollView,
                  let docView = sv.documentView,
                  let session,
                  let scrollKey else {
                return
            }
            let maxScroll = docView.bounds.height - sv.contentView.bounds.height
            guard maxScroll > 1 else { return }
            let offset = Self.currentOffsetFromTop(in: sv)
            session.saveScrollOffset(offset, forKey: scrollKey, orderSignature: orderSignature)
        }

        @MainActor
        private func scheduleRestoreIfNeeded(for sv: NSScrollView) {
            let keySig = "\(scrollKey ?? "")|\(orderSignature)"
            guard restoredForKeySig != keySig else { return }
            restoredForKeySig = keySig

            guard let session,
                  let scrollKey,
                  let saved = session.savedScrollAnchor(forKey: scrollKey, orderSignature: orderSignature) else {
                isRestoring = false
                return
            }

            let targetOffset = CGFloat(saved.offsetFromTop)
            let fallbackID = saved.anchorItemID
            guard targetOffset > 1 || fallbackID != nil else {
                isRestoring = false
                return
            }

            restoreGeneration &+= 1
            let gen = restoreGeneration
            isRestoring = true
            var didTriggerFallback = false

            let applyPass: @MainActor (Bool) -> Void = { [weak self, weak sv] isFinalPass in
                guard let self, let sv, !self.isTearingDown, self.restoreGeneration == gen else { return }
                let docHeight = sv.documentView?.bounds.height ?? 0
                let clipHeight = sv.contentView.bounds.height
                let maxScroll = max(0, docHeight - clipHeight)

                if targetOffset > 1 && maxScroll >= targetOffset - 16 {
                    let current = Self.currentOffsetFromTop(in: sv)
                    if abs(current - targetOffset) > 2 {
                        Self.scrollToOffsetFromTop(targetOffset, in: sv)
                        self.scheduleViewportReport()
                    }
                } else if !didTriggerFallback, let fallbackID, let onFallback = self.onFallbackScrollToID {
                    didTriggerFallback = true
                    onFallback(fallbackID)
                } else if targetOffset > 1 && maxScroll > 1 {
                    Self.scrollToOffsetFromTop(min(targetOffset, maxScroll), in: sv)
                    self.scheduleViewportReport()
                }

                if isFinalPass {
                    self.isRestoring = false
                }
            }

            // Pass 1: immediate next runloop tick (usually hits exact offset in 1 frame for already-sized views)
            DispatchQueue.main.async {
                applyPass(false)
            }
            // Pass 2: after SwiftUI LazyVGrid / LazyVStack layout measurement settles
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                applyPass(false)
            }
            // Pass 3: final refinement for deep lazy grids, then release restoration lock
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
                applyPass(true)
            }
        }

        static func currentOffsetFromTop(in scrollView: NSScrollView) -> CGFloat {
            guard let docView = scrollView.documentView else { return 0 }
            let clipBounds = scrollView.contentView.bounds
            if docView.isFlipped {
                return max(0, clipBounds.origin.y)
            } else {
                let maxY = max(0, docView.bounds.height - clipBounds.height)
                return max(0, maxY - clipBounds.origin.y)
            }
        }

        static func scrollToOffsetFromTop(_ offset: CGFloat, in scrollView: NSScrollView) {
            guard let docView = scrollView.documentView else { return }
            let clipView = scrollView.contentView
            let maxScroll = max(0, docView.bounds.height - clipView.bounds.height)
            let clamped = min(max(0, offset), maxScroll)
            let targetY = docView.isFlipped ? clamped : max(0, maxScroll - clamped)
            clipView.scroll(to: NSPoint(x: clipView.bounds.origin.x, y: targetY))
            scrollView.reflectScrolledClipView(clipView)
        }
    }
}

/// 2×2 real album cover mosaic artwork for custom & smart playlists.
public struct PlaylistMosaicArtworkView: View {
    public let artworkKeys: [String]
    public let size: CGFloat
    public var cornerRadius: CGFloat = 14
    public var accent: Color = .pink

    public var body: some View {
        let valid = artworkKeys.filter { !$0.isEmpty }
        Group {
            if valid.count >= 4 {
                let half = size / 2
                VStack(spacing: 1) {
                    HStack(spacing: 1) {
                        AsyncArtworkView(artworkKey: valid[0], size: half, cornerRadius: 0)
                        AsyncArtworkView(artworkKey: valid[1], size: half, cornerRadius: 0)
                    }
                    HStack(spacing: 1) {
                        AsyncArtworkView(artworkKey: valid[2], size: half, cornerRadius: 0)
                        AsyncArtworkView(artworkKey: valid[3], size: half, cornerRadius: 0)
                    }
                }
            } else if let first = valid.first {
                AsyncArtworkView(artworkKey: first, size: size, cornerRadius: cornerRadius, bucket: .player)
            } else {
                ZStack {
                    LinearGradient(
                        colors: [accent.opacity(0.75), accent.opacity(0.28)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Image(systemName: "music.note.list")
                        .font(.system(size: size * 0.34, weight: .semibold))
                        .foregroundColor(.white.opacity(0.9))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .shadow(color: .black.opacity(0.28), radius: 10, y: 5)
    }
}

// ============================================================================
// 1. Unified Album Cover Wall (Clean Full-Bleed Art + Hover-Only Play Overlay)
// ============================================================================

// ============================================================================
// 1. Album Cover Wall
// ============================================================================

public struct AlbumWallView: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject var session: LibrarySessionController
    let palette: SkinPalette
    public var compact: Bool = false

    @State private var activeJumpLetter: String? = nil
    @State private var hudLetter: String? = nil
    @State private var hudDismissTask: Task<Void, Never>? = nil

    @MainActor
    public init(
        store: TapeAmpStore,
        session: LibrarySessionController,
        palette: SkinPalette,
        compact: Bool = false
    ) {
        self.store = store
        self.session = session
        self.palette = palette
        self.compact = compact
    }

    private var showAlphabetBar: Bool {
        store.appliedSortSpec(for: .albums).supportsAlphabetIndex(for: .albums)
            && !session.albumAlphabetIndex.sections.isEmpty
    }

    private func triggerJump(to requested: String, proxy: ScrollViewProxy, showHUD: Bool) -> Bool {
        let index = session.albumAlphabetIndex
        guard let target = AlphabetScrollAnchor.resolveTargetLetter(
            requested: requested,
            availableLetters: index.availableLetters
        ) else {
            return false
        }
        activeJumpLetter = target
        withAnimation(.easeOut(duration: 0.16)) {
            proxy.scrollTo(AlphabetScrollAnchor.sectionID(target), anchor: .top)
        }
        if showHUD {
            hudLetter = target
            hudDismissTask?.cancel()
            hudDismissTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 650_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.18)) {
                    hudLetter = nil
                }
            }
        }
        return true
    }

    public var body: some View {
        if let album = session.selectedAlbum {
            albumDetailView(album)
        } else {
            let visibleAlbums = session.filteredAlbums
            let alphaIndex = session.albumAlphabetIndex
            let useAlpha = showAlphabetBar

            ScrollViewReader { scrollProxy in
                ZStack {
                    VStack(spacing: 0) {
                        if useAlpha {
                            let albumsSort = store.appliedSortSpec(for: .albums)
                            HorizontalAlphabetJumpBar(
                                availableLetters: alphaIndex.availableLetters,
                                countsByLetter: alphaIndex.countsByLetter,
                                activeLetter: activeJumpLetter,
                                fieldBadge: albumsSort.alphabetIndexFieldBadge(for: .albums),
                                palette: palette,
                                compact: compact,
                                descending: albumsSort.direction == .descending
                            ) { letter in
                                _ = triggerJump(to: letter, proxy: scrollProxy, showHUD: false)
                            }
                        }

                        if store.activeSkin == .cassetteDeck {
                            walkmanRackModeBar(count: visibleAlbums.count)
                        }

                        if visibleAlbums.isEmpty {
                            VStack(spacing: 12) {
                                Image(systemName: emptyAlbumIconName)
                                    .font(.system(size: 32))
                                    .foregroundColor(palette.secondaryText.opacity(0.45))
                                Text("当前筛选条件下暂无专辑")
                                    .font(.system(size: 13.5, weight: .medium))
                                    .foregroundColor(palette.secondaryText)
                                if store.libraryFilter.hasActiveFilters || store.libraryFilter.genre != nil || !store.searchQuery.isEmpty {
                                    Button("重置全部筛选") {
                                        store.searchQuery = ""
                                        store.resetLibraryFilter()
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(palette.accent)
                                    .controlSize(.small)
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            LayoutIsolationBarrier {
                                albumShowcaseBody(
                                    visibleAlbums,
                                    alphaIndex: useAlpha ? alphaIndex : nil,
                                    scrollProxy: scrollProxy
                                )
                            }
                        }
                    }

                    if let hud = hudLetter {
                        AlphabetJumpHUDView(
                            letter: hud,
                            count: alphaIndex.countsByLetter[hud] ?? 0,
                            palette: palette
                        )
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                    }
                }
                .background(
                    KeyboardAlphabetJumpMonitor(isEnabled: useAlpha) { letter in
                        triggerJump(to: letter, proxy: scrollProxy, showHUD: true)
                    }
                )
                .onChange(of: session.albumListRenderGeneration) { _, _ in
                    activeJumpLetter = nil
                }
                .onDisappear {
                    hudDismissTask?.cancel()
                }
            }
        }
    }

    private var emptyAlbumIconName: String {
        let descriptor = SkinRegistry.shared.descriptor(for: store.activeSkin)
        return descriptor.usesAlbumRack ? descriptor.iconName : "square.grid.2x2"
    }

    private func walkmanRackModeBar(count: Int) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: "recordingtape")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(palette.accent)
                Text("磁带专辑架（\(count)）")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundColor(palette.secondaryText)
            }
            Spacer()
            HStack(spacing: 2) {
                ForEach(CassetteRackViewMode.allCases) { mode in
                    let active = store.cassetteRackViewMode == mode
                    Button(action: { store.cassetteRackViewMode = mode }) {
                        HStack(spacing: 4) {
                            Image(systemName: mode.iconName)
                                .font(.system(size: 9.5, weight: .semibold))
                            Text(mode.rawValue)
                                .font(.system(size: 10.5, weight: active ? .semibold : .regular))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(active ? palette.accent : Color.clear)
                        .foregroundColor(active ? .white : palette.secondaryText)
                        .cornerRadius(6)
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                }
            }
            .padding(2.5)
            .background(palette.cardSurface)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.border, lineWidth: 0.7))
            .cornerRadius(8)
        }
        .padding(.horizontal, compact ? 16 : 24)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private func openAlbumDetail(_ album: AlbumSummary) {
        session.selectAlbum(album)
    }

    private func scrapeAlbum(_ album: AlbumSummary) {
        session.scrapeAlbum(album)
    }

    @ViewBuilder
    private func albumShowcaseBody(
        _ visibleAlbums: [AlbumSummary],
        alphaIndex: LibraryAlphabetIndex<AlbumSummary>?,
        scrollProxy: ScrollViewProxy
    ) -> some View {
        let hPad: CGFloat = compact ? 16 : 24
        let descriptor = SkinRegistry.shared.descriptor(for: store.activeSkin)
        let bus = store.commandBus
        let renderGen = session.albumListRenderGeneration
        let scrollSig = session.albumScrollOrderSignature(for: store)
        let scrollBridge = ScrollViewPersistenceBridge(
            session: session,
            scrollKey: "albums",
            orderSignature: scrollSig,
            onFallbackScrollToID: { anchorID in
                scrollProxy.scrollTo(anchorID, anchor: .center)
            }
        )
        .frame(width: 1, height: 1)

        switch store.activeSkin {
        case .cassetteDeck:
            switch store.cassetteRackViewMode {
            case .cases:
                let sharedShellImage = CassetteCaseAcrylicTextures.shellImage
                let sharedWearImage = CassetteCaseAcrylicTextures.wearImage
                ScrollView {
                    let cols = [GridItem(.adaptive(minimum: compact ? 132 : 148, maximum: 178), spacing: 16)]
                    LazyVGrid(columns: cols, spacing: 20) {
                        albumGridEntries(visibleAlbums: visibleAlbums, alphaIndex: alphaIndex) { album in
                            let isLoaded = store.currentTrack.map { album.matches(track: $0) } ?? false
                            CassetteCaseAlbumCardView(
                                album: album,
                                isLoaded: isLoaded,
                                palette: palette,
                                shellImage: sharedShellImage,
                                wearImage: sharedWearImage,
                                onPlay: { bus.playAlbum(album, triggerSwap: true) },
                                onSelect: { openAlbumDetail(album) },
                                onScrapeAlbum: { scrapeAlbum(album) }
                            )
                        }
                    }
                    .id(renderGen)
                    .padding(.horizontal, hPad)
                    .padding(.top, 12)
                    .padding(.bottom, 28)
                    .background(alignment: .topLeading) { scrollBridge }
                }

            case .spines:
                ScrollView {
                    let cols = [GridItem(.adaptive(minimum: 42, maximum: 48), spacing: 3)]
                    LazyVGrid(columns: cols, spacing: 14) {
                        albumGridEntries(visibleAlbums: visibleAlbums, alphaIndex: alphaIndex) { album in
                            let isLoaded = store.currentTrack.map { album.matches(track: $0) } ?? false
                            CassetteSpineAlbumCardView(
                                album: album,
                                isLoaded: isLoaded,
                                accent: palette.accent,
                                isLight: palette.isLight,
                                onPlay: { bus.playAlbum(album, triggerSwap: true) },
                                onSelect: { openAlbumDetail(album) },
                                onScrapeAlbum: { scrapeAlbum(album) }
                            )
                        }
                    }
                    .id(renderGen)
                    .padding(.horizontal, hPad)
                    .padding(.top, 16)
                    .padding(.bottom, 28)
                    .background(alignment: .topLeading) { scrollBridge }
                }

            case .list:
                ScrollView {
                    LazyVStack(spacing: 5) {
                        albumGridEntries(visibleAlbums: visibleAlbums, alphaIndex: alphaIndex) { album in
                            let isLoaded = store.currentTrack.map { album.matches(track: $0) } ?? false
                            CassetteListAlbumRowView(
                                album: album,
                                isLoaded: isLoaded,
                                palette: palette,
                                onPlay: { bus.playAlbum(album, triggerSwap: true) },
                                onSelect: { openAlbumDetail(album) },
                                onScrapeAlbum: { scrapeAlbum(album) }
                            )
                        }
                    }
                    .id(renderGen)
                    .padding(.horizontal, hPad)
                    .padding(.top, 8)
                    .padding(.bottom, 28)
                    .background(alignment: .topLeading) { scrollBridge }
                }
            }

        case .cdMuji, .cdDiscman, .cd100:
            ScrollView {
                let cols = [GridItem(.adaptive(minimum: compact ? 132 : 148, maximum: 176), spacing: 14)]
                LazyVGrid(columns: cols, spacing: 16) {
                    albumGridEntries(visibleAlbums: visibleAlbums, alphaIndex: alphaIndex) { album in
                        let isCurrent = store.currentTrack.map { album.matches(track: $0) } ?? false
                        if let cardBuilder = descriptor.makeAlbumCardView {
                            cardBuilder(
                                album,
                                isCurrent,
                                palette,
                                { bus.playAlbum(album, triggerSwap: true) },
                                { openAlbumDetail(album) },
                                { scrapeAlbum(album) }
                            )
                        } else {
                            CDDiscAlbumCardView(
                                album: album,
                                isCurrent: isCurrent,
                                palette: palette,
                                onPlay: { bus.playAlbum(album, triggerSwap: true) },
                                onSelect: { openAlbumDetail(album) },
                                onScrapeAlbum: { scrapeAlbum(album) }
                            )
                        }
                    }
                }
                .id(renderGen)
                .padding(.horizontal, hPad)
                .padding(.top, 12)
                .padding(.bottom, 28)
                .background(alignment: .topLeading) { scrollBridge }
            }

        default:
            if let cardBuilder = descriptor.makeAlbumCardView {
                let isHandheld = store.activeSkin.isHandheld
                let cardMin: CGFloat = isHandheld ? 122 : (compact ? 136 : 158)
                let cardMax: CGFloat = isHandheld ? 146 : (compact ? 168 : 192)
                let colSpacing: CGFloat = isHandheld ? 14 : (compact ? 14 : 20)
                let rowSpacing: CGFloat = isHandheld ? 16 : (compact ? 18 : 22)
                ScrollView {
                    let cols = [GridItem(.adaptive(minimum: cardMin, maximum: cardMax), spacing: colSpacing)]
                    LazyVGrid(columns: cols, spacing: rowSpacing) {
                        albumGridEntries(visibleAlbums: visibleAlbums, alphaIndex: alphaIndex) { album in
                            let isCurrent = store.currentTrack.map { album.matches(track: $0) } ?? false
                            cardBuilder(
                                album,
                                isCurrent,
                                palette,
                                { bus.playAlbum(album, triggerSwap: true) },
                                { openAlbumDetail(album) },
                                { scrapeAlbum(album) }
                            )
                        }
                    }
                    .id(renderGen)
                    .padding(.horizontal, hPad)
                    .padding(.top, 12)
                    .padding(.bottom, 28)
                    .background(alignment: .topLeading) { scrollBridge }
                }
            } else {
                ScrollView {
                    let cardMin: CGFloat = compact ? 136 : 158
                    let cols = [GridItem(.adaptive(minimum: cardMin, maximum: compact ? 168 : 192), spacing: compact ? 14 : 20)]
                    LazyVGrid(columns: cols, spacing: compact ? 18 : 22) {
                        albumGridEntries(visibleAlbums: visibleAlbums, alphaIndex: alphaIndex) { album in
                            AlbumCardItemView(
                                album: album,
                                palette: palette,
                                cardSize: compact ? 140 : 164,
                                onPlay: { bus.playAlbum(album, triggerSwap: true) },
                                onSelect: { openAlbumDetail(album) },
                                onScrapeAlbum: { scrapeAlbum(album) }
                            )
                        }
                    }
                    .id(renderGen)
                    .padding(.horizontal, hPad)
                    .padding(.top, 12)
                    .padding(.bottom, 28)
                    .background(alignment: .topLeading) { scrollBridge }
                }
            }
        }
    }

    @ViewBuilder
    private func albumGridEntries<Card: View>(
        visibleAlbums: [AlbumSummary],
        alphaIndex: LibraryAlphabetIndex<AlbumSummary>?,
        @ViewBuilder card: @escaping (AlbumSummary) -> Card
    ) -> some View {
        if let alphaIndex, !alphaIndex.sections.isEmpty {
            ForEach(alphaIndex.sections) { section in
                Section {
                    ForEach(section.items) { album in
                        card(album)
                            .id(album.id)
                    }
                } header: {
                    AlphabetSectionHeaderView(
                        letter: section.letter,
                        count: section.items.count,
                        palette: palette,
                        compact: compact
                    )
                    .id(AlphabetScrollAnchor.sectionID(section.letter))
                }
            }
        } else {
            ForEach(visibleAlbums) { album in
                card(album)
                    .id(album.id)
            }
        }
    }

    private func albumDetailView(_ album: AlbumSummary) -> some View {
        let albumTracks = session.loadedAlbumTracks
        let first = albumTracks.first
        let bus = store.commandBus
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button(action: { session.selectAlbum(nil) }) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                        Text("返回专辑")
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(palette.primaryText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(palette.cardSurface)
                    .cornerRadius(8)
                }
                .buttonStyle(.plain)
                Spacer()
                Button(action: { store.addToPlaylistTrackIDs = albumTracks.map(\.id) }) {
                    Label("加入歌单", systemImage: "text.badge.plus")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(albumTracks.isEmpty)
            }
            .padding(.horizontal, 24)
            .padding(.top, 12)

            HStack(alignment: .bottom, spacing: 22) {
                AsyncArtworkView(
                    artworkKey: album.sampleArtworkKey,
                    localAudioPath: first?.originType == .local ? first?.filePath : (album.sampleFilePath.isEmpty ? nil : album.sampleFilePath),
                    size: 146,
                    cornerRadius: 14,
                    bucket: .player
                )
                .shadow(color: .black.opacity(0.32), radius: 14, y: 6)

                VStack(alignment: .leading, spacing: 6) {
                    if album.hiResBadge != nil || !album.genre.isEmpty {
                        HStack(spacing: 8) {
                            if let badge = album.hiResBadge {
                                Text("HI-RES · \(badge)")
                                    .font(.system(size: 10, weight: .heavy, design: .monospaced))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color(hex: "#f59e0b").opacity(0.18))
                                    .foregroundColor(Color(hex: "#fbbf24"))
                                    .cornerRadius(5)
                            }
                            if !album.genre.isEmpty {
                                Text(album.genre)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundColor(palette.secondaryText)
                            }
                        }
                    }
                    Text(album.album)
                        .font(.system(size: 24, weight: .bold))
                        .foregroundColor(palette.primaryText)
                        .lineLimit(2)
                    HStack(spacing: 4) {
                        Button(action: { session.openArtistByName(album.albumArtist) }) {
                            Text(album.albumArtist)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundColor(palette.accent)
                                .lineLimit(1)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("查看艺术家「\(album.albumArtist)」主页")

                        Text("· \(album.year > 0 ? "\(String(album.year)) · " : "")\(album.trackCount) 首 · \(formatClock(album.totalDuration))")
                            .font(.system(size: 12.5))
                            .foregroundColor(palette.secondaryText)
                            .lineLimit(1)
                    }

                    HStack(spacing: 10) {
                        Button(action: {
                            if let f = albumTracks.first { bus.playTrack(f, inQueue: albumTracks, triggerSwap: true) }
                        }) {
                            Label("播放专辑", systemImage: "play.fill")
                                .font(.system(size: 12.5, weight: .semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(palette.accent)
                        .disabled(albumTracks.isEmpty)

                        Button(action: {
                            let shuffled = albumTracks.shuffled()
                            if let f = shuffled.first { bus.playTrack(f, inQueue: shuffled, triggerSwap: true) }
                        }) {
                            Label("随机播放", systemImage: "shuffle")
                                .font(.system(size: 12))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.bordered)
                        .disabled(albumTracks.isEmpty)
                    }
                    .padding(.top, 6)
                }
                Spacer()
            }
            .padding(.horizontal, compact ? 16 : 24)
            .padding(.vertical, compact ? 14 : 18)

            TrackListTableView(store: store, tracks: albumTracks, palette: palette, compact: compact, showAlbumColumn: false)
        }
    }
}

/// Isolated album card owning its own hover state so hovering 1 album NEVER diffs the 978-album grid!
private struct AlbumCardItemView: View {
    let album: AlbumSummary
    let palette: SkinPalette
    var cardSize: CGFloat = 164
    let onPlay: () -> Void
    let onSelect: () -> Void
    let onScrapeAlbum: () -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomTrailing) {
                AsyncArtworkView(
                    artworkKey: album.sampleArtworkKey,
                    localAudioPath: album.sampleFilePath.isEmpty ? nil : album.sampleFilePath,
                    remoteCoverURL: album.sampleRemoteURL.flatMap(URL.init(string:)),
                    size: cardSize,
                    cornerRadius: 12
                )
                .shadow(color: .black.opacity(isHovered ? 0.34 : 0.22), radius: isHovered ? 12 : 7, y: isHovered ? 6 : 3)
                .scaleEffect(isHovered ? 1.02 : 1.0)
                .animation(.easeOut(duration: 0.16), value: isHovered)

                if album.isHiRes {
                    VStack {
                        HStack {
                            Spacer()
                            Text(album.primaryFormat == "DSF" || album.primaryFormat == "DFF" ? "DSD" : "24-bit")
                                .font(.system(size: 8.5, weight: .heavy, design: .monospaced))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Color.black.opacity(0.62))
                                .foregroundColor(Color(hex: "#fbbf24"))
                                .cornerRadius(4)
                                .padding(7)
                        }
                        Spacer()
                    }
                }

                if isHovered {
                    Button(action: onPlay) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 34, height: 34)
                            .background(palette.accent)
                            .clipShape(Circle())
                            .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
                    }
                    .buttonStyle(.plain)
                    .padding(9)
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
                }
            }
            .frame(width: cardSize, height: cardSize)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(album.album)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(palette.primaryText)
                        .lineLimit(1)
                    if album.hasRemote && !album.hasLocal {
                        Image(systemName: "icloud")
                            .font(.system(size: 9.5))
                            .foregroundColor(.cyan.opacity(0.85))
                    }
                }
                Text(album.year > 0 ? "\(album.albumArtist) · \(String(album.year))" : album.albumArtist)
                    .font(.system(size: 11.5))
                    .foregroundColor(palette.secondaryText)
                    .lineLimit(1)
            }
        }
        .frame(width: cardSize)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(perform: onSelect)
        .contextMenu {
            Button("播放专辑", action: onPlay)
            Button("查看专辑详情", action: onSelect)
            Divider()
            Button("编辑元信息…", action: onScrapeAlbum)
        }
    }
}

// ============================================================================
// 1b. Skin-Native Album Showcases inside Unified Library (Walkman / CD / Game Boy)
// ============================================================================

/// Process-wide singleton cache for the 2 pre-rendered 3D optical acrylic cassette box textures:
/// - `shell`: Porter-Duff pre-composited polystyrene n=1.59 TIR dark refraction + Fresnel glossy shell (zero `.blendMode`!)
/// - `wear`:  Authentic lived-in polystyrene shelf-slide scratches, micro-swirls, corner rub & dust (GPU sign-flip ±1 per album).
/// Shared across all 2,245+ album cards (~2.5 MB VRAM total, 0 Hz static, zero per-card Canvas/blur).
@MainActor
private enum CassetteCaseAcrylicTextures {
    // Query SkinPlateAssetLoader dynamically (O(1) cached while window is open, automatically freed to 0 B in background low-memory mode).
    static var shellImage: NSImage? {
        SkinPlateAssetLoader.shared.loadPlate(named: "skin_cassette_case_acrylic_shell")?.image
    }
    static var wearImage: NSImage? {
        SkinPlateAssetLoader.shared.loadPlate(named: "skin_cassette_case_acrylic_wear")?.image
    }
}

/// Walkman 3D Molded Clear-Acrylic Norelco Cassette Album Box (`专辑盒` view inside unified Library `专辑`).
/// - Authentic tall portrait retail Norelco cassette box (`0.668:1`) showcasing a heroic full-bleed J-Card album cover,
///   folded left spine with vertical album title, harmonized retail J-Card bottom strip (`STEREO · CrO₂` + iridescent
///   Hi-Res/DSD laser foil seal), and clean external 2-line caption beneath the physical plastic case.
/// - Overlaid with 2 shared pre-rendered 3D optical polystyrene textures (`shell` + GPU-flipped `wear`) for
///   zero-lag 60/120fps scrolling across 2,245+ albums with genuine lived-in injection-molded plastic texture.
private struct CassetteCaseAlbumCardView: View {
    let album: AlbumSummary
    let isLoaded: Bool
    let palette: SkinPalette
    var shellImage: NSImage? = CassetteCaseAcrylicTextures.shellImage
    var wearImage: NSImage? = CassetteCaseAcrylicTextures.wearImage
    let onPlay: () -> Void
    let onSelect: () -> Void
    let onScrapeAlbum: () -> Void

    @State private var isHovered = false

    private struct JCardTheme {
        let spine: Color
        let footerTop: Color
        let footerBot: Color
    }

    private static let jCardThemes: [JCardTheme] = [
        // 0: Deep Sony Cobalt + Midnight Ink
        JCardTheme(spine: Color(hex: "#1f4b82"), footerTop: Color(hex: "#172234"), footerBot: Color(hex: "#0e1522")),
        // 1: Warm Terracotta Umber + Espresso Paper
        JCardTheme(spine: Color(hex: "#a44b2a"), footerTop: Color(hex: "#3a2219"), footerBot: Color(hex: "#21140f")),
        // 2: Vintage Slate Graphite + Obsidian Foil
        JCardTheme(spine: Color(hex: "#414b59"), footerTop: Color(hex: "#1c2028"), footerBot: Color(hex: "#11141a")),
        // 3: Pine Emerald + Deep Forest Ink
        JCardTheme(spine: Color(hex: "#245c53"), footerTop: Color(hex: "#152a27"), footerBot: Color(hex: "#0d1b19")),
        // 4: Iron Crimson Oxide + Claret Paper
        JCardTheme(spine: Color(hex: "#86313a"), footerTop: Color(hex: "#2f171b"), footerBot: Color(hex: "#1c0e11")),
        // 5: Warm Bronze Ochre + Dark Walnut
        JCardTheme(spine: Color(hex: "#785532"), footerTop: Color(hex: "#292018"), footerBot: Color(hex: "#17120e"))
    ]

    private var stableHash: UInt64 {
        var hash: UInt64 = 5381
        for byte in album.id.utf8 {
            hash = ((hash &<< 5) &+ hash) &+ UInt64(byte)
        }
        return hash
    }

    private var theme: JCardTheme {
        Self.jCardThemes[Int(stableHash % UInt64(Self.jCardThemes.count))]
    }

    private var isDSD: Bool {
        album.primaryFormat == "DSF" || album.primaryFormat == "DFF"
    }

    private var wearFlipX: Bool {
        (stableHash & 1) == 1
    }

    private var wearFlipY: Bool {
        ((stableHash >> 1) & 1) == 1
    }

    private var jCardSpecLine: String {
        let grade = isDSD ? "DSD" : (album.isHiRes ? "METAL" : (stableHash % 2 == 0 ? "CrO₂" : "TYPE II"))
        if album.year > 0 {
            return "STEREO · \(grade) · \(String(album.year))"
        }
        return "STEREO · \(grade)"
    }

    private var captionSubtitle: String {
        var parts: [String] = []
        if !album.albumArtist.isEmpty { parts.append(album.albumArtist) }
        if album.year > 0 { parts.append(String(album.year)) }
        parts.append("\(album.trackCount)首")
        return parts.joined(separator: " · ")
    }

    private var tooltipText: String {
        album.albumArtist.isEmpty ? album.album : "\(album.album) — \(album.albumArtist)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Color.clear
                .aspectRatio(0.668, contentMode: .fit)
                .overlay {
                    GeometryReader { geo in
                        norelcoAcrylicBoxBody(size: geo.size)
                    }
                }
                .offset(y: isHovered ? -3 : 0)
                .animation(.easeOut(duration: 0.16), value: isHovered)

            // Crisp external 2-line album caption directly beneath the physical acrylic cassette box
            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 4) {
                    Text(album.album)
                        .font(.system(size: 11.8, weight: isLoaded ? .bold : .semibold))
                        .foregroundColor(isLoaded ? palette.accent : palette.primaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if isLoaded {
                        Spacer(minLength: 2)
                        HStack(spacing: 2.5) {
                            Circle()
                                .fill(palette.accent)
                                .frame(width: 4.5, height: 4.5)
                            Text("播放中")
                                .font(.system(size: 8.2, weight: .bold))
                                .foregroundColor(palette.accent)
                        }
                        .padding(.horizontal, 4.5)
                        .padding(.vertical, 1.2)
                        .background(
                            Capsule(style: .continuous)
                                .fill(palette.accent.opacity(palette.isLight ? 0.13 : 0.20))
                        )
                        .fixedSize()
                    }
                }

                Text(captionSubtitle)
                    .font(.system(size: 10, weight: .regular))
                    .foregroundColor(palette.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(perform: onSelect)
        .help(tooltipText)
        .contextMenu {
            Button("装入磁带播放", action: onPlay)
            Button("查看专辑详情", action: onSelect)
            Divider()
            Button("编辑元信息…", action: onScrapeAlbum)
        }
    }

    @ViewBuilder
    private func norelcoAcrylicBoxBody(size: CGSize) -> some View {
        let w = max(60, size.width)
        let h = max(90, size.height)
        let outerCorner: CGFloat = 5.5
        let outerShape = RoundedRectangle(cornerRadius: outerCorner, style: .continuous)
        let inset: CGFloat = 2.6
        let innerW = max(54, w - inset * 2)
        let innerH = max(84, h - inset * 2)
        let spineW = round(w * 0.156) - inset
        let faceW = max(36, innerW - spineW)
        // Heroic cover height (~70-72% of J-card; gently bounded to <= 1.18x width so square covers never lose faces/titles)
        let coverH = min(round(innerH * 0.72), round(faceW * 1.18))
        let footerH = max(34, innerH - coverH)
        let spineColor = isLoaded ? palette.accent : theme.spine

        ZStack {
            // 1. Recessed dark molded Norelco rear tray base
            outerShape.fill(Color(hex: "#141820"))

            // 2. Printed Retail J-Card Inside Clear Acrylic Shell (Folded Spine + Heroic Big Cover + Harmonized Strip)
            HStack(spacing: 0) {
                // Left Folded J-Card Spine visible behind curved clear-plastic hinge barrel
                ZStack {
                    spineColor
                    Text(album.album.uppercased())
                        .font(.system(size: 6.2, weight: .bold))
                        .tracking(0.55)
                        .foregroundColor(.white.opacity(0.86))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(width: innerH * 0.56)
                        .rotationEffect(.degrees(-90))
                        .frame(width: spineW, height: innerH * 0.56)
                }
                .frame(width: spineW, height: innerH)

                // Right Tall Front J-Card Face
                VStack(spacing: 0) {
                    // Heroic Full-Width Album Artwork
                    AsyncArtworkView(
                        artworkKey: album.sampleArtworkKey,
                        localAudioPath: album.sampleFilePath.isEmpty ? nil : album.sampleFilePath,
                        remoteCoverURL: album.sampleRemoteURL.flatMap(URL.init(string:)),
                        size: max(faceW, coverH),
                        cornerRadius: 0
                    )
                    .frame(width: faceW, height: coverH)
                    .clipped()

                    // Harmonized Retail J-Card Bottom Band (zero generic white app footer!)
                    ZStack {
                        LinearGradient(
                            colors: [theme.footerTop, theme.footerBot],
                            startPoint: .top,
                            endPoint: .bottom
                        )

                        VStack(spacing: 0) {
                            Rectangle()
                                .fill(spineColor)
                                .frame(height: 2.2)

                            Spacer(minLength: 2)

                            HStack(alignment: .center, spacing: 4) {
                                VStack(alignment: .leading, spacing: 1.5) {
                                    Text(album.album)
                                        .font(.system(size: 8.4, weight: .bold))
                                        .foregroundColor(.white.opacity(0.92))
                                        .lineLimit(1)
                                        .truncationMode(.tail)

                                    Text(verbatim: jCardSpecLine)
                                        .font(.system(size: 5.8, weight: .semibold, design: .monospaced))
                                        .foregroundColor(.white.opacity(0.58))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.85)
                                }

                                Spacer(minLength: 2)

                                if album.isHiRes {
                                    // Authentic subtle silver-rainbow round holographic foil seal (Sony Music / BMG tribute)
                                    ZStack {
                                        Circle()
                                            .fill(
                                                AngularGradient(
                                                    colors: [
                                                        Color(hex: "#e2e8f0"),
                                                        Color(hex: "#93c5fd"),
                                                        Color(hex: "#f9a8d4"),
                                                        Color(hex: "#fde68a"),
                                                        Color(hex: "#a7f3d0"),
                                                        Color(hex: "#e2e8f0")
                                                    ],
                                                    center: .center
                                                )
                                            )
                                        Text(isDSD ? "DSD" : "HR")
                                            .font(.system(size: 4.8, weight: .black, design: .monospaced))
                                            .foregroundColor(Color(hex: "#1e293b").opacity(0.86))
                                    }
                                    .frame(width: 15, height: 15)
                                    .overlay(Circle().stroke(Color.white.opacity(0.65), lineWidth: 0.5))
                                } else {
                                    Image(systemName: "recordingtape")
                                        .font(.system(size: 8.5, weight: .medium))
                                        .foregroundColor(.white.opacity(0.44))
                                }
                            }
                            .padding(.horizontal, 6.5)

                            Spacer(minLength: 2)
                        }
                    }
                    .frame(width: faceW, height: footerH)
                }
            }
            .frame(width: innerW, height: innerH)
            .clipShape(RoundedRectangle(cornerRadius: max(2, outerCorner - inset), style: .continuous))

            // 3. Shared Pre-Composited 3D Polystyrene Acrylic Shell (1 single GPU texture, zero `.blendMode`!)
            if let shell = shellImage {
                Image(nsImage: shell)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: w, height: h)
                    .allowsHitTesting(false)
            }

            // 4. Shared Lived-In Polystyrene Scratches & Shelf Scuffs (zero-copy GPU ±1 matrix flip per album hash!)
            if let wear = wearImage {
                Image(nsImage: wear)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: w, height: h)
                    .scaleEffect(x: wearFlipX ? -1 : 1, y: wearFlipY ? -1 : 1)
                    .opacity(palette.isLight ? 0.94 : 0.80)
                    .allowsHitTesting(false)
            }

            // 5. Hover Quick-Play Button (cleanly tucked over bottom-right corner of cover art)
            if isHovered {
                Button(action: onPlay) {
                    Circle()
                        .fill(palette.accent)
                        .frame(width: 28, height: 28)
                        .overlay(
                            Circle()
                                .stroke(Color.white.opacity(0.48), lineWidth: 0.9)
                        )
                        .overlay(
                            Image(systemName: "play.fill")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundColor(.white)
                                .offset(x: 1)
                        )
                        .shadow(color: .black.opacity(0.44), radius: 5, y: 2)
                }
                .buttonStyle(.plain)
                .help("装入磁带播放")
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.trailing, 8)
                .padding(.bottom, footerH + 8)
                .transition(.scale(scale: 0.88).combined(with: .opacity))
            }
        }
        .frame(width: w, height: h)
        .clipShape(outerShape)
        .overlay(
            outerShape
                .stroke(
                    isLoaded
                        ? palette.accent
                        : Color.black.opacity(palette.isLight ? (isHovered ? 0.34 : 0.22) : (isHovered ? 0.65 : 0.48)),
                    lineWidth: isLoaded ? 1.8 : 0.8
                )
                .allowsHitTesting(false)
        )
        // Shadow cast exclusively by opaque RoundedRectangle backing (avoids offscreen alpha-mask rasterization on 900+ cards!)
        .background(
            outerShape
                .fill(Color(hex: "#141820"))
                .shadow(
                    color: Color.black.opacity(
                        palette.isLight
                            ? (isHovered ? 0.26 : 0.18)
                            : (isHovered ? 0.58 : 0.42)
                    ),
                    radius: isHovered ? 10.5 : 6.5,
                    x: 1.5,
                    y: isHovered ? 6 : 4
                )
                .shadow(
                    color: isLoaded ? palette.accent.opacity(palette.isLight ? 0.34 : 0.50) : .clear,
                    radius: isLoaded ? 7 : 0,
                    x: 0,
                    y: isLoaded ? 1.5 : 0
                )
                .allowsHitTesting(false)
        )
    }
}

/// Walkman 90°-Rotated Vertical Cassette Spine with O(1) Continuous Shelf Rail (`竖排带脊`).
/// Strictly 0 Hz static SwiftUI geometry for 60fps 2,263+ album rack scrolling.
private struct CassetteSpineAlbumCardView: View {
    let album: AlbumSummary
    let isLoaded: Bool
    let accent: Color
    let isLight: Bool
    let onPlay: () -> Void
    let onSelect: () -> Void
    let onScrapeAlbum: () -> Void

    @State private var isHovered = false

    private static let vintageSwatches: [Color] = [
        Color(hex: "#22416b"), // Deep cobalt
        Color(hex: "#8c323a"), // Iron oxide crimson
        Color(hex: "#3a4452"), // Slate graphite
        Color(hex: "#245953"), // Pine teal
        Color(hex: "#8c5628"), // Warm ochre-umber
        Color(hex: "#262b34"), // Anodized charcoal
        Color(hex: "#47593a"), // Vintage olive
        Color(hex: "#632c45")  // Muted burgundy
    ]

    private var spineColor: Color {
        var hash: UInt64 = 5381
        for byte in album.id.utf8 {
            hash = ((hash &<< 5) &+ hash) &+ UInt64(byte)
        }
        return Self.vintageSwatches[Int(hash % UInt64(Self.vintageSwatches.count))]
    }

    private var spineTitleText: Text {
        let title: Text = Text(album.album)
            .font(.system(size: 10.5, weight: .bold))
            .foregroundColor(.white)
        guard !album.albumArtist.isEmpty else { return title }
        let artist: Text = Text(verbatim: "  " + album.albumArtist)
            .font(.system(size: 9.5, weight: .medium))
            .foregroundColor(.white.opacity(0.68))
        return Text("\(title)\(artist)")
    }

    private var tooltipText: String {
        album.albumArtist.isEmpty ? album.album : "\(album.album) — \(album.albumArtist)"
    }

    var body: some View {
        VStack(spacing: 0) {
            spineBody
                .offset(y: isLoaded ? -8 : (isHovered ? -6 : 0))
                .animation(.easeOut(duration: 0.15), value: isHovered)
                .animation(.easeOut(duration: 0.20), value: isLoaded)
                .zIndex(1)

            shelfRailSegment
                .zIndex(0)
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(perform: onSelect)
        .help(tooltipText)
        .contextMenu {
            Button("装入磁带播放", action: onPlay)
            Button("查看专辑详情", action: onSelect)
            Divider()
            Button("编辑元信息…", action: onScrapeAlbum)
        }
    }

    private var spineBody: some View {
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)

        return ZStack {
            // Opaque dark base + muted vintage cassette J-card spine pigment
            Color(hex: "#141820")
            LinearGradient(
                colors: [spineColor, spineColor.opacity(0.76)],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(spacing: 0) {
                Spacer()
                    .frame(height: 8)

                // Recessed 26×26 cover mini-window + hover 24×24 play button
                ZStack {
                    AsyncArtworkView(
                        artworkKey: album.sampleArtworkKey,
                        localAudioPath: album.sampleFilePath.isEmpty ? nil : album.sampleFilePath,
                        remoteCoverURL: album.sampleRemoteURL.flatMap(URL.init(string:)),
                        size: 26,
                        cornerRadius: 3
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .strokeBorder(Color.black.opacity(0.45), lineWidth: 0.75)
                            .allowsHitTesting(false)
                    )

                    if isHovered {
                        Button(action: onPlay) {
                            Circle()
                                .fill(accent)
                                .frame(width: 24, height: 24)
                                .overlay(
                                    Circle()
                                        .stroke(Color.white.opacity(0.45), lineWidth: 0.8)
                                )
                                .overlay(
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 9.5, weight: .bold))
                                        .foregroundColor(.white)
                                        .offset(x: 0.8)
                                )
                                .shadow(color: .black.opacity(0.45), radius: 4, y: 1.5)
                        }
                        .buttonStyle(.plain)
                        .help("装入磁带播放")
                        .transition(.scale(scale: 0.85).combined(with: .opacity))
                    }
                }
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                        .fill(Color.black.opacity(0.32))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5)
                        .allowsHitTesting(false)
                )

                // Hairline horizontal color band under cover window
                Rectangle()
                    .fill(isLoaded ? accent : Color(hex: "#F3EFE4").opacity(0.52))
                    .frame(height: 1.5)
                    .padding(.horizontal, 5)
                    .padding(.top, 3.5)
                    .padding(.bottom, 4)

                // 90°-rotated single-line spine typography (zero mid-word wrapping)
                spineTitleText
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(width: 112, height: 24, alignment: .leading)
                    .rotationEffect(.degrees(90))
                    .frame(width: 24, height: 112)

                Spacer(minLength: 2)

                Rectangle()
                    .fill(Color.white.opacity(0.18))
                    .frame(height: 0.5)
                    .padding(.horizontal, 6)

                Text(album.year > 0 ? String(album.year) : "C-60")
                    .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundColor(.white.opacity(0.78))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.top, 3)
                    .padding(.bottom, 6)
            }

            // Layered clear-acrylic Norelco shell highlights, right edge shade & molded top/bottom ridges
            ZStack {
                // Crisp 2pt vertical glass highlight on left edge + subtle right edge shadow
                HStack(spacing: 0) {
                    Rectangle()
                        .fill(Color.white.opacity(isLight ? 0.34 : 0.22))
                        .frame(width: 2)
                    Rectangle()
                        .fill(Color.white.opacity(0.10))
                        .frame(width: 0.5)
                        .padding(.leading, 1)
                    Spacer(minLength: 0)
                    LinearGradient(
                        colors: [.clear, Color.black.opacity(0.36)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: 4)
                }

                // Subtle top/bottom molded acrylic ridge grooves + glowing top stripe when loaded
                VStack(spacing: 0) {
                    if isLoaded {
                        Rectangle()
                            .fill(accent)
                            .frame(height: 2.5)
                            .shadow(color: accent.opacity(0.85), radius: 3, y: 1)
                    } else {
                        VStack(spacing: 0) {
                            Rectangle()
                                .fill(Color.black.opacity(0.35))
                                .frame(height: 0.75)
                            Rectangle()
                                .fill(Color.white.opacity(0.22))
                                .frame(height: 0.5)
                        }
                        .padding(.top, 3.5)
                    }

                    Spacer(minLength: 0)

                    VStack(spacing: 0) {
                        Rectangle()
                            .fill(Color.black.opacity(0.38))
                            .frame(height: 0.75)
                        Rectangle()
                            .fill(Color.white.opacity(0.16))
                            .frame(height: 0.5)
                    }
                    .padding(.bottom, 3)
                }
            }
            .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 186)
        .clipShape(shape)
        .overlay(
            shape
                .strokeBorder(
                    isLoaded
                        ? accent
                        : (isLight
                            ? Color.black.opacity(isHovered ? 0.44 : 0.26)
                            : Color.white.opacity(isHovered ? 0.48 : 0.20)),
                    lineWidth: isLoaded ? 1.5 : 0.85
                )
                .allowsHitTesting(false)
        )
        .shadow(
            color: isLoaded ? accent.opacity(isLight ? 0.34 : 0.48) : .clear,
            radius: isLoaded ? 6 : 0,
            x: 0,
            y: isLoaded ? 1 : 0
        )
        .shadow(
            color: Color.black.opacity(
                isLight
                    ? (isHovered || isLoaded ? 0.26 : 0.16)
                    : (isHovered || isLoaded ? 0.52 : 0.34)
            ),
            radius: isHovered || isLoaded ? 6.5 : 3,
            x: 0,
            y: isHovered || isLoaded ? 5 : 2
        )
    }

    private var shelfRailSegment: some View {
        VStack(spacing: 0) {
            // Stationary 8pt brushed-aluminum (day) / warm-walnut (night) continuous rack rail
            VStack(spacing: 0) {
                Rectangle()
                    .fill(
                        isLight
                            ? Color.white.opacity(0.92)
                            : Color(hex: "#6B584A").opacity(0.45)
                    )
                    .frame(height: 1)

                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: isLight
                                ? [Color(hex: "#DCE3EE"), Color(hex: "#C2CCE0"), Color(hex: "#AAB6CB")]
                                : [Color(hex: "#3E3128"), Color(hex: "#2B221C"), Color(hex: "#1C1612")],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(height: 5.5)

                Rectangle()
                    .fill(
                        isLight
                            ? Color(hex: "#64748B").opacity(0.45)
                            : Color.black.opacity(0.78)
                    )
                    .frame(height: 1.5)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 8)

            // Purely vertical underside cast shadow (seamless horizontal join with zero seam bleed)
            LinearGradient(
                colors: [
                    Color.black.opacity(isLight ? 0.14 : 0.40),
                    Color.clear
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 3)
        }
        .padding(.horizontal, -2)
        .allowsHitTesting(false)
    }
}

/// Walkman Compact Inventory Row (`清单` view inside unified Library `专辑`).
private struct CassetteListAlbumRowView: View {
    let album: AlbumSummary
    let isLoaded: Bool
    let palette: SkinPalette
    let onPlay: () -> Void
    let onSelect: () -> Void
    let onScrapeAlbum: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 10) {
            AsyncArtworkView(
                artworkKey: album.sampleArtworkKey,
                localAudioPath: album.sampleFilePath.isEmpty ? nil : album.sampleFilePath,
                remoteCoverURL: album.sampleRemoteURL.flatMap(URL.init(string:)),
                size: 34,
                cornerRadius: 6
            )

            VStack(alignment: .leading, spacing: 1.5) {
                Text(album.album)
                    .font(.system(size: 12.5, weight: isLoaded ? .semibold : .medium))
                    .foregroundColor(isLoaded ? palette.accent : palette.primaryText)
                    .lineLimit(1)
                Text(album.albumArtist)
                    .font(.system(size: 11))
                    .foregroundColor(palette.secondaryText)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if album.year > 0 {
                Text(String(album.year))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundColor(palette.secondaryText.opacity(0.8))
            }

            Text("\(album.trackCount) 首")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundColor(palette.secondaryText)
                .frame(width: 44, alignment: .trailing)

            Button(action: onPlay) {
                Image(systemName: "play.fill")
                    .font(.system(size: 10.5))
                    .foregroundColor(isHovered || isLoaded ? palette.accent : palette.secondaryText.opacity(0.6))
                    .frame(width: 24, height: 24)
                    .background(isHovered ? palette.accent.opacity(0.14) : Color.clear)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .help("装入磁带播放")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isLoaded ? palette.accent.opacity(0.14) : (isHovered ? palette.cardSurface : Color.clear))
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(perform: onSelect)
        .contextMenu {
            Button("装入磁带播放", action: onPlay)
            Button("查看专辑详情", action: onSelect)
            Divider()
            Button("编辑元信息…", action: onScrapeAlbum)
        }
    }
}

/// CD Player Circular Optical Disc card inside unified Library `专辑`.
private struct CDDiscAlbumCardView: View {
    let album: AlbumSummary
    let isCurrent: Bool
    let palette: SkinPalette
    let onPlay: () -> Void
    let onSelect: () -> Void
    let onScrapeAlbum: () -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                AsyncArtworkView(
                    artworkKey: album.sampleArtworkKey,
                    localAudioPath: album.sampleFilePath.isEmpty ? nil : album.sampleFilePath,
                    remoteCoverURL: album.sampleRemoteURL.flatMap(URL.init(string:)),
                    size: 104,
                    cornerRadius: 52
                )
                .clipShape(CDOpticalAnnulusShape(holeRatio: 0.165), style: FillStyle(eoFill: true))

                // Subtle iridescent optical sheen
                CDOpticalAnnulusShape(holeRatio: 0.165)
                    .fill(
                        AngularGradient(
                            colors: [
                                Color.white.opacity(0.15),
                                Color.cyan.opacity(0.08),
                                Color.clear,
                                Color.pink.opacity(0.08),
                                Color.white.opacity(0.15)
                            ],
                            center: .center
                        ),
                        style: FillStyle(eoFill: true)
                    )
                    .frame(width: 104, height: 104)

                // Acrylic spindle clamping hub
                Circle()
                    .strokeBorder(Color.white.opacity(0.45), lineWidth: 5)
                    .frame(width: 30, height: 30)

                Circle()
                    .strokeBorder(isCurrent ? palette.accent : Color.white.opacity(0.32), lineWidth: isCurrent ? 2.0 : 0.9)
                    .frame(width: 104, height: 104)

                if isHovered {
                    Button(action: onPlay) {
                        Circle()
                            .fill(palette.accent)
                            .frame(width: 34, height: 34)
                            .overlay(
                                Image(systemName: "play.fill")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundColor(.white)
                            )
                            .shadow(color: .black.opacity(0.38), radius: 6, y: 2)
                    }
                    .buttonStyle(.plain)
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
                }
            }
            .frame(width: 104, height: 104)
            .shadow(
                color: isCurrent ? palette.accent.opacity(0.35) : Color.black.opacity(palette.isLight ? 0.16 : 0.42),
                radius: isHovered ? 10 : 6,
                y: 3
            )
            .scaleEffect(isHovered ? 1.03 : 1.0)
            .animation(.easeOut(duration: 0.15), value: isHovered)

            VStack(spacing: 2) {
                Text(album.album)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(isCurrent ? palette.accent : palette.primaryText)
                    .lineLimit(1)
                Text(album.albumArtist)
                    .font(.system(size: 10.5))
                    .foregroundColor(palette.secondaryText)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text("\(album.trackCount) 首")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundColor(palette.secondaryText.opacity(0.85))
                    if let hr = album.hiResBadge {
                        Text(hr)
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .foregroundColor(palette.accent)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 11)
        .padding(.horizontal, 9)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(isCurrent ? palette.accent.opacity(palette.isLight ? 0.11 : 0.16) : palette.cardSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(isCurrent ? palette.accent.opacity(0.65) : palette.border, lineWidth: isCurrent ? 1.2 : 0.8)
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(perform: onSelect)
        .contextMenu {
            Button("放入光盘播放", action: onPlay)
            Button("查看专辑详情", action: onSelect)
            Divider()
            Button("编辑元信息…", action: onScrapeAlbum)
        }
    }
}

// Game Boy 3D Molded Cartridge Cards live in dedicated per-skin files:
// GBDMG01CartridgeCard.swift, GBPocketCartridgeCard.swift, and GBCAtomicCartridgeCard.swift.

// ============================================================================
// 2. Unified Full-Width Artist Browser (Roon / Plexamp / Spotify / QQ Music)
//    Level 1: Full-Width Artist Index (Circular Portrait Grid <-> Compact List)
//    Level 2: Full-Width Artist Profile (`歌曲 | 专辑` Tabs + Local Context Sort)
//    Level 3: Independent Album Detail Page (Clickable 3-Level Breadcrumb)
// ============================================================================

public struct ArtistBrowserView: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject var session: LibrarySessionController
    let palette: SkinPalette
    public var compact: Bool = false

    @State private var activeJumpLetter: String? = nil
    @State private var hudLetter: String? = nil
    @State private var hudDismissTask: Task<Void, Never>? = nil
    @State private var artistListScrollWidth: CGFloat = 0
    @State private var artistListOuterWidth: CGFloat = 0

    @MainActor
    public init(
        store: TapeAmpStore,
        session: LibrarySessionController,
        palette: SkinPalette,
        compact: Bool = false
    ) {
        self.store = store
        self.session = session
        self.palette = palette
        self.compact = compact
    }

    private var showAlphabetBar: Bool {
        store.appliedSortSpec(for: .artists).supportsAlphabetIndex(for: .artists)
            && !session.artistAlphabetIndex.sections.isEmpty
    }

    private func triggerJump(to requested: String, proxy: ScrollViewProxy, showHUD: Bool) -> Bool {
        let index = session.artistAlphabetIndex
        guard let target = AlphabetScrollAnchor.resolveTargetLetter(
            requested: requested,
            availableLetters: index.availableLetters
        ) else {
            return false
        }
        activeJumpLetter = target
        withAnimation(.easeOut(duration: 0.16)) {
            proxy.scrollTo(AlphabetScrollAnchor.sectionID(target), anchor: .top)
        }
        if showHUD {
            hudLetter = target
            hudDismissTask?.cancel()
            hudDismissTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 650_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.18)) {
                    hudLetter = nil
                }
            }
        }
        return true
    }

    public var body: some View {
        if let artist = session.selectedArtist {
            artistDetailStage(artist)
        } else {
            artistIndexStage
        }
    }

    // MARK: - Level 1: Unified Full-Width Artist Index (Circular Grid <-> Compact List)

    private var artistIndexStage: some View {
        let alphaIndex = session.artistAlphabetIndex
        let useAlpha = showAlphabetBar
        let artistsSort = store.appliedSortSpec(for: .artists)
        let showYearMeta = (artistsSort.field == .year)

        return ScrollViewReader { scrollProxy in
            ZStack {
                VStack(spacing: 0) {
                    if useAlpha {
                        HorizontalAlphabetJumpBar(
                            availableLetters: alphaIndex.availableLetters,
                            countsByLetter: alphaIndex.countsByLetter,
                            activeLetter: activeJumpLetter,
                            fieldBadge: artistsSort.alphabetIndexFieldBadge(for: .artists),
                            palette: palette,
                            compact: compact,
                            descending: artistsSort.direction == .descending
                        ) { letter in
                            _ = triggerJump(to: letter, proxy: scrollProxy, showHUD: false)
                        }
                    }

                    if session.filteredArtists.isEmpty {
                        emptyArtistsView
                    } else if session.artistIndexLayoutMode == .grid {
                        LayoutIsolationBarrier {
                            ScrollView {
                                let cardMin: CGFloat = compact ? 106 : 126
                                let cardMax: CGFloat = compact ? 132 : 160
                                let cols = [GridItem(.adaptive(minimum: cardMin, maximum: cardMax), spacing: compact ? 14 : 20)]
                                LazyVGrid(columns: cols, spacing: compact ? 16 : 22) {
                                    if useAlpha {
                                        ForEach(alphaIndex.sections) { section in
                                            Section {
                                                ForEach(section.items) { artist in
                                                    ArtistIndexGridCardView(
                                                        artist: artist,
                                                        avatarSize: compact ? 86 : 112,
                                                        showYearMeta: showYearMeta,
                                                        palette: palette,
                                                        onSelect: { session.selectArtist(artist) },
                                                        onPlay: { session.playArtist(artist) },
                                                        onShuffle: { session.playArtist(artist, shuffled: true) },
                                                        onEditMetadata: {
                                                            let items = store.database.fetchTracks(forArtist: artist.name)
                                                            store.openTagEditor(for: items)
                                                        }
                                                    )
                                                    .id(artist.id)
                                                }
                                            } header: {
                                                AlphabetSectionHeaderView(
                                                    letter: section.letter,
                                                    count: section.items.count,
                                                    palette: palette,
                                                    compact: compact
                                                )
                                                .id(AlphabetScrollAnchor.sectionID(section.letter))
                                            }
                                        }
                                    } else {
                                        ForEach(session.filteredArtists) { artist in
                                            ArtistIndexGridCardView(
                                                artist: artist,
                                                avatarSize: compact ? 86 : 112,
                                                showYearMeta: showYearMeta,
                                                palette: palette,
                                                onSelect: { session.selectArtist(artist) },
                                                onPlay: { session.playArtist(artist) },
                                                onShuffle: { session.playArtist(artist, shuffled: true) },
                                                onEditMetadata: {
                                                    let items = store.database.fetchTracks(forArtist: artist.name)
                                                    store.openTagEditor(for: items)
                                                }
                                            )
                                            .id(artist.id)
                                        }
                                    }
                                }
                                .id(session.artistListRenderGeneration)
                                .padding(.horizontal, compact ? 14 : 24)
                                .padding(.top, compact ? 12 : 16)
                                .padding(.bottom, 28)
                                .background(alignment: .topLeading) {
                                    ScrollViewPersistenceBridge(
                                        session: session,
                                        scrollKey: "artists",
                                        orderSignature: session.artistScrollOrderSignature(for: store),
                                        onFallbackScrollToID: { anchorID in
                                            scrollProxy.scrollTo(anchorID, anchor: .center)
                                        }
                                    )
                                    .frame(width: 1, height: 1)
                                }
                            }
                        }
                    } else {
                        // Compact Full-Width Artist List (with clickable sortable column headers & exact scrollbar alignment!)
                        let listOuterPad: CGFloat = compact ? 10 : 18
                        let rowInnerPad: CGFloat = compact ? 8 : 10
                        let effWidth: CGFloat = artistListScrollWidth > 1 ? artistListScrollWidth : artistListOuterWidth

                        VStack(spacing: 0) {
                            artistListHeaderRow(activeSort: store.activeSortSpec(for: .artists))
                                .padding(.horizontal, listOuterPad + rowInnerPad)
                                .frame(width: effWidth > 1 ? effWidth : nil, alignment: .leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    GeometryReader { geo in
                                        Color.clear
                                            .onAppear {
                                                let w = geo.size.width
                                                if w > 1 && abs(w - artistListOuterWidth) > 0.5 {
                                                    DispatchQueue.main.async { artistListOuterWidth = w }
                                                }
                                            }
                                            .onChange(of: geo.size.width) { _, w in
                                                if w > 1 && abs(w - artistListOuterWidth) > 0.5 {
                                                    DispatchQueue.main.async { artistListOuterWidth = w }
                                                }
                                            }
                                    }
                                )

                            Divider()
                                .opacity(0.18)
                                .padding(.horizontal, listOuterPad + rowInnerPad)
                                .frame(width: effWidth > 1 ? effWidth : nil, alignment: .leading)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            LayoutIsolationBarrier {
                                ScrollView {
                                    LazyVStack(spacing: 3) {
                                        if useAlpha {
                                            ForEach(alphaIndex.sections) { section in
                                                AlphabetSectionHeaderView(
                                                    letter: section.letter,
                                                    count: section.items.count,
                                                    palette: palette,
                                                    compact: compact
                                                )
                                                .id(AlphabetScrollAnchor.sectionID(section.letter))

                                                ForEach(section.items) { artist in
                                                    ArtistIndexListRowView(
                                                        artist: artist,
                                                        palette: palette,
                                                        compact: compact,
                                                        onSelect: { session.selectArtist(artist) },
                                                        onPlay: { session.playArtist(artist) },
                                                        onShuffle: { session.playArtist(artist, shuffled: true) },
                                                        onEditMetadata: {
                                                            let items = store.database.fetchTracks(forArtist: artist.name)
                                                            store.openTagEditor(for: items)
                                                        }
                                                    )
                                                    .id(artist.id)
                                                }
                                            }
                                        } else {
                                            ForEach(session.filteredArtists) { artist in
                                                ArtistIndexListRowView(
                                                    artist: artist,
                                                    palette: palette,
                                                    compact: compact,
                                                    onSelect: { session.selectArtist(artist) },
                                                    onPlay: { session.playArtist(artist) },
                                                    onShuffle: { session.playArtist(artist, shuffled: true) },
                                                    onEditMetadata: {
                                                        let items = store.database.fetchTracks(forArtist: artist.name)
                                                        store.openTagEditor(for: items)
                                                    }
                                                )
                                                .id(artist.id)
                                            }
                                        }
                                    }
                                    .id(session.artistListRenderGeneration)
                                    .padding(.horizontal, listOuterPad)
                                    .padding(.vertical, 8)
                                    .padding(.bottom, 24)
                                    .background(alignment: .topLeading) {
                                        ScrollViewPersistenceBridge(
                                            session: session,
                                            scrollKey: "artists",
                                            orderSignature: session.artistScrollOrderSignature(for: store),
                                            onFallbackScrollToID: { anchorID in
                                                scrollProxy.scrollTo(anchorID, anchor: .center)
                                            },
                                            onViewportWidthChange: { width in
                                                if abs(width - artistListScrollWidth) > 0.5 {
                                                    artistListScrollWidth = width
                                                }
                                            }
                                        )
                                        .frame(width: 1, height: 1)
                                    }
                                }
                            }
                        }
                    }
                }

                if let hud = hudLetter {
                    AlphabetJumpHUDView(
                        letter: hud,
                        count: alphaIndex.countsByLetter[hud] ?? 0,
                        palette: palette
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
            }
            .background(
                KeyboardAlphabetJumpMonitor(isEnabled: useAlpha) { letter in
                    triggerJump(to: letter, proxy: scrollProxy, showHUD: true)
                }
            )
            .onChange(of: session.artistListRenderGeneration) { _, _ in
                activeJumpLetter = nil
            }
            .onDisappear {
                hudDismissTask?.cancel()
            }
        }
    }

    private func artistListHeaderRow(activeSort: LibrarySortSpec) -> some View {
        HStack(spacing: 12) {
            artistListSortableHeader(title: "艺术家（\(session.filteredArtists.count)）", field: .title, activeSort: activeSort, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)

            if !compact {
                artistListSortableHeader(title: "专辑", field: .albumCount, activeSort: activeSort, alignment: .trailing)
                    .frame(width: 68, alignment: .trailing)
                artistListSortableHeader(title: "曲目", field: .trackCount, activeSort: activeSort, alignment: .trailing)
                    .frame(width: 72, alignment: .trailing)
                artistListSortableHeader(title: "作品年份", field: .year, activeSort: activeSort, alignment: .trailing)
                    .frame(width: 76, alignment: .trailing)
            } else {
                artistListSortableHeader(title: "曲目", field: .trackCount, activeSort: activeSort, alignment: .trailing)
                    .frame(width: 56, alignment: .trailing)
            }

            Spacer().frame(width: 16)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundColor(palette.secondaryText)
        .padding(.vertical, 7)
    }

    private func artistListSortableHeader(
        title: String,
        field: LibrarySortField,
        activeSort: LibrarySortSpec,
        alignment: Alignment
    ) -> some View {
        let isActive = (activeSort.field == field)
        return Button(action: {
            store.setSortField(field, for: .artists)
        }) {
            HStack(spacing: 3.5) {
                if alignment == .trailing { Spacer(minLength: 0) }
                Text(title).lineLimit(1)
                if isActive {
                    Image(systemName: activeSort.direction.chevronName)
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundColor(palette.accent)
                }
                if alignment == .leading { Spacer(minLength: 0) }
            }
            .foregroundColor(isActive ? palette.primaryText : palette.secondaryText)
            .font(.system(size: 11, weight: isActive ? .bold : .medium))
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("按「\(field.label(for: .artists))」排序（再次点击翻转升序/降序）")
    }

    private var emptyArtistsView: some View {
        VStack(spacing: 12) {
            Image(systemName: "person.2")
                .font(.system(size: 32))
                .foregroundColor(palette.secondaryText.opacity(0.45))
            Text("当前筛选条件下暂无艺术家")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundColor(palette.secondaryText)
            if store.libraryFilter.hasActiveFilters || store.libraryFilter.genre != nil || !store.searchQuery.isEmpty {
                Button("重置全部筛选") {
                    store.searchQuery = ""
                    store.resetLibraryFilter()
                }
                .buttonStyle(.borderedProminent)
                .tint(palette.accent)
                .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Level 2 & 3: Independent Full-Width Artist Profile (`歌曲 | 专辑`) OR Album Detail Page

    @ViewBuilder
    private func artistDetailStage(_ artist: ArtistSummary) -> some View {
        if let drilledAlbum = session.selectedArtistAlbum {
            artistAlbumDetailPage(artist: artist, album: drilledAlbum)
        } else {
            artistProfilePage(artist)
        }
    }

    private func artistProfilePage(_ artist: ArtistSummary) -> some View {
        let allArtistTracks = session.loadedArtistTracks
        let artistAlbums = session.loadedArtistAlbums
        let bus = store.commandBus
        let hPad: CGFloat = compact ? 14 : 24
        let totalDuration = session.loadedArtistTotalDuration
        let hasHiRes = session.loadedArtistHasHiRes
        let albumCountDisplay = artistAlbums.isEmpty ? artist.albumCount : artistAlbums.count
        let trackCountDisplay = allArtistTracks.isEmpty ? artist.trackCount : allArtistTracks.count

        return VStack(alignment: .leading, spacing: 0) {
            // 0. Top Back Breadcrumb + Active Narrowing Filter Chips (if any inherited from Artist Index)
            HStack(spacing: 8) {
                Button(action: { session.selectArtist(nil) }) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.system(size: 10.5, weight: .semibold))
                        Text("艺术家")
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(palette.primaryText)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background(palette.cardSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("返回艺术家索引 (⌘[ 或 Esc)")

                Spacer(minLength: 4)

                // Show dismissible active filter chips so user always knows if only a filtered subset is displayed
                if let activeGenre = store.libraryFilter.genre {
                    Button(action: { store.applyLibraryFilter { $0.genre = nil } }) {
                        HStack(spacing: 4) {
                            Text("流派：\(activeGenre)")
                            Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                        }
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(palette.accent.opacity(0.15))
                        .foregroundColor(palette.accent)
                        .clipShape(Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("清除流派筛选以查看该艺术家全部作品")
                }

                if store.libraryFilter.specFilter != .all {
                    Button(action: { store.applyLibraryFilter { $0.specFilter = .all } }) {
                        HStack(spacing: 4) {
                            Text(store.libraryFilter.specFilter.rawValue)
                            Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                        }
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(Color(hex: "#f59e0b").opacity(0.16))
                        .foregroundColor(Color(hex: "#fbbf24"))
                        .clipShape(Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("清除音质规格筛选")
                }

                if store.libraryFilter.sourceScope != .all {
                    let scopeName: String = {
                        switch store.libraryFilter.sourceScope {
                        case .all: return ""
                        case .localOnly: return "仅本地"
                        case .source(let sid): return store.remoteSources.first(where: { $0.id == sid })?.name ?? "指定音源"
                        }
                    }()
                    Button(action: { store.applyLibraryFilter { $0.sourceScope = .all } }) {
                        HStack(spacing: 4) {
                            Text("音源：\(scopeName)")
                            Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                        }
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(palette.accent.opacity(0.15))
                        .foregroundColor(palette.accent)
                        .clipShape(Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("清除音源范围筛选")
                }
            }
            .padding(.horizontal, hPad)
            .padding(.top, compact ? 10 : 12)

            // 1. Compact Full-Width Artist Hero Header
            HStack(alignment: .center, spacing: compact ? 12 : 18) {
                AsyncArtworkView(
                    artworkKey: artist.sampleArtworkKey,
                    localAudioPath: artist.sampleFilePath.isEmpty ? nil : artist.sampleFilePath,
                    remoteCoverURL: artist.sampleRemoteURL.flatMap(URL.init(string:)),
                    size: compact ? 62 : 82,
                    cornerRadius: compact ? 31 : 41,
                    bucket: .player
                )
                .shadow(color: .black.opacity(0.26), radius: 9, y: 3)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(artist.name)
                            .font(.system(size: compact ? 18 : 24, weight: .bold))
                            .foregroundColor(palette.primaryText)
                            .lineLimit(1)

                        if hasHiRes {
                            Text("HI-RES")
                                .font(.system(size: 9, weight: .heavy, design: .monospaced))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Color(hex: "#f59e0b").opacity(0.18))
                                .foregroundColor(Color(hex: "#fbbf24"))
                                .cornerRadius(4)
                        }
                    }

                    Text("\(albumCountDisplay) 张专辑 · \(trackCountDisplay) 首曲目\(totalDuration > 0 ? " · 共 \(formatClock(totalDuration))" : "")")
                        .font(.system(size: 12))
                        .foregroundColor(palette.secondaryText)

                    HStack(spacing: 6) {
                        Button(action: {
                            if let f = allArtistTracks.first {
                                bus.playTrack(f, inQueue: allArtistTracks, triggerSwap: true)
                            }
                        }) {
                            Label(store.activeRightPanel != nil ? "播放" : "播放全部", systemImage: "play.fill")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(palette.accent)
                        .controlSize(.small)
                        .fixedSize()
                        .disabled(allArtistTracks.isEmpty)

                        Button(action: {
                            let shuffled = allArtistTracks.shuffled()
                            if let f = shuffled.first {
                                bus.playTrack(f, inQueue: shuffled, triggerSwap: true)
                            }
                        }) {
                            Label(store.activeRightPanel != nil ? "随机" : "随机播放", systemImage: "shuffle")
                                .font(.system(size: 11.5))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .fixedSize()
                        .disabled(allArtistTracks.isEmpty)

                        Button(action: { store.addToPlaylistTrackIDs = allArtistTracks.map(\.id) }) {
                            Label(store.activeRightPanel != nil ? "歌单" : "加入歌单", systemImage: "text.badge.plus")
                                .font(.system(size: 11.5))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .fixedSize()
                        .disabled(allArtistTracks.isEmpty)
                    }
                    .padding(.top, 3)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, hPad)
            .padding(.top, compact ? 10 : 12)
            .padding(.bottom, 10)

            // 2. Dual Tab Bar (`歌曲` | `专辑`) + Context-Scoped Local Sort Capsule & Layout Switcher
            HStack(spacing: 20) {
                ForEach(ArtistDetailTab.allCases) { tab in
                    let active = session.selectedArtistTab == tab
                    let countText = (tab == .tracks) ? "\(trackCountDisplay)" : "\(albumCountDisplay)"
                    Button(action: {
                        session.selectArtistTab(tab)
                    }) {
                        VStack(spacing: 6) {
                            HStack(spacing: 5) {
                                Text(tab.rawValue)
                                    .font(.system(size: 13.5, weight: active ? .bold : .medium))
                                    .foregroundColor(active ? palette.primaryText : palette.secondaryText)
                                Text(countText)
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .foregroundColor(active ? palette.accent : palette.secondaryText.opacity(0.75))
                            }
                            Capsule()
                                .fill(active ? palette.accent : Color.clear)
                                .frame(height: 2.5)
                        }
                        .padding(.horizontal, 4)
                        .padding(.top, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                }

                Spacer()

                // Local Sort Controls strictly scoped to the active Artist Tab (zero ambiguity!)
                HStack(spacing: 8) {
                    if session.selectedArtistTab == .tracks {
                        LibrarySortCapsuleButton(
                            store: store,
                            context: .artistTracks,
                            palette: palette,
                            compact: compact
                        )
                    } else {
                        LibrarySortCapsuleButton(
                            store: store,
                            context: .artistAlbums,
                            palette: palette,
                            compact: compact
                        )

                        // NetEase-style 2-mode view switcher (`网格` | `清单`) when browsing Albums tab
                        HStack(spacing: 2) {
                            ForEach(ArtistAlbumLayoutMode.allCases) { mode in
                                let active = session.artistAlbumLayoutMode == mode
                                Button(action: {
                                    session.artistAlbumLayoutMode = mode
                                }) {
                                    Image(systemName: mode.iconName)
                                        .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                                        .foregroundColor(active ? (palette.isLCDMonochrome ? palette.invertedHighlightText : .white) : palette.secondaryText)
                                        .frame(width: 28, height: 22)
                                        .background(
                                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                                .fill(active ? (palette.isLCDMonochrome ? palette.invertedHighlightBg : palette.accent) : Color.clear)
                                        )
                                        .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                                }
                                .buttonStyle(.plain)
                                .help(mode == .grid ? "封面网格视图" : "紧凑清单视图")
                            }
                        }
                        .padding(2.5)
                        .background(palette.cardSurface)
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(palette.border, lineWidth: 0.7))
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                }
                .padding(.bottom, 4)
            }
            .padding(.horizontal, hPad)
            .overlay(Rectangle().fill(palette.border.opacity(0.65)).frame(height: 1), alignment: .bottom)

            // 3. Full-Height Dedicated Tab Content
            switch session.selectedArtistTab {
            case .tracks:
                if session.isLoadingArtistDetail && allArtistTracks.isEmpty {
                    VStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("正在加载全部歌曲…")
                            .font(.system(size: 12))
                            .foregroundColor(palette.secondaryText)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    TrackListTableView(
                        store: store,
                        tracks: allArtistTracks,
                        palette: palette,
                        compact: compact,
                        sortContext: .artistTracks,
                        activeSortSpec: store.activeSortSpec(for: .artistTracks),
                        onSortColumn: { field in
                            store.setSortField(field, for: .artistTracks)
                        },
                        renderGeneration: session.artistTrackRenderGeneration
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

            case .albums:
                if session.isLoadingArtistDetail && artistAlbums.isEmpty {
                    VStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("正在加载全部专辑…")
                            .font(.system(size: 12))
                            .foregroundColor(palette.secondaryText)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if artistAlbums.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "square.grid.2x2")
                            .font(.system(size: 28))
                            .foregroundColor(palette.secondaryText.opacity(0.45))
                        Text("当前筛选条件下暂无专辑")
                            .font(.system(size: 13))
                            .foregroundColor(palette.secondaryText)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if session.artistAlbumLayoutMode == .grid {
                    LayoutIsolationBarrier {
                        ScrollViewReader { artistAlbumProxy in
                            ScrollView {
                                let cardMin: CGFloat = compact ? 122 : 148
                                let cardMax: CGFloat = compact ? 152 : 186
                                let cols = [GridItem(.adaptive(minimum: cardMin, maximum: cardMax), spacing: compact ? 14 : 20)]
                                LazyVGrid(columns: cols, spacing: compact ? 16 : 22) {
                                    ForEach(artistAlbums) { album in
                                        ArtistAlbumGridCardView(
                                            album: album,
                                            cardSize: compact ? 126 : 154,
                                            isPlayingAlbum: (store.currentTrack.map { album.matches(track: $0) } ?? false) && store.playbackState == .playing,
                                            palette: palette,
                                            onOpenAlbum: { session.openArtistAlbum(album) },
                                            onPlayAlbum: { playArtistAlbum(album) },
                                            onScrapeAlbum: { session.scrapeAlbum(album) }
                                        )
                                        .id(album.id)
                                    }
                                }
                                .id("artist-albums-grid-\(artist.id)-\(session.artistAlbumRenderGeneration)")
                                .padding(.horizontal, hPad)
                                .padding(.top, 14)
                                .padding(.bottom, 28)
                                .background(alignment: .topLeading) {
                                    ScrollViewPersistenceBridge(
                                        session: session,
                                        scrollKey: "artist-albums-\(artist.id)",
                                        orderSignature: session.artistAlbumsScrollOrderSignature(for: store, artistID: artist.id),
                                        onFallbackScrollToID: { anchorID in
                                            artistAlbumProxy.scrollTo(anchorID, anchor: .center)
                                        }
                                    )
                                    .frame(width: 1, height: 1)
                                }
                            }
                        }
                    }
                } else {
                    LayoutIsolationBarrier {
                        ScrollViewReader { artistAlbumProxy in
                            ScrollView {
                                LazyVStack(spacing: 4) {
                                    ForEach(artistAlbums) { album in
                                        ArtistAlbumListRowView(
                                            album: album,
                                            isCurrentAlbum: store.currentTrack.map { album.matches(track: $0) } ?? false,
                                            isPlaying: store.playbackState == .playing,
                                            palette: palette,
                                            compact: compact,
                                            onOpenAlbum: { session.openArtistAlbum(album) },
                                            onPlayAlbum: { playArtistAlbum(album) },
                                            onScrapeAlbum: { session.scrapeAlbum(album) }
                                        )
                                        .id(album.id)
                                    }
                                }
                                .id("artist-albums-list-\(artist.id)-\(session.artistAlbumRenderGeneration)")
                                .padding(.horizontal, compact ? 10 : 18)
                                .padding(.top, 10)
                                .padding(.bottom, 28)
                                .background(alignment: .topLeading) {
                                    ScrollViewPersistenceBridge(
                                        session: session,
                                        scrollKey: "artist-albums-\(artist.id)",
                                        orderSignature: session.artistAlbumsScrollOrderSignature(for: store, artistID: artist.id),
                                        onFallbackScrollToID: { anchorID in
                                            artistAlbumProxy.scrollTo(anchorID, anchor: .center)
                                        }
                                    )
                                    .frame(width: 1, height: 1)
                                }
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Independent Album Detail Page opened inside the Artist view (Clickable 3-level breadcrumb: `艺术家 › 艺人 › 专辑`).
    private func artistAlbumDetailPage(
        artist: ArtistSummary,
        album: AlbumSummary
    ) -> some View {
        let albumTracks = session.loadedArtistAlbumTracks
        let first = albumTracks.first
        let bus = store.commandBus
        let hPad: CGFloat = compact ? 14 : 24

        return VStack(spacing: 0) {
            // Top 3-Level Clickable Breadcrumb Bar (`艺术家 › 周杰伦 › 十一月的萧邦`)
            HStack(spacing: 7) {
                Button(action: { session.selectArtist(nil) }) {
                    HStack(spacing: 4) {
                        Image(systemName: "person.2")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("艺术家")
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(palette.secondaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4.5)
                    .background(palette.cardSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("返回艺术家索引")

                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(palette.secondaryText.opacity(0.55))

                Button(action: { session.closeArtistAlbum() }) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10, weight: .semibold))
                        Text(artist.name)
                            .lineLimit(1)
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(palette.primaryText)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background(palette.cardSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("返回「\(artist.name)」专辑列表 (⌘[)")

                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(palette.secondaryText.opacity(0.55))

                Text(album.album)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(palette.secondaryText)
                    .lineLimit(1)

                Spacer()

                Button(action: { store.addToPlaylistTrackIDs = albumTracks.map(\.id) }) {
                    Label("加入歌单", systemImage: "text.badge.plus")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(albumTracks.isEmpty)
            }
            .padding(.horizontal, hPad)
            .padding(.top, 12)

            // Album Detail Hero
            HStack(alignment: .bottom, spacing: compact ? 14 : 20) {
                AsyncArtworkView(
                    artworkKey: album.sampleArtworkKey,
                    localAudioPath: first?.originType == .local ? first?.filePath : (album.sampleFilePath.isEmpty ? nil : album.sampleFilePath),
                    remoteCoverURL: album.sampleRemoteURL.flatMap(URL.init(string:)),
                    size: compact ? 104 : 138,
                    cornerRadius: 12,
                    bucket: .player
                )
                .shadow(color: .black.opacity(0.30), radius: 12, y: 5)

                VStack(alignment: .leading, spacing: 6) {
                    if album.hiResBadge != nil || !album.genre.isEmpty {
                        HStack(spacing: 8) {
                            if let badge = album.hiResBadge {
                                Text("HI-RES · \(badge)")
                                    .font(.system(size: 10, weight: .heavy, design: .monospaced))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color(hex: "#f59e0b").opacity(0.18))
                                    .foregroundColor(Color(hex: "#fbbf24"))
                                    .cornerRadius(5)
                            }
                            if !album.genre.isEmpty {
                                Text(album.genre)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundColor(palette.secondaryText)
                            }
                        }
                    }

                    Text(album.album)
                        .font(.system(size: compact ? 19 : 23, weight: .bold))
                        .foregroundColor(palette.primaryText)
                        .lineLimit(2)

                    Text("\(album.albumArtist) · \(album.year > 0 ? "\(String(album.year)) · " : "")\(album.trackCount) 首 · \(formatClock(album.totalDuration))")
                        .font(.system(size: 12))
                        .foregroundColor(palette.secondaryText)

                    HStack(spacing: 10) {
                        Button(action: {
                            if let f = albumTracks.first {
                                bus.playTrack(f, inQueue: albumTracks, triggerSwap: true)
                            }
                        }) {
                            Label("播放专辑", systemImage: "play.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(palette.accent)
                        .disabled(albumTracks.isEmpty)

                        Button(action: {
                            let shuffled = albumTracks.shuffled()
                            if let f = shuffled.first {
                                bus.playTrack(f, inQueue: shuffled, triggerSwap: true)
                            }
                        }) {
                            Label("随机播放", systemImage: "shuffle")
                                .font(.system(size: 11.5))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 5)
                        }
                        .buttonStyle(.bordered)
                        .disabled(albumTracks.isEmpty)
                    }
                    .padding(.top, 4)
                }
                Spacer()
            }
            .padding(.horizontal, hPad)
            .padding(.vertical, compact ? 12 : 16)

            if session.isLoadingArtistDetail && albumTracks.isEmpty {
                VStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在加载专辑曲目…")
                        .font(.system(size: 12))
                        .foregroundColor(palette.secondaryText)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                TrackListTableView(
                    store: store,
                    tracks: albumTracks,
                    palette: palette,
                    compact: compact,
                    showAlbumColumn: false,
                    renderGeneration: session.trackListRenderGeneration
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Plays an album directly from already-loaded artist tracks (0 SQLite calls on main thread) with fallback to async `playAlbum`.
    private func playArtistAlbum(_ album: AlbumSummary) {
        let inMemory = session.loadedArtistTracks
            .filter { album.matches(track: $0) }
            .sorted { a, b in
                if a.discNumber != b.discNumber { return a.discNumber < b.discNumber }
                if a.trackNumber != b.trackNumber { return a.trackNumber < b.trackNumber }
                return a.title < b.title
            }
        if let first = inMemory.first {
            store.commandBus.playTrack(first, inQueue: inMemory, triggerSwap: true)
        } else {
            store.commandBus.playAlbum(album, triggerSwap: true)
        }
    }
}

/// Roon / Plexamp-style circular portrait artist card for the full-width Artist Index Grid.
private struct ArtistIndexGridCardView: View {
    let artist: ArtistSummary
    let avatarSize: CGFloat
    let showYearMeta: Bool
    let palette: SkinPalette
    let onSelect: () -> Void
    let onPlay: () -> Void
    let onShuffle: () -> Void
    let onEditMetadata: () -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(spacing: 9) {
            ZStack {
                AsyncArtworkView(
                    artworkKey: artist.sampleArtworkKey,
                    localAudioPath: artist.sampleFilePath.isEmpty ? nil : artist.sampleFilePath,
                    remoteCoverURL: artist.sampleRemoteURL.flatMap(URL.init(string:)),
                    size: avatarSize,
                    cornerRadius: avatarSize * 0.5
                )
                .overlay(
                    Circle()
                        .strokeBorder(
                            isHovered ? palette.accent.opacity(0.85) : palette.border.opacity(0.45),
                            lineWidth: isHovered ? 2.0 : 0.8
                        )
                )
                .background(
                    Circle()
                        .fill(palette.cardSurface)
                        .shadow(
                            color: .black.opacity(isHovered ? 0.34 : 0.22),
                            radius: isHovered ? 11 : 6,
                            y: isHovered ? 5 : 3
                        )
                )

                if isHovered {
                    Circle()
                        .fill(Color.black.opacity(0.28))
                        .frame(width: avatarSize, height: avatarSize)
                        .allowsHitTesting(false)

                    Button(action: onPlay) {
                        Image(systemName: "play.fill")
                            .font(.system(size: avatarSize > 100 ? 15 : 13, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: avatarSize > 100 ? 40 : 34, height: avatarSize > 100 ? 40 : 34)
                            .background(palette.accent.opacity(0.94))
                            .clipShape(Circle())
                            .contentShape(Circle())
                            .shadow(color: .black.opacity(0.40), radius: 7, y: 2)
                    }
                    .buttonStyle(.plain)
                    .help("立即播放该艺术家曲目")
                    .transition(.opacity.combined(with: .scale(scale: 0.86)))
                }
            }
            .frame(width: avatarSize, height: avatarSize)
            .scaleEffect(isHovered ? 1.03 : 1.0)
            .animation(.easeOut(duration: 0.14), value: isHovered)

            VStack(spacing: 2.5) {
                Text(artist.name)
                    .font(.system(size: avatarSize > 100 ? 13 : 12, weight: .semibold))
                    .foregroundColor(isHovered ? palette.accent : palette.primaryText)
                    .lineLimit(1)

                if showYearMeta && artist.latestYear > 0 {
                    Text("\(String(artist.latestYear)) · \(artist.albumCount) 专辑 · \(artist.trackCount) 首")
                        .font(.system(size: 10.5))
                        .foregroundColor(palette.secondaryText)
                        .lineLimit(1)
                } else {
                    Text("\(artist.albumCount) 专辑 · \(artist.trackCount) 首")
                        .font(.system(size: 10.5))
                        .foregroundColor(palette.secondaryText)
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isHovered ? palette.cardSurface.opacity(0.75) : Color.clear)
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(perform: onSelect)
        .contextMenu {
            Button("查看艺术家主页", action: onSelect)
            Button("播放全部曲目", action: onPlay)
            Button("随机播放", action: onShuffle)
            Divider()
            Button("编辑元信息…", action: onEditMetadata)
        }
    }
}

/// Audirvāna / Finder-style full-width compact artist row for fast scanning of 800+ artists.
private struct ArtistIndexListRowView: View {
    let artist: ArtistSummary
    let palette: SkinPalette
    let compact: Bool
    let onSelect: () -> Void
    let onPlay: () -> Void
    let onShuffle: () -> Void
    let onEditMetadata: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                AsyncArtworkView(
                    artworkKey: artist.sampleArtworkKey,
                    localAudioPath: artist.sampleFilePath.isEmpty ? nil : artist.sampleFilePath,
                    remoteCoverURL: artist.sampleRemoteURL.flatMap(URL.init(string:)),
                    size: 38,
                    cornerRadius: 19
                )
                if isHovered {
                    Circle()
                        .fill(Color.black.opacity(0.40))
                    Button(action: onPlay) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 24, height: 24)
                            .background(palette.accent)
                            .clipShape(Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("播放该艺术家")
                }
            }
            .frame(width: 38, height: 38)

            VStack(alignment: .leading, spacing: 2) {
                Text(artist.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(isHovered ? palette.accent : palette.primaryText)
                    .lineLimit(1)
                if compact {
                    Text("\(artist.albumCount) 专辑\(artist.latestYear > 0 ? " · \(String(artist.latestYear))" : "")")
                        .font(.system(size: 10.5))
                        .foregroundColor(palette.secondaryText)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !compact {
                Text("\(artist.albumCount) 张")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundColor(palette.secondaryText)
                    .frame(width: 68, alignment: .trailing)

                Text("\(artist.trackCount) 首")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundColor(palette.secondaryText)
                    .frame(width: 72, alignment: .trailing)

                Text(artist.latestYear > 0 ? String(artist.latestYear) : "—")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundColor(palette.secondaryText.opacity(0.85))
                    .frame(width: 76, alignment: .trailing)
            } else {
                Text("\(artist.trackCount) 首")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(palette.secondaryText)
                    .frame(width: 56, alignment: .trailing)
            }

            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(palette.secondaryText.opacity(isHovered ? 0.85 : 0.35))
                .frame(width: 16, alignment: .trailing)
        }
        .padding(.horizontal, compact ? 8 : 10)
        .frame(height: 52)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isHovered ? palette.cardSurface : Color.clear)
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(perform: onSelect)
        .contextMenu {
            Button("查看艺术家主页", action: onSelect)
            Button("播放全部曲目", action: onPlay)
            Button("随机播放", action: onShuffle)
            Divider()
            Button("编辑元信息…", action: onEditMetadata)
        }
    }
}

/// QQ-Music / NetEase-style Album Grid Card inside Artist's `专辑` Tab:
/// - Single click opens independent Album Detail Page (zero scrolling down!)
/// - Centered hover Play button (or double-click) plays the album directly in-place
/// - Bottom-left track-count badge (`12 首`) + top-right Hi-Res pill
private struct ArtistAlbumGridCardView: View {
    let album: AlbumSummary
    let cardSize: CGFloat
    let isPlayingAlbum: Bool
    let palette: SkinPalette
    let onOpenAlbum: () -> Void
    let onPlayAlbum: () -> Void
    let onScrapeAlbum: () -> Void

    @State private var isHovered = false
    @State private var lastTapTime: CFAbsoluteTime = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                AsyncArtworkView(
                    artworkKey: album.sampleArtworkKey,
                    localAudioPath: album.sampleFilePath.isEmpty ? nil : album.sampleFilePath,
                    remoteCoverURL: album.sampleRemoteURL.flatMap(URL.init(string:)),
                    size: cardSize,
                    cornerRadius: 11
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(isPlayingAlbum ? palette.accent : palette.border.opacity(0.45), lineWidth: isPlayingAlbum ? 2 : 0.7)
                )
                .shadow(color: .black.opacity(isHovered ? 0.34 : 0.20), radius: isHovered ? 12 : 6, y: isHovered ? 5 : 3)

                if isHovered || isPlayingAlbum {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.black.opacity(isHovered ? 0.28 : 0.16))
                        .allowsHitTesting(false)
                }

                // Top-right Hi-Res badge
                if album.isHiRes {
                    VStack {
                        HStack {
                            Spacer()
                            Text(album.primaryFormat == "DSF" || album.primaryFormat == "DFF" ? "DSD" : "24-bit")
                                .font(.system(size: 8.5, weight: .heavy, design: .monospaced))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Color.black.opacity(0.65))
                                .foregroundColor(Color(hex: "#fbbf24"))
                                .cornerRadius(4)
                                .padding(7)
                        }
                        Spacer()
                    }
                    .allowsHitTesting(false)
                }

                // Bottom-left track-count badge (QQ Music Fig. 4 style)
                VStack {
                    Spacer()
                    HStack {
                        Text("\(album.trackCount) 首")
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundColor(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.black.opacity(0.62))
                            .cornerRadius(5)
                            .padding(7)
                        Spacer()
                    }
                }
                .allowsHitTesting(false)

                // Centered large Play button on hover (QQ Music Fig. 4 style)
                if isHovered {
                    Button(action: onPlayAlbum) {
                        Image(systemName: isPlayingAlbum ? "waveform" : "play.fill")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 42, height: 42)
                            .background(palette.accent.opacity(0.94))
                            .clipShape(Circle())
                            .contentShape(Circle())
                            .shadow(color: .black.opacity(0.42), radius: 8, y: 3)
                    }
                    .buttonStyle(.plain)
                    .help("立即播放整张专辑")
                    .transition(.opacity.combined(with: .scale(scale: 0.86)))
                }
            }
            .frame(width: cardSize, height: cardSize)

            VStack(alignment: .leading, spacing: 2) {
                Text(album.album)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(isPlayingAlbum ? palette.accent : palette.primaryText)
                    .lineLimit(1)
                Text(album.year > 0 ? String(album.year) : (album.genre.isEmpty ? album.primaryFormat : album.genre))
                    .font(.system(size: 11))
                    .foregroundColor(palette.secondaryText)
                    .lineLimit(1)
            }
        }
        .frame(width: cardSize)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture {
            let now = CFAbsoluteTimeGetCurrent()
            if now - lastTapTime <= NSEvent.doubleClickInterval {
                lastTapTime = 0
                onPlayAlbum()
            } else {
                lastTapTime = now
                onOpenAlbum()
            }
        }
        .contextMenu {
            Button("查看专辑详情", action: onOpenAlbum)
            Button("播放此专辑", action: onPlayAlbum)
            Divider()
            Button("编辑元信息…", action: onScrapeAlbum)
        }
    }
}

/// NetEase-style Compact Album List Row (Fig. 6) inside Artist's `专辑` Tab for fast scanning of 40–150+ albums.
private struct ArtistAlbumListRowView: View {
    let album: AlbumSummary
    let isCurrentAlbum: Bool
    let isPlaying: Bool
    let palette: SkinPalette
    let compact: Bool
    let onOpenAlbum: () -> Void
    let onPlayAlbum: () -> Void
    let onScrapeAlbum: () -> Void

    @State private var isHovered = false
    @State private var lastTapTime: CFAbsoluteTime = 0

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                AsyncArtworkView(
                    artworkKey: album.sampleArtworkKey,
                    localAudioPath: album.sampleFilePath.isEmpty ? nil : album.sampleFilePath,
                    remoteCoverURL: album.sampleRemoteURL.flatMap(URL.init(string:)),
                    size: 46,
                    cornerRadius: 7
                )
                if isHovered {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.black.opacity(0.36))
                    Button(action: onPlayAlbum) {
                        Image(systemName: (isCurrentAlbum && isPlaying) ? "waveform" : "play.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 28, height: 28)
                            .background(palette.accent)
                            .clipShape(Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(width: 46, height: 46)

            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 6) {
                    Text(album.album)
                        .font(.system(size: 13, weight: isCurrentAlbum ? .bold : .semibold))
                        .foregroundColor(isCurrentAlbum ? palette.accent : palette.primaryText)
                        .lineLimit(1)

                    if let badge = album.hiResBadge {
                        Text(badge)
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color(hex: "#f59e0b").opacity(0.16))
                            .foregroundColor(Color(hex: "#fbbf24"))
                            .cornerRadius(4)
                    }
                }

                if compact {
                    Text("\(album.trackCount) 首\(album.year > 0 ? " · \(String(album.year))" : "")")
                        .font(.system(size: 11))
                        .foregroundColor(palette.secondaryText)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !compact {
                Text("\(album.trackCount) 首")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundColor(palette.secondaryText)
                    .frame(width: 56, alignment: .trailing)

                Text(album.year > 0 ? "发行年份：\(String(album.year))" : "—")
                    .font(.system(size: 11.5))
                    .foregroundColor(palette.secondaryText)
                    .frame(width: 110, alignment: .trailing)

                Text(formatClock(album.totalDuration))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(palette.secondaryText.opacity(0.85))
                    .frame(width: 48, alignment: .trailing)
            }

            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(palette.secondaryText.opacity(isHovered ? 0.85 : 0.35))
        }
        .padding(.horizontal, 10)
        .frame(height: 60)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isCurrentAlbum ? palette.accent.opacity(0.10) : (isHovered ? palette.cardSurface : Color.clear))
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture {
            let now = CFAbsoluteTimeGetCurrent()
            if now - lastTapTime <= NSEvent.doubleClickInterval {
                lastTapTime = 0
                onPlayAlbum()
            } else {
                lastTapTime = now
                onOpenAlbum()
            }
        }
        .contextMenu {
            Button("查看专辑详情", action: onOpenAlbum)
            Button("播放此专辑", action: onPlayAlbum)
            Divider()
            Button("编辑元信息…", action: onScrapeAlbum)
        }
    }
}

// ============================================================================
// 3. Playlist Detail View (2×2 Mosaic Cover + Custom & Smart Controls)
// ============================================================================

public struct PlaylistDetailView: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject var session: LibrarySessionController
    public let playlist: PlaylistRecord?
    public let smartPlaylist: SmartPlaylistRecord?
    public let tracks: [TrackRecord]
    public let palette: SkinPalette
    public var compact: Bool = false

    @MainActor
    public init(
        store: TapeAmpStore,
        session: LibrarySessionController,
        playlist: PlaylistRecord?,
        smartPlaylist: SmartPlaylistRecord?,
        tracks: [TrackRecord],
        palette: SkinPalette,
        compact: Bool = false
    ) {
        self.store = store
        self.session = session
        self.playlist = playlist
        self.smartPlaylist = smartPlaylist
        self.tracks = tracks
        self.palette = palette
        self.compact = compact
    }

    public var body: some View {
        let title = playlist?.name ?? smartPlaylist?.name ?? "歌单"
        let isSmart = smartPlaylist != nil
        let bus = store.commandBus
        let keys: [String] = {
            if let p = playlist, !p.mosaicArtworkKeys.isEmpty { return p.mosaicArtworkKeys }
            var unique: [String] = []
            for t in tracks where !t.artworkKey.isEmpty {
                if !unique.contains(t.artworkKey) { unique.append(t.artworkKey) }
                if unique.count == 4 { break }
            }
            return unique
        }()

        VStack(spacing: 0) {
            HStack(alignment: .bottom, spacing: 22) {
                PlaylistMosaicArtworkView(artworkKeys: keys, size: 138, cornerRadius: 14, accent: palette.accent)

                VStack(alignment: .leading, spacing: 6) {
                    Text(isSmart ? "✦ 智能自动歌单" : "自建歌单")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundColor(palette.accent)
                    Text(title)
                        .font(.system(size: 24, weight: .bold))
                        .foregroundColor(palette.primaryText)
                    let totalDur = tracks.isEmpty ? 0 : session.totalVisibleDuration
                    Text("\(tracks.count) 首曲目 · 共 \(formatClock(totalDur))")
                        .font(.system(size: 12.5))
                        .foregroundColor(palette.secondaryText)

                    HStack(spacing: 10) {
                        Button(action: {
                            if let f = tracks.first { bus.playTrack(f, inQueue: tracks) }
                        }) {
                            Label("播放歌单", systemImage: "play.fill")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(palette.accent)
                        .disabled(tracks.isEmpty)

                        Button(action: {
                            let s = tracks.shuffled()
                            if let f = s.first { bus.playTrack(f, inQueue: s) }
                        }) {
                            Label("随机播放", systemImage: "shuffle")
                                .font(.system(size: 12))
                        }
                        .buttonStyle(.bordered)
                        .disabled(tracks.isEmpty)

                        if let pl = playlist {
                            Button("重命名") {
                                session.openRenamePlaylist(pl)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button(role: .destructive, action: {
                                session.deletePlaylist(id: pl.id)
                            }) {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    .padding(.top, 6)
                }
                Spacer()
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)

            if tracks.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "music.note.list")
                        .font(.system(size: 28))
                        .foregroundColor(palette.secondaryText.opacity(0.45))
                    Text("歌单暂时空空如也")
                        .font(.system(size: 13))
                        .foregroundColor(palette.secondaryText)
                    Text("在曲目列表悬停点击「+」或 ⌘ 多选曲目即可快速归入此歌单")
                        .font(.system(size: 11.5))
                        .foregroundColor(palette.secondaryText.opacity(0.7))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                TrackListTableView(
                    store: store,
                    tracks: tracks,
                    palette: palette,
                    activeCustomPlaylistID: playlist?.id,
                    compact: compact
                )
            }
        }
    }
}

// ============================================================================
// 4. Native macOS Track Table (Finder / Apple Music Multi-Select + Separate
//    Title / Album / Artist Columns + Exact Scrollbar-Compensated Alignment!)
// ============================================================================

/// Single source of truth for exact pixel-aligned table column widths, paddings, and responsive breakpoints.
/// Shared verbatim by header rows and data rows so headers NEVER drift relative to cells under either
/// macOS `.legacy` (15pt mouse scrollbar) or `.overlay` (0pt trackpad scrollbar) styles!
private struct TrackTableColumnLayout: Equatable {
    let listOuterPadding: CGFloat
    let rowInnerPadding: CGFloat
    let spacing: CGFloat
    let indexWidth: CGFloat
    let titleWidth: CGFloat
    let albumWidth: CGFloat
    let artistWidth: CGFloat
    let specWidth: CGFloat
    let timeWidth: CGFloat
    let actionsWidth: CGFloat
    let showsAlbumColumn: Bool
    let showsArtistColumn: Bool

    init(
        contentWidth: CGFloat,
        compact: Bool,
        showAlbumColumn: Bool = true,
        timeWidth: CGFloat = 48
    ) {
        let isNarrowCompact = compact && contentWidth < 540
        let outerPad: CGFloat = isNarrowCompact ? 6 : 16
        let innerPad: CGFloat = isNarrowCompact ? 8 : 10
        let gap: CGFloat = isNarrowCompact ? 8 : 12
        let idxW: CGFloat = isNarrowCompact ? 30 : 38
        let spcW: CGFloat = isNarrowCompact ? 104 : 114
        let tmW: CGFloat = isNarrowCompact ? min(timeWidth, 68) : timeWidth
        let actW: CGFloat = isNarrowCompact ? 42 : 48

        let canShowAlbum = showAlbumColumn && contentWidth >= 540
        let canShowArtist = !compact && contentWidth >= (canShowAlbum ? 720 : 600)

        let colCount = 5 + (canShowAlbum ? 1 : 0) + (canShowArtist ? 1 : 0)
        let fixedTotal = (outerPad + innerPad) * 2
            + idxW + spcW + tmW + actW
            + CGFloat(colCount - 1) * gap
        let flexPool = max(140, contentWidth - fixedTotal)

        let tW: CGFloat
        let albW: CGFloat
        let artW: CGFloat
        if canShowAlbum && canShowArtist {
            let rawArt = min(156, max(108, floor(flexPool * 0.22)))
            let rawAlb = min(280, max(136, floor(flexPool * 0.34)))
            let rawTit = max(140, flexPool - rawAlb - rawArt)
            tW = rawTit
            albW = rawAlb
            artW = max(92, flexPool - rawTit - rawAlb)
        } else if canShowAlbum {
            let rawAlb = min(240, max(124, floor(flexPool * 0.40)))
            tW = max(120, flexPool - rawAlb)
            albW = max(100, flexPool - tW)
            artW = 0
        } else if canShowArtist {
            let rawArt = min(180, max(116, floor(flexPool * 0.28)))
            tW = max(140, flexPool - rawArt)
            albW = 0
            artW = max(100, flexPool - tW)
        } else {
            tW = flexPool
            albW = 0
            artW = 0
        }

        self.listOuterPadding = outerPad
        self.rowInnerPadding = innerPad
        self.spacing = gap
        self.indexWidth = idxW
        self.titleWidth = tW
        self.albumWidth = albW
        self.artistWidth = artW
        self.specWidth = spcW
        self.timeWidth = tmW
        self.actionsWidth = actW
        self.showsAlbumColumn = canShowAlbum
        self.showsArtistColumn = canShowArtist
    }
}

public struct TrackListTableView: View {
    /// Non-observed reference so clicking/playing rows NEVER triggers a 6,790-row parent re-diff!
    /// Visible rows observe only `store.selection` and `store.playbackRowState` (`O(visible rows)`).
    public let store: TapeAmpStore
    public let tracks: [TrackRecord]
    public let palette: SkinPalette
    public var activeCustomPlaylistID: String? = nil
    public var compact: Bool = false
    public var showAlbumColumn: Bool = true
    public var alphabetIndex: LibraryAlphabetIndex<TrackRecord>? = nil
    public var alphabetFieldBadge: String = "歌名"
    public var alphabetDescending: Bool = false
    public var sortContext: LibrarySortContext = .tracks
    public var activeSortSpec: LibrarySortSpec? = nil
    public var onSortColumn: ((LibrarySortField) -> Void)? = nil
    public var renderGeneration: UInt64 = 0
    public var session: LibrarySessionController? = nil
    public var scrollKey: String? = nil
    public var scrollOrderSignature: String = ""

    @State private var activeJumpLetter: String? = nil
    @State private var hudLetter: String? = nil
    @State private var hudDismissTask: Task<Void, Never>? = nil
    @State private var scrollContentWidth: CGFloat = 0
    @State private var outerWidth: CGFloat = 0
    @State private var windowOriginY: CGFloat = 0
    @State private var viewportHeight: CGFloat = 900
    @State private var jumpTargetOffset: CGFloat? = nil
    @State private var jumpRequestToken: UInt64 = 0

    private static let topContentPadding: CGFloat = 6

    @MainActor
    public init(
        store: TapeAmpStore,
        tracks: [TrackRecord],
        palette: SkinPalette,
        activeCustomPlaylistID: String? = nil,
        compact: Bool = false,
        showAlbumColumn: Bool = true,
        alphabetIndex: LibraryAlphabetIndex<TrackRecord>? = nil,
        alphabetFieldBadge: String = "歌名",
        alphabetDescending: Bool = false,
        sortContext: LibrarySortContext = .tracks,
        activeSortSpec: LibrarySortSpec? = nil,
        onSortColumn: ((LibrarySortField) -> Void)? = nil,
        renderGeneration: UInt64 = 0,
        session: LibrarySessionController? = nil,
        scrollKey: String? = nil,
        scrollOrderSignature: String = ""
    ) {
        self.store = store
        self.tracks = tracks
        self.palette = palette
        self.activeCustomPlaylistID = activeCustomPlaylistID
        self.compact = compact
        self.showAlbumColumn = showAlbumColumn
        self.alphabetIndex = alphabetIndex
        self.alphabetFieldBadge = alphabetFieldBadge
        self.alphabetDescending = alphabetDescending
        self.sortContext = sortContext
        self.activeSortSpec = activeSortSpec
        self.onSortColumn = onSortColumn
        self.renderGeneration = renderGeneration
        self.session = session
        self.scrollKey = scrollKey
        self.scrollOrderSignature = scrollOrderSignature
        let initialOffset: CGFloat = {
            guard let session,
                  let scrollKey,
                  let saved = session.savedScrollAnchor(forKey: scrollKey, orderSignature: scrollOrderSignature),
                  saved.offsetFromTop > 1 else {
                return 0
            }
            return max(0, CGFloat(saved.offsetFromTop) - Self.topContentPadding)
        }()
        self._windowOriginY = State(initialValue: initialOffset)
    }

    private func triggerJump(to requested: String, layout: VirtualTrackWindowLayout, showHUD: Bool) -> Bool {
        guard let index = alphabetIndex,
              let target = AlphabetScrollAnchor.resolveTargetLetter(
                  requested: requested,
                  availableLetters: index.availableLetters
              ),
              let sectionY = layout.yOffset(forLetter: target) else {
            return false
        }
        activeJumpLetter = target
        windowOriginY = sectionY
        jumpTargetOffset = Self.topContentPadding + sectionY
        jumpRequestToken &+= 1
        if showHUD {
            hudLetter = target
            hudDismissTask?.cancel()
            hudDismissTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 650_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.18)) {
                    hudLetter = nil
                }
            }
        }
        return true
    }

    public var body: some View {
        let activeAlpha = (alphabetIndex?.sections.isEmpty == false) ? alphabetIndex : nil
        let virtualLayout = VirtualTrackWindowLayout(
            trackCount: tracks.count,
            alphabetIndex: activeAlpha,
            compact: compact
        )
        let effectiveViewportH = max(400, viewportHeight)
        let visibleSlice = virtualLayout.slice(
            visibleMinY: windowOriginY,
            visibleMaxY: windowOriginY + effectiveViewportH,
            overscanRows: 12
        )
        let effectiveWidth = scrollContentWidth > 1 ? scrollContentWidth : (outerWidth > 1 ? outerWidth : (compact ? 420 : 880))
        let colLayout = TrackTableColumnLayout(
            contentWidth: effectiveWidth,
            compact: compact,
            showAlbumColumn: showAlbumColumn,
            timeWidth: 48
        )
        let titleColumnLabel: String = {
            if colLayout.showsAlbumColumn {
                return colLayout.showsArtistColumn ? "歌曲" : "歌曲 / 艺术家"
            }
            return colLayout.showsArtistColumn ? "歌曲" : "歌曲 / 专辑"
        }()

        ZStack {
            VStack(spacing: 0) {
                if let activeAlpha {
                    HorizontalAlphabetJumpBar(
                        availableLetters: activeAlpha.availableLetters,
                        countsByLetter: activeAlpha.countsByLetter,
                        activeLetter: activeJumpLetter,
                        fieldBadge: alphabetFieldBadge,
                        palette: palette,
                        compact: compact,
                        descending: alphabetDescending
                    ) { letter in
                        _ = triggerJump(to: letter, layout: virtualLayout, showHUD: false)
                    }
                }

                // Pixel-locked Table Header: shares exact width, padding, spacing & column geometry with ScrollView rows!
                HStack(spacing: colLayout.spacing) {
                    Text("#")
                        .frame(width: colLayout.indexWidth, alignment: .trailing)

                    sortableHeaderColumn(
                        title: titleColumnLabel,
                        field: .title,
                        alignment: .leading
                    )
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                    if colLayout.showsAlbumColumn {
                        sortableHeaderColumn(
                            title: "专辑",
                            field: .album,
                            alignment: .leading
                        )
                        .frame(width: colLayout.albumWidth, alignment: .leading)
                    }

                    if colLayout.showsArtistColumn {
                        sortableHeaderColumn(
                            title: "艺术家",
                            field: .artist,
                            alignment: .leading
                        )
                        .frame(width: colLayout.artistWidth, alignment: .leading)
                    }

                    sortableHeaderColumn(
                        title: "规格",
                        field: .audioSpec,
                        alignment: .leading
                    )
                    .frame(width: colLayout.specWidth, alignment: .leading)

                    sortableHeaderColumn(
                        title: "时长",
                        field: .duration,
                        alignment: .trailing
                    )
                    .frame(width: colLayout.timeWidth, alignment: .trailing)

                    Text("操作")
                        .frame(width: colLayout.actionsWidth, alignment: .trailing)
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(palette.secondaryText)
                .padding(.horizontal, colLayout.listOuterPadding + colLayout.rowInnerPadding)
                .padding(.vertical, 7)
                .frame(width: scrollContentWidth > 1 ? scrollContentWidth : nil, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    GeometryReader { geo in
                        Color.clear
                            .onAppear {
                                let w = geo.size.width
                                if w > 1 && abs(w - outerWidth) > 0.5 {
                                    DispatchQueue.main.async { outerWidth = w }
                                }
                            }
                            .onChange(of: geo.size.width) { _, w in
                                if w > 1 && abs(w - outerWidth) > 0.5 {
                                    DispatchQueue.main.async { outerWidth = w }
                                }
                            }
                    }
                )

                Divider()
                    .opacity(0.18)
                    .padding(.horizontal, colLayout.listOuterPadding + colLayout.rowInnerPadding)
                    .frame(width: scrollContentWidth > 1 ? scrollContentWidth : nil, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if tracks.isEmpty {
                    VStack(spacing: 10) {
                        Text("暂无匹配的曲目")
                            .font(.system(size: 13))
                            .foregroundColor(palette.secondaryText)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    LayoutIsolationBarrier {
                        ScrollView {
                            VStack(spacing: 0) {
                                if visibleSlice.topSpacerHeight > 0 {
                                    Color.clear
                                        .frame(height: visibleSlice.topSpacerHeight)
                                        .allowsHitTesting(false)
                                }

                                ForEach(visibleSlice.entries) { entry in
                                    switch entry {
                                    case .header(let letter, let count, _):
                                        AlphabetSectionHeaderView(
                                            letter: letter,
                                            count: count,
                                            palette: palette,
                                            compact: compact
                                        )
                                        .frame(height: virtualLayout.headerHeight)
                                        .padding(.bottom, VirtualTrackWindowLayout.rowSpacing)

                                    case .track(let globalIdx, _):
                                        if globalIdx >= 0 && globalIdx < tracks.count {
                                            trackRow(tracks[globalIdx], index: globalIdx + 1, layout: colLayout)
                                                .padding(.bottom, VirtualTrackWindowLayout.rowSpacing)
                                        }
                                    }
                                }

                                if visibleSlice.bottomSpacerHeight > 0 {
                                    Color.clear
                                        .frame(height: visibleSlice.bottomSpacerHeight)
                                        .allowsHitTesting(false)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .padding(.horizontal, colLayout.listOuterPadding)
                            .padding(.top, Self.topContentPadding)
                            .padding(.bottom, 26)
                            .background(alignment: .topLeading) {
                                ScrollViewPersistenceBridge(
                                    session: session,
                                    scrollKey: scrollKey,
                                    orderSignature: scrollOrderSignature,
                                    onViewportWidthChange: { width in
                                        if abs(width - scrollContentWidth) > 0.5 {
                                            scrollContentWidth = width
                                        }
                                    },
                                    onViewportChange: { offset, height in
                                        let contentMinY = max(0, offset - Self.topContentPadding)
                                        let contentMaxY = contentMinY + height
                                        let heightChanged = abs(height - viewportHeight) > 20
                                        if heightChanged || virtualLayout.needsRefresh(
                                            currentSlice: visibleSlice,
                                            visibleMinY: contentMinY,
                                            visibleMaxY: contentMaxY,
                                            marginRows: 4
                                        ) {
                                            viewportHeight = height
                                            windowOriginY = contentMinY
                                        }
                                    },
                                    jumpTargetOffset: jumpTargetOffset,
                                    jumpRequestToken: jumpRequestToken
                                )
                                .frame(width: 1, height: 1)
                            }
                        }
                    }
                }
            }

            if let hud = hudLetter, let activeAlpha {
                AlphabetJumpHUDView(
                    letter: hud,
                    count: activeAlpha.countsByLetter[hud] ?? 0,
                    palette: palette
                )
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
        .background(
            KeyboardAlphabetJumpMonitor(isEnabled: activeAlpha != nil) { letter in
                triggerJump(to: letter, layout: virtualLayout, showHUD: true)
            }
        )
        .onChange(of: renderGeneration) { _, _ in
            activeJumpLetter = nil
            let hasSavedAnchor: Bool = {
                guard let session, let scrollKey else { return false }
                return session.savedScrollAnchor(forKey: scrollKey, orderSignature: scrollOrderSignature) != nil
            }()
            if !hasSavedAnchor {
                windowOriginY = 0
                jumpTargetOffset = 0
                jumpRequestToken &+= 1
            }
        }
        .onDisappear {
            hudDismissTask?.cancel()
        }
    }

    @ViewBuilder
    private func sortableHeaderColumn(
        title: String,
        field: LibrarySortField,
        alignment: Alignment
    ) -> some View {
        if let onSortColumn, LibrarySortField.availableFields(for: sortContext).contains(field) {
            let isActive = (activeSortSpec?.field == field)
            Button(action: { onSortColumn(field) }) {
                HStack(spacing: 3.5) {
                    if alignment == .trailing {
                        Spacer(minLength: 0)
                    }
                    Text(title)
                        .lineLimit(1)
                    if isActive, let dir = activeSortSpec?.direction {
                        Image(systemName: dir.chevronName)
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundColor(palette.accent)
                    }
                    if alignment == .leading {
                        Spacer(minLength: 0)
                    }
                }
                .foregroundColor(isActive ? palette.primaryText : palette.secondaryText)
                .font(.system(size: 11, weight: isActive ? .bold : .medium))
                .padding(.vertical, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("按「\(field.label(for: sortContext))」排序（再次点击翻转升序/降序）")
        } else {
            Text(title)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: alignment)
        }
    }

    private func trackRow(_ track: TrackRecord, index: Int, layout: TrackTableColumnLayout) -> some View {
        let resolveTargets: () -> [TrackRecord] = {
            TrackRowContextMenuContent.resolveTargets(
                clickedTrack: track,
                visibleTracks: tracks,
                selectedIDs: store.selectedTrackIDs
            )
        }
        return TrackRowItemView(
            store: store,
            selection: store.selection,
            playbackRowState: store.playbackRowState,
            track: track,
            index: index,
            resolvedLocalAudioPath: store.resolvedLocalAudioPath(for: track),
            isOffline: track.originType == .remote && (store.sourceReachability[track.sourceId] == .offline),
            isCached: track.originType == .remote && store.isTrackPrefixCached(track),
            palette: palette,
            activeCustomPlaylistID: activeCustomPlaylistID,
            layout: layout,
            onSingleClick: {
                let ids = NSEvent.modifierFlags.contains(.shift) ? tracks.map(\.id) : []
                store.handleTrackRowClick(trackID: track.id, visibleTrackIDs: ids)
            },
            onDoubleClick: {
                store.commandBus.playTrack(track, inQueue: tracks)
            },
            onPlayTargets: { targets in
                if let first = targets.first {
                    store.commandBus.playTrack(first, inQueue: targets)
                }
            },
            onToggleFavorite: {
                store.commandBus.toggleFavorite(for: track)
            },
            onAddToPlaylist: {
                store.addToPlaylistTrackIDs = resolveTargets().map(\.id)
            },
            onRemoveFromPlaylist: { pid in
                store.removeTracks([track.id], fromPlaylist: pid)
            },
            onResolveTargets: resolveTargets
        )
    }
}

/// Shared native macOS Finder / Apple Music batch context menu for both Track Table and Play History rows.
private struct TrackRowContextMenuContent: View {
    let store: TapeAmpStore
    let targets: [TrackRecord]
    let activeCustomPlaylistID: String?
    let onPlaySingle: () -> Void
    let onPlayMultiple: ([TrackRecord]) -> Void

    static func resolveTargets(
        clickedTrack: TrackRecord,
        visibleTracks: [TrackRecord],
        selectedIDs: Set<String>
    ) -> [TrackRecord] {
        guard selectedIDs.contains(clickedTrack.id), selectedIDs.count > 1 else {
            return [clickedTrack]
        }
        var seen: Set<String> = []
        var ordered: [TrackRecord] = []
        for item in visibleTracks where selectedIDs.contains(item.id) {
            if seen.insert(item.id).inserted {
                ordered.append(item)
            }
        }
        return ordered.isEmpty ? [clickedTrack] : ordered
    }

    var body: some View {
        let count = targets.count
        let isMulti = count > 1
        let allFavorited = !targets.isEmpty && targets.allSatisfy(\.isFavorite)
        let localURLs = targets
            .filter { $0.originType == .local }
            .map { URL(fileURLWithPath: $0.filePath) }

        Button(isMulti ? "播放已选 \(count) 首" : "立即播放") {
            if isMulti {
                onPlayMultiple(targets)
            } else {
                onPlaySingle()
            }
        }

        Button(isMulti ? "下一首播放 (\(count) 首)" : "下一首播放") {
            store.librarySession.enqueueTracks(targets, playNext: true)
        }

        Button(isMulti ? "加入播放队列 (\(count) 首)" : "加入播放队列") {
            store.librarySession.enqueueTracks(targets, playNext: false)
        }

        Divider()

        if allFavorited {
            Button(isMulti ? "取消红心收藏 (\(count) 首)" : "取消红心收藏") {
                store.setFavorite(false, for: targets)
            }
        } else {
            Button(isMulti ? "加入红心收藏 (\(count) 首)" : "加入红心收藏") {
                store.setFavorite(true, for: targets)
            }
        }

        Button("添加到歌单…") {
            store.addToPlaylistTrackIDs = targets.map(\.id)
        }

        if let playlistID = activeCustomPlaylistID {
            Button(role: .destructive) {
                store.removeTracks(targets.map(\.id), fromPlaylist: playlistID)
            } label: {
                Text(isMulti ? "从歌单移出 (\(count) 首)" : "从歌单移出")
            }
        }

        Divider()

        Button("编辑元信息… (⌘I)") {
            store.openTagEditor(for: targets)
        }

        if !localURLs.isEmpty {
            Button(localURLs.count > 1 ? "在访达中显示 (\(localURLs.count) 个文件)" : "在访达中显示") {
                NSWorkspace.shared.activateFileViewerSelecting(localURLs)
            }
        }

        if isMulti {
            Divider()
            Button("取消选择 (Esc)") {
                store.clearTrackSelection()
            }
        }
    }
}

/// Isolated track row observing ONLY `selection` and `playbackRowState` + its own hover state,
/// so clicking, hovering, or playing across 6,790+ rows is strictly `O(visible rows)`!
private struct TrackRowItemView: View {
    let store: TapeAmpStore
    @ObservedObject var selection: TrackSelectionStore
    @ObservedObject var playbackRowState: PlaybackRowStateStore
    let track: TrackRecord
    let index: Int
    let resolvedLocalAudioPath: String?
    let isOffline: Bool
    let isCached: Bool
    let palette: SkinPalette
    let activeCustomPlaylistID: String?
    let layout: TrackTableColumnLayout
    let onSingleClick: () -> Void
    let onDoubleClick: () -> Void
    let onPlayTargets: ([TrackRecord]) -> Void
    let onToggleFavorite: () -> Void
    let onAddToPlaylist: () -> Void
    let onRemoveFromPlaylist: (String) -> Void
    let onResolveTargets: () -> [TrackRecord]

    @State private var isHovered = false
    @State private var lastTapTime: CFAbsoluteTime = 0

    var body: some View {
        let isCurrent = (playbackRowState.currentTrackID == track.id)
        let isPlaying = playbackRowState.isPlaying
        let isSelected = selection.selectedTrackIDs.contains(track.id)
        let isRemote = track.originType == .remote
        let subtitleText: String? = {
            if layout.showsAlbumColumn {
                return layout.showsArtistColumn ? nil : track.artist
            }
            if layout.showsArtistColumn {
                return nil
            }
            return "\(track.artist) · \(track.album)"
        }()

        HStack(spacing: layout.spacing) {
            Group {
                if isCurrent {
                    Image(systemName: isPlaying ? "waveform" : "pause.fill")
                        .foregroundColor(palette.accent)
                } else {
                    Text(verbatim: String(index))
                        .foregroundColor(palette.secondaryText.opacity(0.65))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                }
            }
            .font(.system(size: 11, weight: isCurrent ? .bold : .regular, design: .monospaced))
            .frame(width: layout.indexWidth, alignment: .trailing)

            HStack(spacing: 10) {
                AsyncArtworkView(
                    artworkKey: track.artworkKey,
                    localAudioPath: resolvedLocalAudioPath,
                    remoteCoverURL: track.remoteDirectURL.flatMap(URL.init(string:)),
                    size: 36,
                    cornerRadius: 6
                )

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(track.title)
                            .font(.system(size: 13, weight: isCurrent ? .semibold : .medium))
                            .foregroundColor(isCurrent ? palette.accent : palette.primaryText)
                            .lineLimit(1)

                        if isRemote {
                            HStack(spacing: 3) {
                                Image(systemName: track.sourceLabel.contains("NAS") || track.sourceLabel.contains("SMB") ? "externaldrive.connected.to.line.below" : "icloud")
                                    .font(.system(size: 9))
                                if isOffline {
                                    Text("离线").font(.system(size: 8.5, weight: .semibold))
                                } else if isCached {
                                    Circle().fill(Color.green).frame(width: 4.5, height: 4.5)
                                }
                            }
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 1.5)
                            .background(isOffline ? Color.gray.opacity(0.22) : Color.cyan.opacity(0.14))
                            .foregroundColor(isOffline ? .secondary : .cyan)
                            .cornerRadius(4)
                            .help(isOffline ? "远端音源离线" : (isCached ? "已缓存" : track.sourceLabel))
                        }
                    }

                    if let subtitleText, !subtitleText.isEmpty {
                        Text(subtitleText)
                            .font(.system(size: 11))
                            .foregroundColor(palette.secondaryText)
                            .lineLimit(1)
                    }
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

            if layout.showsAlbumColumn {
                Text(track.album)
                    .font(.system(size: 12))
                    .foregroundColor(palette.secondaryText)
                    .lineLimit(1)
                    .frame(width: layout.albumWidth, alignment: .leading)
            }

            if layout.showsArtistColumn {
                Text(track.artist)
                    .font(.system(size: 12))
                    .foregroundColor(palette.secondaryText)
                    .lineLimit(1)
                    .frame(width: layout.artistWidth, alignment: .leading)
            }

            Text(track.specBadge)
                .font(.system(size: 10, weight: track.isHiRes ? .semibold : .regular, design: .monospaced))
                .padding(.horizontal, 6)
                .padding(.vertical, 2.5)
                .background(track.isHiRes ? Color(hex: "#f59e0b").opacity(0.16) : palette.cardSurface)
                .foregroundColor(track.isHiRes ? Color(hex: "#fbbf24") : palette.secondaryText)
                .cornerRadius(5)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(width: layout.specWidth, alignment: .leading)

            Text(formatClock(track.duration))
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(palette.secondaryText)
                .frame(width: layout.timeWidth, alignment: .trailing)

            HStack(spacing: 6) {
                if let pid = activeCustomPlaylistID {
                    Button(action: { onRemoveFromPlaylist(pid) }) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(palette.secondaryText)
                    }
                    .buttonStyle(.plain)
                    .opacity(isHovered ? 0.85 : 0.0)
                    .help("移出当前歌单")
                } else {
                    Button(action: onAddToPlaylist) {
                        Image(systemName: "plus")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(palette.secondaryText)
                    }
                    .buttonStyle(.plain)
                    .opacity(isHovered ? 0.85 : 0.0)
                    .help("加入歌单")
                }

                Button(action: onToggleFavorite) {
                    Image(systemName: track.isFavorite ? "heart.fill" : "heart")
                        .font(.system(size: 12))
                        .foregroundColor(track.isFavorite ? Color(hex: "#f43f5e") : palette.secondaryText.opacity(isHovered ? 0.7 : 0.28))
                }
                .buttonStyle(.plain)
                .help("红心收藏")
            }
            .frame(width: layout.actionsWidth, alignment: .trailing)
        }
        .padding(.horizontal, layout.rowInnerPadding)
        .frame(height: 50)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(
                    isSelected ? palette.accent.opacity(0.18)
                    : (isCurrent ? palette.accent.opacity(0.09) : (isHovered ? palette.cardSurface : Color.clear))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(isSelected ? palette.accent.opacity(0.45) : Color.clear, lineWidth: 1)
        )
        .opacity(isOffline ? 0.45 : 1.0)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture {
            let now = CFAbsoluteTimeGetCurrent()
            let mods = NSEvent.modifierFlags
            let hasMultiSelectMod = mods.contains(.command) || mods.contains(.shift)
            if !hasMultiSelectMod && (now - lastTapTime <= NSEvent.doubleClickInterval) {
                lastTapTime = 0
                onDoubleClick()
            } else {
                lastTapTime = now
                onSingleClick()
            }
        }
        .onDrag {
            let ids = onResolveTargets().map(\.id)
            let payload = TrackDragPayload.encode(ids)
            return NSItemProvider(object: payload as NSString)
        }
        .contextMenu {
            TrackRowContextMenuContent(
                store: store,
                targets: onResolveTargets(),
                activeCustomPlaylistID: activeCustomPlaylistID,
                onPlaySingle: onDoubleClick,
                onPlayMultiple: onPlayTargets
            )
        }
    }
}

// ============================================================================
// 5. PLAY HISTORY VIEW (「历史播放」— Persistent Timeline with Relative Timestamps)
// ============================================================================

public func formatRelativePlayTime(_ timestamp: Double, now: Date = Date()) -> String {
    let date = Date(timeIntervalSince1970: timestamp)
    let diff = now.timeIntervalSince(date)
    if diff < 60 {
        return "刚刚"
    }
    if diff < 3600 {
        return "\(Int(diff / 60)) 分钟前"
    }
    let cal = Calendar.current
    let timeFmt = DateFormatter()
    timeFmt.locale = Locale(identifier: "zh_CN")
    if cal.isDateInToday(date) {
        timeFmt.dateFormat = "今天 HH:mm"
        return timeFmt.string(from: date)
    }
    if cal.isDateInYesterday(date) {
        timeFmt.dateFormat = "昨天 HH:mm"
        return timeFmt.string(from: date)
    }
    if cal.component(.year, from: date) == cal.component(.year, from: now) {
        timeFmt.dateFormat = "MM-dd HH:mm"
        return timeFmt.string(from: date)
    }
    timeFmt.dateFormat = "yyyy-MM-dd"
    return timeFmt.string(from: date)
}

public struct PlayHistoryView: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject var session: LibrarySessionController
    public let palette: SkinPalette
    public var compact: Bool = false

    @State private var scrollContentWidth: CGFloat = 0
    @State private var outerWidth: CGFloat = 0

    @MainActor
    public init(
        store: TapeAmpStore,
        session: LibrarySessionController,
        palette: SkinPalette,
        compact: Bool = false
    ) {
        self.store = store
        self.session = session
        self.palette = palette
        self.compact = compact
    }

    private var visibleEntries: [PlayHistoryEntry] {
        let q = store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return store.playHistory }
        let allowedTrackIDs = Set(session.filteredHistoryTracks.map(\.id))
        return store.playHistory.filter { allowedTrackIDs.contains($0.track.id) }
    }

    public var body: some View {
        let entries = visibleEntries
        let queueTracks = session.filteredHistoryTracks
        let bus = store.commandBus
        let effectiveWidth = scrollContentWidth > 1 ? scrollContentWidth : (outerWidth > 1 ? outerWidth : (compact ? 420 : 880))
        let colLayout = TrackTableColumnLayout(
            contentWidth: effectiveWidth,
            compact: compact,
            showAlbumColumn: true,
            timeWidth: 76
        )
        let titleColumnLabel: String = {
            if colLayout.showsAlbumColumn {
                return colLayout.showsArtistColumn ? "歌曲" : "歌曲 / 艺术家"
            }
            return colLayout.showsArtistColumn ? "歌曲" : "歌曲 / 专辑"
        }()

        VStack(spacing: 0) {
            // Action header bar
            HStack(spacing: 10) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(palette.accent)
                Text("最近播放 · \(entries.count) 条记录")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(palette.secondaryText)

                Spacer()

                if !entries.isEmpty {
                    Button(action: {
                        if let first = queueTracks.first {
                            bus.playTrack(first, inQueue: queueTracks)
                        }
                    }) {
                        Label("播放全部", systemImage: "play.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(palette.accent)
                    .controlSize(.small)

                    Button(action: { session.requestClearHistory() }) {
                        Label("清空历史", systemImage: "trash")
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, colLayout.listOuterPadding + colLayout.rowInnerPadding)
            .padding(.top, 10)
            .padding(.bottom, 8)

            // Pixel-locked Column headers (separate Title / Album / Artist + scrollbar-compensated!)
            HStack(spacing: colLayout.spacing) {
                Text("#")
                    .frame(width: colLayout.indexWidth, alignment: .trailing)
                Text(titleColumnLabel)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                if colLayout.showsAlbumColumn {
                    Text("专辑")
                        .frame(width: colLayout.albumWidth, alignment: .leading)
                }
                if colLayout.showsArtistColumn {
                    Text("艺术家")
                        .frame(width: colLayout.artistWidth, alignment: .leading)
                }
                Text("规格")
                    .frame(width: colLayout.specWidth, alignment: .leading)
                Text("播放时间")
                    .frame(width: colLayout.timeWidth, alignment: .trailing)
                Text("操作")
                    .frame(width: colLayout.actionsWidth, alignment: .trailing)
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundColor(palette.secondaryText)
            .padding(.horizontal, colLayout.listOuterPadding + colLayout.rowInnerPadding)
            .padding(.vertical, 7)
            .frame(width: scrollContentWidth > 1 ? scrollContentWidth : nil, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                GeometryReader { geo in
                    Color.clear
                        .onAppear {
                            let w = geo.size.width
                            if w > 1 && abs(w - outerWidth) > 0.5 {
                                DispatchQueue.main.async { outerWidth = w }
                            }
                        }
                        .onChange(of: geo.size.width) { _, w in
                            if w > 1 && abs(w - outerWidth) > 0.5 {
                                DispatchQueue.main.async { outerWidth = w }
                            }
                        }
                }
            )

            Divider()
                .opacity(0.18)
                .padding(.horizontal, colLayout.listOuterPadding + colLayout.rowInnerPadding)
                .frame(width: scrollContentWidth > 1 ? scrollContentWidth : nil, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)

            if entries.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 32))
                        .foregroundColor(palette.secondaryText.opacity(0.45))
                    Text(store.searchQuery.isEmpty ? "还没有历史播放记录" : "未找到匹配的历史曲目")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundColor(palette.primaryText.opacity(0.85))
                    Text("播放任意曲目后，这里会自动按时间记录你的听歌足迹")
                        .font(.system(size: 11.5))
                        .foregroundColor(palette.secondaryText)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                LayoutIsolationBarrier {
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(entries.indices, id: \.self) { idx in
                                let entry = entries[idx]
                                let track = entry.track
                                let resolveTargets: () -> [TrackRecord] = {
                                    TrackRowContextMenuContent.resolveTargets(
                                        clickedTrack: track,
                                        visibleTracks: queueTracks,
                                        selectedIDs: store.selectedTrackIDs
                                    )
                                }
                                PlayHistoryRowItemView(
                                    store: store,
                                    selection: store.selection,
                                    playbackRowState: store.playbackRowState,
                                    entry: entry,
                                    index: idx + 1,
                                    resolvedLocalAudioPath: store.resolvedLocalAudioPath(for: track),
                                    palette: palette,
                                    layout: colLayout,
                                    onSingleClick: {
                                        let ids = NSEvent.modifierFlags.contains(.shift) ? queueTracks.map(\.id) : []
                                        store.handleTrackRowClick(trackID: track.id, visibleTrackIDs: ids)
                                    },
                                    onDoubleClick: {
                                        bus.playTrack(track, inQueue: queueTracks)
                                    },
                                    onPlayTargets: { targets in
                                        if let first = targets.first {
                                            bus.playTrack(first, inQueue: targets)
                                        }
                                    },
                                    onToggleFavorite: {
                                        bus.toggleFavorite(for: track)
                                    },
                                    onAddToPlaylist: {
                                        store.addToPlaylistTrackIDs = resolveTargets().map(\.id)
                                    },
                                    onResolveTargets: resolveTargets
                                )
                            }
                        }
                        .padding(.horizontal, colLayout.listOuterPadding)
                        .padding(.vertical, 6)
                        .padding(.bottom, 22)
                        .background(alignment: .topLeading) {
                            ScrollViewPersistenceBridge(
                                session: nil,
                                scrollKey: nil,
                                orderSignature: "",
                                onViewportWidthChange: { width in
                                    if abs(width - scrollContentWidth) > 0.5 {
                                        scrollContentWidth = width
                                    }
                                }
                            )
                            .frame(width: 1, height: 1)
                        }
                    }
                }
            }
        }
    }
}

private struct PlayHistoryRowItemView: View {
    let store: TapeAmpStore
    @ObservedObject var selection: TrackSelectionStore
    @ObservedObject var playbackRowState: PlaybackRowStateStore
    let entry: PlayHistoryEntry
    let index: Int
    let resolvedLocalAudioPath: String?
    let palette: SkinPalette
    let layout: TrackTableColumnLayout
    let onSingleClick: () -> Void
    let onDoubleClick: () -> Void
    let onPlayTargets: ([TrackRecord]) -> Void
    let onToggleFavorite: () -> Void
    let onAddToPlaylist: () -> Void
    let onResolveTargets: () -> [TrackRecord]

    @State private var isHovered = false
    @State private var lastTapTime: CFAbsoluteTime = 0

    var body: some View {
        let track = entry.track
        let isCurrent = (playbackRowState.currentTrackID == track.id)
        let isPlaying = playbackRowState.isPlaying
        let isSelected = selection.selectedTrackIDs.contains(track.id)
        let subtitleText: String? = {
            if layout.showsAlbumColumn {
                return layout.showsArtistColumn ? nil : track.artist
            }
            if layout.showsArtistColumn {
                return nil
            }
            return "\(track.artist) · \(track.album)"
        }()

        HStack(spacing: layout.spacing) {
            Group {
                if isCurrent {
                    Image(systemName: isPlaying ? "waveform" : "pause.fill")
                        .foregroundColor(palette.accent)
                } else {
                    Text(verbatim: String(index))
                        .foregroundColor(palette.secondaryText.opacity(0.65))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                }
            }
            .font(.system(size: 11, weight: isCurrent ? .bold : .regular, design: .monospaced))
            .frame(width: layout.indexWidth, alignment: .trailing)

            HStack(spacing: 10) {
                AsyncArtworkView(
                    artworkKey: track.artworkKey,
                    localAudioPath: resolvedLocalAudioPath,
                    remoteCoverURL: track.remoteDirectURL.flatMap(URL.init(string:)),
                    size: 36,
                    cornerRadius: 6
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .font(.system(size: 13, weight: isCurrent ? .semibold : .medium))
                        .foregroundColor(isCurrent ? palette.accent : palette.primaryText)
                        .lineLimit(1)
                    if let subtitleText, !subtitleText.isEmpty {
                        Text(subtitleText)
                            .font(.system(size: 11))
                            .foregroundColor(palette.secondaryText)
                            .lineLimit(1)
                    }
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

            if layout.showsAlbumColumn {
                Text(track.album)
                    .font(.system(size: 12))
                    .foregroundColor(palette.secondaryText)
                    .lineLimit(1)
                    .frame(width: layout.albumWidth, alignment: .leading)
            }

            if layout.showsArtistColumn {
                Text(track.artist)
                    .font(.system(size: 12))
                    .foregroundColor(palette.secondaryText)
                    .lineLimit(1)
                    .frame(width: layout.artistWidth, alignment: .leading)
            }

            Text(track.specBadge)
                .font(.system(size: 10, weight: track.isHiRes ? .semibold : .regular, design: .monospaced))
                .padding(.horizontal, 6)
                .padding(.vertical, 2.5)
                .background(track.isHiRes ? Color(hex: "#f59e0b").opacity(0.16) : palette.cardSurface)
                .foregroundColor(track.isHiRes ? Color(hex: "#fbbf24") : palette.secondaryText)
                .cornerRadius(5)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(width: layout.specWidth, alignment: .leading)

            Text(formatRelativePlayTime(entry.playedAt))
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(palette.secondaryText)
                .lineLimit(1)
                .frame(width: layout.timeWidth, alignment: .trailing)

            HStack(spacing: 6) {
                Button(action: onAddToPlaylist) {
                    Image(systemName: "plus")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(palette.secondaryText)
                }
                .buttonStyle(.plain)
                .opacity(isHovered ? 0.85 : 0.0)
                .help("加入歌单")

                Button(action: onToggleFavorite) {
                    Image(systemName: track.isFavorite ? "heart.fill" : "heart")
                        .font(.system(size: 12))
                        .foregroundColor(track.isFavorite ? Color(hex: "#f43f5e") : palette.secondaryText.opacity(isHovered ? 0.7 : 0.28))
                }
                .buttonStyle(.plain)
                .help("红心收藏")
            }
            .frame(width: layout.actionsWidth, alignment: .trailing)
        }
        .padding(.horizontal, layout.rowInnerPadding)
        .frame(height: 50)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(
                    isSelected ? palette.accent.opacity(0.18)
                    : (isCurrent ? palette.accent.opacity(0.09) : (isHovered ? palette.cardSurface : Color.clear))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(isSelected ? palette.accent.opacity(0.45) : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture {
            let now = CFAbsoluteTimeGetCurrent()
            let mods = NSEvent.modifierFlags
            let hasMultiSelectMod = mods.contains(.command) || mods.contains(.shift)
            if !hasMultiSelectMod && (now - lastTapTime <= NSEvent.doubleClickInterval) {
                lastTapTime = 0
                onDoubleClick()
            } else {
                lastTapTime = now
                onSingleClick()
            }
        }
        .onDrag {
            let ids = onResolveTargets().map(\.id)
            let payload = TrackDragPayload.encode(ids)
            return NSItemProvider(object: payload as NSString)
        }
        .contextMenu {
            TrackRowContextMenuContent(
                store: store,
                targets: onResolveTargets(),
                activeCustomPlaylistID: nil,
                onPlaySingle: onDoubleClick,
                onPlayMultiple: onPlayTargets
            )
        }
    }
}

// ============================================================================
// 6. FULL-WIDTH LOCAL FOLDER BROWSER (Promoted Sources live in Left Sidebar!)
// ============================================================================

public struct LocalFolderBrowserView: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject var session: LibrarySessionController
    public let rootFolderPath: String
    public let palette: SkinPalette
    public var compact: Bool = false

    @MainActor
    public init(
        store: TapeAmpStore,
        session: LibrarySessionController,
        rootFolderPath: String,
        palette: SkinPalette,
        compact: Bool = false
    ) {
        self.store = store
        self.session = session
        self.rootFolderPath = rootFolderPath
        self.palette = palette
        self.compact = compact
    }

    private var activePath: String {
        session.activeLocalFolderPath ?? rootFolderPath
    }

    public var body: some View {
        let treeNode = store.folderTrees.first(where: { $0.path == rootFolderPath })
            ?? store.folderTrees.first(where: { rootFolderPath.hasPrefix($0.path) })
        let displayTracks = session.filteredFolderTracks

        VStack(spacing: 12) {
            // Full-width single-line status & action bar
            HStack(spacing: 10) {
                Image(systemName: "folder.fill")
                    .font(.system(size: 12))
                    .foregroundColor(palette.accent)
                Text(activePath.isEmpty ? "尚未添加本地目录" : activePath)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundColor(palette.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()

                if !activePath.isEmpty {
                    Button(action: {
                        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: activePath)
                    }) {
                        Image(systemName: "folder")
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("在访达中打开此文件夹")

                    Button(action: { Task { await store.importLocalFolders([rootFolderPath]) } }) {
                        Label("增量扫描", systemImage: "arrow.clockwise")
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(palette.cardSurface.opacity(0.75))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(palette.border, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            // Quick subfolder chips (Finder-style instant drilldown!)
            if let root = treeNode, !root.children.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        subfolderChip(label: "全部目录 (\(root.trackCount))", active: activePath == root.path) {
                            session.selectLocalSubfolder(nil)
                        }
                        ForEach(root.children.prefix(32)) { child in
                            subfolderChip(label: "\(child.name) (\(child.trackCount))", active: activePath == child.path) {
                                session.selectLocalSubfolder(child.path)
                            }
                        }
                    }
                    .padding(.horizontal, 2)
                }
            }

            // Rich track table (adapts compactly inside hardware library wing!)
            TrackListTableView(store: store, tracks: displayTracks, palette: palette, compact: compact)
                .background(palette.cardSurface.opacity(0.3))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(palette.border, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private func subfolderChip(label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "folder").font(.system(size: 10))
                Text(label).font(.system(size: 11, weight: active ? .semibold : .regular))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(active ? palette.accent : palette.cardSurface)
            .foregroundColor(active ? .white : palette.primaryText)
            .cornerRadius(8)
        }
        .buttonStyle(.plain)
    }
}

// ============================================================================
// 7. Live Full-Width Remote Source Browser Pane (NAS / Cloud / Object Storage)
// ============================================================================

public struct RemoteSourceBrowserView: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject var session: LibrarySessionController
    public let sourceConfig: RemoteSourceConfig
    public let palette: SkinPalette

    @State private var entries: [RemoteEntry] = []
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?
    @State private var isIndexing: Bool = false
    @State private var loadGeneration: UInt64 = 0

    private var browseState: RemoteBrowseState {
        session.remoteBrowseState(for: sourceConfig)
    }

    private var currentPath: String {
        browseState.currentPath
    }

    private var pathHistory: [String] {
        browseState.pathHistory
    }

    private var isOnline: Bool {
        (store.sourceReachability[sourceConfig.id] ?? .online) == .online
    }

    public var body: some View {
        VStack(spacing: 12) {
            // Crisp compact remote header bar (zero noisy caption paragraphs!)
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Button(action: goBack) {
                        Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(pathHistory.isEmpty)

                    Circle().fill(isOnline ? Color.green : Color.orange).frame(width: 7, height: 7)

                    Text(sourceConfig.kind.rawValue)
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(Color.cyan.opacity(0.15))
                        .foregroundColor(.cyan)
                        .cornerRadius(5)

                    Text(sourceConfig.endpointURL.isEmpty ? currentPath : "\(sourceConfig.endpointURL)\(currentPath == "/" ? "" : currentPath)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(palette.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer()

                    Button(action: { loadDirectory(path: currentPath) }) {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                HStack(spacing: 10) {
                    Toggle(isOn: Binding(
                        get: { sourceConfig.includeInUnifiedLibrary },
                        set: { _ in store.toggleRemoteSourceInLibrary(sourceConfig) }
                    )) {
                        Text("并入统一曲库")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .toggleStyle(.checkbox)

                    Button(action: { Task { await store.probeAllRemoteSources() } }) {
                        Text(isOnline ? "在线探测" : "重新探测")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Spacer()

                    Button(action: indexCurrentDirectoryIntoUnifiedLibrary) {
                        Label(isIndexing ? "索引中..." : "同步目录至曲库", systemImage: "tray.and.arrow.down")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(palette.accent)
                    .controlSize(.small)
                    .disabled(isIndexing)
                    .accessibilityIdentifier("syncRemoteDirectoryButton")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(palette.cardSurface.opacity(0.75))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(palette.border, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            // Directory & Track Listing
            Group {
                if isLoading {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("正在连接 \(sourceConfig.name)...")
                            .font(.system(size: 12))
                            .foregroundColor(palette.secondaryText)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let err = errorMessage {
                    VStack(spacing: 10) {
                        Image(systemName: "wifi.exclamationmark")
                            .font(.system(size: 26))
                            .foregroundColor(.orange)
                        Text(err)
                            .font(.system(size: 12))
                            .foregroundColor(palette.primaryText)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                        Button("重试连接") { loadDirectory(path: currentPath) }
                            .buttonStyle(.borderedProminent)
                            .tint(palette.accent)
                            .controlSize(.small)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if entries.isEmpty {
                    Text("此目录下暂无音频文件")
                        .font(.system(size: 12.5))
                        .foregroundColor(palette.secondaryText)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(entries) { entry in
                                remoteEntryRow(entry)
                            }
                        }
                        .padding(8)
                    }
                }
            }
            .background(palette.cardSurface.opacity(0.3))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(palette.border, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .onAppear {
            syncOrLoadDirectory(path: currentPath)
        }
        .onChange(of: sourceConfig.id) { _, _ in
            syncOrLoadDirectory(path: currentPath)
        }
        .onChange(of: currentPath) { _, newPath in
            syncOrLoadDirectory(path: newPath)
        }
    }

    private func remoteEntryRow(_ entry: RemoteEntry) -> some View {
        let isPlayingThis = store.currentTrack?.id == entry.id
        return HStack(spacing: 10) {
            Image(systemName: entry.isDirectory ? "folder.fill" : (isPlayingThis ? "waveform" : "music.note"))
                .foregroundColor(entry.isDirectory ? palette.accent : (isPlayingThis ? palette.accent : palette.secondaryText))
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title ?? entry.name)
                    .font(.system(size: 13, weight: isPlayingThis ? .semibold : .regular))
                    .foregroundColor(isPlayingThis ? palette.accent : palette.primaryText)
                    .lineLimit(1)
                if let artist = entry.artist {
                    Text([artist, entry.album].compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 11))
                        .foregroundColor(palette.secondaryText)
                        .lineLimit(1)
                }
            }
            Spacer()

            if let sz = entry.size, sz > 0 {
                Text(ByteCountFormatter.string(fromByteCount: sz, countStyle: .file))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundColor(palette.secondaryText)
            }
            if let dur = entry.duration, dur > 0 {
                Text(formatClock(dur))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(palette.secondaryText)
                    .frame(width: 44, alignment: .trailing)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8).fill(isPlayingThis ? palette.accent.opacity(0.14) : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            guard !store.isSkinTransitionInputGuarded else { return }
            if entry.isDirectory {
                session.pushRemoteDirectory(for: sourceConfig, to: entry.path)
            } else {
                store.playRemoteEntry(entry, source: sourceConfig, siblings: entries)
            }
        }
    }

    private func goBack() {
        _ = session.popRemoteDirectory(for: sourceConfig)
    }

    private func syncOrLoadDirectory(path: String, forceReload: Bool = false) {
        if !forceReload, let cached = session.cachedRemoteEntries(for: sourceConfig.id, path: path) {
            self.entries = cached
            self.errorMessage = nil
            self.isLoading = false
            return
        }
        loadDirectory(path: path)
    }

    private func loadDirectory(path: String) {
        loadGeneration &+= 1
        let gen = loadGeneration
        let targetSourceID = sourceConfig.id
        isLoading = true
        errorMessage = nil
        Task {
            do {
                guard let provider = store.remoteManager.provider(for: sourceConfig) else {
                    throw AudioSourceError.notFound("未找到数据源处理器，请确认对应云盘插件已启用")
                }
                let list = try await provider.listDirectory(path: path)
                guard loadGeneration == gen, sourceConfig.id == targetSourceID, currentPath == path else { return }
                self.entries = list
                session.updateCachedRemoteEntries(list, for: targetSourceID, path: path)
                store.sourceReachability[targetSourceID] = .online
            } catch {
                guard loadGeneration == gen, sourceConfig.id == targetSourceID, currentPath == path else { return }
                self.errorMessage = error.localizedDescription
                store.sourceReachability[targetSourceID] = .offline
            }
            if loadGeneration == gen {
                self.isLoading = false
            }
        }
    }

    private func indexCurrentDirectoryIntoUnifiedLibrary() {
        isIndexing = true
        Task {
            do {
                guard let provider = store.remoteManager.provider(for: sourceConfig) else { return }
                let count = try await store.scanner.indexRemoteDirectory(provider: provider, rootPath: currentPath)
                _ = store.remoteManager.addIndexedPath(sourceId: sourceConfig.id, path: currentPath)
                store.showTemporaryBanner("已同步 \(count) 首曲目至曲库")
                store.refreshLibraryState()
            } catch {
                store.showTemporaryBanner("远程索引失败: \(error.localizedDescription)")
            }
            isIndexing = false
        }
    }
}
