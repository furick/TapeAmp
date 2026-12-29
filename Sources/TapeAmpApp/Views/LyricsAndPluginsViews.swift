import SwiftUI
import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import TapeAmpLibrary
import TapeAmpPlugins

// ============================================================================
// 1. Single-Purpose Right Slide-Over Panel (Play Queue/History OR Song Comments)
// ============================================================================

public struct RightSidePanelView: View {
    @ObservedObject var store: TapeAmpStore
    public let mode: RightPanelMode
    public let palette: SkinPalette

    private var headerTitle: String {
        switch mode {
        case .queue:
            return "播放列表"
        case .comments(let pid):
            let plugin = store.installedPlugins.first { $0.id == pid }
            return plugin?.manifest.tabTitle ?? "歌曲热评"
        }
    }

    private var headerIcon: String {
        switch mode {
        case .queue:
            return "list.bullet"
        case .comments:
            return "bubble.left"
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: headerIcon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(palette.accent)
                Text(headerTitle)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(palette.primaryText)
                Spacer()
                Button(action: {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        store.closeRightPanel()
                    }
                }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(palette.secondaryText)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("收起面板")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider().opacity(0.22)

            switch mode {
            case .queue:
                PlayQueueDrawerView(store: store, palette: palette)
            case .comments(let pid):
                NetEaseCommentsPanelView(store: store, pluginId: pid, palette: palette)
            }
        }
        .background(palette.sidebarBackground)
    }
}

/// Isolated queue/history selection store so clicking a row in a 6,790+ track Companion Queue
/// only updates visible rows (`O(visible rows)`) without invalidating `PlayQueueDrawerView`.
@MainActor
public final class PlayQueueSelectionStore: ObservableObject {
    @Published public var selectedQueueIndex: Int? = nil
    @Published public var selectedHistoryEntryID: Int64? = nil
    public init() {}
}

/// Non-publishing reference cache for pre-extracted queue search snapshots.
/// Avoids copying thousands of `TrackRecord` titles/artists on the main thread on every keystroke,
/// and releases immediately on drawer disappear or queue clear to uphold memory guardrails.
@MainActor
private final class PlayQueueSearchSnapshotCache: ObservableObject {
    var fingerprint: String = ""
    var items: [PlayQueueSearchHelper.SearchableItem] = []

    func snapshot(for queue: [TrackRecord], fingerprint currentFingerprint: String) -> [PlayQueueSearchHelper.SearchableItem] {
        if fingerprint == currentFingerprint && items.count == queue.count {
            return items
        }
        var built: [PlayQueueSearchHelper.SearchableItem] = []
        built.reserveCapacity(queue.count)
        for idx in 0..<queue.count {
            let t = queue[idx]
            built.append(
                PlayQueueSearchHelper.SearchableItem(
                    index: idx,
                    title: t.title,
                    artist: t.artist,
                    album: t.album
                )
            )
        }
        fingerprint = currentFingerprint
        items = built
        return built
    }

    func clear() {
        fingerprint = ""
        items.removeAll(keepingCapacity: false)
    }
}

/// Focus-isolated queue search bar so clicking into or out of the search `TextField` never invalidates
/// `PlayQueueDrawerView` (or re-diffs thousands of rows in `LazyVStack`). Keeps the `⌘F` hint in a
/// non-layout-shifting overlay so AppKit's field editor keeps a stable frame on focus and never cancels
/// `TextInputUI.CursorUIViewService`.
private struct PlayQueueSearchBarView: View {
    @Binding var searchQuery: String
    let placeholder: String
    let isSearching: Bool
    let isFilteringSearch: Bool
    let hitCount: Int
    let focusToken: Int
    let palette: SkinPalette
    let compactHeader: Bool
    let onSubmit: () -> Void

    @FocusState private var isSearchFocused: Bool

    var body: some View {
        let fieldFill: Color = palette.isLCDMonochrome
            ? palette.primaryText.opacity(isSearchFocused ? 0.13 : 0.07)
            : palette.cardSurface
        let fieldStroke: Color = palette.isLCDMonochrome
            ? palette.primaryText.opacity(isSearchFocused ? 0.72 : 0.28)
            : (isSearchFocused ? palette.accent.opacity(0.68) : palette.border.opacity(0.95))

        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(
                    isSearchFocused
                        ? (palette.isLCDMonochrome ? palette.primaryText : palette.accent)
                        : palette.secondaryText.opacity(0.82)
                )

            TextField(placeholder, text: $searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: compactHeader ? 11 : 11.5))
                .foregroundColor(palette.primaryText)
                .focused($isSearchFocused)
                .onSubmit(onSubmit)
                .onKeyPress(.escape) {
                    if !searchQuery.isEmpty {
                        searchQuery = ""
                        return .handled
                    }
                    if isSearchFocused {
                        isSearchFocused = false
                        return .handled
                    }
                    return .ignored
                }

            if isSearching {
                if !isFilteringSearch {
                    Text(verbatim: "\(hitCount) 首")
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundColor(palette.secondaryText.opacity(0.85))
                        .fixedSize()
                }

                Button {
                    searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundColor(palette.secondaryText.opacity(0.82))
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("清空搜索 (Esc)")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: compactHeader ? 24 : 26)
        .overlay(alignment: .trailing) {
            Text("⌘F")
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .foregroundColor(palette.secondaryText.opacity(0.52))
                .padding(.trailing, 8)
                .opacity(!isSearching && !isSearchFocused ? 1 : 0)
                .allowsHitTesting(false)
        }
        .background(
            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                .fill(fieldFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                .strokeBorder(fieldStroke, lineWidth: isSearchFocused ? 1.05 : 0.85)
        )
        .padding(.horizontal, 10)
        .padding(.top, 1)
        .padding(.bottom, 6)
        .onChange(of: focusToken) { _, _ in
            DispatchQueue.main.async {
                isSearchFocused = true
            }
        }
    }
}

/// Live Play Queue & Play History Drawer View (toggle between active queue and recent play history).
public struct PlayQueueDrawerView: View {
    @ObservedObject var store: TapeAmpStore
    public let palette: SkinPalette
    public var compactHeader: Bool = false
    @State private var isClearQueueConfirmPresented: Bool = false
    @State private var lastScrolledQueueTarget: String = ""
    @State private var searchQuery: String = ""
    @State private var filteredQueueIndices: [Int] = []
    @State private var filteredHistoryEntries: [PlayHistoryEntry] = []
    @State private var isFilteringSearch: Bool = false
    @State private var filterTask: Task<Void, Never>? = nil
    @StateObject private var queueSelection = PlayQueueSelectionStore()
    @StateObject private var searchCache = PlayQueueSearchSnapshotCache()

    public init(store: TapeAmpStore, palette: SkinPalette, compactHeader: Bool = false) {
        self.store = store
        self.palette = palette
        self.compactHeader = compactHeader
    }

    private var trimmedSearchQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isSearching: Bool {
        !trimmedSearchQuery.isEmpty
    }

    private var showSearchBar: Bool {
        store.queueDrawerMode == .queue ? !store.playQueue.isEmpty : !store.playHistory.isEmpty
    }

    private var queueFingerprint: String {
        "\(store.playQueue.count)|\(store.playQueue.first?.id ?? "")|\(store.playQueue.last?.id ?? "")"
    }

    private var historyFingerprint: String {
        "\(store.playHistory.count)|\(store.playHistory.first?.id ?? -1)|\(store.playHistory.last?.id ?? -1)"
    }

