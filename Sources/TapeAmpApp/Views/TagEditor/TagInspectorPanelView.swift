import SwiftUI
import AppKit
import UniformTypeIdentifiers
import TapeAmpLibrary

public struct TagInspectorPanelView: View {
    @ObservedObject var vm: TagEditorViewModel
    @State private var isDropTargeted: Bool = false

    public var body: some View {
        VStack(spacing: 0) {
            headerSummary

            Picker("", selection: $vm.inspectorTab) {
                ForEach(TagInspectorTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 12)
            .padding(.bottom, 10)

            Divider()

            if vm.selectedIDs.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "music.note.list")
                        .font(.system(size: 28))
                        .foregroundColor(.secondary.opacity(0.6))
                    Text("请在右侧选择一首或多首曲目")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                switch vm.inspectorTab {
                case .tags:
                    tagsTabView
                case .cover:
                    coverTabView
                case .lyrics:
                    lyricsTabView
                }
            }
        }
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.45))
    }

    private var headerSummary: some View {
        HStack(spacing: 8) {
            if vm.selectedIDs.count == 1, let prop = vm.primaryProposal {
                VStack(alignment: .leading, spacing: 2) {
                    Text(prop.proposedTitle.isEmpty ? URL(fileURLWithPath: prop.track.filePath).lastPathComponent : prop.proposedTitle)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                    Text("\(prop.track.specBadge) · \(URL(fileURLWithPath: prop.track.filePath).lastPathComponent)")
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button(action: { vm.auditionTrack(prop) }) {
                    Image(systemName: "play.circle")
                        .font(.system(size: 15))
                }
                .buttonStyle(.borderless)
                .help("在主播放器试听此曲")
            } else if vm.selectedIDs.count > 1 {
                VStack(alignment: .leading, spacing: 2) {
                    Text("已选中 \(vm.selectedIDs.count) 首曲目（批量编辑）")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("留空的混合字段将保持各曲原值不变")
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                }
                Spacer()
            } else {
                Text("未选择曲目")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(.secondary)
                Spacer()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    // MARK: - Tab 1: Tags Editor

    private var tagsTabView: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    TagEditorFieldRow(label: "标题", field: .title, vm: vm)
                    TagEditorFieldRow(label: "艺术家", field: .artist, vm: vm)
                    TagEditorFieldRow(label: "专辑", field: .album, vm: vm)
                    TagEditorFieldRow(label: "专辑艺术家", field: .albumArtist, vm: vm)

                    HStack(spacing: 10) {
                        TagEditorFieldRow(label: "年份", field: .year, vm: vm, numeric: true)
                        TagEditorFieldRow(label: "流派", field: .genre, vm: vm)
                    }

                    HStack(spacing: 10) {
                        TagEditorFieldRow(label: "音轨号", field: .trackNumber, vm: vm, numeric: true)
                        TagEditorFieldRow(label: "碟号", field: .discNumber, vm: vm, numeric: true)
                    }

                    TagEditorFieldRow(label: "注释", field: .comment, vm: vm)

                    if let prop = vm.primaryProposal, vm.selectedIDs.count == 1 {
                        if let anomaly = vm.anomalyByTrackID[prop.id] {
                            VStack(alignment: .leading, spacing: 6) {
                                Label("检测到疑似拆分专辑", systemImage: "exclamationmark.triangle.fill")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundColor(.orange)
                                Text(anomaly.reasonDetail)
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                                Button("打开专辑体检并合并…") {
                                    vm.showSplitAlbumSheet = true
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.orange.opacity(0.09))
                            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.orange.opacity(0.35), lineWidth: 1))
                            .cornerRadius(7)
                        }

                        if !prop.statusNote.isEmpty {
                            Text(prop.statusNote)
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                                .padding(.top, 2)
                        }

                        Divider().padding(.vertical, 2)

                        VStack(alignment: .leading, spacing: 3) {
                            Text("文件位置：\(prop.track.folderPath)")
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                                .lineLimit(2)
                                .textSelection(.enabled)
                            Text("来源：\(prop.track.sourceLabel) · 大小：\(ByteCountFormatter.string(fromByteCount: prop.track.fileSize, countStyle: .file))")
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                        }
                    }
                }
                .padding(12)
            }

            Divider()

            let selectedModifiedCount = vm.selectedProposals.filter(\.hasChanges).count
            HStack(spacing: 8) {
                if selectedModifiedCount > 0 {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: 6, height: 6)
                        Text(verbatim: "已修改 \(selectedModifiedCount) 项")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.secondary)
                    }
                } else {
                    Text("未修改")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary.opacity(0.75))
                }

                Spacer()

                Button("还原选中修改") {
                    vm.revert(ids: vm.selectedIDs)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .font(.system(size: 11.5))
                .disabled(selectedModifiedCount == 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
        }
    }

    // MARK: - Tab 2: Cover Editor

    private var coverTabView: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 4)

            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.secondary.opacity(0.10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(
                                isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.22),
                                style: StrokeStyle(lineWidth: isDropTargeted ? 2 : 1, dash: isDropTargeted ? [6, 4] : [])
                            )
                    )

                if let img = vm.previewCoverImage {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .padding(6)
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: vm.primaryProposal?.removeArtwork == true ? "photo.badge.minus" : "photo")
                            .font(.system(size: 34))
                            .foregroundColor(.secondary.opacity(0.55))
                        Text(vm.previewCoverSourceLabel)
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                        Text("可将 JPG / PNG 图片拖入此处替换")
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary.opacity(0.75))
                    }
                }
            }
            .frame(width: 240, height: 240)
            .onDrop(of: [.fileURL, .image], isTargeted: $isDropTargeted) { providers in
                handleCoverDrop(providers: providers)
            }

            VStack(spacing: 3) {
                Text(vm.previewCoverSourceLabel)
                    .font(.system(size: 12, weight: .medium))
                if !vm.previewCoverPixelSize.isEmpty {
                    Text(vm.previewCoverPixelSize)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.secondary)
                }
                if vm.selectedIDs.count > 1 {
                    Text("以下操作将同时应用于全部 \(vm.selectedIDs.count) 首选中曲目")
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                        .padding(.top, 2)
                }
            }

            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Button(action: { vm.openCoverPicker(for: vm.selectedIDs) }) {
                        Label("在线匹配封面…", systemImage: "photo.on.rectangle.angled")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(vm.isScraping)

                    Button(action: { vm.pickLocalCoverImage(forIDs: vm.selectedIDs) }) {
                        Label("本地图片…", systemImage: "folder")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }

                HStack(spacing: 8) {
                    if let pid = vm.primarySelectedID, vm.selectedIDs.count == 1 {
                        Button(action: { vm.exportCoverImage(forID: pid) }) {
                            Label("导出图片…", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(vm.previewCoverImage == nil)
                    }

                    Button(role: .destructive, action: { vm.clearArtwork(forIDs: vm.selectedIDs) }) {
                        Label("删除封面", systemImage: "trash")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(.horizontal, 16)

            Spacer()
        }
        .padding(.vertical, 12)
    }

    private func handleCoverDrop(providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    guard let data = item as? Data,
                          let url = URL(dataRepresentation: data, relativeTo: nil),
                          let imgData = try? Data(contentsOf: url) else { return }
                    Task { @MainActor in
                        vm.applyLocalCoverData(imgData, toIDs: vm.selectedIDs, label: url.lastPathComponent)
                    }
                }
                return true
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    guard let data else { return }
                    Task { @MainActor in
                        vm.applyLocalCoverData(data, toIDs: vm.selectedIDs, label: "拖入图片")
                    }
                }
                return true
            }
        }
        return false
    }

    // MARK: - Tab 3: Lyrics Editor

    private var lyricsTabView: some View {
        VStack(spacing: 0) {
            if vm.selectedIDs.count == 1, let prop = vm.primaryProposal {
                // Single track lyrics status & sidecar awareness
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        let raw = prop.proposedLyrics
                        let isSynced = LyricsTransformTool.hasSyncedTimestamps(raw)
                        let hasLyr = !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        Text(hasLyr ? (isSynced ? "滚动 LRC" : "纯文本歌词") : "无内嵌歌词")
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(hasLyr ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.14))
                            .foregroundColor(hasLyr ? .accentColor : .secondary)
                            .cornerRadius(4)

                        if hasLyr && LyricsTransformTool.hasBilingualLines(raw) {
                            Text("双语")
                                .font(.system(size: 10.5, weight: .medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.green.opacity(0.14))
                                .foregroundColor(.green)
                                .cornerRadius(4)
                        }

                        Spacer()

                        Button(action: { vm.openLyricsPicker(for: [prop.id], seed: prop) }) {
                            Label("在线匹配歌词…", systemImage: "text.magnifyingglass")
                                .font(.system(size: 11.5))
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(vm.isScraping)
                    }

                    // Sidecar .lrc non-destructive notice & explicit controls
                    if let lrcPath = prop.sidecarLyricsPath {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 5) {
                                Image(systemName: "doc.text.fill")
                                    .foregroundColor(.orange)
                                    .font(.system(size: 11))
                                Text("检测到同目录外挂歌词：\(URL(fileURLWithPath: lrcPath).lastPathComponent)")
                                    .font(.system(size: 11, weight: .medium))
                                    .lineLimit(1)
                            }
                            HStack(spacing: 6) {
                                Text("保存时处理：")
                                    .font(.system(size: 10.5))
                                    .foregroundColor(.secondary)
                                Picker("", selection: Binding(
                                    get: { prop.sidecarLyricsAction },
                                    set: { vm.updateSidecarLyricsAction($0, forIDs: [prop.id]) }
                                )) {
                                    ForEach(SidecarLyricsAction.allCases) { act in
                                        Text(act.rawValue).tag(act)
                                    }
                                }
                                .pickerStyle(.menu)
                                .controlSize(.small)
                                .frame(maxWidth: 150)

                                if prop.proposedLyrics.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    Button("载入外挂歌词") {
                                        vm.importSidecarLyricsToEmbedded(forID: prop.id)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                }
                            }
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.08))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.orange.opacity(0.28), lineWidth: 1))
                        .cornerRadius(6)
                    }

                    // Quick lyrics utility row
                    HStack(spacing: 5) {
                        Button("清空歌词") {
                            vm.clearLyrics(forIDs: [prop.id])
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("-0.5s") { vm.shiftLyrics(by: -0.5, forIDs: [prop.id]) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help("歌词时间轴提前 0.5 秒")

                        Button("+0.5s") { vm.shiftLyrics(by: 0.5, forIDs: [prop.id]) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help("歌词时间轴延后 0.5 秒")

                        Button("去翻译") { vm.stripLyricsTranslation(forIDs: [prop.id]) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                        Menu("更多") {
                            Button("整理空行与换行") { vm.cleanLyricsFormatting(forIDs: [prop.id]) }
                            Button("导入 .lrc 文件…") { vm.importLyricsFile(forID: prop.id) }
                            Button("导出 .lrc 文件…") { vm.exportLyricsFile(forID: prop.id) }
                        }
                        .menuStyle(.borderedButton)
                        .controlSize(.small)
                        .fixedSize()
                    }
                }
                .padding(10)

                Divider()

                TextEditor(text: Binding(
                    get: { vm.proposals.first(where: { $0.id == prop.id })?.proposedLyrics ?? "" },
                    set: { vm.updateSingleLyrics($0, for: prop.id) }
                ))
                .font(.system(size: 12, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(Color(nsColor: .textBackgroundColor))
            } else {
                // Multi-select batch lyrics controls
                VStack(spacing: 14) {
                    Spacer()
                    Image(systemName: "text.quote")
                        .font(.system(size: 30))
                        .foregroundColor(.secondary.opacity(0.6))
                    Text("已选中 \(vm.selectedIDs.count) 首曲目")
                        .font(.system(size: 13, weight: .semibold))
                    Text("可对选中曲目批量匹配歌词、清空歌词或统一微调时间轴；单选一首曲目可编辑全文与预览多源歌词。")
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)

                    VStack(spacing: 8) {
                        Button(action: { vm.runOnlineMatch(scope: .lyricsOnly, targetIDs: vm.selectedIDs) }) {
                            Label("批量匹配歌词", systemImage: "text.magnifyingglass")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(vm.isScraping)

                        HStack(spacing: 8) {
                            Button("时间轴 -0.5s") { vm.shiftLyrics(by: -0.5, forIDs: vm.selectedIDs) }
                                .buttonStyle(.bordered)
                                .frame(maxWidth: .infinity)
                            Button("时间轴 +0.5s") { vm.shiftLyrics(by: 0.5, forIDs: vm.selectedIDs) }
                                .buttonStyle(.bordered)
                                .frame(maxWidth: .infinity)
                            Button("去翻译") { vm.stripLyricsTranslation(forIDs: vm.selectedIDs) }
                                .buttonStyle(.bordered)
                                .frame(maxWidth: .infinity)
                        }

                        Button(role: .destructive, action: { vm.clearLyrics(forIDs: vm.selectedIDs) }) {
                            Label("清空选中曲目内嵌歌词", systemImage: "trash")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(.horizontal, 24)
                    Spacer()
                }
            }
        }
    }
}

private struct TagEditorFieldRow: View {
    let label: String
    let field: TagFieldKey
    @ObservedObject var vm: TagEditorViewModel
    var numeric: Bool = false

    @State private var draftText: String = ""
    @FocusState private var isFocused: Bool

    private var resolvedState: MultiSelectFieldState {
        vm.fieldState(for: field)
    }

    private var placeholderText: String {
        vm.isFieldMixedAtSessionStart(field) ? MultiSelectTagResolver.mixedPlaceholder : ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)
                Spacer()
                if resolvedState.isMixed {
                    Text("多项不同")
                        .font(.system(size: 9.5))
                        .foregroundColor(.orange)
                }
            }

            TextField(
                placeholderText,
                text: Binding(
                    get: { draftText },
                    set: { newValue in
                        guard newValue != draftText else { return }
                        draftText = newValue
                        vm.applyLiveTextInput(newValue, to: field)
                    }
                )
            )
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 12, design: numeric ? .monospaced : .default))
            .focused($isFocused)
            .onAppear { syncDraftFromModel() }
            .onChange(of: vm.selectedIDs) { _, _ in syncDraftFromModel() }
            .onChange(of: vm.modelEditRevision) { _, _ in syncDraftFromModel() }
            .onChange(of: resolvedState) { _, newState in
                if !isFocused {
                    let target = newState.isMixed ? "" : newState.displayText
                    if draftText != target {
                        draftText = target
                    }
                }
            }
            .onChange(of: isFocused) { _, focused in
                if !focused {
                    // Normalize displayed draft (e.g., invalid non-numeric input reverts to parsed value)
                    syncDraftFromModel()
                }
            }
            .onSubmit {
                commitDraftIfNeeded()
                syncDraftFromModel()
            }
        }
    }

    private func syncDraftFromModel() {
        let state = resolvedState
        draftText = state.isMixed ? "" : state.displayText
    }

    private func commitDraftIfNeeded() {
        let state = resolvedState
        if vm.isFieldMixedAtSessionStart(field) && draftText.isEmpty {
            return
        }
        if !state.isMixed && draftText == state.displayText {
            return
        }
        vm.applyLiveTextInput(draftText, to: field)
    }
}
