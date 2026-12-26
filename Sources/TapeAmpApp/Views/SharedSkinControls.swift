import SwiftUI
import AppKit
import UniformTypeIdentifiers
import TapeAmpAudio
import TapeAmpLibrary
import TapeAmpPlugins

// ============================================================================
// 0. O(1) SwiftUI Layout Isolation Barrier (Stops SecondaryLayerGeometryQuery
//    & HStack/VStack explicitAlignment Cascade into LazyVStack/ScrollView!)
// ============================================================================

/// Breaks recursive SwiftUI `sizeThatFits` / `explicitAlignment` propagation across sibling
/// containers (e.g. a 30 Hz ticking hardware chassis next to a 3,933-row `LazyVStack` queue).
/// Accepts the parent's proposed size in O(1) without probing children and returns `nil` for
/// explicit alignments so ancestor `.background`/`.overlay` `SecondaryLayerGeometryQuery` passes
/// never descend into `ScrollViewLayoutComputer` / `LazyStack.measureEstimates`.
public struct LayoutIsolationBarrier: Layout {
    public init() {}

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(
            width: proposal.width ?? 10,
            height: proposal.height ?? 10
        )
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let childProposal = ProposedViewSize(bounds.size)
        for subview in subviews {
            subview.place(at: bounds.origin, anchor: .topLeading, proposal: childProposal)
        }
    }

    public func explicitAlignment(
        of guide: HorizontalAlignment,
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGFloat? {
        nil
    }

    public func explicitAlignment(
        of guide: VerticalAlignment,
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGFloat? {
        nil
    }
}

// ============================================================================
// 1. Global Modal Presentation Coordinator (Prevents Dual-Window Double Sheets!)
// ============================================================================

@MainActor
private final class GlobalModalHostRegistry: ObservableObject {
    static let shared = GlobalModalHostRegistry()

    private struct HostEntry {
        let id: UUID
        weak var window: NSWindow?
    }

    private var hosts: [HostEntry] = []
    @Published private(set) var activeOwnerBySlot: [String: UUID] = [:]

    func register(id: UUID, window: NSWindow?) {
        hosts.removeAll { $0.id == id || $0.window == nil }
        hosts.append(HostEntry(id: id, window: window))
    }

    func unregister(id: UUID) {
        hosts.removeAll { $0.id == id }
        let ownedSlots = activeOwnerBySlot.compactMap { $0.value == id ? $0.key : nil }
        guard !ownedSlots.isEmpty else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            for slot in ownedSlots where self.activeOwnerBySlot[slot] == id {
                self.activeOwnerBySlot.removeValue(forKey: slot)
            }
        }
    }

    func shouldPresent(slot: String, hostID: UUID, isStoreActive: Bool) -> Bool {
        if !isStoreActive {
            if activeOwnerBySlot[slot] == hostID {
                DispatchQueue.main.async {
                    if self.activeOwnerBySlot[slot] == hostID {
                        self.activeOwnerBySlot.removeValue(forKey: slot)
                    }
                }
            }
            return false
        }

        if let existing = activeOwnerBySlot[slot] {
            if hosts.contains(where: { $0.id == existing && $0.window?.isVisible == true }) {
                return existing == hostID
            }
        }

        let chosen = choosePreferredHostID() ?? hostID
        if activeOwnerBySlot[slot] != chosen {
            DispatchQueue.main.async {
                self.activeOwnerBySlot[slot] = chosen
            }
        }
        return chosen == hostID
    }

    func release(slot: String, hostID: UUID) {
        guard activeOwnerBySlot[slot] == hostID else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.activeOwnerBySlot[slot] == hostID else { return }
            self.activeOwnerBySlot.removeValue(forKey: slot)
        }
    }

    private func choosePreferredHostID() -> UUID? {
        let alive = hosts.filter { $0.window != nil }
        guard !alive.isEmpty else { return nil }
        let visible = alive.filter { $0.window?.isVisible == true }
        let pool = visible.isEmpty ? alive : visible
        if let keyWin = NSApp.keyWindow {
            if let direct = pool.first(where: { $0.window === keyWin }) {
                return direct.id
            }
            if let parent = keyWin.parent, let viaParent = pool.first(where: { $0.window === parent }) {
                return viaParent.id
            }
            if let sheetParent = keyWin.sheetParent, let viaSheet = pool.first(where: { $0.window === sheetParent }) {
                return viaSheet.id
            }
        }
        if let mainWin = NSApp.mainWindow, let direct = pool.first(where: { $0.window === mainWin }) {
            return direct.id
        }
        return pool.first?.id
    }
}

private struct HostingWindowFinder: NSViewRepresentable {
    let onResolve: (NSWindow?) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = WindowObserverNSView()
        view.onWindowChange = onResolve
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if let v = nsView as? WindowObserverNSView {
            v.onWindowChange = onResolve
            if v.window !== v.lastReportedWindow {
                v.lastReportedWindow = v.window
                let win = v.window
                DispatchQueue.main.async {
                    onResolve(win)
                }
            }
        }
    }

    private final class WindowObserverNSView: NSView {
        var onWindowChange: ((NSWindow?) -> Void)?
        weak var lastReportedWindow: NSWindow?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let win = self.window
            lastReportedWindow = win
            DispatchQueue.main.async { [weak self] in
                self?.onWindowChange?(win)
            }
        }
    }
}

// ============================================================================
// 2. Unified Global Modals, Toast Banner & Folder Drop Modifier
//    Applied to Library Window, Skinned Player Window, and Winamp Main Module
// ============================================================================