    private var paletteSignature: String {
        "\(store.activeSkin.rawValue)|\(palette.isLight)|\(store.walkmanColorway.rawValue)|\(store.ipodClassicFinish.rawValue)|\(store.customTheme?.name ?? "")"
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if palette.material.isHardware {
                    HardwareTactileSegmentedControl(
                        options: [
                            ("队列 (\(store.playQueue.count))", QueueDrawerMode.queue),
                            ("历史 (\(store.playHistory.count))", QueueDrawerMode.history)
                        ],
                        selection: $store.queueDrawerMode,
                        palette: palette,
                        compactHeight: compactHeader ? 18 : 20
                    )
                } else {
                    Picker("", selection: $store.queueDrawerMode) {
                        Text("当前队列 (\(store.playQueue.count))").tag(QueueDrawerMode.queue)
                        Text("播放历史 (\(store.playHistory.count))").tag(QueueDrawerMode.history)
                    }
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                }

                Spacer(minLength: 2)

                if store.queueDrawerMode == .queue {
                    Menu {
                        Button {
                            store.pickAndQueueTemporaryLocalMedia(append: false)
                        } label: {
                            Label("添加本地音乐…", systemImage: "music.note.list")
                        }
                        if !store.playQueue.isEmpty {
                            Button {
                                store.pickAndQueueTemporaryLocalMedia(append: true)
                            } label: {
                                Label("追加到当前列表…", systemImage: "text.append")
                            }
                        }
                        Divider()
                        Button {
                            store.pickAndImportLocalFolder()
                        } label: {
                            Label("导入目录到曲库… (⌘O)", systemImage: "folder.badge.plus")
                        }
                        Button {
                            store.commandBus.openLibrary()
                        } label: {
                            Label("打开完整曲库 (⌘L)", systemImage: "books.vertical")
                        }
                    } label: {
                        HStack(spacing: 2.5) {
                            Image(systemName: "plus")
                                .font(.system(size: 9.5, weight: .bold))
                            Text("添加")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundColor(palette.isLCDMonochrome ? palette.invertedHighlightText : palette.accent)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(palette.isLCDMonochrome ? palette.invertedHighlightBg : palette.accent.opacity(0.14))
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("添加本地临时音乐，或导入目录到曲库")
                } else if store.queueDrawerMode == .history && !store.playHistory.isEmpty {
                    Button("全部") {
                        store.showImmersiveView = false
                        store.destination = .playHistory
                        store.reloadTracksForCurrentDestination()
                        if store.activeSkin.isSingleWindowHardware && !store.isHardwareLibraryExpanded {
                            store.isHardwareLibraryExpanded = true
                        }
                    }
                    .font(.system(size: 10.5, weight: .semibold))
                    .buttonStyle(.plain)
                    .foregroundColor(palette.accent)
                    .help("查看完整历史播放")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, compactHeader ? 4 : 7)

            if showSearchBar {
                queueSearchBar
            }

            if store.queueDrawerMode == .queue {
                queueListBody
            } else {
                historyListBody
            }
        }
        .onChange(of: searchQuery) { _, _ in
            scheduleSearchFilter(immediate: false)
        }
        .onChange(of: store.queueDrawerMode) { _, _ in
            if isSearching {
                scheduleSearchFilter(immediate: true)
            }
        }
        .onChange(of: queueFingerprint) { _, _ in
            guard !store.playQueue.isEmpty else {
                searchCache.clear()
                if !searchQuery.isEmpty {
                    searchQuery = ""
                }
                return
            }
            if isSearching && store.queueDrawerMode == .queue {
                scheduleSearchFilter(immediate: true)
            }
        }
        .onChange(of: historyFingerprint) { _, _ in
            if isSearching && store.queueDrawerMode == .history {
                scheduleSearchFilter(immediate: true)
            }
        }
        .onDisappear {
            filterTask?.cancel()
            filterTask = nil
            searchCache.clear()
        }
        .alert("清空当前播放队列？", isPresented: $isClearQueueConfirmPresented) {
            Button("取消", role: .cancel) {}
            Button("确认清空", role: .destructive) {
                searchQuery = ""
                searchCache.clear()
                store.clearPlayQueueWithUndo()
            }
        } message: {
            Text("将清空队列中的 \(store.playQueue.count) 首歌曲，不会删除本地音频文件；清空后可一键撤销恢复。")
        }
    }

    private var queueSearchBar: some View {
        let hitCount = store.queueDrawerMode == .queue
            ? filteredQueueIndices.count
            : filteredHistoryEntries.count
        return PlayQueueSearchBarView(
            searchQuery: $searchQuery,
            placeholder: store.queueDrawerMode == .queue ? "搜索队列曲目、歌手或拼音…" : "搜索历史记录…",
            isSearching: isSearching,
            isFilteringSearch: isFilteringSearch,
            hitCount: hitCount,
            focusToken: store.queueSearchFocusToken,
            palette: palette,
            compactHeader: compactHeader,
            onSubmit: playBestSearchMatch
        )
    }

    private func scheduleSearchFilter(immediate: Bool) {
        filterTask?.cancel()
        filterTask = nil

        let query = trimmedSearchQuery
        guard !query.isEmpty else {
            isFilteringSearch = false
            if !filteredQueueIndices.isEmpty { filteredQueueIndices = [] }
            if !filteredHistoryEntries.isEmpty { filteredHistoryEntries = [] }
            return
        }

        let mode = store.queueDrawerMode
        isFilteringSearch = true

        if mode == .queue {
            let snapshot = searchCache.snapshot(for: store.playQueue, fingerprint: queueFingerprint)
            filterTask = Task {
                if !immediate {
                    try? await Task.sleep(nanoseconds: 55_000_000)
                }
                guard !Task.isCancelled else { return }
                let hits = await Task.detached(priority: .userInitiated) {
                    PlayQueueSearchHelper.filterIndices(in: snapshot, query: query)
                }.value
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    filteredQueueIndices = hits
                    isFilteringSearch = false
                }
            }
        } else {
            let history = store.playHistory
            filterTask = Task {
                if !immediate {
                    try? await Task.sleep(nanoseconds: 55_000_000)
                }
                guard !Task.isCancelled else { return }
                let tokens = PlayQueueSearchHelper.normalizedTokens(from: query)
                let hits = await Task.detached(priority: .userInitiated) {
                    history.filter { entry in
                        PlayQueueSearchHelper.matches(
                            title: entry.track.title,
                            artist: entry.track.artist,
                            album: entry.track.album,
                            tokens: tokens
                        )
                    }
                }.value
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    filteredHistoryEntries = hits
                    isFilteringSearch = false
                }
            }
        }
    }

    private func playBestSearchMatch() {
        guard !store.isSkinTransitionInputGuarded, isSearching else { return }
        if store.queueDrawerMode == .queue {
            let candidateIdx: Int?
            if let selected = queueSelection.selectedQueueIndex, filteredQueueIndices.contains(selected) {
                candidateIdx = selected
            } else {
                candidateIdx = filteredQueueIndices.first
            }
            guard let idx = candidateIdx, idx >= 0, idx < store.playQueue.count else { return }
            let track = store.playQueue[idx]
            queueSelection.selectedQueueIndex = idx
            store.queueIndex = idx
            store.commandBus.playTrack(track, inQueue: store.playQueue)
        } else {
            let candidate: PlayHistoryEntry?
            if let selectedID = queueSelection.selectedHistoryEntryID,
               let matched = filteredHistoryEntries.first(where: { $0.id == selectedID }) {
                candidate = matched
            } else {
                candidate = filteredHistoryEntries.first
            }
            guard let entry = candidate else { return }
            queueSelection.selectedHistoryEntryID = entry.id
            store.commandBus.playTrack(entry.track, inQueue: store.playHistory.map(\.track))
        }
    }

    @ViewBuilder
    private var queueListBody: some View {
        if store.playQueue.isEmpty {
            VStack(spacing: 14) {
                VStack(spacing: 6) {
                    Image(systemName: "arrow.down.doc")
                        .font(.system(size: 26, weight: .light))
                        .foregroundColor(palette.isLCDMonochrome ? palette.primaryText.opacity(0.75) : palette.accent.opacity(0.9))

                    Text("拖入音乐文件或文件夹")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(palette.primaryText)

                    Text("即拖即播，支持 FLAC / DSD 等无损音频")
                        .font(.system(size: 10))
                        .foregroundColor(palette.secondaryText.opacity(0.84))
                        .multilineTextAlignment(.center)
                }

                VStack(spacing: 8) {
                    Button(action: { store.pickAndQueueTemporaryLocalMedia(append: false) }) {
                        HStack(spacing: 5) {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 12, weight: .semibold))
                            Text("添加本地音乐…")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundColor(palette.isLCDMonochrome ? palette.invertedHighlightText : .white)
                        .frame(maxWidth: 196)
                        .padding(.vertical, 7.5)
                        .background(
                            RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                                .fill(palette.isLCDMonochrome ? palette.invertedHighlightBg : palette.accent)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button(action: { store.commandBus.openLibrary() }) {
                        HStack(spacing: 5) {
                            Image(systemName: "books.vertical")
                                .font(.system(size: 11, weight: .medium))
                            Text("打开曲库")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundColor(palette.primaryText)
                        .frame(maxWidth: 196)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                                .fill(palette.cardSurface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                                .strokeBorder(palette.border, lineWidth: 0.85)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("浏览曲库或管理本地目录与 NAS (⌘L)")
                }

                if !store.lastClearedPlayQueue.isEmpty {
                    Button(action: { store.restoreLastClearedPlayQueue() }) {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.system(size: 10, weight: .semibold))
                            Text("撤销清空（恢复 \(store.lastClearedPlayQueue.count) 首）")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .foregroundColor(palette.isLCDMonochrome ? palette.primaryText : palette.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 22)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        palette.isLCDMonochrome ? palette.primaryText.opacity(0.28) : palette.border.opacity(1.35),
                        style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])
                    )
                    .padding(10)
            )
        } else {
            let palSig = paletteSignature
            VStack(spacing: 0) {
                ScrollViewReader { scrollProxy in
                    if isSearching && !isFilteringSearch && filteredQueueIndices.isEmpty {
                        VStack(spacing: 9) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 20, weight: .light))
                                .foregroundColor(palette.secondaryText.opacity(0.55))

                            Text("队列中未找到「\(trimmedSearchQuery)」")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(palette.secondaryText)
                                .lineLimit(2)
                                .multilineTextAlignment(.center)

                            HStack(spacing: 7) {
                                Button("清空搜索") {
                                    searchQuery = ""
                                }
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(palette.primaryText)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(palette.cardSurface)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(palette.border, lineWidth: 0.8)
                                )
                                .buttonStyle(.plain)

                                Button("在曲库中查找") {
                                    store.searchQuery = trimmedSearchQuery
                                    store.commandBus.openLibrary()
                                }
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(palette.isLCDMonochrome ? palette.invertedHighlightText : palette.accent)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(palette.isLCDMonochrome ? palette.invertedHighlightBg : palette.accent.opacity(0.14))
                                )
                                .buttonStyle(.plain)
                                .help("带当前关键词打开完整曲库 (⌘L)")
                            }
                        }
                        .padding(.horizontal, 14)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        LayoutIsolationBarrier {
                            ScrollView {
                                LazyVStack(spacing: 3) {
                                    if isSearching {
                                        ForEach(filteredQueueIndices, id: \.self) { idx in
                                            if idx >= 0, idx < store.playQueue.count {
                                                queueRowView(at: idx, palSig: palSig)
                                            }
                                        }
                                    } else {
                                        ForEach(store.playQueue.indices, id: \.self) { idx in
                                            queueRowView(at: idx, palSig: palSig)
                                        }
                                    }
                                }
                                .padding(.horizontal, 6)
                                .padding(.bottom, 8)
                            }
                        }
                        .onAppear {
                            guard !isSearching else { return }
                            DispatchQueue.main.async {
                                scrollToActiveQueueTrack(proxy: scrollProxy, animated: false, force: true)
                            }
                        }
                        .onChange(of: isSearching) { _, searching in
                            if !searching {
                                DispatchQueue.main.async {
                                    scrollToActiveQueueTrack(proxy: scrollProxy, animated: false, force: true)
                                }
                            }
                        }
                        .onChange(of: store.queueIndex) { _, newIdx in
                            if queueSelection.selectedQueueIndex != newIdx {
                                queueSelection.selectedQueueIndex = nil
                            }
                            guard !isSearching else { return }
                            scrollToActiveQueueTrack(proxy: scrollProxy, animated: true, force: true)
                        }
                        .onChange(of: store.currentTrack?.id) { _, _ in
                            if queueSelection.selectedQueueIndex != store.queueIndex {
                                queueSelection.selectedQueueIndex = nil
                            }
                            guard !isSearching else { return }
                            scrollToActiveQueueTrack(proxy: scrollProxy, animated: true, force: true)
                        }
                        .onChange(of: store.isHardwareLibraryExpanded) { _, expanded in
                            if !expanded && !isSearching {
                                DispatchQueue.main.async {
                                    scrollToActiveQueueTrack(proxy: scrollProxy, animated: false, force: true)
                                }
                            }
                        }
                        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
                            guard !isSearching else { return }
                            // When returning from standalone Library window back to the hardware deck,
                            // sync the queue scroll anchor whenever the active song changed while inactive.
                            scrollToActiveQueueTrack(proxy: scrollProxy, animated: false, force: false)
                        }
                    }

