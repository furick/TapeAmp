import SwiftUI
import AppKit
import UniformTypeIdentifiers
import TapeAmpLibrary

public enum TagInspectorTab: String, CaseIterable, Identifiable {
    case tags   = "标签"
    case cover  = "封面"
    case lyrics = "歌词"
    public var id: String { rawValue }
}

public enum TagTableFilterMode: String, CaseIterable, Identifiable {
    case all            = "全部"
    case modified       = "已修改"
    case missingArtwork = "缺封面"
    case missingLyrics  = "缺歌词"
    case splitAlbums    = "拆分专辑"
    public var id: String { rawValue }
}

public enum TagTableSortColumn: String, CaseIterable, Identifiable {
    case status      = "状态"
    case filename    = "文件名"
    case title       = "标题"
    case artist      = "艺术家"
    case album       = "专辑"
    case albumArtist = "专辑艺术家"
    case discTrack   = "碟/轨"
    case year        = "年份"
    case genre       = "流派"
    case format      = "格式"
    case folder      = "目录"
    public var id: String { rawValue }
}

@MainActor
public final class TagEditorViewModel: ObservableObject {
    public let store: TapeAmpStore
    private let initialTracks: [TrackRecord]

    @Published public var proposals: [BatchTagProposal] = []
    @Published public var selectedIDs: Set<String> = []
    @Published public var primarySelectedID: String?
    private var selectionAnchorID: String?

    /// Incremented whenever proposals are replaced or mutated outside live text-field typing
    /// (hydrate, revert, clear, online match, split-album merge, batch toolbox, post-save reload)
    /// so active text fields resync their draft text cleanly.
    @Published public private(set) var modelEditRevision: UInt64 = 0

    // Snapshot of the current selection's field values taken before live typing starts,
    // ensuring multi-select `<keep>` edits and backspacing a mixed field back to empty remain lossless.
    private var editSessionSelectionIDs: Set<String> = []
    private var editSessionBaseStrings: [String: [TagFieldKey: String]] = [:]
    private var editSessionBaseInts: [String: [TagFieldKey: Int]] = [:]
    private var editSessionMixedFields: Set<TagFieldKey> = []

    @Published public var inspectorTab: TagInspectorTab = .tags
    @Published public var filterMode: TagTableFilterMode = .all
    @Published public var searchText: String = ""
    @Published public var sortColumn: TagTableSortColumn = .discTrack
    @Published public var sortAscending: Bool = true

    @Published public var sourcePrefs: [ScraperSourcePreference] = []
    @Published public var policyMatrix: ScrapeFieldPolicyMatrix = .fillMissing
    @Published public var writeToAudioFiles: Bool = true

    @Published public var anomalies: [AlbumAnomalyGroup] = []
    @Published public var anomalyByTrackID: [String: AlbumAnomalyGroup] = [:]

    // Lazily loaded preview for ONLY the active single/primary selection (guards background RAM)
    @Published public var previewCoverImage: NSImage?
    @Published public var previewCoverSourceLabel: String = "无封面"
    @Published public var previewCoverPixelSize: String = ""
    private var coverLoadTask: Task<Void, Never>?

    // Sub-sheets
    @Published public var showPolicySheet: Bool = false
    @Published public var showCoverPickerSheet: Bool = false
    @Published public var showLyricsPickerSheet: Bool = false
    @Published public var showSplitAlbumSheet: Bool = false
    @Published public var showToolboxSheet: Bool = false
    @Published public var pickerTargetIDs: Set<String> = []
    @Published public var pickerSeedProposal: BatchTagProposal?

    // Async state
    @Published public var isHydrating: Bool = false
    @Published public var isScraping: Bool = false
    @Published public var scrapeProgressText: String = ""
    @Published public var isCommitting: Bool = false
    @Published public var statusBanner: String?
    @Published public var statusBannerIsError: Bool = false
    private var bannerDismissTask: Task<Void, Never>?

    public var onRequestClose: (() -> Void)?

    public init(store: TapeAmpStore, tracks: [TrackRecord]) {
        self.store = store
        self.initialTracks = tracks
        self.sourcePrefs = store.batchTagEngine.currentSourcePreferences()
        self.policyMatrix = store.batchTagEngine.currentPolicyMatrix()
        hydrateInitialTracks()
    }

    deinit {
        coverLoadTask?.cancel()
        bannerDismissTask?.cancel()
    }