public struct TapeAmpGlobalModalsModifier: ViewModifier {
    @ObservedObject var store: TapeAmpStore
    public var dropIntoLibrary: Bool = false
    @ObservedObject private var registry = GlobalModalHostRegistry.shared

    @State private var hostID = UUID()
    @State private var isDropTargeted = false

    public init(store: TapeAmpStore, dropIntoLibrary: Bool = false) {
        self.store = store
        self.dropIntoLibrary = dropIntoLibrary
    }

    private var accentColor: Color {
        SkinPalette.resolve(
            skin: store.activeSkin,
            ambientPrimary: store.ambientPrimaryColor,
            ambientAccent: store.ambientAccentColor,
            custom: store.customTheme
        ).accent
    }

    public func body(content: Content) -> some View {
        let withDropAndToast = applyOverlaysAndDrop(to: content)
        let withLibrarySheets = applyLibrarySheets(to: withDropAndToast)
        return applySettingsSheets(to: withLibrarySheets)
            .onDisappear {
                registry.unregister(id: hostID)
            }
    }

    private func applyOverlaysAndDrop<V: View>(to base: V) -> some View {
        base
            .background(
                HostingWindowFinder { win in
                    registry.register(id: hostID, window: win)
                }
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
            )
            .overlay(alignment: .top) {
                statusToastOverlay
            }
            .overlay {
                dropTargetOverlay
            }
            .onDrop(of: [.fileURL], isTargeted: $isDropTargeted, perform: handleDropProviders)
    }

    @ViewBuilder
    private var statusToastOverlay: some View {
        if let banner = store.statusBanner {
            Text(banner)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.black.opacity(0.84))
                .cornerRadius(20)
                .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
                .padding(.top, 14)
                .allowsHitTesting(false)
                .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    @ViewBuilder
    private var dropTargetOverlay: some View {
        if isDropTargeted {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(accentColor, style: StrokeStyle(lineWidth: 2.5, dash: [8]))
                .background(accentColor.opacity(0.10))
                .overlay(
                    VStack(spacing: 8) {
                        Image(systemName: dropIntoLibrary ? "folder.badge.plus" : "music.note.list")
                            .font(.system(size: 36))
                            .foregroundColor(accentColor)
                        Text(dropIntoLibrary ? "松开以导入文件夹到永久曲库" : "松开即可加入播放队列")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(Color.black.opacity(0.72))
                            .cornerRadius(8)
                    }
                )
                .padding(14)
                .allowsHitTesting(false)
        }
    }

    private func handleDropProviders(_ providers: [NSItemProvider]) -> Bool {
        var collected: [URL] = []
        let group = DispatchGroup()
        for p in providers {
            group.enter()
            p.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    collected.append(url)
                } else if let url = item as? URL {
                    collected.append(url)
                }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            store.handleDroppedURLs(collected, intoLibrary: dropIntoLibrary)
        }
        return true
    }

    private func applyLibrarySheets<V: View>(to base: V) -> some View {
        let batchBinding = Binding<BatchSheetBox?>(
            get: {
                let active = store.batchStudioTracks != nil
                guard registry.shouldPresent(slot: "batchStudio", hostID: hostID, isStoreActive: active),
                      let tracks = store.batchStudioTracks else { return nil }
                return BatchSheetBox(tracks: tracks)
            },
            set: { newVal in
                if newVal == nil {
                    store.batchStudioTracks = nil
                    registry.release(slot: "batchStudio", hostID: hostID)
                }
            }
        )
        let addBinding = Binding<PlaylistAddBox?>(
            get: {
                let active = store.addToPlaylistTrackIDs != nil
                guard registry.shouldPresent(slot: "addToPlaylist", hostID: hostID, isStoreActive: active),
                      let ids = store.addToPlaylistTrackIDs else { return nil }
                return PlaylistAddBox(trackIDs: ids)
            },
            set: { newVal in
                if newVal == nil {
                    store.addToPlaylistTrackIDs = nil
                    registry.release(slot: "addToPlaylist", hostID: hostID)
                }
            }
        )
        return base
            .sheet(item: batchBinding) { box in
                BatchTagStudioSheet(store: store, tracks: box.tracks)
            }
            .sheet(item: addBinding) { box in
                AddToPlaylistSheet(store: store, trackIDs: box.trackIDs)
            }
            .sheet(isPresented: modalBinding(slot: "createPlaylist", keyPath: \.showCreatePlaylistSheet)) {
                CreatePlaylistSheet(store: store)
            }
            .sheet(isPresented: modalBinding(slot: "addRemote", keyPath: \.showAddRemoteSourceSheet)) {
                AddRemoteSourceSheet(store: store)
            }
    }

    private func applySettingsSheets<V: View>(to base: V) -> some View {
        base
            .sheet(isPresented: modalBinding(slot: "audioSettings", keyPath: \.showAudioSettingsSheet)) {
                AudioSettingsAndSignalPathSheet(store: store)
            }
            .sheet(isPresented: modalBinding(slot: "pluginManager", keyPath: \.showPluginManagerSheet)) {
                PluginManagerSheet(store: store)
            }
            .sheet(isPresented: modalBinding(slot: "skinCenter", keyPath: \.showSkinCenterSheet)) {
                SkinCenterSheet(store: store)
            }
    }

    private func modalBinding(slot: String, keyPath: ReferenceWritableKeyPath<TapeAmpStore, Bool>) -> Binding<Bool> {
        Binding(
            get: {
                registry.shouldPresent(slot: slot, hostID: hostID, isStoreActive: store[keyPath: keyPath])
            },
            set: { newVal in
                store[keyPath: keyPath] = newVal
                if !newVal {
                    registry.release(slot: slot, hostID: hostID)
                }
            }
        )
    }
}