                    queueMicroFooter(onLocateCurrent: {
                        if isSearching {
                            searchQuery = ""
                            DispatchQueue.main.async {
                                scrollToActiveQueueTrack(proxy: scrollProxy, animated: true, force: true)
                            }
                        } else {
                            scrollToActiveQueueTrack(proxy: scrollProxy, animated: true, force: true)
                        }
                    })
                }
            }
        }
    }

    @ViewBuilder
    private func queueRowView(at idx: Int, palSig: String) -> some View {
        let t = store.playQueue[idx]
        PlayQueueRowView(
            queueSelection: queueSelection,
            index: idx,
            title: t.title,
            artist: t.artist,
            artworkKey: t.artworkKey,
            localAudioPath: t.originType == .local ? t.filePath : nil,
            isRemote: t.originType == .remote,
            isCached: t.originType == .remote && store.isTrackPrefixCached(t),
            isCurrent: idx == store.queueIndex,
            isLCDMonochrome: palette.isLCDMonochrome,
            paletteSignature: palSig,
            accent: palette.accent,
            primaryText: palette.primaryText,
            secondaryText: palette.secondaryText,
            invertedHighlightBg: palette.invertedHighlightBg,
            invertedHighlightText: palette.invertedHighlightText,
            compactHeader: compactHeader,
            onSelect: {
                queueSelection.selectedQueueIndex = idx
            },
            onPlay: {
                guard !store.isSkinTransitionInputGuarded else { return }
                queueSelection.selectedQueueIndex = idx
                store.queueIndex = idx
                store.commandBus.playTrack(t, inQueue: store.playQueue)
            }
        )
        .equatable()
        .id(Self.queueRowAnchorID(idx))
        .contextMenu {
            Button("立即播放") {
                guard !store.isSkinTransitionInputGuarded else { return }
                queueSelection.selectedQueueIndex = idx
                store.queueIndex = idx
                store.commandBus.playTrack(t, inQueue: store.playQueue)
            }
            Divider()
            Button(t.isFavorite ? "取消红心收藏" : "红心收藏（永久保留）") {
                store.toggleFavorite(for: t)
            }
            Button("添加到歌单…") {
                store.addToPlaylistTrackIDs = [t.id]
            }
            if t.originType == .local && !t.folderPath.isEmpty && !store.isLocalFolderWatched(t.folderPath) {
                Divider()
                Button("将所在目录加入曲库") {
                    store.promoteFolderToLibrary(t.folderPath)
                }
            }
        }
    }

    private static func queueRowAnchorID(_ index: Int) -> String {
        "queue-row-\(index)"
    }

    private func scrollToActiveQueueTrack(proxy: ScrollViewProxy, animated: Bool, force: Bool) {
        let idx = store.queueIndex
        guard idx >= 0, idx < store.playQueue.count else { return }
        let sig = "\(idx)|\(store.currentTrack?.id ?? "")|\(store.playQueue.count)"
        if !force && lastScrolledQueueTarget == sig {
            return
        }
        lastScrolledQueueTarget = sig
        let targetID = Self.queueRowAnchorID(idx)
        if animated {
            withAnimation(.easeOut(duration: 0.22)) {
                proxy.scrollTo(targetID, anchor: .center)
            }
        } else {
            proxy.scrollTo(targetID, anchor: .center)
        }
    }

    private func queueMicroFooter(onLocateCurrent: @escaping () -> Void) -> some View {
        let repeatActive = store.repeatMode != .off
        let footerCountLabel: String = isSearching
            ? "匹配 \(filteredQueueIndices.count) / \(store.playQueue.count)"
            : "\(store.playQueue.isEmpty ? 0 : min(store.queueIndex + 1, store.playQueue.count)) / \(store.playQueue.count)"
        return VStack(spacing: 0) {
            Rectangle()
                .fill(palette.border.opacity(0.65))
                .frame(height: 0.75)

            HStack(spacing: 6) {
                Button(action: onLocateCurrent) {
                    Text(verbatim: footerCountLabel)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundColor(palette.secondaryText)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isSearching ? "清空搜索并定位到当前播放曲目" : "定位到当前播放曲目")

                Spacer(minLength: 4)

                HStack(spacing: 3) {
                    Button {
                        guard !store.isSkinTransitionInputGuarded else { return }
                        store.commandBus.toggleShuffle()
                    } label: {
                        Image(systemName: "shuffle")
                            .font(.system(size: 10.5, weight: store.isShuffled ? .bold : .medium))
                            .foregroundColor(
                                store.isShuffled
                                    ? (palette.isLCDMonochrome ? palette.invertedHighlightText : palette.accent)
                                    : palette.secondaryText.opacity(0.75)
                            )
                            .frame(width: 22, height: 20)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(
                                        store.isShuffled
                                            ? (palette.isLCDMonochrome ? palette.invertedHighlightBg : palette.accent.opacity(0.14))
                                            : Color.clear
                                    )
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(store.isShuffled ? "随机播放：开启" : "随机播放：关闭")

                    Button {
                        guard !store.isSkinTransitionInputGuarded else { return }
                        store.commandBus.cycleRepeatMode()
                    } label: {
                        Image(systemName: store.repeatMode == .one ? "repeat.1" : "repeat")
                            .font(.system(size: 10.5, weight: repeatActive ? .bold : .medium))
                            .foregroundColor(
                                repeatActive
                                    ? (palette.isLCDMonochrome ? palette.invertedHighlightText : palette.accent)
                                    : palette.secondaryText.opacity(0.75)
                            )
                            .frame(width: 22, height: 20)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(
                                        repeatActive
                                            ? (palette.isLCDMonochrome ? palette.invertedHighlightBg : palette.accent.opacity(0.14))
                                            : Color.clear
                                    )
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("循环模式：\(store.repeatMode.rawValue)")

                    Rectangle()
                        .fill(palette.border.opacity(0.8))
                        .frame(width: 0.75, height: 11)
                        .padding(.horizontal, 2)

                    Button("清空") {
                        guard !store.isSkinTransitionInputGuarded else { return }
                        if store.playQueue.count > 15 {
                            isClearQueueConfirmPresented = true
                        } else {
                            searchQuery = ""
                            store.clearPlayQueueWithUndo()
                        }
                    }
                    .font(.system(size: 10.5, weight: .medium))
                    .buttonStyle(.plain)
                    .foregroundColor(palette.secondaryText)
                    .padding(.horizontal, 4)
                    .frame(height: 20)
                    .contentShape(Rectangle())
                    .help("清空当前播放队列")
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
        }
    }

    @ViewBuilder
    private var historyListBody: some View {
        if store.playHistory.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 24))
                    .foregroundColor(palette.secondaryText.opacity(0.45))
                Text("暂无历史播放记录")
                    .font(.system(size: 12))
                    .foregroundColor(palette.secondaryText)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if isSearching && !isFilteringSearch && filteredHistoryEntries.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 20, weight: .light))
                    .foregroundColor(palette.secondaryText.opacity(0.55))
                Text("历史记录中未找到「\(trimmedSearchQuery)」")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(palette.secondaryText)
                    .multilineTextAlignment(.center)
                Button("清空搜索") {
                    searchQuery = ""
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(palette.primaryText)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(palette.cardSurface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(palette.border, lineWidth: 0.8)
                )
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let palSig = paletteSignature
            let visibleHistory = isSearching ? filteredHistoryEntries : store.playHistory
            LayoutIsolationBarrier {
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(visibleHistory) { entry in
                            let t = entry.track
                            PlayQueueHistoryRowView(
                                queueSelection: queueSelection,
                                entryID: entry.id,
                                title: t.title,
                                artist: t.artist,
                                artworkKey: t.artworkKey,
                                localAudioPath: t.originType == .local ? t.filePath : nil,
                                playedAtLabel: formatRelativePlayTime(entry.playedAt),
                                isCurrent: store.currentTrack?.id == t.id,
                                paletteSignature: palSig,
                                accent: palette.accent,
                                primaryText: palette.primaryText,
                                secondaryText: palette.secondaryText,
                                onSelect: {
                                    queueSelection.selectedHistoryEntryID = entry.id
                                },
                                onPlay: {
                                    guard !store.isSkinTransitionInputGuarded else { return }
                                    queueSelection.selectedHistoryEntryID = entry.id
                                    store.commandBus.playTrack(t, inQueue: store.playHistory.map(\.track))
                                }
                            )
                            .equatable()
                            .contextMenu {
                                Button("立即播放") {
                                    guard !store.isSkinTransitionInputGuarded else { return }
                                    queueSelection.selectedHistoryEntryID = entry.id
                                    store.commandBus.playTrack(t, inQueue: store.playHistory.map(\.track))
                                }
                                Divider()
                                Button(t.isFavorite ? "取消红心收藏" : "红心收藏（永久保留）") {
                                    store.toggleFavorite(for: t)
                                }
                                Button("添加到歌单…") {
                                    store.addToPlaylistTrackIDs = [t.id]
                                }
                                if t.originType == .local && !t.folderPath.isEmpty && !store.isLocalFolderWatched(t.folderPath) {
                                    Divider()
                                    Button("将所在目录加入曲库") {
                                        store.promoteFolderToLibrary(t.folderPath)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.bottom, 12)
                }
            }
        }
    }
}

/// Fixed-height Companion Queue row:
/// - Single-click selects/highlights the row (never switches playback accidentally).
/// - Double-click (via timestamp delta against `NSEvent.doubleClickInterval`, zero single-click lag) plays immediately.
/// - Hovering the cover thumbnail exposes a crisp one-click play (`▶`) button.
/// - 4-digit indices render cleanly on a single line without thousand-separator commas (`6784`, never `6,7 / 84`).
public struct PlayQueueRowView: View, Equatable {
    @ObservedObject public var queueSelection: PlayQueueSelectionStore
    public let index: Int
    public let title: String
    public let artist: String
    public let artworkKey: String
    public let localAudioPath: String?
    public let isRemote: Bool
    public let isCached: Bool
    public let isCurrent: Bool
    public let isLCDMonochrome: Bool
    public let paletteSignature: String
    public let accent: Color
    public let primaryText: Color
    public let secondaryText: Color
    public let invertedHighlightBg: Color
    public let invertedHighlightText: Color
    public let compactHeader: Bool
    public let onSelect: () -> Void
    public let onPlay: () -> Void

    public static func == (lhs: PlayQueueRowView, rhs: PlayQueueRowView) -> Bool {
        lhs.queueSelection === rhs.queueSelection
            && lhs.index == rhs.index
            && lhs.title == rhs.title
            && lhs.artist == rhs.artist
            && lhs.artworkKey == rhs.artworkKey
            && lhs.localAudioPath == rhs.localAudioPath
            && lhs.isRemote == rhs.isRemote
            && lhs.isCached == rhs.isCached
            && lhs.isCurrent == rhs.isCurrent
            && lhs.isLCDMonochrome == rhs.isLCDMonochrome
            && lhs.paletteSignature == rhs.paletteSignature
            && lhs.compactHeader == rhs.compactHeader
    }

    @State private var isRowHovered: Bool = false
    @State private var isCoverHovered: Bool = false
    @State private var doubleClickTracker = PlayQueueRowHelper.DoubleClickTracker()

    public init(
        queueSelection: PlayQueueSelectionStore,
        index: Int,
        title: String,
        artist: String,
        artworkKey: String,
        localAudioPath: String?,
        isRemote: Bool,
        isCached: Bool,
        isCurrent: Bool,
        isLCDMonochrome: Bool,
        paletteSignature: String,
        accent: Color,
        primaryText: Color,
        secondaryText: Color,
        invertedHighlightBg: Color,
        invertedHighlightText: Color,
        compactHeader: Bool,
        onSelect: @escaping () -> Void,
        onPlay: @escaping () -> Void
    ) {
        self.queueSelection = queueSelection
        self.index = index
        self.title = title
        self.artist = artist
        self.artworkKey = artworkKey
        self.localAudioPath = localAudioPath
        self.isRemote = isRemote
        self.isCached = isCached
        self.isCurrent = isCurrent
        self.isLCDMonochrome = isLCDMonochrome
        self.paletteSignature = paletteSignature
        self.accent = accent
        self.primaryText = primaryText
        self.secondaryText = secondaryText
        self.invertedHighlightBg = invertedHighlightBg
        self.invertedHighlightText = invertedHighlightText
        self.compactHeader = compactHeader
        self.onSelect = onSelect
        self.onPlay = onPlay
    }

    public var body: some View {
        let isSelected = (queueSelection.selectedQueueIndex == index)
        let isSelectedOnly = isSelected && !isCurrent
        let activeText = (isCurrent && isLCDMonochrome) ? invertedHighlightText : (isCurrent ? accent : primaryText)
        let activeSub = (isCurrent && isLCDMonochrome) ? invertedHighlightText.opacity(0.8) : secondaryText
        let coverSize: CGFloat = compactHeader ? 26 : 32
        let indexLabel = isCurrent ? "♫" : PlayQueueRowHelper.formatTrackIndex(zeroBasedIndex: index)

        HStack(spacing: 8) {
            Text(verbatim: indexLabel)
                .font(.system(size: 10.5, weight: isCurrent ? .bold : .regular, design: .monospaced))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.78)
                .foregroundColor(isCurrent ? activeText : secondaryText.opacity(0.68))
                .frame(width: 34, alignment: .trailing)

            ZStack {
                AsyncArtworkView(
                    artworkKey: artworkKey,
                    localAudioPath: localAudioPath,
                    size: coverSize,
                    cornerRadius: 5
                )

                if isCoverHovered {
                    Button(action: onPlay) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(Color.black.opacity(0.56))
                            Image(systemName: "play.fill")
                                .font(.system(size: compactHeader ? 9.5 : 11, weight: .bold))
                                .foregroundColor(.white)
                        }
                        .frame(width: coverSize, height: coverSize)
                    }
                    .buttonStyle(.plain)
                    .help("播放此曲")
                }
            }
            .frame(width: coverSize, height: coverSize)
            .onHover { hovering in
                isCoverHovered = hovering
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: compactHeader ? 11.5 : 12, weight: isCurrent ? .bold : .regular))
                    .foregroundColor(activeText)
                    .lineLimit(1)
                Text(artist)
                    .font(.system(size: 10))
                    .foregroundColor(activeSub)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if isRemote {
                Circle()
                    .fill(isCached ? Color.green : Color.cyan)
                    .frame(width: 5, height: 5)
                    .help(isCached ? "已预缓本地" : "远端音源")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: compactHeader ? 34 : 44)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(
                    isCurrent
                        ? (isLCDMonochrome ? invertedHighlightBg : accent.opacity(0.16))
                        : (isSelectedOnly
                            ? (isLCDMonochrome ? invertedHighlightBg.opacity(0.18) : accent.opacity(0.22))
                            : (isRowHovered ? primaryText.opacity(0.06) : Color.clear))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(
                    isSelectedOnly
                        ? (isLCDMonochrome ? invertedHighlightBg.opacity(0.65) : accent.opacity(0.55))
                        : Color.clear,
                    lineWidth: 1.0
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(
                    isSelected && !isLCDMonochrome ? accent.opacity(0.45) : Color.clear,
                    lineWidth: 1
                )
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            isRowHovered = hovering
        }
        .onTapGesture {
            let outcome = doubleClickTracker.registerTap(
                itemID: String(index),
                at: CFAbsoluteTimeGetCurrent(),
                doubleClickInterval: NSEvent.doubleClickInterval
            )
            switch outcome {
            case .singleClickSelect:
                onSelect()
            case .doubleClickPlay:
                onPlay()
            }
        }
    }
}

