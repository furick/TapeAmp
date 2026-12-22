import SwiftUI
import AppKit
import UniformTypeIdentifiers
import TapeAmpAudio
import TapeAmpLibrary
import TapeAmpPlugins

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
        for (slot, owner) in activeOwnerBySlot where owner == id {
            activeOwnerBySlot.removeValue(forKey: slot)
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
        if activeOwnerBySlot[slot] == hostID {
            activeOwnerBySlot.removeValue(forKey: slot)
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
            DispatchQueue.main.async {
                onResolve(v.window)
            }
        }
    }

    private final class WindowObserverNSView: NSView {
        var onWindowChange: ((NSWindow?) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let win = self.window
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
    @ObservedObject private var registry = GlobalModalHostRegistry.shared

    @State private var hostID = UUID()
    @State private var isDropTargeted = false

    public init(store: TapeAmpStore) {
        self.store = store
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
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: 36))
                            .foregroundColor(accentColor)
                        Text("松开以添加音乐文件夹或立即播放")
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
            store.handleDroppedURLs(collected)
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
        .help(isOpen ? "隐藏独立曲库管理窗口 (⌘L)" : "打开独立曲库管理窗口 (⌘L)")
    }
}

/// Compact EQ / DAC pill button shared across Modern 4, HiFi Pre-Amp, Walkman, and Handheld/CD chrome.
public struct CompactEQPillButton: View {
    @ObservedObject var store: TapeAmpStore
    public let accent: Color
    public var isLight: Bool = false