private struct BatchSheetBox: Identifiable {
    let id: String
    let tracks: [TrackRecord]

    init(tracks: [TrackRecord]) {
        self.tracks = tracks
        self.id = tracks.isEmpty ? "empty" : tracks.map(\.id).joined(separator: "|")
    }
}

private struct PlaylistAddBox: Identifiable {
    let id: String
    let trackIDs: [String]

    init(trackIDs: [String]) {
        self.trackIDs = trackIDs
        self.id = trackIDs.isEmpty ? "empty" : trackIDs.joined(separator: "|")
    }
}

// ============================================================================
// 3. Shared Cross-Skin Hardware & Chrome Controls
// ============================================================================

/// One-click `⌘L` button to summon or toggle the independent macOS Native Library Manager Window.
public struct LibraryWindowToggleButton: View {
    @ObservedObject var store: TapeAmpStore
    public let accent: Color
    public let secondaryText: Color
    public var compact: Bool = false

    public init(
        store: TapeAmpStore,
        accent: Color,
        secondaryText: Color,
        compact: Bool = false
    ) {
        self.store = store
        self.accent = accent
        self.secondaryText = secondaryText
        self.compact = compact
    }

    public var body: some View {
        let isOpen = store.isLibraryWindowVisible
        Button(action: { store.onToggleLibraryWindow?() }) {
            HStack(spacing: 5) {
                Image(systemName: isOpen ? "books.vertical.fill" : "books.vertical")
                    .font(.system(size: compact ? 11 : 11.5, weight: .semibold))
                if !compact {
                    Text("曲库")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("⌘L")
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .opacity(0.68)
                }
            }
            .foregroundColor(isOpen ? accent : secondaryText)
            .padding(.horizontal, compact ? 7 : 9)
            .padding(.vertical, compact ? 4.5 : 5)
            .background(isOpen ? accent.opacity(0.16) : secondaryText.opacity(0.11))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(isOpen ? accent.opacity(0.55) : secondaryText.opacity(0.18), lineWidth: 1)
            )
            .cornerRadius(8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isOpen ? "折叠收起专属曲库面板 (⌘L)" : "展开当前皮肤专属曲库面板 (⌘L)")
    }
}

/// Compact EQ / DAC pill button shared across Modern 4, HiFi Pre-Amp, Walkman, and Handheld/CD chrome.
public struct CompactEQPillButton: View {
    @ObservedObject var store: TapeAmpStore
    public let accent: Color
    public var isLight: Bool = false
    public var iconOnly: Bool = false

    public init(store: TapeAmpStore, accent: Color, isLight: Bool = false, iconOnly: Bool = false) {
        self.store = store
        self.accent = accent
        self.isLight = isLight
        self.iconOnly = iconOnly
    }