private struct PlayQueueHistoryRowView: View, Equatable {
    @ObservedObject var queueSelection: PlayQueueSelectionStore
    let entryID: Int64
    let title: String
    let artist: String
    let artworkKey: String
    let localAudioPath: String?
    let playedAtLabel: String
    let isCurrent: Bool
    let paletteSignature: String
    let accent: Color
    let primaryText: Color
    let secondaryText: Color
    let onSelect: () -> Void
    let onPlay: () -> Void

    static func == (lhs: PlayQueueHistoryRowView, rhs: PlayQueueHistoryRowView) -> Bool {
        lhs.queueSelection === rhs.queueSelection
            && lhs.entryID == rhs.entryID
            && lhs.title == rhs.title
            && lhs.artist == rhs.artist
            && lhs.artworkKey == rhs.artworkKey
            && lhs.localAudioPath == rhs.localAudioPath
            && lhs.playedAtLabel == rhs.playedAtLabel
            && lhs.isCurrent == rhs.isCurrent
            && lhs.paletteSignature == rhs.paletteSignature
    }

    @State private var isRowHovered: Bool = false
    @State private var isCoverHovered: Bool = false
    @State private var doubleClickTracker = PlayQueueRowHelper.DoubleClickTracker()

    var body: some View {
        let isSelected = (queueSelection.selectedHistoryEntryID == entryID)
        HStack(spacing: 9) {
            ZStack {
                AsyncArtworkView(
                    artworkKey: artworkKey,
                    localAudioPath: localAudioPath,
                    size: 32,
                    cornerRadius: 6
                )

                if isCoverHovered {
                    Button(action: onPlay) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.black.opacity(0.56))
                            Image(systemName: "play.fill")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(.white)
                        }
                        .frame(width: 32, height: 32)
                    }
                    .buttonStyle(.plain)
                    .help("播放此曲")
                }
            }
            .frame(width: 32, height: 32)
            .onHover { hovering in
                isCoverHovered = hovering
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12, weight: isCurrent ? .semibold : .regular))
                    .foregroundColor(isCurrent ? accent : primaryText)
                    .lineLimit(1)
                Text(artist)
                    .font(.system(size: 10.5))
                    .foregroundColor(secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(playedAtLabel)
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundColor(secondaryText.opacity(0.75))
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .frame(height: 44)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(
                    isSelected
                        ? accent.opacity(0.22)
                        : (isCurrent ? accent.opacity(0.13) : (isRowHovered ? primaryText.opacity(0.06) : Color.clear))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(isSelected ? accent.opacity(0.45) : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            isRowHovered = hovering
        }
        .onTapGesture {
            let outcome = doubleClickTracker.registerTap(
                itemID: String(entryID),
                at: CFAbsoluteTimeGetCurrent(),
                doubleClickInterval: NSEvent.doubleClickInterval
            )
            switch outcome {
            case .singleClickSelect:
                onSelect()
            case .doubleClickPlay:
                onPlay()
            }
        }
    }
}

// ============================================================================
// 2. Synced Scrolling Lyrics View (Click-to-Seek, Bilingual, Trad<->Simp, Online Fetch)
// ============================================================================

public struct SyncedLyricsView: View {
    @ObservedObject var store: TapeAmpStore
    /// Observes ONLY `LyricClockStore` (~0.2 Hz on active line transitions — zero 30 Hz meter or 10 Hz clock wakeups!).
    @ObservedObject var lyricClock: LyricClockStore
    public let palette: SkinPalette
    public var immersive: Bool = false
    public var compactDualBay: Bool = false

    @State private var followState = LyricsAutoFollowState()

    @MainActor
    public init(store: TapeAmpStore, palette: SkinPalette, immersive: Bool = false, compactDualBay: Bool = false) {
        self.store = store
        self.lyricClock = store.clock.lyric
        self.palette = palette
        self.immersive = immersive
        self.compactDualBay = compactDualBay
    }