    public func hydrateInitialTracks() {
        guard !initialTracks.isEmpty else { return }
        isHydrating = true
        let engine = store.batchTagEngine
        let tracks = initialTracks
        Task.detached(priority: .userInitiated) { [weak self] in
            let hydrated = engine.hydrateProposals(for: tracks)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.proposals = hydrated
                if let first = hydrated.first {
                    self.selectedIDs = [first.id]
                    self.primarySelectedID = first.id
                    self.selectionAnchorID = first.id
                }
                self.resetEditSession(bumpRevision: true)
                self.isHydrating = false
                self.recomputeAnomalies()
                self.refreshCoverPreviewForPrimarySelection()
            }
        }
    }

    // MARK: - Derived Collections & Counts

    public var modifiedCount: Int {
        proposals.filter(\.hasChanges).count
    }

    public var missingArtworkCount: Int {
        proposals.filter { !$0.effectivelyHasArtwork }.count
    }

    public var missingLyricsCount: Int {
        proposals.filter { !$0.effectivelyHasLyrics }.count
    }

    public var anomalyTrackCount: Int {
        anomalyByTrackID.count
    }

    public var selectedProposals: [BatchTagProposal] {
        proposals.filter { selectedIDs.contains($0.id) }
    }

    public var primaryProposal: BatchTagProposal? {
        if let pid = primarySelectedID, let found = proposals.first(where: { $0.id == pid }) {
            return found
        }
        return selectedProposals.first
    }

    public var displayedProposals: [BatchTagProposal] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = proposals.filter { p in
            switch filterMode {
            case .all: break
            case .modified: if !p.hasChanges { return false }
            case .missingArtwork: if p.effectivelyHasArtwork { return false }
            case .missingLyrics: if p.effectivelyHasLyrics { return false }
            case .splitAlbums: if anomalyByTrackID[p.id] == nil { return false }
            }
            if !q.isEmpty {
                let fn = URL(fileURLWithPath: p.track.filePath).lastPathComponent.lowercased()
                let folder = URL(fileURLWithPath: p.track.folderPath).lastPathComponent.lowercased()
                let matches =
                    p.proposedTitle.lowercased().contains(q) ||
                    p.proposedArtist.lowercased().contains(q) ||
                    p.proposedAlbum.lowercased().contains(q) ||
                    p.proposedAlbumArtist.lowercased().contains(q) ||
                    p.proposedGenre.lowercased().contains(q) ||
                    fn.contains(q) ||
                    folder.contains(q)
                if !matches { return false }
            }
            return true
        }

        return filtered.sorted { lhs, rhs in
            let asc = compareProposals(lhs, rhs, by: sortColumn)
            return sortAscending ? asc : !asc
        }
    }

    private func compareProposals(_ lhs: BatchTagProposal, _ rhs: BatchTagProposal, by col: TagTableSortColumn) -> Bool {
        func tieBreak() -> Bool {
            if lhs.proposedAlbum != rhs.proposedAlbum {
                return lhs.proposedAlbum.localizedStandardCompare(rhs.proposedAlbum) == .orderedAscending
            }
            if lhs.proposedDiscNumber != rhs.proposedDiscNumber {
                return lhs.proposedDiscNumber < rhs.proposedDiscNumber
            }
            if lhs.proposedTrackNumber != rhs.proposedTrackNumber {
                return lhs.proposedTrackNumber < rhs.proposedTrackNumber
            }
            return lhs.proposedTitle.localizedStandardCompare(rhs.proposedTitle) == .orderedAscending
        }

        switch col {
        case .status:
            if lhs.hasChanges != rhs.hasChanges { return lhs.hasChanges && !rhs.hasChanges }
            let lAnom = anomalyByTrackID[lhs.id] != nil
            let rAnom = anomalyByTrackID[rhs.id] != nil
            if lAnom != rAnom { return lAnom && !rAnom }
            return tieBreak()
        case .filename:
            let lf = URL(fileURLWithPath: lhs.track.filePath).lastPathComponent
            let rf = URL(fileURLWithPath: rhs.track.filePath).lastPathComponent
            let c = lf.localizedStandardCompare(rf)
            return c == .orderedSame ? tieBreak() : c == .orderedAscending
        case .title:
            let c = lhs.proposedTitle.localizedStandardCompare(rhs.proposedTitle)
            return c == .orderedSame ? tieBreak() : c == .orderedAscending
        case .artist:
            let c = lhs.proposedArtist.localizedStandardCompare(rhs.proposedArtist)
            return c == .orderedSame ? tieBreak() : c == .orderedAscending
        case .album:
            let c = lhs.proposedAlbum.localizedStandardCompare(rhs.proposedAlbum)
            return c == .orderedSame ? tieBreak() : c == .orderedAscending
        case .albumArtist:
            let la = lhs.proposedAlbumArtist.isEmpty ? lhs.proposedArtist : lhs.proposedAlbumArtist
            let ra = rhs.proposedAlbumArtist.isEmpty ? rhs.proposedArtist : rhs.proposedAlbumArtist
            let c = la.localizedStandardCompare(ra)
            return c == .orderedSame ? tieBreak() : c == .orderedAscending
        case .discTrack:
            if lhs.proposedDiscNumber != rhs.proposedDiscNumber {
                return lhs.proposedDiscNumber < rhs.proposedDiscNumber
            }
            if lhs.proposedTrackNumber != rhs.proposedTrackNumber {
                return lhs.proposedTrackNumber < rhs.proposedTrackNumber
            }
            return tieBreak()
        case .year:
            if lhs.proposedYear != rhs.proposedYear { return lhs.proposedYear < rhs.proposedYear }
            return tieBreak()
        case .genre:
            let c = lhs.proposedGenre.localizedStandardCompare(rhs.proposedGenre)
            return c == .orderedSame ? tieBreak() : c == .orderedAscending
        case .format:
            let c = lhs.track.format.localizedStandardCompare(rhs.track.format)
            return c == .orderedSame ? tieBreak() : c == .orderedAscending
        case .folder:
            let lf = URL(fileURLWithPath: lhs.track.folderPath).lastPathComponent
            let rf = URL(fileURLWithPath: rhs.track.folderPath).lastPathComponent
            let c = lf.localizedStandardCompare(rf)
            return c == .orderedSame ? tieBreak() : c == .orderedAscending
        }
    }

    public func toggleSort(column: TagTableSortColumn) {
        if sortColumn == column {
            sortAscending.toggle()
        } else {
            sortColumn = column
            sortAscending = true
        }
    }

    // MARK: - Selection (Finder-Native)

    public func handleRowClick(trackID: String, visibleIDs: [String]) {
        let flags = NSEvent.modifierFlags
        if flags.contains(.shift),
           let anchor = selectionAnchorID,
           let i0 = visibleIDs.firstIndex(of: anchor),
           let i1 = visibleIDs.firstIndex(of: trackID) {
            let range = i0 < i1 ? i0...i1 : i1...i0
            for idx in range {
                selectedIDs.insert(visibleIDs[idx])
            }
            primarySelectedID = trackID
        } else if flags.contains(.command) {
            if selectedIDs.contains(trackID) {
                selectedIDs.remove(trackID)
                if primarySelectedID == trackID {
                    primarySelectedID = selectedIDs.first
                }
            } else {
                selectedIDs.insert(trackID)
                primarySelectedID = trackID
            }
            selectionAnchorID = trackID
        } else {
            selectedIDs = [trackID]
            primarySelectedID = trackID
            selectionAnchorID = trackID
        }
        resetEditSession(bumpRevision: false)
        refreshCoverPreviewForPrimarySelection()
    }

    public func selectAllVisible() {
        let visible = displayedProposals
        selectedIDs = Set(visible.map(\.id))
        if primarySelectedID == nil || !selectedIDs.contains(primarySelectedID!) {
            primarySelectedID = visible.first?.id
        }
        resetEditSession(bumpRevision: false)
        refreshCoverPreviewForPrimarySelection()
    }

    public func moveSelection(by delta: Int) {
        let visible = displayedProposals.map(\.id)
        guard !visible.isEmpty else { return }
        let curIdx = primarySelectedID.flatMap { visible.firstIndex(of: $0) } ?? 0
        let nextIdx = max(0, min(visible.count - 1, curIdx + delta))
        let nextID = visible[nextIdx]
        selectedIDs = [nextID]
        primarySelectedID = nextID
        selectionAnchorID = nextID
        resetEditSession(bumpRevision: false)
        refreshCoverPreviewForPrimarySelection()
    }

    // MARK: - Multi-Select Field State & Live Edits

    private func resetEditSession(bumpRevision: Bool) {
        editSessionSelectionIDs.removeAll()
        editSessionBaseStrings.removeAll()
        editSessionBaseInts.removeAll()
        editSessionMixedFields.removeAll()
        if bumpRevision {
            modelEditRevision &+= 1
        }
    }

    private func ensureEditSessionCaptured() {
        guard editSessionSelectionIDs != selectedIDs else { return }
        editSessionSelectionIDs = selectedIDs
        editSessionBaseStrings.removeAll()
        editSessionBaseInts.removeAll()
        editSessionMixedFields.removeAll()

        let sel = selectedProposals
        guard !sel.isEmpty else { return }

        let textFields: [TagFieldKey] = [.title, .artist, .album, .albumArtist, .genre, .comment, .lyrics]
        let intFields: [TagFieldKey] = [.year, .trackNumber, .discNumber]

        for p in sel {
            editSessionBaseStrings[p.id] = [
                .title: p.proposedTitle,
                .artist: p.proposedArtist,
                .album: p.proposedAlbum,
                .albumArtist: p.proposedAlbumArtist,
                .genre: p.proposedGenre,
                .comment: p.proposedComment,
                .lyrics: p.proposedLyrics
            ]
            editSessionBaseInts[p.id] = [
                .year: p.proposedYear,
                .trackNumber: p.proposedTrackNumber,
                .discNumber: p.proposedDiscNumber
            ]
        }

        for f in textFields where fieldState(for: f).isMixed {
            editSessionMixedFields.insert(f)
        }
        for f in intFields where fieldState(for: f).isMixed {
            editSessionMixedFields.insert(f)
        }
    }

    public func isFieldMixedAtSessionStart(_ field: TagFieldKey) -> Bool {
        if editSessionSelectionIDs == selectedIDs {
            return editSessionMixedFields.contains(field)
        }
        return fieldState(for: field).isMixed
    }

    /// Commits live typing from inspector text fields into `proposals` immediately on every keystroke
    /// so `modifiedCount` and the Save button stay strictly in sync without requiring focus blur.
    public func applyLiveTextInput(_ input: String, to field: TagFieldKey) {
        guard !selectedIDs.isEmpty else { return }
        ensureEditSessionCaptured()

        let restoreMixedToBase = editSessionMixedFields.contains(field) && input.isEmpty
        var albumChanged = false

        for idx in proposals.indices where selectedIDs.contains(proposals[idx].id) {
            let pid = proposals[idx].id
            switch field {
            case .title:
                let base = editSessionBaseStrings[pid]?[.title] ?? proposals[idx].proposedTitle
                proposals[idx].proposedTitle = restoreMixedToBase ? base : MultiSelectTagResolver.applyStringInput(input, to: base)
            case .artist:
                let base = editSessionBaseStrings[pid]?[.artist] ?? proposals[idx].proposedArtist
                proposals[idx].proposedArtist = restoreMixedToBase ? base : MultiSelectTagResolver.applyStringInput(input, to: base)
                albumChanged = true
            case .album:
                let base = editSessionBaseStrings[pid]?[.album] ?? proposals[idx].proposedAlbum
                proposals[idx].proposedAlbum = restoreMixedToBase ? base : MultiSelectTagResolver.applyStringInput(input, to: base)
                albumChanged = true
            case .albumArtist:
                let base = editSessionBaseStrings[pid]?[.albumArtist] ?? proposals[idx].proposedAlbumArtist
                proposals[idx].proposedAlbumArtist = restoreMixedToBase ? base : MultiSelectTagResolver.applyStringInput(input, to: base)
                albumChanged = true
            case .genre:
                let base = editSessionBaseStrings[pid]?[.genre] ?? proposals[idx].proposedGenre
                proposals[idx].proposedGenre = restoreMixedToBase ? base : MultiSelectTagResolver.applyStringInput(input, to: base)
            case .comment:
                let base = editSessionBaseStrings[pid]?[.comment] ?? proposals[idx].proposedComment
                proposals[idx].proposedComment = restoreMixedToBase ? base : MultiSelectTagResolver.applyStringInput(input, to: base)
            case .year:
                let base = editSessionBaseInts[pid]?[.year] ?? proposals[idx].proposedYear
                proposals[idx].proposedYear = restoreMixedToBase ? base : MultiSelectTagResolver.applyIntInput(input, to: base)
            case .trackNumber:
                let base = editSessionBaseInts[pid]?[.trackNumber] ?? proposals[idx].proposedTrackNumber
                proposals[idx].proposedTrackNumber = restoreMixedToBase ? base : MultiSelectTagResolver.applyIntInput(input, to: base)
            case .discNumber:
                let base = editSessionBaseInts[pid]?[.discNumber] ?? proposals[idx].proposedDiscNumber
                proposals[idx].proposedDiscNumber = restoreMixedToBase ? base : MultiSelectTagResolver.applyIntInput(input, to: base)
            case .lyrics:
                let base = editSessionBaseStrings[pid]?[.lyrics] ?? proposals[idx].proposedLyrics
                proposals[idx].proposedLyrics = restoreMixedToBase ? base : MultiSelectTagResolver.applyStringInput(input, to: base)
            case .artwork:
                break
            }
        }
        if albumChanged { recomputeAnomalies() }
    }

    /// Flushes any active AppKit text field / IME composition before checking `modifiedCount` or saving.
    public func flushPendingFieldEdits() {
        if let win = NSApp.keyWindow,
           let responder = win.firstResponder,
           responder is NSTextView {
            win.makeFirstResponder(nil)
        }
    }

    public func fieldState(for field: TagFieldKey) -> MultiSelectFieldState {
        let sel = selectedProposals
        guard !sel.isEmpty else { return .uniform("") }
        switch field {
        case .title: return MultiSelectTagResolver.resolveStrings(sel.map(\.proposedTitle))
        case .artist: return MultiSelectTagResolver.resolveStrings(sel.map(\.proposedArtist))
        case .album: return MultiSelectTagResolver.resolveStrings(sel.map(\.proposedAlbum))
        case .albumArtist: return MultiSelectTagResolver.resolveStrings(sel.map(\.proposedAlbumArtist))
        case .genre: return MultiSelectTagResolver.resolveStrings(sel.map(\.proposedGenre))
        case .comment: return MultiSelectTagResolver.resolveStrings(sel.map(\.proposedComment))
        case .year: return MultiSelectTagResolver.resolveInts(sel.map(\.proposedYear))
        case .trackNumber: return MultiSelectTagResolver.resolveInts(sel.map(\.proposedTrackNumber))
        case .discNumber: return MultiSelectTagResolver.resolveInts(sel.map(\.proposedDiscNumber))
        case .lyrics: return MultiSelectTagResolver.resolveStrings(sel.map(\.proposedLyrics))
        case .artwork: return .uniform("")
        }
    }

    public func applyTextInput(_ input: String, to field: TagFieldKey) {
        guard !selectedIDs.isEmpty else { return }
        var albumChanged = false
        for idx in proposals.indices where selectedIDs.contains(proposals[idx].id) {
            switch field {
            case .title:
                proposals[idx].proposedTitle = MultiSelectTagResolver.applyStringInput(input, to: proposals[idx].proposedTitle)
            case .artist:
                proposals[idx].proposedArtist = MultiSelectTagResolver.applyStringInput(input, to: proposals[idx].proposedArtist)
                albumChanged = true
            case .album:
                proposals[idx].proposedAlbum = MultiSelectTagResolver.applyStringInput(input, to: proposals[idx].proposedAlbum)
                albumChanged = true
            case .albumArtist:
                proposals[idx].proposedAlbumArtist = MultiSelectTagResolver.applyStringInput(input, to: proposals[idx].proposedAlbumArtist)
                albumChanged = true
            case .genre:
                proposals[idx].proposedGenre = MultiSelectTagResolver.applyStringInput(input, to: proposals[idx].proposedGenre)
            case .comment:
                proposals[idx].proposedComment = MultiSelectTagResolver.applyStringInput(input, to: proposals[idx].proposedComment)
            case .year:
                proposals[idx].proposedYear = MultiSelectTagResolver.applyIntInput(input, to: proposals[idx].proposedYear)
            case .trackNumber:
                proposals[idx].proposedTrackNumber = MultiSelectTagResolver.applyIntInput(input, to: proposals[idx].proposedTrackNumber)
            case .discNumber:
                proposals[idx].proposedDiscNumber = MultiSelectTagResolver.applyIntInput(input, to: proposals[idx].proposedDiscNumber)
            case .lyrics:
                proposals[idx].proposedLyrics = MultiSelectTagResolver.applyStringInput(input, to: proposals[idx].proposedLyrics)
            case .artwork:
                break
            }
        }
        if albumChanged { recomputeAnomalies() }
    }

    public func updateSingleLyrics(_ text: String, for trackID: String) {
        guard let idx = proposals.firstIndex(where: { $0.id == trackID }) else { return }
        proposals[idx].proposedLyrics = text
    }

    public func updateSidecarLyricsAction(_ action: SidecarLyricsAction, forIDs ids: Set<String>) {
        for idx in proposals.indices where ids.contains(proposals[idx].id) && proposals[idx].sidecarLyricsPath != nil {
            proposals[idx].sidecarLyricsAction = action
        }
    }

    public func importSidecarLyricsToEmbedded(forID id: String) {
        guard let idx = proposals.firstIndex(where: { $0.id == id }),
              let raw = proposals[idx].sidecarLyricsPreview, !raw.isEmpty else { return }
        proposals[idx].proposedLyrics = raw
        proposals[idx].statusNote = "已从外挂 .lrc 导入内嵌歌词"
    }

    // MARK: - Explicit Clear & Revert Operations

    public func clearLyrics(forIDs ids: Set<String>, sidecarAction: SidecarLyricsAction? = nil) {
        let targets = ids.isEmpty ? selectedIDs : ids
        guard !targets.isEmpty else { return }
        for idx in proposals.indices where targets.contains(proposals[idx].id) {
            proposals[idx].clearLyrics(sidecarAction: sidecarAction)
        }
        setBanner("已清空 \(targets.count) 首曲目的内嵌歌词（点击「保存并写入」后落盘）", isError: false)
    }

    public func clearArtwork(forIDs ids: Set<String>) {
        let targets = ids.isEmpty ? selectedIDs : ids
        guard !targets.isEmpty else { return }
        for idx in proposals.indices where targets.contains(proposals[idx].id) {
            proposals[idx].clearArtwork()
        }
        refreshCoverPreviewForPrimarySelection()
        setBanner("已标记删除 \(targets.count) 首曲目的内嵌封面（点击「保存并写入」后落盘）", isError: false)
    }

    public func clearAllTextTags(forIDs ids: Set<String>) {
        let targets = ids.isEmpty ? selectedIDs : ids
        guard !targets.isEmpty else { return }
        for idx in proposals.indices where targets.contains(proposals[idx].id) {
            proposals[idx].clearAllTextTags()
        }
        resetEditSession(bumpRevision: true)
        recomputeAnomalies()
        setBanner("已清空 \(targets.count) 首曲目的全部文本标签（保存前可随时撤销）", isError: false)
    }

    public func revert(ids: Set<String>) {
        let targets = ids.isEmpty ? selectedIDs : ids
        for idx in proposals.indices where targets.contains(proposals[idx].id) {
            proposals[idx].resetToTrackBaseline()
        }
        resetEditSession(bumpRevision: true)
        recomputeAnomalies()
        refreshCoverPreviewForPrimarySelection()
        setBanner("已还原 \(targets.count) 首曲目的未保存修改", isError: false)
    }

    public func revertAll() {
        for idx in proposals.indices {
            proposals[idx].resetToTrackBaseline()
        }
        resetEditSession(bumpRevision: true)
        recomputeAnomalies()
        refreshCoverPreviewForPrimarySelection()
        setBanner("已撤销全部未保存修改", isError: false)
    }

    // MARK: - Split-Album Anomaly Detection & Merge

    public func recomputeAnomalies() {
        let groups = AlbumConsistencyAnalyzer.analyze(proposals: proposals)
        anomalies = groups
        var map: [String: AlbumAnomalyGroup] = [:]
        for g in groups {
            for tid in g.trackIDs {
                if map[tid] == nil { map[tid] = g }
            }
        }
        anomalyByTrackID = map
    }

    public func mergeAnomalyGroup(_ group: AlbumAnomalyGroup, album: String, albumArtist: String) {
        let idSet = Set(group.trackIDs)
        let cleanAlbum = album.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanAA = albumArtist.trimmingCharacters(in: .whitespacesAndNewlines)
        for idx in proposals.indices where idSet.contains(proposals[idx].id) {
            if !cleanAlbum.isEmpty { proposals[idx].proposedAlbum = cleanAlbum }
            if !cleanAA.isEmpty { proposals[idx].proposedAlbumArtist = cleanAA }
            proposals[idx].statusNote = "已统一专辑分组（保存后生效）"
        }
        resetEditSession(bumpRevision: true)
        recomputeAnomalies()
        setBanner("已将 \(group.trackIDs.count) 首曲目统一为「\(cleanAlbum) · \(cleanAA)」", isError: false)
    }

    public func mergeAllAnomalies() {
        let snapshot = anomalies
        guard !snapshot.isEmpty else { return }
        for g in snapshot {
            let idSet = Set(g.trackIDs)
            for idx in proposals.indices where idSet.contains(proposals[idx].id) {
                if !g.suggestedAlbum.isEmpty { proposals[idx].proposedAlbum = g.suggestedAlbum }
                if !g.suggestedAlbumArtist.isEmpty { proposals[idx].proposedAlbumArtist = g.suggestedAlbumArtist }
                proposals[idx].statusNote = "已统一专辑分组（保存后生效）"
            }
        }
        resetEditSession(bumpRevision: true)
        recomputeAnomalies()
        setBanner("已一键合并 \(snapshot.count) 组拆分专辑，点击「保存并写入」即可生效", isError: false)
    }

    // MARK: - Online Matching (Split Scopes & Visual Pickers)

    public func updateSourcePreferences(_ prefs: [ScraperSourcePreference]) {
        sourcePrefs = prefs
        store.batchTagEngine.updateSourcePreferences(prefs)
    }

    public func updatePolicyMatrix(_ matrix: ScrapeFieldPolicyMatrix) {
        policyMatrix = matrix
        store.batchTagEngine.updatePolicyMatrix(matrix)
    }

    public func runOnlineMatch(scope: ScrapeScope, targetIDs: Set<String>? = nil) {
        let targets: Set<String>
        if let explicit = targetIDs, !explicit.isEmpty {
            targets = explicit
        } else if !selectedIDs.isEmpty {
            targets = selectedIDs
        } else {
            targets = Set(displayedProposals.map(\.id))
        }
        guard !targets.isEmpty else { return }

        // For single-track Cover or Lyrics matching, open the interactive visual picker directly!
        if targets.count == 1, let onlyID = targets.first, let prop = proposals.first(where: { $0.id == onlyID }) {
            if scope == .coverOnly {
                openCoverPicker(for: targets, seed: prop)
                return
            }
            if scope == .lyricsOnly {
                openLyricsPicker(for: targets, seed: prop)
                return
            }
        }

        guard !isScraping else { return }
        isScraping = true
        scrapeProgressText = "\(scope.displayName) 0/\(targets.count)..."
        let snapProposals = proposals
        let snapPolicy = policyMatrix
        let engine = store.batchTagEngine

        Task {
            let matched = await engine.batchMatch(
                proposals: snapProposals,
                targetIDs: targets,
                scope: scope,
                policy: snapPolicy,
                onProgress: { done, total in
                    Task { @MainActor [weak self] in
                        self?.scrapeProgressText = "\(scope.displayName) \(done)/\(total)..."
                    }
                }
            )
            self.proposals = matched
            self.resetEditSession(bumpRevision: true)
            self.isScraping = false
            self.scrapeProgressText = ""
            self.recomputeAnomalies()
            self.refreshCoverPreviewForPrimarySelection()
            let changed = matched.filter { targets.contains($0.id) && $0.hasChanges }.count
            self.setBanner("\(scope.displayName)完成：共处理 \(targets.count) 首，\(changed) 首有待保存变更", isError: false)
        }
    }

    public func openCoverPicker(for ids: Set<String>? = nil, seed: BatchTagProposal? = nil) {
        let targets = (ids?.isEmpty == false) ? ids! : selectedIDs
        guard let seedProp = seed ?? primaryProposal ?? proposals.first(where: { targets.contains($0.id) }) else { return }
        pickerTargetIDs = targets.isEmpty ? [seedProp.id] : targets
        pickerSeedProposal = seedProp
        showCoverPickerSheet = true
    }

    public func openLyricsPicker(for ids: Set<String>? = nil, seed: BatchTagProposal? = nil) {
        let targets = (ids?.isEmpty == false) ? ids! : selectedIDs
        guard let seedProp = seed ?? primaryProposal ?? proposals.first(where: { targets.contains($0.id) }) else { return }
        pickerTargetIDs = targets.isEmpty ? [seedProp.id] : targets
        pickerSeedProposal = seedProp
        showLyricsPickerSheet = true
    }

    public func applyPickedCover(url: URL, sourceName: String, toIDs ids: Set<String>) {
        for idx in proposals.indices where ids.contains(proposals[idx].id) {
            proposals[idx].proposedCoverURL = url
            proposals[idx].proposedArtworkData = nil
            proposals[idx].removeArtwork = false
            proposals[idx].statusNote = "已选用封面（\(sourceName)）"
        }
        refreshCoverPreviewForPrimarySelection()
        setBanner("已为 \(ids.count) 首曲目设置新封面（\(sourceName)）", isError: false)
    }

    public func applyPickedLyrics(_ lyrics: String, sourceName: String, toIDs ids: Set<String>) {
        for idx in proposals.indices where ids.contains(proposals[idx].id) {
            proposals[idx].proposedLyrics = lyrics
            proposals[idx].statusNote = "已替换歌词（\(sourceName)）"
        }
        setBanner("已为 \(ids.count) 首曲目替换歌词（\(sourceName)）", isError: false)
    }

    // MARK: - Local Artwork & Lyrics File Import/Export + Utilities

    public func pickLocalCoverImage(forIDs ids: Set<String>) {
        let targets = ids.isEmpty ? selectedIDs : ids
        guard !targets.isEmpty else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.jpeg, .png, .webP, .heic]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "选择要写入的封面图片"
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
        applyLocalCoverData(data, toIDs: targets, label: url.lastPathComponent)
    }

    public func applyLocalCoverData(_ data: Data, toIDs ids: Set<String>, label: String = "本地图片") {
        let targets = ids.isEmpty ? selectedIDs : ids
        guard !targets.isEmpty, NSImage(data: data) != nil else { return }
        for idx in proposals.indices where targets.contains(proposals[idx].id) {
            proposals[idx].proposedArtworkData = data
            proposals[idx].proposedCoverURL = nil
            proposals[idx].removeArtwork = false
            proposals[idx].statusNote = "已替换本地封面（\(label)）"
        }
        refreshCoverPreviewForPrimarySelection()
        setBanner("已为 \(targets.count) 首曲目加载本地封面", isError: false)
    }

    public func exportCoverImage(forID id: String) {
        guard let prop = proposals.first(where: { $0.id == id }) else { return }
        var dataToExport = prop.proposedArtworkData
        if dataToExport == nil && !prop.removeArtwork && prop.track.originType == .local {
            dataToExport = NativeTagReaderWriter.extractArtworkData(localPath: prop.track.filePath)
        }
        if dataToExport == nil, let img = previewCoverImage,
           let tiff = img.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff) {
            dataToExport = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.92])
        }
        guard let raw = dataToExport else {
            setBanner("当前曲目没有可导出的封面图片", isError: true)
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.jpeg, .png]
        panel.nameFieldStringValue = "\(prop.proposedAlbum.isEmpty ? prop.proposedTitle : prop.proposedAlbum).jpg"
        guard panel.runModal() == .OK, let outURL = panel.url else { return }
        do {
            try raw.write(to: outURL, options: .atomic)
            setBanner("封面已导出至 \(outURL.lastPathComponent)", isError: false)
        } catch {
            setBanner("导出封面失败：\(error.localizedDescription)", isError: true)
        }
    }

    public func importLyricsFile(forID id: String) {
        guard let idx = proposals.firstIndex(where: { $0.id == id }) else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText, UTType(filenameExtension: "lrc") ?? .plainText]
        panel.allowsMultipleSelection = false
        panel.message = "导入 .lrc 或纯文本歌词文件"
        guard panel.runModal() == .OK, let url = panel.url,
              let decoded = try? EncodingFixer.decodeTextFile(at: url) else { return }
        proposals[idx].proposedLyrics = decoded
        proposals[idx].statusNote = "已导入歌词文件（\(url.lastPathComponent)）"
        setBanner("已导入歌词：\(url.lastPathComponent)", isError: false)
    }

    public func exportLyricsFile(forID id: String) {
        guard let prop = proposals.first(where: { $0.id == id }),
              !prop.proposedLyrics.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            setBanner("当前曲目没有可导出的歌词内容", isError: true)
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "lrc") ?? .plainText, .plainText]
        let baseName = URL(fileURLWithPath: prop.track.filePath).deletingPathExtension().lastPathComponent
        panel.nameFieldStringValue = "\(baseName.isEmpty ? prop.proposedTitle : baseName).lrc"
        guard panel.runModal() == .OK, let outURL = panel.url else { return }
        do {
            try prop.proposedLyrics.write(to: outURL, atomically: true, encoding: .utf8)
            setBanner("歌词已导出至 \(outURL.lastPathComponent)", isError: false)
        } catch {
            setBanner("导出歌词失败：\(error.localizedDescription)", isError: true)
        }
    }

    public func shiftLyrics(by offsetSeconds: Double, forIDs ids: Set<String>) {
        let targets = ids.isEmpty ? selectedIDs : ids
        var touched = 0
        for idx in proposals.indices where targets.contains(proposals[idx].id) {
            guard !proposals[idx].proposedLyrics.isEmpty else { continue }
            let shifted = LyricsTransformTool.shiftTimestamps(proposals[idx].proposedLyrics, offsetSeconds: offsetSeconds)
            if shifted != proposals[idx].proposedLyrics {
                proposals[idx].proposedLyrics = shifted
                touched += 1
            }
        }
        if touched > 0 {
            let sign = offsetSeconds > 0 ? "+" : ""
            setBanner("已调整 \(touched) 首曲目歌词时间轴（\(sign)\(String(format: "%.1f", offsetSeconds))s）", isError: false)
        }
    }

    public func stripLyricsTranslation(forIDs ids: Set<String>) {
        let targets = ids.isEmpty ? selectedIDs : ids
        var touched = 0
        for idx in proposals.indices where targets.contains(proposals[idx].id) {
            let stripped = LyricsTransformTool.stripTranslationLines(proposals[idx].proposedLyrics)
            if stripped != proposals[idx].proposedLyrics {
                proposals[idx].proposedLyrics = stripped
                touched += 1
            }
        }
        setBanner(touched > 0 ? "已去除 \(touched) 首曲目的双语翻译行" : "未检测到同时间戳翻译行", isError: false)
    }

    public func cleanLyricsFormatting(forIDs ids: Set<String>) {
        let targets = ids.isEmpty ? selectedIDs : ids
        var touched = 0
        for idx in proposals.indices where targets.contains(proposals[idx].id) {
            let cleaned = LyricsTransformTool.cleanFormatting(proposals[idx].proposedLyrics)
            if cleaned != proposals[idx].proposedLyrics {
                proposals[idx].proposedLyrics = cleaned
                touched += 1
            }
        }
        if touched > 0 {
            setBanner("已整理 \(touched) 首曲目的歌词格式", isError: false)
        }
    }

    // MARK: - Batch Text / Numbering Toolbox

    public func autoNumberSelectedTracks() {
        let visible = displayedProposals
        let targetOrderedIDs = visible.map(\.id).filter { selectedIDs.contains($0) }
        guard !targetOrderedIDs.isEmpty else { return }
        for (offset, tid) in targetOrderedIDs.enumerated() {
            if let idx = proposals.firstIndex(where: { $0.id == tid }) {
                proposals[idx].proposedTrackNumber = offset + 1
            }
        }
        resetEditSession(bumpRevision: true)
        setBanner("已按当前列表顺序为 \(targetOrderedIDs.count) 首曲目编号 01…\(String(format: "%02d", targetOrderedIDs.count))", isError: false)
    }

    public func convertChinese(to mode: EncodingFixer.ChineseScriptMode, includeLyrics: Bool = true) {
        guard !selectedIDs.isEmpty else { return }
        for idx in proposals.indices where selectedIDs.contains(proposals[idx].id) {
            proposals[idx].proposedTitle = EncodingFixer.convertChineseScript(proposals[idx].proposedTitle, to: mode)
            proposals[idx].proposedArtist = EncodingFixer.convertChineseScript(proposals[idx].proposedArtist, to: mode)
            proposals[idx].proposedAlbum = EncodingFixer.convertChineseScript(proposals[idx].proposedAlbum, to: mode)
            proposals[idx].proposedAlbumArtist = EncodingFixer.convertChineseScript(proposals[idx].proposedAlbumArtist, to: mode)
            proposals[idx].proposedGenre = EncodingFixer.convertChineseScript(proposals[idx].proposedGenre, to: mode)
            proposals[idx].proposedComment = EncodingFixer.convertChineseScript(proposals[idx].proposedComment, to: mode)
            if includeLyrics {
                proposals[idx].proposedLyrics = EncodingFixer.convertChineseScript(proposals[idx].proposedLyrics, to: mode)
            }
        }
        resetEditSession(bumpRevision: true)
        recomputeAnomalies()
        let label = mode == .simplified ? "简体" : "繁体"
        setBanner("已将 \(selectedIDs.count) 首曲目标签转为\(label)", isError: false)
    }

    public func applyFilenameTemplate(_ template: String, onlySelected: Bool) {
        let targets = onlySelected ? selectedIDs : Set(proposals.map(\.id))
        var matched = 0
        for idx in proposals.indices where targets.contains(proposals[idx].id) {
            let fn = URL(fileURLWithPath: proposals[idx].track.filePath).lastPathComponent
            let extracted = BatchTagEngine.extractTags(fromFilename: fn, template: template)
            guard !extracted.isEmpty else { continue }
            if let t = extracted["title"], !t.isEmpty { proposals[idx].proposedTitle = t }
            if let a = extracted["artist"], !a.isEmpty { proposals[idx].proposedArtist = a }
            if let al = extracted["album"], !al.isEmpty { proposals[idx].proposedAlbum = al }
            if let aa = extracted["albumartist"], !aa.isEmpty { proposals[idx].proposedAlbumArtist = aa }
            if let g = extracted["genre"], !g.isEmpty { proposals[idx].proposedGenre = g }
            if let c = extracted["comment"], !c.isEmpty { proposals[idx].proposedComment = c }
            if let trk = extracted["track"], let n = Int(trk) { proposals[idx].proposedTrackNumber = n }
            if let d = extracted["disc"], let n = Int(d) { proposals[idx].proposedDiscNumber = n }
            if let y = extracted["year"], let n = Int(y) { proposals[idx].proposedYear = n }
            matched += 1
        }
        resetEditSession(bumpRevision: true)
        recomputeAnomalies()
        setBanner(matched > 0 ? "已从文件名提取 \(matched) 首曲目标签" : "当前模板未匹配到任何文件名", isError: matched == 0)
    }

    public func applyFindReplace(field: TagFieldKey?, find: String, replace: String, caseSensitive: Bool, useRegex: Bool, onlySelected: Bool) {
        let targets = onlySelected ? selectedIDs : Set(proposals.map(\.id))
        let count = BatchTagEngine.applyFindReplace(
            to: &proposals,
            targetIDs: targets,
            field: field,
            find: find,
            replace: replace,
            caseSensitive: caseSensitive,
            useRegex: useRegex
        )
        resetEditSession(bumpRevision: true)
        recomputeAnomalies()
        setBanner(count > 0 ? "已替换 \(count) 首曲目中的匹配内容" : "未找到可替换的内容", isError: count == 0)
    }

    // MARK: - Audition & Finder Integration

    public func auditionTrack(_ prop: BatchTagProposal) {
        let queue = displayedProposals.map(\.track)
        store.playTrack(prop.track, inQueue: queue.isEmpty ? [prop.track] : queue)
    }

    public func revealInFinder(_ prop: BatchTagProposal) {
        guard prop.track.originType == .local else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: prop.track.filePath)])
    }

    // MARK: - Lazy Cover Preview Loader (Single Active Track Only)

    public func refreshCoverPreviewForPrimarySelection() {
        coverLoadTask?.cancel()
        guard let prop = primaryProposal else {
            previewCoverImage = nil
            previewCoverSourceLabel = "未选择曲目"
            previewCoverPixelSize = ""
            return
        }

        if prop.removeArtwork {
            previewCoverImage = nil
            previewCoverSourceLabel = "已标记删除内嵌封面"
            previewCoverPixelSize = ""
            return
        }

        if let raw = prop.proposedArtworkData, let img = NSImage(data: raw) {
            previewCoverImage = img
            previewCoverSourceLabel = "新本地封面（待保存）"
            previewCoverPixelSize = Self.pixelDimensionLabel(img, byteCount: raw.count)
            return
        }

        if let url = prop.proposedCoverURL {
            previewCoverSourceLabel = "新在线封面（待保存）"
            previewCoverPixelSize = "加载中…"
            coverLoadTask = Task {
                var req = URLRequest(url: url)
                req.timeoutInterval = 12
                if url.host?.contains("gtimg.cn") == true {
                    req.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
                }
                guard let (data, _) = try? await URLSession.shared.data(for: req),
                      !Task.isCancelled,
                      let img = NSImage(data: data) else {
                    if !Task.isCancelled {
                        self.previewCoverImage = nil
                        self.previewCoverPixelSize = "预览加载失败"
                    }
                    return
                }
                self.previewCoverImage = img
                self.previewCoverPixelSize = Self.pixelDimensionLabel(img, byteCount: data.count)
            }
            return
        }

        let trackPath = prop.track.filePath
        let isLocal = prop.track.originType == .local
        let sidecarPath = prop.sidecarArtworkPath
        let artKey = prop.track.artworkKey
        let remoteURL = prop.track.remoteDirectURL.flatMap(URL.init(string:))
        let cache = store.artworkCache

        coverLoadTask = Task {
            if isLocal {
                let result: (NSImage?, String, String) = await Task.detached(priority: .userInitiated) {
                    if let embedded = NativeTagReaderWriter.extractEmbeddedArtworkData(localPath: trackPath),
                       let img = NSImage(data: embedded) {
                        return (img, "音频内嵌封面", Self.pixelDimensionLabel(img, byteCount: embedded.count))
                    }
                    if let scPath = sidecarPath,
                       let scData = try? Data(contentsOf: URL(fileURLWithPath: scPath)),
                       let img = NSImage(data: scData) {
                        let name = URL(fileURLWithPath: scPath).lastPathComponent
                        return (img, "目录外挂封面（\(name)）", Self.pixelDimensionLabel(img, byteCount: scData.count))
                    }
                    return (nil, "无封面", "")
                }.value
                guard !Task.isCancelled else { return }
                self.previewCoverImage = result.0
                self.previewCoverSourceLabel = result.1
                self.previewCoverPixelSize = result.2
            } else {
                let img = await cache.loadImage(key: artKey, localAudioPath: nil, remoteCoverURL: remoteURL, bucket: .player)
                guard !Task.isCancelled else { return }
                self.previewCoverImage = img
                self.previewCoverSourceLabel = img != nil ? "远程缓存封面" : "无封面"
                self.previewCoverPixelSize = img.map { Self.pixelDimensionLabel($0, byteCount: nil) } ?? ""
            }
        }
    }

    private nonisolated static func pixelDimensionLabel(_ image: NSImage, byteCount: Int?) -> String {
        let rep = image.representations.first
        let w = rep?.pixelsWide ?? Int(image.size.width)
        let h = rep?.pixelsHigh ?? Int(image.size.height)
        var parts: [String] = []
        if w > 0 && h > 0 { parts.append("\(w)×\(h)") }
        if let b = byteCount, b > 0 {
            let kb = Double(b) / 1024.0
            parts.append(kb >= 1024 ? String(format: "%.1f MB", kb / 1024.0) : "\(Int(kb.rounded())) KB")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Save & Commit (Atomic SHA-256 Verified)

    public func saveChanges() {
        guard !isCommitting else { return }
        flushPendingFieldEdits()
        let toCommit = proposals.map { p -> BatchTagProposal in
            var copy = p
            copy.isChecked = copy.hasChanges
            return copy
        }
        let pendingCount = toCommit.filter(\.isChecked).count
        guard pendingCount > 0 else {
            setBanner("当前没有待保存的修改", isError: false)
            return
        }

        isCommitting = true
        let writeFiles = writeToAudioFiles
        let matrix = policyMatrix
        let engine = store.batchTagEngine

        Task {
            let res = await engine.commitProposals(
                toCommit,
                writeToAudioFiles: writeFiles,
                compressCoverMaxPx: matrix.compressCoverMaxPx,
                exportSidecarCover: matrix.exportSidecarCover,
                exportSidecarLyrics: matrix.exportSidecarLyrics
            )
            self.isCommitting = false

            if !res.updatedTracks.isEmpty {
                self.store.didCommitTagEdits(res.updatedTracks)
                let updatedByID = Dictionary(uniqueKeysWithValues: res.updatedTracks.map { ($0.id, $0) })
                let refreshed = await Task.detached(priority: .userInitiated) {
                    engine.hydrateProposals(for: toCommit.map { updatedByID[$0.id] ?? $0.track })
                }.value
                // Preserve un-saved failed proposals' edits if any failed
                let failedIDs = Set(res.failed.map(\.trackId))
                var nextList = refreshed
                for idx in nextList.indices where failedIDs.contains(nextList[idx].id) {
                    if let old = self.proposals.first(where: { $0.id == nextList[idx].id }) {
                        nextList[idx] = old
                    }
                }
                self.proposals = nextList
                self.resetEditSession(bumpRevision: true)
                self.recomputeAnomalies()
                self.refreshCoverPreviewForPrimarySelection()
            }

            if res.failed.isEmpty {
                self.setBanner("已保存 \(res.succeeded) 首曲目\(writeFiles ? "并写回音频文件" : "至曲库")", isError: false)
            } else {
                let firstErr = res.failed.first.map { "\($0.title)：\($0.error)" } ?? ""
                self.setBanner("成功 \(res.succeeded) 首，失败 \(res.failed.count) 首（\(firstErr)）", isError: true)
            }
        }
    }

    public func setBanner(_ message: String, isError: Bool) {
        bannerDismissTask?.cancel()
        bannerDismissTask = nil
        statusBanner = message
        statusBannerIsError = isError
        guard !isError else { return }
        bannerDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled, let self else { return }
            if !self.statusBannerIsError && self.statusBanner == message {
                withAnimation(.easeOut(duration: 0.2)) {
                    self.statusBanner = nil
                }
            }
        }
    }

    public func dismissBanner() {
        bannerDismissTask?.cancel()
        bannerDismissTask = nil
        statusBanner = nil
        statusBannerIsError = false
    }
}