    public var body: some View {
        let eqOn = store.isEQEnabled
        let hasBalance = abs(store.channelBalance) >= 0.01
        let active = eqOn || hasBalance
        let inactiveFG = isLight ? Color(hex: "#334155") : Color.white.opacity(0.84)
        let inactiveBG = isLight ? Color.black.opacity(0.055) : Color.white.opacity(0.08)
        let inactiveBorder = isLight ? Color.black.opacity(0.12) : Color.white.opacity(0.16)

        Button(action: { store.showAudioSettingsSheet = true }) {
            HStack(spacing: 4.5) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(active ? accent : inactiveFG.opacity(0.8))
                if !iconOnly {
                    Text(eqOn ? "EQ · \(store.activeEQShortLabel)" : (hasBalance ? "EQ · 平衡" : "EQ"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(active ? accent : inactiveFG)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, iconOnly ? 7 : 9)
            .padding(.vertical, 4.5)
            .background(active ? accent.opacity(0.16) : inactiveBG)
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(active ? accent.opacity(0.52) : inactiveBorder, lineWidth: 1)
            )
            .cornerRadius(13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("打开均衡器 (EQ)、声道平衡与输出设备设置 (⌘,)")
    }
}

/// Shared collapsible side drawer for Modern 4 skins & HiFi Dual-VU Pre-Amp (`歌词 | 队列/历史 | 热评`).
/// Automatically hides `热评` when `store.primaryCommentsPlugin == nil`, and supports `⌘F` queue search!
public struct PlayerSideTabDrawer: View {
    @ObservedObject var store: TapeAmpStore
    public let palette: SkinPalette

    public enum DrawerTab: Int, CaseIterable {
        case lyrics = 0
        case queue = 1
        case comments = 2
    }

    @State private var activeTab: DrawerTab = .lyrics
    @State private var queueSearchQuery: String = ""
    @FocusState private var isQueueSearchFocused: Bool
    @StateObject private var searchQueueSelection = PlayQueueSelectionStore()

    public init(store: TapeAmpStore, palette: SkinPalette) {
        self.store = store
        self.palette = palette
    }

    private var commentsPlugin: InstalledPlugin? {
        store.primaryCommentsPlugin
    }

    private var filteredQueue: [(offset: Int, element: TrackRecord)] {
        let q = queueSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let enumerated = Array(store.playQueue.enumerated())
        guard !q.isEmpty else { return enumerated }
        return enumerated.filter { _, t in
            t.title.lowercased().contains(q)
                || t.artist.lowercased().contains(q)
                || t.album.lowercased().contains(q)
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                tabButton("歌词", tab: .lyrics)
                tabButton("队列/历史", tab: .queue)
                if let plugin = commentsPlugin {
                    tabButton(plugin.manifest.tabTitle ?? "热评", tab: .comments)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)

            Divider().opacity(0.22)

            switch activeTab {
            case .lyrics:
                SyncedLyricsView(store: store, palette: palette, immersive: false)
            case .queue:
                searchableQueueTab
            case .comments:
                if let plugin = commentsPlugin {
                    NetEaseCommentsPanelView(store: store, pluginId: plugin.id, palette: palette)
                } else {
                    SyncedLyricsView(store: store, palette: palette, immersive: false)
                }
            }
        }
        .background(palette.sidebarBackground)
        .onChange(of: store.primaryCommentsPlugin?.id) { _, newID in
            if newID == nil && activeTab == .comments {
                activeTab = .lyrics
            }
        }
        .onChange(of: store.searchFocusToken) { _, _ in
            // Only steal focus when the Player window is active
            if NSApp.keyWindow?.title != "TapeAmp 曲库" {
                activeTab = .queue
                isQueueSearchFocused = true
            }
        }
    }

    private func tabButton(_ title: String, tab: DrawerTab) -> some View {
        let selected = activeTab == tab
        return Button(action: {
            activeTab = tab
            if tab == .comments, let pid = commentsPlugin?.id {
                store.loadCommentsForCurrentTrack(pluginId: pid)
            }
        }) {
            Text(title)
                .font(.system(size: 11.5, weight: selected ? .bold : .medium))
                .foregroundColor(selected ? palette.accent : palette.secondaryText)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5.5)
                .background(selected ? palette.accent.opacity(0.16) : Color.clear)
                .cornerRadius(7)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var searchableQueueTab: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10.5))
                    .foregroundColor(palette.secondaryText)
                TextField("搜索队列曲目、歌手…", text: $queueSearchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                    .foregroundColor(palette.primaryText)
                    .focused($isQueueSearchFocused)
                if !queueSearchQuery.isEmpty {
                    Button(action: { queueSearchQuery = "" }) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(palette.secondaryText)
                    }
                    .buttonStyle(.plain)
                } else {
                    Text("⌘F")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundColor(palette.secondaryText.opacity(0.55))
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5.5)
            .background(palette.cardSurface)
            .cornerRadius(8)
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 4)

            if queueSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                PlayQueueDrawerView(store: store, palette: palette)
            } else {
                let hits = filteredQueue
                if hits.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 22))
                            .foregroundColor(palette.secondaryText.opacity(0.45))
                        Text("当前队列中无匹配曲目")
                            .font(.system(size: 12))
                            .foregroundColor(palette.secondaryText)
                        Button("在曲库中查找 (⌘L)") {
                            store.searchQuery = queueSearchQuery
                            store.onOpenLibraryWindow?()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    LayoutIsolationBarrier {
                        ScrollView {
                            LazyVStack(spacing: 3) {
                                ForEach(hits, id: \.offset) { idx, t in
                                    PlayQueueRowView(
                                        queueSelection: searchQueueSelection,
                                        index: idx,
                                        title: t.title,
                                        artist: t.artist,
                                        artworkKey: t.artworkKey,
                                        localAudioPath: t.originType == .local ? t.filePath : nil,
                                        isRemote: t.originType == .remote,
                                        isCached: t.originType == .remote && store.isTrackPrefixCached(t),
                                        isCurrent: idx == store.queueIndex,
                                        isLCDMonochrome: palette.isLCDMonochrome,
                                        paletteSignature: "\(store.activeSkin.rawValue)|\(palette.isLight)|\(store.walkmanColorway.rawValue)|\(store.ipodClassicFinish.rawValue)",
                                        accent: palette.accent,
                                        primaryText: palette.primaryText,
                                        secondaryText: palette.secondaryText,
                                        invertedHighlightBg: palette.invertedHighlightBg,
                                        invertedHighlightText: palette.invertedHighlightText,
                                        compactHeader: false,
                                        onSelect: {
                                            searchQueueSelection.selectedQueueIndex = idx
                                        },
                                        onPlay: {
                                            guard !store.isSkinTransitionInputGuarded else { return }
                                            searchQueueSelection.selectedQueueIndex = idx
                                            store.queueIndex = idx
                                            store.commandBus.playTrack(t, inQueue: store.playQueue)
                                        }
                                    )
                                    .equatable()
                                }
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 6)
                        }
                    }
                }
            }
        }
    }
}

// ============================================================================
// 4. Isolated High-Frequency Leaf Controls (Scrubber, Clock, Volume, [词], Skin Switcher)
// ============================================================================

/// AppKit mouse-tracking overlay that blocks `NSWindow.isMovableByWindowBackground`
/// so dragging sliders/scrubbers inside borderless hardware windows never moves the window.
public struct NonWindowDraggableHorizontalSliderOverlay: NSViewRepresentable {
    public var inset: CGFloat = 0
    public var toolTip: String? = nil
    public var onHoverChanged: ((Bool) -> Void)? = nil
    public var onChange: (Double) -> Void
    public var onEnded: ((Double) -> Void)? = nil

    public init(
        inset: CGFloat = 0,
        toolTip: String? = nil,
        onHoverChanged: ((Bool) -> Void)? = nil,
        onChange: @escaping (Double) -> Void,
        onEnded: ((Double) -> Void)? = nil
    ) {
        self.inset = inset
        self.toolTip = toolTip
        self.onHoverChanged = onHoverChanged
        self.onChange = onChange
        self.onEnded = onEnded
    }

    public func makeNSView(context: Context) -> NonWindowDraggableSliderNSView {
        let view = NonWindowDraggableSliderNSView()
        applyProperties(to: view)
        return view
    }

    public func updateNSView(_ nsView: NonWindowDraggableSliderNSView, context: Context) {
        applyProperties(to: nsView)
    }