    private var activeTargetLineIndex: Int? {
        let count = store.parsedLyrics.lines.count
        guard count > 0 else { return nil }
        if let idx = lyricClock.activeLyricIndex, idx >= 0, idx < count {
            return idx
        }
        return 0
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Controls bar (hidden when no track is loaded to avoid empty-state visual noise!)
            if !immersive && store.currentTrack != nil {
                HStack(spacing: 6) {
                    if palette.material.isHardware {
                        HardwareTactileSegmentedControl(
                            options: EncodingFixer.ChineseScriptMode.allCases.map { ($0.rawValue, $0) },
                            selection: $store.chineseScriptMode,
                            palette: palette,
                            compactHeight: compactDualBay ? 16 : 19
                        )
                    } else {
                        Picker("", selection: $store.chineseScriptMode) {
                            ForEach(EncodingFixer.ChineseScriptMode.allCases, id: \.self) { m in
                                Text(m.rawValue).tag(m)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 120)
                        .controlSize(.mini)
                    }

                    Spacer(minLength: 4)

                    Button("-0.5s") { store.lyricOffsetSeconds -= 0.5 }
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundColor(palette.secondaryText)
                        .buttonStyle(.plain)
                        .help("歌词提前 0.5 秒")
                    Button("+0.5s") { store.lyricOffsetSeconds += 0.5 }
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundColor(palette.secondaryText)
                        .buttonStyle(.plain)
                        .help("歌词延后 0.5 秒")

                    Button {
                        store.showDesktopLyrics.toggle()
                    } label: {
                        Text("桌面歌词")
                            .font(.system(size: 9.5, weight: store.showDesktopLyrics ? .bold : .semibold))
                            .foregroundColor(
                                store.showDesktopLyrics
                                    ? (palette.isLCDMonochrome ? palette.invertedHighlightText : palette.accent)
                                    : palette.secondaryText
                            )
                            .padding(.horizontal, 6)
                            .frame(height: compactDualBay ? 16 : 19)
                            .background(
                                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                    .fill(
                                        store.showDesktopLyrics
                                            ? (palette.isLCDMonochrome ? palette.invertedHighlightBg : palette.accent.opacity(0.18))
                                            : (palette.isLCDMonochrome ? Color.black.opacity(0.08) : palette.cardSurface)
                                    )
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                    .strokeBorder(
                                        store.showDesktopLyrics
                                            ? (palette.isLCDMonochrome ? palette.invertedHighlightBg : palette.accent.opacity(0.45))
                                            : palette.border,
                                        lineWidth: 0.7
                                    )
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 4.5, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .help(store.showDesktopLyrics ? "关闭桌面悬浮歌词" : "开启桌面悬浮歌词")
                    .accessibilityLabel("桌面悬浮歌词")
                    .accessibilityValue(store.showDesktopLyrics ? "已开启" : "已关闭")

                    Menu {
                        Button("在线搜词（仅保存曲库）") {
                            Task { await store.fetchOnlineLyricsForCurrentTrack(writeToFile: false) }
                        }
                        Button("在线搜词并写入文件") {
                            Task { await store.fetchOnlineLyricsForCurrentTrack(writeToFile: true) }
                        }
                        Divider()
                        Toggle("顶部菜单栏歌词", isOn: $store.showMenuBarLyrics)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 11.5))
                            .foregroundColor(palette.secondaryText)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("歌词搜索与菜单栏歌词")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, compactDualBay ? 3 : 5)
            }

            if store.parsedLyrics.lines.isEmpty {
                VStack(spacing: compactDualBay ? 6 : 10) {
                    if !compactDualBay {
                        Image(systemName: store.currentTrack == nil ? "music.note" : "music.note.list")
                            .font(.system(size: 24, weight: .light))
                            .foregroundColor(immersive ? .white.opacity(0.4) : palette.secondaryText.opacity(0.55))
                    }
                    Text(store.currentTrack == nil ? "尚未开始播放" : "暂无歌词")
                        .font(.system(size: compactDualBay ? 11.5 : 12.5, weight: .semibold))
                        .foregroundColor(immersive ? .white.opacity(0.72) : palette.primaryText)
                    if store.currentTrack != nil {
                        Button("在线匹配歌词") {
                            Task { await store.fetchOnlineLyricsForCurrentTrack(writeToFile: false) }
                        }
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(palette.isLCDMonochrome ? palette.invertedHighlightText : palette.accent)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(palette.isLCDMonochrome ? palette.invertedHighlightBg : palette.cardSurface)
                        .cornerRadius(6)
                        .buttonStyle(.plain)
                    } else if !immersive {
                        HStack(spacing: 7) {
                            Button(action: { store.pickAndQueueTemporaryLocalMedia(append: false) }) {
                                HStack(spacing: 4) {
                                    Image(systemName: "plus.circle.fill")
                                        .font(.system(size: 10.5))
                                    Text("添加音乐")
                                        .font(.system(size: 11, weight: .semibold))
                                }
                                .foregroundColor(palette.isLCDMonochrome ? palette.invertedHighlightText : .white)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                        .fill(palette.isLCDMonochrome ? palette.invertedHighlightBg : palette.accent)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                            }
                            .buttonStyle(.plain)

                            if store.stats.totalTracks > 0 {
                                Button(action: { store.commandBus.openLibrary() }) {
                                    Text("打开曲库")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundColor(palette.primaryText)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(RoundedRectangle(cornerRadius: 6.5, style: .continuous).fill(palette.cardSurface))
                                        .overlay(RoundedRectangle(cornerRadius: 6.5, style: .continuous).strokeBorder(palette.border, lineWidth: 0.8))
                                        .contentShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        Text("或直接拖入音频文件 / 文件夹")
                            .font(.system(size: 10.5))
                            .foregroundColor(palette.secondaryText.opacity(0.76))
                    }
                }
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                LayoutIsolationBarrier {
                    ScrollViewReader { proxy in
                        ZStack(alignment: .bottomTrailing) {
                            ScrollView(showsIndicators: false) {
                                LazyVStack(alignment: immersive ? .leading : .center, spacing: immersive ? 18 : (compactDualBay ? 5 : 9)) {
                                    Spacer().frame(height: immersive ? 36 : (compactDualBay ? 8 : 20))
                                    ForEach(store.parsedLyrics.lines.indices, id: \.self) { idx in
                                        let line = store.parsedLyrics.lines[idx]
                                        let isActive = (idx == lyricClock.activeLyricIndex)
                                        let useInvertedLCD = !immersive && palette.isLCDMonochrome && isActive
                                        VStack(alignment: immersive ? .leading : .center, spacing: compactDualBay ? 1 : 2.5) {
                                            Text(line.text)
                                                .font(.system(
                                                    size: immersive ? (isActive ? 25 : 19) : (compactDualBay ? (isActive ? 12.5 : 11) : (isActive ? 14 : 12)),
                                                    weight: isActive ? .bold : .medium
                                                ))
                                                .foregroundColor(
                                                    useInvertedLCD
                                                        ? palette.invertedHighlightText
                                                        : (isActive
                                                            ? (immersive ? .white : palette.accent)
                                                            : (immersive ? .white.opacity(0.45) : palette.primaryText.opacity(palette.isLCDMonochrome ? 0.78 : 0.62)))
                                                )
                                                .multilineTextAlignment(immersive ? .leading : .center)

                                            if let trans = line.translation, !trans.isEmpty {
                                                Text(trans)
                                                    .font(.system(size: immersive ? 14.5 : (compactDualBay ? 9.5 : 10.5)))
                                                    .foregroundColor(
                                                        useInvertedLCD
                                                            ? palette.invertedHighlightText.opacity(0.86)
                                                            : (isActive
                                                                ? (immersive ? .white.opacity(0.82) : palette.primaryText.opacity(0.85))
                                                                : (immersive ? .white.opacity(0.35) : palette.secondaryText.opacity(0.70)))
                                                    )
                                                    .multilineTextAlignment(immersive ? .leading : .center)
                                            }
                                        }
                                        .padding(.horizontal, useInvertedLCD ? 9 : 4)
                                        .padding(.vertical, useInvertedLCD ? 3.5 : 1)
                                        .frame(maxWidth: .infinity, alignment: immersive ? .leading : .center)
                                        .background(
                                            RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                                .fill(useInvertedLCD ? palette.invertedHighlightBg : Color.clear)
                                        )
                                        .padding(.horizontal, immersive ? 4 : 10)
                                        .id(idx)
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            guard !store.isSkinTransitionInputGuarded else { return }
                                            if line.timestamp >= 0 {
                                                // Tapping any lyric line seeks AND resumes auto-follow cleanly
                                                followState.resumeAutoFollow(at: CFAbsoluteTimeGetCurrent())
                                                store.commandBus.seek(to: line.timestamp)
                                                scrollToLyricLine(idx, proxy: proxy, animated: true)
                                            }
                                        }
                                    }
                                    Spacer().frame(height: immersive ? 160 : (compactDualBay ? 24 : 60))
                                }
                                .background(
                                    LyricsUserScrollObserverBridge { isExplicit in
                                        let now = CFAbsoluteTimeGetCurrent()
                                        if followState.registerUserScroll(at: now, isExplicitUserInput: isExplicit) {
                                            // State updated cleanly without fighting the user's scroll gesture
                                        }
                                    }
                                    .frame(width: 1, height: 1)
                                )
                            }

                            // Floating "回到当前" pill shown ONLY while user is manually browsing synced lyrics
                            if followState.isUserBrowsing, let targetIdx = lyricClock.activeLyricIndex,
                               targetIdx >= 0, targetIdx < store.parsedLyrics.lines.count {
                                returnToCurrentLyricPill {
                                    followState.resumeAutoFollow(at: CFAbsoluteTimeGetCurrent())
                                    scrollToLyricLine(targetIdx, proxy: proxy, animated: true)
                                }
                                .padding(.trailing, immersive ? 16 : 10)
                                .padding(.bottom, immersive ? 16 : 10)
                                .transition(.opacity.combined(with: .scale(scale: 0.92)))
                            }
                        }
                        .animation(.easeOut(duration: 0.18), value: followState.isUserBrowsing)
                        .onAppear {
                            // Returning from Comments / Queue / Library / skin switch always snaps straight to the singing line!
                            snapToActiveLyricOnReentry(proxy: proxy)
                        }
                        .onChange(of: store.currentTrack?.id) { _, _ in
                            snapToActiveLyricOnReentry(proxy: proxy)
                        }
                        .onChange(of: store.parsedLyrics.lines.count) { _, newCount in
                            guard newCount > 0 else { return }
                            snapToActiveLyricOnReentry(proxy: proxy)
                        }
                        .onChange(of: store.isHardwareLibraryExpanded) { _, expanded in
                            if !expanded {
                                snapToActiveLyricOnReentry(proxy: proxy)
                            }
                        }
                        .onChange(of: lyricClock.activeLyricIndex) { _, newIdx in
                            guard followState.shouldAutoScrollOnActiveLineChange,
                                  let i = newIdx,
                                  store.shouldAnimateVisuals else { return }
                            scrollToLyricLine(i, proxy: proxy, animated: store.isAppActive)
                        }
                    }
                }
            }
        }
    }

    private func snapToActiveLyricOnReentry(proxy: ScrollViewProxy) {
        followState.resumeAutoFollow(at: CFAbsoluteTimeGetCurrent(), suppressionWindow: 0.55)
        DispatchQueue.main.async {
            guard !followState.isUserBrowsing, let target = activeTargetLineIndex else { return }
            scrollToLyricLine(target, proxy: proxy, animated: false)
        }
        // Second layout-settled pass guarantees accurate centering on tall multi-line bilingual LazyVStacks
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
            guard !followState.isUserBrowsing, let target = activeTargetLineIndex else { return }
            scrollToLyricLine(target, proxy: proxy, animated: false)
        }
    }

    private func scrollToLyricLine(_ idx: Int, proxy: ScrollViewProxy, animated: Bool) {
        guard idx >= 0, idx < store.parsedLyrics.lines.count else { return }
        followState.beginProgrammaticScroll(at: CFAbsoluteTimeGetCurrent())
        if animated {
            withAnimation(.easeOut(duration: 0.30)) {
                proxy.scrollTo(idx, anchor: .center)
            }
        } else {
            proxy.scrollTo(idx, anchor: .center)
        }
    }

    private func returnToCurrentLyricPill(action: @escaping () -> Void) -> some View {
        let fg: Color = immersive
            ? .white
            : (palette.isLCDMonochrome ? palette.invertedHighlightText : palette.accent)
        let bg: Color = immersive
            ? Color.black.opacity(0.62)
            : (palette.isLCDMonochrome
                ? palette.invertedHighlightBg
                : (palette.isLight ? Color.white.opacity(0.94) : Color(hex: "#1c2028").opacity(0.94)))
        let stroke: Color = immersive
            ? Color.white.opacity(0.28)
            : (palette.isLCDMonochrome ? palette.invertedHighlightText.opacity(0.35) : palette.accent.opacity(0.38))

        return Button(action: action) {
            HStack(spacing: 4.5) {
                Image(systemName: "scope")
                    .font(.system(size: compactDualBay ? 9.5 : 10.5, weight: .semibold))
                Text("回到当前")
                    .font(.system(size: compactDualBay ? 10 : 10.8, weight: .semibold))
            }
            .foregroundColor(fg)
            .padding(.horizontal, compactDualBay ? 8 : 10)
            .padding(.vertical, compactDualBay ? 4 : 5.5)
            .background(Capsule(style: .continuous).fill(bg))
            .overlay(Capsule(style: .continuous).strokeBorder(stroke, lineWidth: 0.9))
            .shadow(color: Color.black.opacity(palette.isLight && !immersive ? 0.16 : 0.42), radius: 6, x: 0, y: 2.5)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("定位到正在播放的歌词并恢复自动滚动")
    }
}

/// AppKit bridge observing genuine user scroll gestures (trackpad live scroll, discrete mouse wheel,
/// and scrollbar thumb dragging) on the enclosing `NSScrollView`, with deterministic monitor cleanup.
private struct LyricsUserScrollObserverBridge: NSViewRepresentable {
    let onUserScroll: (_ isExplicitUserInput: Bool) -> Void

    func makeNSView(context: Context) -> LyricsScrollObserverNSView {
        let view = LyricsScrollObserverNSView()
        view.onUserScroll = onUserScroll
        return view
    }

    func updateNSView(_ nsView: LyricsScrollObserverNSView, context: Context) {
        nsView.onUserScroll = onUserScroll
        nsView.attachIfNeeded()
    }

    static func dismantleNSView(_ nsView: LyricsScrollObserverNSView, coordinator: ()) {
        nsView.detach()
    }
}

private final class LyricsScrollObserverNSView: NSView {
    var onUserScroll: ((_ isExplicitUserInput: Bool) -> Void)?
    private weak var observedScrollView: NSScrollView?
    private var notificationTokens: [NSObjectProtocol] = []
    private var wheelMonitor: Any?

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            detach()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            detach()
        } else {
            attachIfNeeded()
            DispatchQueue.main.async { [weak self] in
                self?.attachIfNeeded()
            }
        }
    }

    func attachIfNeeded() {
        guard window != nil, let sv = enclosingScrollView else { return }
        if observedScrollView === sv && !notificationTokens.isEmpty { return }
        detach()
        observedScrollView = sv
        sv.contentView.postsBoundsChangedNotifications = true

        let nc = NotificationCenter.default
        let t1 = nc.addObserver(
            forName: NSScrollView.willStartLiveScrollNotification,
            object: sv,
            queue: .main
        ) { [weak self] _ in
            self?.onUserScroll?(true)
        }
        let t2 = nc.addObserver(
            forName: NSScrollView.didLiveScrollNotification,
            object: sv,
            queue: .main
        ) { [weak self] _ in
            self?.onUserScroll?(true)
        }
        let t3 = nc.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: sv.contentView,
            queue: .main
        ) { [weak self] _ in
            self?.onUserScroll?(false)
        }
        notificationTokens = [t1, t2, t3]

        wheelMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self, weak sv] event in
            guard let self, let sv, let win = self.window, event.window === win else { return event }
            if abs(event.scrollingDeltaY) > 0.01 || abs(event.deltaY) > 0.01 {
                let pt = sv.convert(event.locationInWindow, from: nil)
                if sv.bounds.contains(pt) {
                    self.onUserScroll?(true)
                }
            }
            return event
        }
    }

    func detach() {
        let nc = NotificationCenter.default
        for tok in notificationTokens {
            nc.removeObserver(tok)
        }
        notificationTokens.removeAll()
        if let mon = wheelMonitor {
            NSEvent.removeMonitor(mon)
            wheelMonitor = nil
        }
        observedScrollView = nil
    }

    deinit {
        detach()
    }
}

