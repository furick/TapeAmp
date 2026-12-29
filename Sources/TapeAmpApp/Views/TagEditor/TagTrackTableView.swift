import SwiftUI
import AppKit
import TapeAmpLibrary

public struct TagTrackTableView: View {
    @ObservedObject var vm: TagEditorViewModel

    @State private var lastClickTrackID: String?
    @State private var lastClickTime: TimeInterval = 0

    // Fixed column widths keep header & virtualized LazyVStack rows pixel-aligned while scrolling horizontally.
    private let colStatusW: CGFloat = 34
    private let colTrackW: CGFloat = 58
    private let colTitleW: CGFloat = 150
    private let colArtistW: CGFloat = 115
    private let colAlbumW: CGFloat = 140
    private let colAlbumArtistW: CGFloat = 110
    private let colYearW: CGFloat = 52
    private let colGenreW: CGFloat = 92
    private let colBadgesW: CGFloat = 56
    private let colFormatW: CGFloat = 68
    private let colFilenameW: CGFloat = 200
    private let colFolderW: CGFloat = 165

    public var body: some View {
        let rows = vm.displayedProposals
        let visibleIDs = rows.map(\.id)

        VStack(spacing: 0) {
            filterAndSearchBar

            Divider()

            ScrollView(.horizontal, showsIndicators: true) {
                VStack(spacing: 0) {
                    headerRow
                    Divider()
                    ScrollView(.vertical, showsIndicators: true) {
                        LazyVStack(spacing: 0) {
                            ForEach(rows) { prop in
                                let isSelected = vm.selectedIDs.contains(prop.id)
                                let anomaly = vm.anomalyByTrackID[prop.id]
                                trackRow(prop, isSelected: isSelected, anomaly: anomaly)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        handleRowTap(prop: prop, visibleIDs: visibleIDs)
                                    }
                                    .contextMenu {
                                        rowContextMenu(for: prop)
                                    }
                                Divider().opacity(0.35)
                            }
                        }
                    }
                }
                .frame(minWidth: totalTableWidth, alignment: .leading)
            }
        }
    }

    private var totalTableWidth: CGFloat {
        colStatusW + colTrackW + colTitleW + colArtistW + colAlbumW + colAlbumArtistW +
        colYearW + colGenreW + colBadgesW + colFormatW + colFilenameW + colFolderW + 24
    }

    private var filterAndSearchBar: some View {
        HStack(spacing: 8) {
            ForEach(TagTableFilterMode.allCases) { mode in
                let count = badgeCount(for: mode)
                let active = vm.filterMode == mode
                Button(action: { vm.filterMode = mode }) {
                    HStack(spacing: 4) {
                        Text(mode.rawValue)
                        if let count, count > 0 {
                            Text(verbatim: String(count))
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .padding(.horizontal, 4)
                                .padding(.vertical, 0.5)
                                .background(
                                    mode == .splitAlbums
                                    ? Color.orange.opacity(active ? 0.35 : 0.18)
                                    : Color.primary.opacity(active ? 0.18 : 0.08)
                                )
                                .cornerRadius(6)
                        }
                    }
                    .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(active ? Color.accentColor.opacity(0.16) : Color.secondary.opacity(0.08))
                    .foregroundColor(
                        mode == .splitAlbums && (count ?? 0) > 0 && !active
                        ? .orange
                        : (active ? .accentColor : .primary)
                    )
                    .cornerRadius(6)
                }
                .buttonStyle(.plain)
            }

            Spacer()

            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                TextField("筛选文件名 / 标题 / 歌手 / 专辑…", text: $vm.searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                if !vm.searchText.isEmpty {
                    Button(action: { vm.searchText = "" }) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(width: 220)
            .background(Color(nsColor: .textBackgroundColor))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25), lineWidth: 1))
            .cornerRadius(6)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func badgeCount(for mode: TagTableFilterMode) -> Int? {
        switch mode {
        case .all: return vm.proposals.count
        case .modified: return vm.modifiedCount
        case .missingArtwork: return vm.missingArtworkCount
        case .missingLyrics: return vm.missingLyricsCount
        case .splitAlbums: return vm.anomalyTrackCount
        }
    }

    private var headerRow: some View {
        HStack(spacing: 0) {
            sortHeaderCell(.status, title: "状态", width: colStatusW, alignment: .center)
            sortHeaderCell(.discTrack, title: "碟/轨", width: colTrackW, alignment: .trailing)
            sortHeaderCell(.title, title: "标题", width: colTitleW)
            sortHeaderCell(.artist, title: "艺术家", width: colArtistW)
            sortHeaderCell(.album, title: "专辑", width: colAlbumW)
            sortHeaderCell(.albumArtist, title: "专辑艺术家", width: colAlbumArtistW)
            sortHeaderCell(.year, title: "年份", width: colYearW, alignment: .trailing)
            sortHeaderCell(.genre, title: "流派", width: colGenreW)
            Text("图/词")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.secondary)
                .frame(width: colBadgesW, alignment: .center)
            sortHeaderCell(.format, title: "格式", width: colFormatW)
            sortHeaderCell(.filename, title: "文件名", width: colFilenameW)
            sortHeaderCell(.folder, title: "目录", width: colFolderW)
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private func sortHeaderCell(
        _ col: TagTableSortColumn,
        title: String,
        width: CGFloat,
        alignment: Alignment = .leading
    ) -> some View {
        Button(action: { vm.toggleSort(column: col) }) {
            HStack(spacing: 3) {
                if alignment == .trailing { Spacer(minLength: 0) }
                Text(title)
                    .font(.system(size: 11, weight: vm.sortColumn == col ? .bold : .semibold))
                    .foregroundColor(vm.sortColumn == col ? .primary : .secondary)
                    .lineLimit(1)
                if vm.sortColumn == col {
                    Image(systemName: vm.sortAscending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundColor(.accentColor)
                }
                if alignment == .leading { Spacer(minLength: 0) }
            }
            .padding(.horizontal, 6)
            .frame(width: width, height: 28, alignment: alignment)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func trackRow(_ prop: BatchTagProposal, isSelected: Bool, anomaly: AlbumAnomalyGroup?) -> some View {
        let filename = URL(fileURLWithPath: prop.track.filePath).lastPathComponent
        let folderName = URL(fileURLWithPath: prop.track.folderPath).lastPathComponent
        let discTrackStr: String = {
            if prop.proposedTrackNumber <= 0 { return "—" }
            if prop.proposedDiscNumber > 1 {
                return "\(prop.proposedDiscNumber)-\(String(format: "%02d", prop.proposedTrackNumber))"
            }
            return String(format: "%02d", prop.proposedTrackNumber)
        }()

        return HStack(spacing: 0) {
            // Status indicator dot
            Group {
                if prop.hasChanges {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 7, height: 7)
                        .help("有待保存修改")
                } else if anomaly != nil {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                        .foregroundColor(.orange)
                        .help(anomaly?.reasonDetail ?? "疑似拆分专辑")
                } else {
                    Color.clear.frame(width: 7, height: 7)
                }
            }
            .frame(width: colStatusW, alignment: .center)

            Text(verbatim: discTrackStr)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundColor(.secondary)
                .padding(.horizontal, 6)
                .frame(width: colTrackW, alignment: .trailing)

            tableCell(prop.proposedTitle, width: colTitleW, bold: prop.proposedTitle != prop.track.title)
            tableCell(prop.proposedArtist, width: colArtistW, bold: prop.proposedArtist != prop.track.artist)

            // Album & AlbumArtist cells highlight in soft amber when part of a split-album anomaly
            tableCell(
                prop.proposedAlbum,
                width: colAlbumW,
                bold: prop.proposedAlbum != prop.track.album,
                anomalyTooltip: anomaly?.reasonDetail
            )
            tableCell(
                prop.proposedAlbumArtist,
                width: colAlbumArtistW,
                bold: prop.proposedAlbumArtist != prop.track.albumArtist,
                placeholder: prop.proposedArtist,
                anomalyTooltip: anomaly?.reasonDetail
            )

            Text(verbatim: prop.proposedYear > 0 ? String(prop.proposedYear) : "")
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundColor(prop.proposedYear != prop.track.year ? .accentColor : .secondary)
                .padding(.horizontal, 6)
                .frame(width: colYearW, alignment: .trailing)

            tableCell(prop.proposedGenre, width: colGenreW, bold: prop.proposedGenre != prop.track.genre)

            // Cover & Lyrics status icons
            HStack(spacing: 5) {
                Image(systemName: prop.removeArtwork ? "photo.badge.minus" : (prop.effectivelyHasArtwork ? "photo.fill" : "photo"))
                    .font(.system(size: 10.5))
                    .foregroundColor(
                        prop.removeArtwork ? .red :
                        (prop.proposedCoverURL != nil || prop.proposedArtworkData != nil ? .accentColor :
                         (prop.effectivelyHasArtwork ? .secondary : .secondary.opacity(0.28)))
                    )
                Image(systemName: prop.effectivelyHasLyrics ? "text.quote" : "minus")
                    .font(.system(size: 10.5))
                    .foregroundColor(
                        prop.proposedLyrics != prop.baselineLyrics ? .accentColor :
                        (prop.effectivelyHasLyrics ? .secondary : .secondary.opacity(0.28))
                    )
            }
            .frame(width: colBadgesW, alignment: .center)

            Text(prop.track.format)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundColor(.secondary)
                .padding(.horizontal, 6)
                .frame(width: colFormatW, alignment: .leading)

            tableCell(filename, width: colFilenameW, secondary: true)
            tableCell(folderName, width: colFolderW, secondary: true)
        }
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(
            isSelected
            ? Color.accentColor.opacity(0.18)
            : (anomaly != nil ? Color.orange.opacity(0.05) : Color.clear)
        )
    }

    private func tableCell(
        _ value: String,
        width: CGFloat,
        bold: Bool = false,
        secondary: Bool = false,
        placeholder: String? = nil,
        anomalyTooltip: String? = nil
    ) -> some View {
        let showingPlaceholder = value.isEmpty && (placeholder?.isEmpty == false)
        let text = showingPlaceholder ? (placeholder ?? "") : value
        return Text(text)
            .font(.system(size: 11.5, weight: bold ? .semibold : .regular))
            .foregroundColor(
                bold ? .accentColor :
                (showingPlaceholder ? .secondary.opacity(0.55) : (secondary ? .secondary : .primary))
            )
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .frame(width: width, alignment: .leading)
            .background(
                Group {
                    if anomalyTooltip != nil {
                        RoundedRectangle(cornerRadius: 4)
                            .stroke(Color.orange.opacity(0.45), lineWidth: 1)
                            .padding(.horizontal, 2)
                    }
                }
            )
            .help(anomalyTooltip ?? text)
    }

    /// Detects double-click via timestamp delta against `NSEvent.doubleClickInterval` (zero single-click delay).
    private func handleRowTap(prop: BatchTagProposal, visibleIDs: [String]) {
        // Resign any active inspector/search text field editor so subsequent Cmd+A targets the track table cleanly.
        if NSApp.keyWindow?.firstResponder is NSText {
            NSApp.keyWindow?.makeFirstResponder(nil)
        }
        let now = Date().timeIntervalSinceReferenceDate
        let isDoubleClick = (lastClickTrackID == prop.id) && (now - lastClickTime <= NSEvent.doubleClickInterval)
        lastClickTrackID = prop.id
        lastClickTime = now

        vm.handleRowClick(trackID: prop.id, visibleIDs: visibleIDs)
        if isDoubleClick {
            vm.auditionTrack(prop)
        }
    }

    @ViewBuilder
    private func rowContextMenu(for prop: BatchTagProposal) -> some View {
        let targetIDs: Set<String> = vm.selectedIDs.contains(prop.id) ? vm.selectedIDs : [prop.id]
        let multi = targetIDs.count > 1

        Button("在主播放器试听") { vm.auditionTrack(prop) }
        Divider()
        Button(multi ? "匹配选中 \(targetIDs.count) 首标签" : "匹配此曲标签") {
            vm.runOnlineMatch(scope: .metadataOnly, targetIDs: targetIDs)
        }
        Button(multi ? "批量匹配选中封面" : "在线挑选封面…") {
            if multi {
                vm.runOnlineMatch(scope: .coverOnly, targetIDs: targetIDs)
            } else {
                vm.openCoverPicker(for: [prop.id], seed: prop)
            }
        }
        Button(multi ? "批量匹配选中歌词" : "在线挑选歌词…") {
            if multi {
                vm.runOnlineMatch(scope: .lyricsOnly, targetIDs: targetIDs)
            } else {
                vm.openLyricsPicker(for: [prop.id], seed: prop)
            }
        }
        Divider()
        Button(multi ? "清空选中歌词" : "清空此曲歌词") { vm.clearLyrics(forIDs: targetIDs) }
        Button(multi ? "清空选中封面" : "清空此曲封面") { vm.clearArtwork(forIDs: targetIDs) }
        Button(multi ? "清空选中全部文本标签" : "清空此曲全部文本标签", role: .destructive) {
            vm.clearAllTextTags(forIDs: targetIDs)
        }
        Button("还原修改") { vm.revert(ids: targetIDs) }
        if prop.track.originType == .local {
            Divider()
            Button("在访达中显示") { vm.revealInFinder(prop) }
        }
    }
}