    private func applyProperties(to view: NonWindowDraggableSliderNSView) {
        view.inset = inset
        view.toolTip = toolTip
        view.onHoverChanged = onHoverChanged
        view.onChange = onChange
        view.onEnded = onEnded
    }
}

public final class NonWindowDraggableSliderNSView: NSView {
    var inset: CGFloat = 0
    var onHoverChanged: ((Bool) -> Void)?
    var onChange: ((Double) -> Void)?
    var onEnded: ((Double) -> Void)?

    private var hoverTrackingArea: NSTrackingArea?
    private var isDragging = false

    public override var mouseDownCanMoveWindow: Bool { false }
    public override var isOpaque: Bool { false }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = hoverTrackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    private func normalizedRatio(for event: NSEvent) -> Double {
        let pt = convert(event.locationInWindow, from: nil)
        let effectiveW = max(1, bounds.width - inset * 2)
        return max(0, min(1, Double((pt.x - inset) / effectiveW)))
    }

    public override func mouseEntered(with event: NSEvent) {
        onHoverChanged?(true)
    }

    public override func mouseExited(with event: NSEvent) {
        if !isDragging {
            onHoverChanged?(false)
        }
    }

    public override func mouseDown(with event: NSEvent) {
        isDragging = true
        onChange?(normalizedRatio(for: event))
    }

    public override func mouseDragged(with event: NSEvent) {
        guard isDragging else { return }
        onChange?(normalizedRatio(for: event))
    }

    public override func mouseUp(with event: NSEvent) {
        guard isDragging else { return }
        isDragging = false
        let ratio = normalizedRatio(for: event)
        onEnded?(ratio)
        let pt = convert(event.locationInWindow, from: nil)
        if !bounds.contains(pt) {
            onHoverChanged?(false)
        }
    }
}

/// Draggable top-edge hairline progress scrubber (isolated clock observer — 0 Hz impact on siblings!).
/// Delegates anti-window-drag gesture, hover, drag-debounce, and seek-on-release to `ProgressControlSlot`.
public struct DockScrubberBar: View {
    let clock: PlaybackClockStore
    public let accent: Color
    public let border: Color
    public var height: CGFloat = 8
    public var restingThickness: CGFloat = 2.5
    public var hoveredThickness: CGFloat = 5.0
    public let onSeek: (Double) -> Void

    public init(
        clock: PlaybackClockStore,
        accent: Color,
        border: Color,
        height: CGFloat = 8,
        restingThickness: CGFloat = 2.5,
        hoveredThickness: CGFloat = 5.0,
        onSeek: @escaping (Double) -> Void
    ) {
        self.clock = clock
        self.accent = accent
        self.border = border
        self.height = height
        self.restingThickness = restingThickness
        self.hoveredThickness = hoveredThickness
        self.onSeek = onSeek
    }