// ============================================================================
// 3. Song Detail & Full-Window Synced Lyrics Page (QQ Music-Inspired Unified Flow)
// ============================================================================

public struct ImmersiveNowPlayingView: View {
    @ObservedObject var store: TapeAmpStore
    public let palette: SkinPalette

    private var darkPanelPalette: SkinPalette {
        SkinPalette.resolve(
            skin: .liquidGlass,
            colorScheme: .dark,
            ambientPrimary: store.ambientPrimaryColor,
            ambientAccent: store.ambientAccentColor
        )
    }

    public var body: some View {
        ZStack {
            // 100% solid opaque dark studio base so underlying library & dock NEVER bleed through!
            Color(red: 0.06, green: 0.07, blue: 0.10)
                .ignoresSafeArea()

            // Soft atmospheric album-extracted gradient layered cleanly atop the solid base
            LinearGradient(
                colors: [
                    store.ambientPrimaryColor.opacity(0.58),
                    Color(red: 0.07, green: 0.08, blue: 0.11).opacity(0.88),
                    store.ambientAccentColor.opacity(0.24)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        // Top bar: collapse chevron + calm format readout + lyrics options menu
                        HStack(spacing: 12) {
                            Button(action: {
                                withAnimation(.easeInOut(duration: 0.22)) {
                                    store.showImmersiveView = false
                                }
                            }) {
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(.white.opacity(0.82))
                                    .frame(width: 30, height: 28)
                                    .background(Color.white.opacity(0.10))
                                    .cornerRadius(8)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("返回主界面 (Esc)")

                            Spacer()

                            if let spec = store.currentTrack?.specBadge, !spec.isEmpty {
                                Text(spec)
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .foregroundColor(.white.opacity(0.62))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(Color.white.opacity(0.08))
                                    .cornerRadius(6)
                            }

                            Button(action: { store.showSkinPopover.toggle() }) {
                                Image(systemName: "paintpalette")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(store.showSkinPopover ? palette.accent : .white.opacity(0.82))
                                    .frame(width: 30, height: 28)
                                    .background(store.showSkinPopover ? palette.accent.opacity(0.22) : Color.white.opacity(0.10))
                                    .cornerRadius(8)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("切换皮肤外观 (⌘⇧T)")
                            .popover(isPresented: $store.showSkinPopover, arrowEdge: .bottom) {
                                SkinSwitcherPopoverView(store: store, palette: darkPanelPalette) {
                                    store.showSkinPopover = false
                                }
                            }

                            Menu {
                                Picker("歌词字形", selection: $store.chineseScriptMode) {
                                    ForEach(EncodingFixer.ChineseScriptMode.allCases, id: \.self) { m in
                                        Text(m.rawValue).tag(m)
                                    }
                                }
                                Divider()
                                Button("歌词提前 0.5 秒") { store.lyricOffsetSeconds -= 0.5 }
                                Button("歌词延后 0.5 秒") { store.lyricOffsetSeconds += 0.5 }
                                if abs(store.lyricOffsetSeconds) > 0.01 {
                                    Button("重置歌词偏移（当前 \(String(format: "%+.1fs", store.lyricOffsetSeconds))）") {
                                        store.lyricOffsetSeconds = 0
                                    }
                                }
                                Divider()
                                Button("在线匹配歌词（保存曲库）") {
                                    Task { await store.fetchOnlineLyricsForCurrentTrack(writeToFile: false) }
                                }
                                Button("在线匹配歌词并写入文件") {
                                    Task { await store.fetchOnlineLyricsForCurrentTrack(writeToFile: true) }
                                }
                                if let cur = store.currentTrack {
                                    Divider()
                                    Button("编辑元信息…") {
                                        store.openTagEditor(for: [cur])
                                    }
                                }
                                Divider()
                                Toggle("顶部菜单栏歌词", isOn: $store.showMenuBarLyrics)
                            } label: {
                                Image(systemName: "ellipsis")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(.white.opacity(0.82))
                                    .frame(width: 30, height: 28)
                                    .background(Color.white.opacity(0.10))
                                    .cornerRadius(8)
                                    .contentShape(Rectangle())
                            }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .fixedSize()
                            .help("歌词设置与在线匹配")
                        }
                        .padding(.leading, 84) // Clear macOS traffic lights cleanly
                        .padding(.trailing, 24)
                        .padding(.top, 16)
                        .padding(.bottom, 8)

                        // Center Split Stage: Album Artwork (Left) + Track Title & Flowing Lyrics (Right)
                        HStack(alignment: .center, spacing: 52) {
                            // Left: High-Res Album Cover
                            Group {
                                if let img = store.currentArtworkImage {
                                    Image(nsImage: img)
                                        .resizable()
                                        .aspectRatio(contentMode: .fill)
                                } else {
                                    ZStack {
                                        Color.white.opacity(0.08)
                                        Image(systemName: "music.note")
                                            .font(.system(size: 64))
                                            .foregroundColor(.white.opacity(0.32))
                                    }
                                }
                            }
                            .frame(width: 316, height: 316)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .shadow(color: .black.opacity(0.45), radius: 30, y: 14)

                            // Right: Track Header + Full Synced Lyrics
                            VStack(alignment: .leading, spacing: 14) {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(store.currentTrack?.title ?? "尚未播放歌曲")
                                        .font(.system(size: 26, weight: .bold))
                                        .foregroundColor(.white)
                                        .lineLimit(1)
                                    let subtitle = [store.currentTrack?.artist, store.currentTrack?.album]
                                        .compactMap { $0 }
                                        .filter { !$0.isEmpty }
                                        .joined(separator: " · ")
                                    Text(subtitle.isEmpty ? "点击左上角返回曲库选择歌曲" : subtitle)
                                        .font(.system(size: 14))
                                        .foregroundColor(.white.opacity(0.68))
                                        .lineLimit(1)
                                }
                                .padding(.leading, 4)

                                SyncedLyricsView(store: store, palette: darkPanelPalette, immersive: true)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }
                        .padding(.horizontal, 52)
                        .padding(.vertical, 16)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    // Allow opening Queue or Comments seamlessly right inside Song Detail view too!
                    if let panel = store.activeRightPanel {
                        Rectangle()
                            .fill(Color.white.opacity(0.10))
                            .frame(width: 1)
                        RightSidePanelView(store: store, mode: panel, palette: darkPanelPalette)
                            .frame(width: 310)
                            .transition(.move(edge: .trailing))
                    }
                }

                // Unified Bottom Control Bar (matches Main Workspace Dock 1:1!)
                immersiveBottomDock
            }
        }
    }

    private var immersiveBottomDock: some View {
        VStack(spacing: 0) {
            ImmersiveScrubberSection(clock: store.clock, accent: palette.accent) { target in
                store.seek(to: target)
            }

            HStack(spacing: 16) {
                // Left: Collapse + Track Mini Info + Heart + Comments
                HStack(spacing: 10) {
                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            store.showImmersiveView = false
                        }
                    }) {
                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.white.opacity(0.75))
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("收起歌曲详情页")

                    if let track = store.currentTrack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundColor(.white)
                                .lineLimit(1)
                            Text(track.artist)
                                .font(.system(size: 11))
                                .foregroundColor(.white.opacity(0.62))
                                .lineLimit(1)
                        }

                        Button(action: { store.toggleFavorite(for: track) }) {
                            Image(systemName: track.isFavorite ? "heart.fill" : "heart")
                                .font(.system(size: 13))
                                .foregroundColor(track.isFavorite ? Color(hex: "#f43f5e") : .white.opacity(0.72))
                                .frame(width: 26, height: 26)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(track.isFavorite ? "取消红心收藏" : "红心收藏")

                        let isCommentsOpen: Bool = {
                            if case .comments = store.activeRightPanel { return true }
                            return false
                        }()
                        Button(action: {
                            if let commentsPlugin = store.primaryCommentsPlugin {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    store.toggleCommentsPanel(pluginId: commentsPlugin.id)
                                }
                            } else {
                                store.showPluginManagerSheet = true
                                store.showTemporaryBanner("请在插件中心启用评论插件")
                            }
                        }) {
                            Image(systemName: isCommentsOpen ? "bubble.left.fill" : "bubble.left")
                                .font(.system(size: 12.5))
                                .foregroundColor(isCommentsOpen ? palette.accent : .white.opacity(0.72))
                                .frame(width: 26, height: 26)
                                .background(isCommentsOpen ? palette.accent.opacity(0.18) : Color.clear)
                                .cornerRadius(6)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("歌曲热评")
                    }
                }
                .frame(minWidth: 230, maxWidth: 300, alignment: .leading)

                Spacer(minLength: 10)

                // Center: Transport Controls + Clock
                HStack(spacing: 14) {
                    ImmersiveTimeLabel(clock: store.clock, showDuration: false)
                        .frame(width: 36, alignment: .trailing)

                    Button(action: { store.isShuffled.toggle() }) {
                        Image(systemName: "shuffle")
                            .font(.system(size: 12))
                            .foregroundColor(store.isShuffled ? palette.accent : .white.opacity(0.65))
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)

                    Button(action: { store.commandBus.previousTrack() }) {
                        Image(systemName: "backward.fill")
                            .font(.system(size: 15))
                            .foregroundColor(.white)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)

                    Button(action: { store.commandBus.playPause() }) {
                        Image(systemName: store.playbackState == .playing ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 36))
                            .foregroundColor(palette.accent)
                            .contentShape(Circle())
                    }.buttonStyle(.plain)

                    Button(action: { store.commandBus.nextTrack() }) {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 15))
                            .foregroundColor(.white)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)

                    Button(action: {
                        switch store.repeatMode {
                        case .off: store.repeatMode = .all
                        case .all: store.repeatMode = .one
                        case .one: store.repeatMode = .off
                        }
                    }) {
                        Image(systemName: store.repeatMode.icon)
                            .font(.system(size: 12))
                            .foregroundColor(store.repeatMode == .off ? .white.opacity(0.65) : palette.accent)
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)

                    ImmersiveTimeLabel(clock: store.clock, showDuration: true)
                        .frame(width: 36, alignment: .leading)
                }

                Spacer(minLength: 10)

                // Right: EQ + Volume + [词] Desktop Lyrics + ☰ Queue
                HStack(spacing: 10) {
                    let eqOn = store.isEQEnabled
                    Button(action: { store.showAudioSettingsSheet = true }) {
                        HStack(spacing: 5) {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(eqOn ? palette.accent : .white.opacity(0.72))
                            Text(eqOn ? "EQ · \(store.activeEQShortLabel)" : "EQ")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(eqOn ? palette.accent : .white.opacity(0.9))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(eqOn ? palette.accent.opacity(0.18) : Color.white.opacity(0.08))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(eqOn ? palette.accent.opacity(0.55) : Color.white.opacity(0.14), lineWidth: 1)
                        )
                        .cornerRadius(14)
                    }
                    .buttonStyle(.plain)
                    .help("打开均衡器 (EQ) 与声音设置")

                    DockVolumeControlView(
                        store: store,
                        accent: palette.accent,
                        secondaryText: .white.opacity(0.7)
                    )

                    DesktopLyricsBadgeButton(
                        store: store,
                        accent: palette.accent,
                        secondaryText: .white.opacity(0.75)
                    )

                    let isQueueOpen = store.activeRightPanel == .queue
                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            store.toggleQueuePanel()
                        }
                    }) {
                        Image(systemName: "list.bullet")
                            .font(.system(size: 13.5, weight: isQueueOpen ? .bold : .medium))
                            .foregroundColor(isQueueOpen ? palette.accent : .white.opacity(0.75))
                            .frame(width: 28, height: 26)
                            .background(isQueueOpen ? palette.accent.opacity(0.18) : Color.clear)
                            .cornerRadius(6)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("播放队列与历史")
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 20)
            .frame(height: 68)
        }
        .background(Color.black.opacity(0.28))
    }
}