    public init(store: TapeAmpStore, accent: Color, isLight: Bool = false) {
        self.store = store
        self.accent = accent
        self.isLight = isLight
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
                Text(eqOn ? "EQ · \(store.activeEQShortLabel)" : (hasBalance ? "EQ · 平衡" : "EQ"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(active ? accent : inactiveFG)
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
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
                        Button("在独立曲库中查找 (⌘L)") {
                            store.searchQuery = queueSearchQuery
                            store.onOpenLibraryWindow?()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            ForEach(hits, id: \.offset) { idx, t in
                                let isCur = idx == store.queueIndex
                                HStack(spacing: 9) {
                                    Text(isCur ? "♫" : "\(idx + 1)")
                                        .font(.system(size: 10.5, weight: isCur ? .bold : .regular, design: .monospaced))
                                        .foregroundColor(isCur ? palette.accent : palette.secondaryText.opacity(0.6))
                                        .frame(width: 22, alignment: .trailing)
                                    AsyncArtworkView(
                                        artworkKey: t.artworkKey,
                                        localAudioPath: t.originType == .local ? t.filePath : nil,
                                        size: 30,
                                        cornerRadius: 5
                                    )
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(t.title)
                                            .font(.system(size: 12, weight: isCur ? .semibold : .regular))
                                            .foregroundColor(isCur ? palette.accent : palette.primaryText)
                                            .lineLimit(1)
                                        Text(t.artist)
                                            .font(.system(size: 10.5))
                                            .foregroundColor(palette.secondaryText)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5.5)
                                .background(RoundedRectangle(cornerRadius: 8).fill(isCur ? palette.accent.opacity(0.14) : Color.clear))
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    store.queueIndex = idx
                                    store.playTrack(t, inQueue: store.playQueue)
                                }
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

// ============================================================================
// 4. Isolated High-Frequency Leaf Controls (Scrubber, Clock, Volume, [词], Skin Switcher)
// ============================================================================

/// Draggable top-edge hairline progress scrubber (isolated clock observer — 0 Hz impact on siblings!).
public struct DockScrubberBar: View {
    @ObservedObject var clock: PlaybackClockStore
    public let accent: Color
    public let border: Color
    public var height: CGFloat = 8
    public var restingThickness: CGFloat = 2.5
    public var hoveredThickness: CGFloat = 5.0
    public let onSeek: (Double) -> Void

    @State private var isHovered = false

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
        GeometryReader { geo in
            let frac = clock.duration > 0 ? max(0, min(1, clock.currentTime / clock.duration)) : 0
            let barH = isHovered ? hoveredThickness : restingThickness
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(border.opacity(1.2))
                    .frame(height: barH)
                Rectangle()
                    .fill(accent)
                    .frame(width: geo.size.width * frac, height: barH)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { val in
                        guard clock.duration > 0 else { return }
                        let ratio = max(0, min(1, val.location.x / max(1, geo.size.width)))
                        onSeek(ratio * clock.duration)
                    }
            )
        }
        .frame(height: height)
    }
}

/// Isolated playback elapsed/duration text leaf.
public struct DockTimeReadout: View {
    @ObservedObject var clock: PlaybackClockStore
    public let showDuration: Bool
    public let color: Color

    public init(clock: PlaybackClockStore, showDuration: Bool, color: Color) {
        self.clock = clock
        self.showDuration = showDuration
        self.color = color
    }

    public var body: some View {
        Text(formatClock(showDuration ? clock.duration : clock.currentTime))
            .font(.system(size: 10.5, design: .monospaced))
            .foregroundColor(color)
    }
}

/// Exact 1:1 visual-proportion volume slider matching macOS's system HUD bar (fillWidth == volume * width).
public struct DockVolumeControlView: View {
    @Binding public var volume: Float
    public let accent: Color
    public let secondaryText: Color
    public var sliderWidth: CGFloat = 84

    @State private var isHovered = false
    @State private var preMuteVolume: Float = 0.5

    public init(
        volume: Binding<Float>,
        accent: Color,
        secondaryText: Color,
        sliderWidth: CGFloat = 84
    ) {
        self._volume = volume
        self.accent = accent
        self.secondaryText = secondaryText
        self.sliderWidth = sliderWidth
    }

    private var speakerIcon: String {
        if volume <= 0.001 { return "speaker.slash.fill" }
        if volume < 0.34 { return "speaker.wave.1.fill" }
        if volume < 0.68 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    public var body: some View {
        let clamped = max(0, min(1, Double(volume)))
        let pct = Int((clamped * 100).rounded())
        HStack(spacing: 6) {
            Button(action: {
                if volume > 0.005 {
                    preMuteVolume = volume
                    volume = 0
                } else {
                    volume = max(0.15, preMuteVolume)
                }
            }) {
                Image(systemName: speakerIcon)
                    .font(.system(size: 11))
                    .foregroundColor(secondaryText)
                    .frame(width: 14, alignment: .center)
            }
            .buttonStyle(.plain)
            .help("音量 \(pct)%（点击静音/恢复）")

            GeometryReader { geo in
                let w = max(1, geo.size.width)
                let fillW = w * clamped
                let knobD: CGFloat = isHovered ? 11 : 9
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
                        .offset(x: max(0, min(w - knobD, fillW - knobD * 0.5)))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { val in
                            let ratio = max(0, min(1, val.location.x / w))
                            volume = Float(ratio)
                        }
                )
            }
            .frame(width: sliderWidth, height: 18)
            .onHover { isHovered = $0 }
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

/// Shared In-Window Skin Switcher Popover (⌘⇧T) supporting all 11 skins + Dock Icon Picker + Mini/JSON shortcuts.
public struct SkinSwitcherPopoverView: View {
    @ObservedObject var store: TapeAmpStore
    public let palette: SkinPalette
    public var onDismiss: (() -> Void)? = nil

    public init(store: TapeAmpStore, palette: SkinPalette, onDismiss: (() -> Void)? = nil) {
        self.store = store
        self.palette = palette
        self.onDismiss = onDismiss
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("切换播放端皮肤")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundColor(.secondary)
                Spacer()
                Text("⌘⇧T")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.secondary.opacity(0.7))
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 2)

            Divider().opacity(0.3)

            ScrollView(showsIndicators: true) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(SkinKind.allCases) { skin in
                        let active = store.activeSkin == skin
                        Button(action: {
                            store.customTheme = nil
                            store.activeSkin = skin
                            onDismiss?()
                        }) {
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(skin.swatchColor)
                                    .frame(width: 9, height: 9)
                                    .shadow(color: skin.swatchColor.opacity(0.6), radius: 3)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(skin.rawValue)
                                        .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                                        .foregroundColor(active ? palette.accent : .primary)
                                    Text(skin.subtitle)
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
            }
            .frame(maxHeight: 330)

            Divider().opacity(0.3)

            // Switchable Dock Icon Picker
            VStack(alignment: .leading, spacing: 6) {
                Text("Dock 应用图标")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 6)

                HStack(spacing: 8) {
                    ForEach(AppIconStyle.allCases) { iconStyle in
                        let selected = store.appIconStyle == iconStyle
                        Button(action: {
                            store.appIconStyle = iconStyle
                        }) {
                            VStack(spacing: 4) {
                                Group {
                                    if let img = iconStyle.loadNSImage() {
                                        Image(nsImage: img)
                                            .resizable()
                                            .aspectRatio(contentMode: .fit)
                                    } else {
                                        RoundedRectangle(cornerRadius: 8)
                                            .fill(iconStyle == .industrialSilver ? Color.gray.opacity(0.35) : Color.orange.opacity(0.4))
                                            .overlay(Image(systemName: "recordingtape").foregroundColor(.white))
                                    }
                                }
                                .frame(width: 38, height: 38)
                                .shadow(color: .black.opacity(0.28), radius: 3, y: 1.5)

                                Text(iconStyle.rawValue)
                                    .font(.system(size: 10, weight: selected ? .bold : .medium))
                                    .foregroundColor(selected ? palette.accent : .primary)
                                Text(iconStyle.subtitle)
                                    .font(.system(size: 8.5))
                                    .foregroundColor(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(selected ? palette.accent.opacity(0.14) : Color.primary.opacity(0.04))
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .stroke(selected ? palette.accent.opacity(0.65) : Color.clear, lineWidth: 1.2)
                            )
                            .cornerRadius(9)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 4)

            Divider().opacity(0.3)

            HStack {
                Button("极简迷你模式") {
                    store.showSkinPopover = false
                    onDismiss?()
                    store.onToggleMiniPlayer?()
                }
                .font(.system(size: 11))
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Button("自定义 JSON 主题...") {
                    store.showSkinPopover = false
                    onDismiss?()
                    store.showSkinCenterSheet = true
                }
                .font(.system(size: 11))
                .buttonStyle(.borderless)
            }
            .padding(.top, 2)
        }
        .padding(12)
        .frame(width: 274)
    }
}