    public var body: some View {
        LayoutIsolationBarrier {
            ProgressControlSlot(
                clock: clock,
                inset: 0,
                toolTip: nil,
                seekDuringDrag: false,
                onSeek: onSeek
            ) { state in
                GeometryReader { geo in
                    let barH = (state.isHovered || state.isDragging) ? hoveredThickness : restingThickness
                    ZStack(alignment: .leading) {
                        Rectangle()
                            .fill(border.opacity(1.2))
                            .frame(height: barH)
                        Rectangle()
                            .fill(accent)
                            .frame(width: geo.size.width * state.progress, height: barH)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }
        }
        .frame(height: height)
    }
}

/// Isolated playback elapsed/duration text leaf (strictly 1 Hz via `SecondClockStore` — zero 30 Hz meter wakeups!).
public struct DockTimeReadout: View {
    @ObservedObject var secondClock: SecondClockStore
    public let showDuration: Bool
    public let color: Color

    @MainActor
    public init(clock: PlaybackClockStore, showDuration: Bool, color: Color) {
        self.secondClock = clock.second
        self.showDuration = showDuration
        self.color = color
    }

    public var body: some View {
        Text(formatClock(Double(showDuration ? secondClock.durationSecond : secondClock.elapsedSecond)))
            .font(.system(size: 10.5, design: .monospaced))
            .foregroundColor(color)
    }
}

/// Exact 1:1 visual-proportion volume slider matching macOS Control Center (full-travel knob, zero end deadzones).
/// Delegates drag, scroll-wheel, anti-window-drag, and mute mechanics to `VolumeControlSlot` / `VolumeTrackInteractionOverlay`.
public struct DockVolumeControlView: View {
    @Binding public var volume: Float
    public let accent: Color
    public let secondaryText: Color
    public var sliderWidth: CGFloat = 84
    public var onToggleMute: (() -> Void)? = nil

    private let store: TapeAmpStore?
    @State private var isHovered = false
    @State private var isDragging = false
    @State private var preMuteVolume: Float = 0.25

    public init(
        volume: Binding<Float>,
        accent: Color,
        secondaryText: Color,
        sliderWidth: CGFloat = 84,
        onToggleMute: (() -> Void)? = nil
    ) {
        self._volume = volume
        self.accent = accent
        self.secondaryText = secondaryText
        self.sliderWidth = sliderWidth
        self.onToggleMute = onToggleMute
        self.store = nil
    }

    public init(
        store: TapeAmpStore,
        accent: Color,
        secondaryText: Color,
        sliderWidth: CGFloat = 84
    ) {
        self._volume = .constant(0)
        self.accent = accent
        self.secondaryText = secondaryText
        self.sliderWidth = sliderWidth
        self.onToggleMute = nil
        self.store = store
    }

    @MainActor
    public init(
        commandBus: DeckCommandBus,
        accent: Color,
        secondaryText: Color,
        sliderWidth: CGFloat = 84
    ) {
        self.init(
            store: commandBus.store,
            accent: accent,
            secondaryText: secondaryText,
            sliderWidth: sliderWidth
        )
    }

    public var body: some View {
        if let store {
            VolumeControlSlot(
                store: store,
                enableScrollWheel: true,
                interactiveTrack: false
            ) { state in
                volumeControlRow(state: state) { knobD in
                    VolumeTrackInteractionOverlay(
                        store: store,
                        inset: knobD * 0.5,
                        enableScrollWheel: true,
                        onHoverChanged: { isHovered = $0 },
                        onDraggingChanged: { isDragging = $0 }
                    )
                }
            }
        } else {
            let state = VolumeControlState(
                volume: volume,
                isMuted: volume <= 0.001,
                isDragging: isDragging,
                isHovered: isHovered,
                toggleMute: {
                    if let onToggleMute {
                        onToggleMute()
                    } else if volume > 0.005 {
                        preMuteVolume = volume
                        volume = 0
                    } else {
                        volume = max(0.15, preMuteVolume)
                    }
                }
            )
            volumeControlRow(state: state) { knobD in
                HeadlessHorizontalTrackOverlay(
                    inset: knobD * 0.5,
                    toolTip: "系统音量 \(state.percentage)%",
                    enableScrollWheel: true,
                    onHoverChanged: { isHovered = $0 },
                    onDragChanged: { ratio in
                        isDragging = true
                        volume = Float(ratio)
                    },
                    onDragEnded: { ratio in
                        isDragging = false
                        volume = Float(ratio)
                    },
                    onScrollDelta: { delta in
                        volume = max(0, min(1, volume + Float(delta)))
                    }
                )
            }
            .onChange(of: volume) { _, newVal in
                if newVal > 0.01 {
                    preMuteVolume = newVal
                }
            }
        }
    }

    private func volumeControlRow<Overlay: View>(
        state: VolumeControlState,
        @ViewBuilder trackOverlay: @escaping (CGFloat) -> Overlay
    ) -> some View {
        let clamped = max(0, min(1, Double(state.volume)))
        let pct = state.percentage
        return HStack(spacing: 6) {
            Button(action: state.toggleMute) {
                Image(systemName: state.speakerSymbolName)
                    .font(.system(size: 11))
                    .foregroundColor(secondaryText)
                    .frame(width: 14, alignment: .center)
            }
            .buttonStyle(.plain)
            .help("音量 \(pct)%（点击静音/恢复）")

            GeometryReader { geo in
                let w = max(1, geo.size.width)
                let knobD: CGFloat = (isHovered || isDragging) ? 11 : 9
                let travel = max(1, w - knobD)
                let knobX = clamped * travel
                let fillW: CGFloat = clamped <= 0.001 ? 0 : (clamped >= 0.999 ? w : knobX + knobD * 0.5)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(secondaryText.opacity(0.24))
                        .frame(height: 4.5)
                    Capsule()
                        .fill(accent)
                        .frame(width: max(0, fillW), height: 4.5)
                    Circle()
                        .fill(Color.white)
                        .shadow(color: .black.opacity(0.32), radius: 2, y: 1)
                        .frame(width: knobD, height: knobD)
                        .offset(x: knobX)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(trackOverlay(knobD))
            }
            .frame(width: sliderWidth, height: 18)
            .help("系统音量 \(pct)%")
        }
    }
}

/// Crisp `[词]` button for Desktop Floating Lyrics (right-click for lock / menu-bar lyrics).
public struct DesktopLyricsBadgeButton: View {
    @ObservedObject var store: TapeAmpStore
    public let accent: Color
    public let secondaryText: Color

    public init(store: TapeAmpStore, accent: Color, secondaryText: Color) {
        self.store = store
        self.accent = accent
        self.secondaryText = secondaryText
    }

    public var body: some View {
        let active = store.showDesktopLyrics
        Button(action: { store.showDesktopLyrics.toggle() }) {
            Text("词")
                .font(.system(size: 11, weight: active ? .bold : .medium))
                .foregroundColor(active ? accent : secondaryText)
                .frame(width: 22, height: 20)
                .background(active ? accent.opacity(0.14) : Color.clear)
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .stroke(active ? accent.opacity(0.75) : secondaryText.opacity(0.45), lineWidth: 1.1)
                )
                .cornerRadius(5)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(active ? "关闭桌面歌词（右键更多选项）" : "开启桌面歌词（右键更多选项）")
        .contextMenu {
            Toggle("桌面悬浮歌词", isOn: $store.showDesktopLyrics)
            Toggle("锁定桌面歌词穿透", isOn: $store.desktopLyricsLocked)
                .disabled(!store.showDesktopLyrics)
            Divider()
            Toggle("顶部菜单栏歌词", isOn: $store.showMenuBarLyrics)
        }
    }
}

/// Shared In-Window Skin Switcher Popover (⌘⇧T) supporting all 11 independent skins + Day/Night Appearance Control + Dock Icon Picker.
public struct SkinSwitcherPopoverView: View {
    @ObservedObject var store: TapeAmpStore
    public let palette: SkinPalette
    public var onDismiss: (() -> Void)? = nil
    @Environment(\.colorScheme) private var systemColorScheme
    @State private var isApplyingSkinSelection: Bool = false

    public init(store: TapeAmpStore, palette: SkinPalette, onDismiss: (() -> Void)? = nil) {
        self.store = store
        self.palette = palette
        self.onDismiss = onDismiss
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("切换皮肤外观")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundColor(.secondary)
                Spacer()
                Text("⌘⇧T")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.secondary.opacity(0.7))
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 2)

            // Explicit Day/Night Appearance Mode Bar (active only for skins declaring `supportsAppearanceMode == true`)
            HStack(spacing: 8) {
                Text("深浅模式")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(.secondary)
                Spacer()
                if store.activeSkin.supportsAppearanceMode {
                    Picker("", selection: Binding(
                        get: { store.libraryAppearance },
                        set: { store.setAppearanceMode($0, systemScheme: systemColorScheme) }
                    )) {
                        ForEach(LibraryAppearanceMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 176)
                } else {
                    Text("当前皮肤为固定材质")
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary.opacity(0.72))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.05))
                        .cornerRadius(6)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 2)