private struct ImmersiveTimeLabel: View {
    @ObservedObject var secondClock: SecondClockStore
    let showDuration: Bool

    @MainActor
    init(clock: PlaybackClockStore, showDuration: Bool) {
        self.secondClock = clock.second
        self.showDuration = showDuration
    }

    var body: some View {
        Text(formatClock(Double(showDuration ? secondClock.durationSecond : secondClock.elapsedSecond)))
            .font(.system(size: 10.5, design: .monospaced))
            .foregroundColor(.white.opacity(0.65))
    }
}

private struct ImmersiveScrubberSection: View {
    @ObservedObject var progressClock: ProgressClockStore
    let accent: Color
    let onSeek: (Double) -> Void
    @State private var isHovered = false

    @MainActor
    init(clock: PlaybackClockStore, accent: Color, onSeek: @escaping (Double) -> Void) {
        self.progressClock = clock.progress
        self.accent = accent
        self.onSeek = onSeek
    }

    var body: some View {
        LayoutIsolationBarrier {
            GeometryReader { geo in
                let frac = progressClock.duration > 0 ? max(0, min(1, progressClock.currentTime / progressClock.duration)) : 0
                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(Color.white.opacity(0.14))
                        .frame(height: isHovered ? 4 : 2.5)
                    Rectangle()
                        .fill(accent)
                        .frame(width: geo.size.width * frac, height: isHovered ? 4 : 2.5)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .contentShape(Rectangle())
                .onHover { isHovered = $0 }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { val in
                            guard geo.size.width > 0, progressClock.duration > 0 else { return }
                            let ratio = max(0, min(1, val.location.x / geo.size.width))
                            onSeek(ratio * progressClock.duration)
                        }
                )
            }
        }
        .frame(height: 8)
    }
}

// ============================================================================
// 4. NetEase Cloud Music Comments Plugin View (Hot/Latest + QR Login + Like/Post)
// ============================================================================

public struct NetEaseCommentsPanelView: View {
    @ObservedObject var store: TapeAmpStore
    public let pluginId: String
    public let palette: SkinPalette

    @State private var showQRLoginSheet: Bool = false
    @State private var newCommentText: String = ""
    @State private var replyTarget: PluginCommentItem?
    @State private var isPosting: Bool = false

    public var body: some View {
        VStack(spacing: 0) {
            // Top bar: Hot/Latest switcher + Match switcher + Login/User badge
            HStack(spacing: 6) {
                Picker("", selection: $store.showLatestComments) {
                    Text("热评").tag(false)
                    Text("最新").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: 96)
                .controlSize(.mini)

                if !store.commentFeed.candidates.isEmpty {
                    Menu {
                        ForEach(store.commentFeed.candidates) { cand in
                            Button("\(cand.title) - \(cand.artist) [\(cand.album)]") {
                                store.loadCommentsForCurrentTrack(pluginId: pluginId, overrideSongId: cand.id)
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 11))
                            .foregroundColor(palette.secondaryText)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("手动切换网易云匹配曲目")
                }

                Spacer()

                if let user = store.commentFeed.loggedInUser {
                    Menu {
                        Text("已登录：\(user.nickname)")
                        Divider()
                        Button("退出网易云登录") {
                            Task {
                                try? await store.pluginHost.logoutPlugin(pluginId: pluginId)
                                store.loadCommentsForCurrentTrack(pluginId: pluginId)
                            }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "person.crop.circle.fill").foregroundColor(.green)
                            Text(user.nickname).font(.system(size: 10.5)).lineLimit(1)
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                } else {
                    Button("扫码登录") { showQRLoginSheet = true }
                        .font(.system(size: 10.5, weight: .semibold))
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)

            if let title = store.commentFeed.matchedSongTitle {
                HStack {
                    Text("匹配：\(title) · 共 \(store.commentFeed.totalCount) 条评论")
                        .font(.system(size: 10))
                        .foregroundColor(palette.secondaryText)
                        .lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 5)
            }

            Divider().opacity(0.2)

            if store.isLoadingComments {
                ProgressView("加载网易云热评...")
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let err = store.commentError {
                VStack(spacing: 8) {
                    Text(err).font(.system(size: 11.5)).foregroundColor(.orange).multilineTextAlignment(.center)
                    Button("重试") { store.loadCommentsForCurrentTrack(pluginId: pluginId) }.controlSize(.small)
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let items = store.showLatestComments ? store.commentFeed.latestComments : store.commentFeed.hotComments
                if items.isEmpty {
                    Text(store.commentFeed.notice ?? "暂无评论，播放歌曲后自动加载")
                        .font(.system(size: 12))
                        .foregroundColor(palette.secondaryText)
                        .multilineTextAlignment(.center)
                        .padding(20)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    LayoutIsolationBarrier {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 10) {
                                ForEach(items) { item in
                                    commentCard(item)
                                }
                            }
                            .padding(10)
                        }
                    }
                }
            }

            // Bottom Post / Reply Comment Composer
            if let songId = store.commentFeed.matchedSongId {
                Divider().opacity(0.2)
                VStack(alignment: .leading, spacing: 4) {
                    if let target = replyTarget {
                        HStack {
                            Text("回复 @\(target.authorName)")
                                .font(.system(size: 10))
                                .foregroundColor(palette.accent)
                            Spacer()
                            Button("取消") { replyTarget = nil }.font(.system(size: 10)).buttonStyle(.plain)
                        }
                    }
                    HStack(spacing: 6) {
                        TextField(
                            store.commentFeed.loggedInUser != nil ? "写下你的听歌感受..." : "扫码登录后即可发表评论或点赞",
                            text: $newCommentText
                        )
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5))
                        .disabled(store.commentFeed.loggedInUser == nil || isPosting)

                        Button(action: { submitComment(songId: songId) }) {
                            Image(systemName: "paperplane.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(palette.accent)
                        .controlSize(.small)
                        .disabled(newCommentText.trimmingCharacters(in: .whitespaces).isEmpty || store.commentFeed.loggedInUser == nil || isPosting)
                    }
                }
                .padding(8)
            }
        }
        .sheet(isPresented: $showQRLoginSheet) {
            NetEaseQRLoginSheet(store: store, pluginId: pluginId) {
                store.loadCommentsForCurrentTrack(pluginId: pluginId)
            }
        }
        .onChange(of: store.currentTrack?.id) { _, _ in
            store.loadCommentsForCurrentTrack(pluginId: pluginId)
        }
    }

    private func commentCard(_ item: PluginCommentItem) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(item.authorName)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(palette.accent)
                    .lineLimit(1)
                Spacer()
                Text(item.timeDisplay)
                    .font(.system(size: 9.5))
                    .foregroundColor(palette.secondaryText.opacity(0.75))
            }

            Text(item.content)
                .font(.system(size: 12))
                .foregroundColor(palette.primaryText)
                .textSelection(.enabled)

            if let repAuthor = item.repliedAuthor, let repBody = item.repliedContent, !repBody.isEmpty {
                Text("@\(repAuthor)：\(repBody)")
                    .font(.system(size: 11))
                    .foregroundColor(palette.secondaryText)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.cardSurface.opacity(0.55))
                    .cornerRadius(5)
            }

            HStack(spacing: 12) {
                Button(action: { likeComment(item) }) {
                    HStack(spacing: 3) {
                        Image(systemName: item.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup")
                            .foregroundColor(item.isLiked ? palette.accent : palette.secondaryText)
                        Text("\(item.likedCount)")
                            .foregroundColor(palette.secondaryText)
                    }
                    .font(.system(size: 10.5))
                }
                .buttonStyle(.plain)

                Button("回复") {
                    if store.commentFeed.loggedInUser == nil {
                        showQRLoginSheet = true
                    } else {
                        replyTarget = item
                    }
                }
                .font(.system(size: 10.5))
                .foregroundColor(palette.secondaryText)
                .buttonStyle(.plain)

                Spacer()

                Button(action: {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(item.content, forType: .string)
                    store.showTemporaryBanner("已复制评论金句")
                }) {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 10))
                        .foregroundColor(palette.secondaryText.opacity(0.7))
                }
                .buttonStyle(.plain)
                .help("复制评论")
            }
        }
        .padding(9)
        .background(palette.cardSurface.opacity(0.5))
        .cornerRadius(8)
    }

    private func likeComment(_ item: PluginCommentItem) {
        guard let songId = store.commentFeed.matchedSongId else { return }
        if store.commentFeed.loggedInUser == nil {
            showQRLoginSheet = true
            return
        }
        Task {
            do {
                let ok = try await store.pluginHost.toggleCommentLike(
                    pluginId: pluginId,
                    songId: songId,
                    commentId: item.id,
                    like: !item.isLiked
                )
                if ok {
                    store.loadCommentsForCurrentTrack(pluginId: pluginId)
                }
            } catch {
                store.showTemporaryBanner(error.localizedDescription)
            }
        }
    }

    private func submitComment(songId: String) {
        let text = newCommentText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        isPosting = true
        Task {
            do {
                let ok = try await store.pluginHost.postComment(
                    pluginId: pluginId,
                    songId: songId,
                    content: text,
                    replyToCommentId: replyTarget?.id
                )
                if ok {
                    newCommentText = ""
                    replyTarget = nil
                    store.showTemporaryBanner("评论已发表")
                    store.loadCommentsForCurrentTrack(pluginId: pluginId)
                }
            } catch {
                store.showTemporaryBanner(error.localizedDescription)
            }
            isPosting = false
        }
    }
}

/// Native macOS CoreImage QR Code Login Sheet for NetEase Cloud Music.
private struct NetEaseQRLoginSheet: View {
    @ObservedObject var store: TapeAmpStore
    let pluginId: String
    let onLoggedIn: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var qrImage: NSImage?
    @State private var unikey: String = ""
    @State private var statusText: String = "正在生成网易云登录二维码..."
    @State private var pollTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 14) {
            Text("网易云音乐扫码登录")
                .font(.system(size: 16, weight: .bold))
            Text("打开手机网易云音乐 App 扫一扫，凭证将加密存入本机 macOS Keychain")
                .font(.system(size: 11.5))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)

            if let qrImage {
                Image(nsImage: qrImage)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 190, height: 190)
                    .padding(10)
                    .background(Color.white)
                    .cornerRadius(12)
            } else {
                ProgressView().frame(width: 190, height: 190)
            }

            Text(statusText)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(.accentColor)

            HStack {
                Button("刷新二维码") { startLoginFlow() }
                Button("取消") { dismiss() }
            }
        }
        .padding(24)
        .frame(width: 340)
        .onAppear { startLoginFlow() }
        .onDisappear { pollTask?.cancel() }
    }

    private func startLoginFlow() {
        pollTask?.cancel()
        qrImage = nil
        statusText = "正在获取二维码..."
        pollTask = Task {
            do {
                let start = try await store.pluginHost.startQRLogin(pluginId: pluginId)
                self.unikey = start.unikey
                self.qrImage = generateQRCode(from: start.qrURL)
                self.statusText = "请使用手机网易云音乐扫码"

                while !Task.isCancelled {
                    try await Task.sleep(nanoseconds: 2_000_000_000)
                    let poll = try await store.pluginHost.pollQRLogin(pluginId: pluginId, unikey: start.unikey)
                    self.statusText = poll.message
                    if poll.code == 803 {
                        store.showTemporaryBanner("网易云扫码登录成功：\(poll.user?.nickname ?? "")")
                        onLoggedIn()
                        dismiss()
                        return
                    } else if poll.code == 800 {
                        return
                    }
                }
            } catch {
                self.statusText = error.localizedDescription
            }
        }
    }

    private func generateQRCode(from string: String) -> NSImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cgImg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cgImg, size: NSSize(width: 190, height: 190))
    }
}