            // Quick Day/Night HD Finish Switcher inside Skin Popover for Walkman & iPod Classic
            if store.activeSkin == .cassetteDeck {
                HStack(spacing: 6) {
                    let isDay = store.walkmanColorway.isDay
                    Button("银蓝日间") {
                        store.walkmanColorway = .dayBlueSilver
                    }
                    .font(.system(size: 10.5, weight: isDay ? .bold : .medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4.5)
                    .frame(maxWidth: .infinity)
                    .background(isDay ? Color(hex: "#2563eb") : Color.primary.opacity(0.06))
                    .foregroundColor(isDay ? .white : .primary)
                    .cornerRadius(6)
                    .buttonStyle(.plain)

                    Button("黑金夜间") {
                        store.walkmanColorway = .nightBlackGold
                    }
                    .font(.system(size: 10.5, weight: !isDay ? .bold : .medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4.5)
                    .frame(maxWidth: .infinity)
                    .background(!isDay ? Color(hex: "#d97706") : Color.primary.opacity(0.06))
                    .foregroundColor(!isDay ? .white : .primary)
                    .cornerRadius(6)
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 2)
            } else if store.activeSkin == .ipodClassic {
                HStack(spacing: 6) {
                    let isDay = store.ipodClassicFinish.isDay
                    Button("阳极银") {
                        store.ipodClassicFinish = .silverDay
                    }
                    .font(.system(size: 10.5, weight: isDay ? .bold : .medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4.5)
                    .frame(maxWidth: .infinity)
                    .background(isDay ? Color(hex: "#1d72e8") : Color.primary.opacity(0.06))
                    .foregroundColor(isDay ? .white : .primary)
                    .cornerRadius(6)
                    .buttonStyle(.plain)

                    Button("曜石黑") {
                        store.ipodClassicFinish = .obsidianNight
                    }
                    .font(.system(size: 10.5, weight: !isDay ? .bold : .medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4.5)
                    .frame(maxWidth: .infinity)
                    .background(!isDay ? Color(hex: "#334155") : Color.primary.opacity(0.06))
                    .foregroundColor(!isDay ? .white : .primary)
                    .cornerRadius(6)
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 2)
            }

            Divider().opacity(0.3)

            ScrollView(showsIndicators: true) {
                let allDescriptors = SkinRegistry.shared.allSkins
                VStack(alignment: .leading, spacing: 2) {
                    Text("现代一体皮肤")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.secondary.opacity(0.85))
                        .padding(.horizontal, 8)
                        .padding(.top, 2)
                        .padding(.bottom, 2)

                    ForEach(allDescriptors.filter { $0.category == .modernSingleWindow }) { desc in
                        skinRow(desc)
                    }

                    Text("复古硬件皮肤 · 内嵌同风格曲库")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.secondary.opacity(0.85))
                        .padding(.horizontal, 8)
                        .padding(.top, 8)
                        .padding(.bottom, 2)

                    ForEach(allDescriptors.filter { $0.category != .modernSingleWindow }) { desc in
                        skinRow(desc)
                    }
                }
            }
            .frame(maxHeight: 340)

            Divider().opacity(0.3)

            HStack {
                Button("迷你模式") {
                    guard !isApplyingSkinSelection else { return }
                    isApplyingSkinSelection = true
                    store.beginSkinTransitionInputGuard()
                    store.showSkinPopover = false
                    onDismiss?()
                    DispatchQueue.main.async {
                        store.onToggleMiniPlayer?()
                    }
                }
                .font(.system(size: 11))
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Button("自定义 JSON 主题...") {
                    guard !isApplyingSkinSelection else { return }
                    isApplyingSkinSelection = true
                    store.showSkinPopover = false
                    onDismiss?()
                    DispatchQueue.main.async {
                        store.showSkinCenterSheet = true
                    }
                }
                .font(.system(size: 11))
                .buttonStyle(.borderless)
            }
            .padding(.top, 2)
        }
        .padding(12)
        .frame(width: 282)
        .onAppear {
            isApplyingSkinSelection = false
        }
    }

    private func skinRow(_ desc: SkinDescriptor) -> some View {
        let active = store.activeSkin == desc.id
        return Button(action: {
            guard !isApplyingSkinSelection else { return }
            isApplyingSkinSelection = true
            store.beginSkinTransitionInputGuard()
            store.showSkinPopover = false
            onDismiss?()
            store.switchSkin(to: desc.id, clearCustomTheme: true, deferred: true)
        }) {
            HStack(spacing: 10) {
                Circle()
                    .fill(desc.swatchColor)
                    .frame(width: 9, height: 9)
                    .shadow(color: desc.swatchColor.opacity(0.6), radius: 3)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(desc.title)
                            .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                            .foregroundColor(active ? palette.accent : .primary)
                        if desc.supportsAppearanceMode {
                            Text("日/夜")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundColor(.secondary)
                                .padding(.horizontal, 4.5)
                                .padding(.vertical, 1)
                                .background(Color.primary.opacity(0.08))
                                .cornerRadius(4)
                        }
                    }
                    Text(desc.subtitle)
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if active {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(palette.accent)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5.5)
            .background(active ? palette.accent.opacity(0.14) : Color.clear)
            .cornerRadius(8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// ============================================================================
// Horizontal ScrollView Mouse-Wheel Bridge (Vertical Wheel -> Smooth Horizontal Scroll)
// Attach via `.background(HorizontalWheelScrollBridge())` to content inside `ScrollView(.horizontal)`.
// - `hitTest` returns `nil` so clicks/hovers on pills are 100% untouched.
// - Converts vertical mouse wheel & vertical trackpad gestures while hovering the horizontal strip
//   into smooth horizontal scrolling; preserves native horizontal swipes untouched.
// ============================================================================

public struct HorizontalWheelScrollBridge: NSViewRepresentable {
    public var discreteStepPoints: CGFloat

    public init(discreteStepPoints: CGFloat = 104) {
        self.discreteStepPoints = discreteStepPoints
    }

    public func makeNSView(context: Context) -> HorizontalWheelScrollBridgeNSView {
        let view = HorizontalWheelScrollBridgeNSView()
        view.discreteStepPoints = discreteStepPoints
        return view
    }

    public func updateNSView(_ nsView: HorizontalWheelScrollBridgeNSView, context: Context) {
        nsView.discreteStepPoints = discreteStepPoints
    }

    public static func dismantleNSView(_ nsView: HorizontalWheelScrollBridgeNSView, coordinator: ()) {
        nsView.uninstallMonitor()
    }
}

public final class HorizontalWheelScrollBridgeNSView: NSView {
    var discreteStepPoints: CGFloat = 104

    private var monitor: Any?
    private var animatedTargetX: CGFloat?
    private var lastDiscreteTimestamp: TimeInterval = 0

    public override var isOpaque: Bool { false }

    /// Never steal clicks, hovers, or tooltips from genre pill buttons.
    public override func hitTest(_ point: NSPoint) -> NSView? { nil }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            uninstallMonitor()
        }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            installMonitorIfNeeded()
        } else {
            uninstallMonitor()
        }
    }

    deinit {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    func uninstallMonitor() {
        if let token = monitor {
            NSEvent.removeMonitor(token)
            monitor = nil
        }
        animatedTargetX = nil
    }

    private func findEnclosingScrollView() -> NSScrollView? {
        var cur: NSView? = self.superview
        while let v = cur {
            if let sv = v as? NSScrollView {
                return sv
            }
            cur = v.superview
        }
        return nil
    }

    private func installMonitorIfNeeded() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self,
                  !self.isHiddenOrHasHiddenAncestor,
                  let hostWindow = self.window,
                  hostWindow.isVisible,
                  hostWindow.attachedSheet == nil,
                  event.window === hostWindow,
                  let scrollView = self.findEnclosingScrollView(),
                  let docView = scrollView.documentView else {
                return event
            }

            let ptInSV = scrollView.convert(event.locationInWindow, from: nil)
            guard scrollView.bounds.contains(ptInSV) else {
                return event
            }

            let clipView = scrollView.contentView
            let maxX = max(0, docView.frame.width - clipView.bounds.width)
            guard maxX > 1.0 else {
                // Everything fits without overflow — leave normal scrolling untouched
                return event
            }

            let dx = event.scrollingDeltaX
            let dy = event.scrollingDeltaY
            // If user is already performing a horizontal swipe/wheel, let NSScrollView handle it natively!
            if abs(dx) > abs(dy) && abs(dx) > 0.01 {
                self.animatedTargetX = nil
                return event
            }
            guard abs(dy) > 0.001 else {
                return event
            }

            let currentX = clipView.bounds.origin.x
            if event.hasPreciseScrollingDeltas {
                // Trackpad / Magic Mouse vertical two-finger gesture -> smooth 1:1 horizontal glide
                self.animatedTargetX = nil
                let nextX = max(0, min(maxX, currentX - dy * 1.15))
                clipView.setBoundsOrigin(NSPoint(x: nextX, y: clipView.bounds.origin.y))
                scrollView.reflectScrolledClipView(clipView)
            } else {
                // Discrete notched mouse wheel: smooth animated page-like horizontal glide, accumulating fast ticks
                let now = Date.timeIntervalSinceReferenceDate
                let baseX: CGFloat
                if let pending = self.animatedTargetX, (now - self.lastDiscreteTimestamp) < 0.24 {
                    baseX = pending
                } else {
                    baseX = currentX
                }
                self.lastDiscreteTimestamp = now

                let dir: CGFloat = dy < 0 ? 1.0 : -1.0 // wheel down -> scroll right to reveal more tags
                let notches = max(1.0, min(3.0, abs(dy) >= 1.0 ? abs(dy).rounded() : 1.0))
                let delta = dir * notches * self.discreteStepPoints
                let nextX = max(0, min(maxX, (baseX + delta).rounded()))
                self.animatedTargetX = nextX

                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.14
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    ctx.allowsImplicitAnimation = true
                    clipView.animator().setBoundsOrigin(NSPoint(x: nextX, y: clipView.bounds.origin.y))
                } completionHandler: {
                    Task { @MainActor [weak scrollView, weak clipView] in
                        if let sv = scrollView, let cv = clipView {
                            sv.reflectScrolledClipView(cv)
                        }
                    }
                }
            }
            return nil
        }
    }
}
