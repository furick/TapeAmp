import SwiftUI
import AppKit
import TapeAmpLibrary

// ============================================================================
// 1. Per-Field Scrape Policy Matrix & Source Priority Sheet
// ============================================================================

public struct TagScrapePolicySheet: View {
    @ObservedObject var vm: TagEditorViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var matrix: ScrapeFieldPolicyMatrix = .fillMissing
    @State private var sources: [ScraperSourcePreference] = []

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("在线匹配规则与音源优先级")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Button("完成") {
                    vm.updatePolicyMatrix(matrix)
                    vm.updateSourcePreferences(sources)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(14)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Presets
                    VStack(alignment: .leading, spacing: 8) {
                        Text("快捷预设")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.secondary)
                        HStack(spacing: 6) {
                            ForEach(ScrapePolicyPreset.allCases) { preset in
                                Button(preset.rawValue) {
                                    matrix = ScrapeFieldPolicyMatrix.preset(preset, preservingOptionsFrom: matrix)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }

                    // Per-field 3-state matrix
                    GroupBox("逐字段覆盖策略") {
                        VStack(spacing: 6) {
                            ForEach(TagFieldKey.allCases) { field in
                                HStack {
                                    Text(field.displayName)
                                        .font(.system(size: 12))
                                        .frame(width: 90, alignment: .leading)
                                    Spacer()
                                    Picker("", selection: Binding(
                                        get: { matrix.policy(for: field) },
                                        set: { matrix.setPolicy($0, for: field) }
                                    )) {
                                        ForEach(FieldWritePolicy.allCases) { p in
                                            Text(p.rawValue).tag(p)
                                        }
                                    }
                                    .pickerStyle(.segmented)
                                    .frame(width: 240)
                                }
                            }
                        }
                        .padding(8)
                    }

                    // Scraper sources priority
                    GroupBox("刮削音源与优先级（从上到下优先）") {
                        VStack(spacing: 6) {
                            ForEach(Array(sources.enumerated()), id: \.element.id) { idx, pref in
                                HStack(spacing: 8) {
                                    Toggle(isOn: Binding(
                                        get: { sources[idx].isEnabled },
                                        set: { sources[idx].isEnabled = $0 }
                                    )) {
                                        HStack(spacing: 6) {
                                            Text("\(idx + 1)")
                                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                                .foregroundColor(.secondary)
                                                .frame(width: 16, alignment: .trailing)
                                            Text(pref.name)
                                                .font(.system(size: 12))
                                        }
                                    }
                                    .toggleStyle(.checkbox)
                                    Spacer()
                                    Button(action: { moveSource(at: idx, by: -1) }) {
                                        Image(systemName: "chevron.up").font(.system(size: 10, weight: .semibold))
                                    }
                                    .buttonStyle(.borderless)
                                    .disabled(idx == 0)
                                    Button(action: { moveSource(at: idx, by: 1) }) {
                                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                                    }
                                    .buttonStyle(.borderless)
                                    .disabled(idx == sources.count - 1)
                                }
                            }
                        }
                        .padding(8)
                    }

                    // Additional options
                    GroupBox("附加选项") {
                        VStack(alignment: .leading, spacing: 8) {
                            Toggle("纯音乐 / 伴奏自动跳过歌词匹配", isOn: $matrix.skipInstrumentalLyrics)
                            Toggle("优先保留双语翻译歌词", isOn: $matrix.preferBilingualLyrics)
                            Toggle("保存时同时导出目录封面 (cover.jpg)", isOn: $matrix.exportSidecarCover)
                            Toggle("保存时同时导出外挂歌词 (.lrc)", isOn: $matrix.exportSidecarLyrics)
                            HStack {
                                Text("内嵌封面最大边长：")
                                    .font(.system(size: 12))
                                Picker("", selection: $matrix.compressCoverMaxPx) {
                                    Text("不压缩").tag(0)
                                    Text("600 px").tag(600)
                                    Text("1000 px").tag(1000)
                                    Text("1500 px").tag(1500)
                                }
                                .frame(width: 120)
                            }
                        }
                        .font(.system(size: 12))
                        .padding(8)
                    }
                }
                .padding(14)
            }
        }
        .frame(width: 520, height: 610)
        .onAppear {
            matrix = vm.policyMatrix
            sources = vm.sourcePrefs
        }
    }

    private func moveSource(at index: Int, by delta: Int) {
        let dest = index + delta
        guard dest >= 0 && dest < sources.count else { return }
        sources.swapAt(index, dest)
    }
}

// ============================================================================
// 2. Online Visual Cover Picker Sheet
// ============================================================================

public struct OnlineCoverPickerSheet: View {
    @ObservedObject var vm: TagEditorViewModel
    let seedProposal: BatchTagProposal
    let targetIDs: Set<String>
    @Environment(\.dismiss) private var dismiss

    @State private var queryText: String = ""
    @State private var candidates: [OnlineMetadataCandidate] = []
    @State private var isSearching: Bool = false

    private let columns = [GridItem(.adaptive(minimum: 150, maximum: 180), spacing: 14)]

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("在线挑选封面")
                    .font(.system(size: 15, weight: .semibold))
                if targetIDs.count > 1 {
                    Text("将应用至 \(targetIDs.count) 首选中曲目")
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button("关闭") { dismiss() }
            }
            .padding(14)

            HStack(spacing: 8) {
                TextField("输入歌名、专辑或歌手关键词…", text: $queryText)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { performSearch() }
                Button(action: performSearch) {
                    Text(isSearching ? "搜索中…" : "搜索")
                }
                .buttonStyle(.borderedProminent)
                .disabled(isSearching || queryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 10)

            Divider()

            if isSearching {
                VStack(spacing: 8) {
                    ProgressView()
                    Text("正在检索各音源高清封面…")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if candidates.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 32))
                        .foregroundColor(.secondary.opacity(0.5))
                    Text("未找到封面候选，可调整上方关键词重新搜索")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(candidates) { cand in
                            if let url = cand.coverURL {
                                Button(action: {
                                    vm.applyPickedCover(url: url, sourceName: cand.sourceName, toIDs: targetIDs)
                                    dismiss()
                                }) {
                                    VStack(alignment: .leading, spacing: 6) {
                                        RemoteCoverThumbnailView(url: url)
                                            .frame(width: 148, height: 148)
                                            .clipShape(RoundedRectangle(cornerRadius: 8))

                                        Text(cand.album.isEmpty ? cand.title : cand.album)
                                            .font(.system(size: 11.5, weight: .semibold))
                                            .foregroundColor(.primary)
                                            .lineLimit(1)

                                        HStack(spacing: 4) {
                                            Text(cand.sourceName)
                                                .font(.system(size: 10))
                                                .foregroundColor(.secondary)
                                                .lineLimit(1)
                                            Spacer(minLength: 2)
                                            if !cand.coverDimensionHint.isEmpty {
                                                Text(cand.coverDimensionHint)
                                                    .font(.system(size: 9.5, design: .monospaced))
                                                    .foregroundColor(.accentColor)
                                            }
                                        }
                                    }
                                    .padding(8)
                                    .background(Color(nsColor: .controlBackgroundColor))
                                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.2), lineWidth: 1))
                                    .cornerRadius(10)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(14)
                }
            }
        }
        .frame(width: 720, height: 540)
        .onAppear {
            let cleaned = BatchTagEngine.cleanSearchQuery(
                title: seedProposal.proposedTitle,
                artist: seedProposal.proposedArtist,
                filePath: seedProposal.track.filePath
            )
            queryText = [cleaned.title, cleaned.artist].filter { !$0.isEmpty }.joined(separator: " ")
            performSearch()
        }
    }

    private func performSearch() {
        let q = queryText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        isSearching = true
        let engine = vm.store.batchTagEngine
        let prop = seedProposal
        Task {
            let hits = await engine.searchOnline(for: prop, customQuery: q, scope: .coverOnly)
            self.candidates = hits
            self.isSearching = false
        }
    }
}

/// Loads remote cover thumbnails with Referer support for QQ Music (`y.gtimg.cn`).
private struct RemoteCoverThumbnailView: View {
    let url: URL
    @State private var image: NSImage?
    @State private var failed: Bool = false

    var body: some View {
        ZStack {
            Color.secondary.opacity(0.12)
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else if failed {
                Image(systemName: "photo")
                    .font(.system(size: 24))
                    .foregroundColor(.secondary.opacity(0.5))
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task(id: url) {
            var req = URLRequest(url: url)
            req.timeoutInterval = 12
            if url.host?.contains("gtimg.cn") == true {
                req.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
            }
            if let (data, _) = try? await URLSession.shared.data(for: req),
               let nsImg = NSImage(data: data) {
                image = nsImg
            } else {
                failed = true
            }
        }
    }
}

// ============================================================================
// 3. Online Lyrics Preview & Picker Sheet
// ============================================================================

public struct OnlineLyricsPickerSheet: View {
    @ObservedObject var vm: TagEditorViewModel
    let seedProposal: BatchTagProposal
    let targetIDs: Set<String>
    @Environment(\.dismiss) private var dismiss

    @State private var queryText: String = ""
    @State private var candidates: [OnlineMetadataCandidate] = []
    @State private var selectedCandID: String?
    @State private var stripTranslationOnApply: Bool = false
    @State private var isSearching: Bool = false

    private var selectedCandidate: OnlineMetadataCandidate? {
        candidates.first(where: { $0.id == selectedCandID }) ?? candidates.first
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("在线预览与挑选歌词")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Button("取消") { dismiss() }
            }
            .padding(14)

            HStack(spacing: 8) {
                TextField("输入歌名与歌手关键词…", text: $queryText)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { performSearch() }
                Button(isSearching ? "搜索中…" : "搜索") { performSearch() }
                    .buttonStyle(.borderedProminent)
                    .disabled(isSearching || queryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 10)

            Divider()

            if isSearching {
                VStack(spacing: 8) {
                    ProgressView()
                    Text("正在从已启用的音源拉取候选歌词…")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if candidates.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "text.quote")
                        .font(.system(size: 30))
                        .foregroundColor(.secondary.opacity(0.5))
                    Text("未找到歌词候选，可修改上方搜索词后重试")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HSplitView {
                    // Left: candidate list
                    List(candidates, selection: $selectedCandID) { cand in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(cand.title)
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                            Text("\(cand.artist)\(cand.album.isEmpty ? "" : " · \(cand.album)")")
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                            HStack(spacing: 5) {
                                Text(cand.sourceName)
                                    .font(.system(size: 10, weight: .medium))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.secondary.opacity(0.14))
                                    .cornerRadius(4)
                                Text(cand.hasSyncedLyrics ? "滚动 LRC" : "纯文本")
                                    .font(.system(size: 10))
                                    .foregroundColor(cand.hasSyncedLyrics ? .accentColor : .secondary)
                                if cand.hasBilingualLyrics {
                                    Text("双语")
                                        .font(.system(size: 10))
                                        .foregroundColor(.green)
                                }
                                Spacer()
                                Text("\(Int(cand.confidence * 100))%")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundColor(.secondary)
                            }
                        }
                        .padding(.vertical, 3)
                        .tag(cand.id)
                    }
                    .frame(minWidth: 250, idealWidth: 280, maxWidth: 330)

                    // Right: full lyrics text preview
                    VStack(alignment: .leading, spacing: 0) {
                        if let cand = selectedCandidate, let raw = cand.bestLyrics {
                            let displayed = stripTranslationOnApply ? LyricsTransformTool.stripTranslationLines(raw) : raw
                            ScrollView {
                                Text(displayed)
                                    .font(.system(size: 12, design: .monospaced))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(12)
                            }
                            .background(Color(nsColor: .textBackgroundColor))
                        } else {
                            Text("请选择左侧候选预览歌词正文")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    .frame(minWidth: 360)
                }
            }

            Divider()

            HStack {
                Toggle("应用时去除双语翻译行", isOn: $stripTranslationOnApply)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))
                Spacer()
                Button("应用并覆盖歌词") {
                    guard let cand = selectedCandidate, var raw = cand.bestLyrics else { return }
                    if stripTranslationOnApply {
                        raw = LyricsTransformTool.stripTranslationLines(raw)
                    }
                    vm.applyPickedLyrics(raw, sourceName: cand.sourceName, toIDs: targetIDs)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(selectedCandidate?.bestLyrics == nil)
            }
            .padding(12)
        }
        .frame(width: 760, height: 560)
        .onAppear {
            let cleaned = BatchTagEngine.cleanSearchQuery(
                title: seedProposal.proposedTitle,
                artist: seedProposal.proposedArtist,
                filePath: seedProposal.track.filePath
            )
            queryText = [cleaned.title, cleaned.artist].filter { !$0.isEmpty }.joined(separator: " ")
            performSearch()
        }
    }

    private func performSearch() {
        let q = queryText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        isSearching = true
        let engine = vm.store.batchTagEngine
        let prop = seedProposal
        Task {
            let hits = await engine.searchOnline(for: prop, customQuery: q, scope: .lyricsOnly)
            self.candidates = hits
            self.selectedCandID = hits.first?.id
            self.isSearching = false
        }
    }
}

// ============================================================================
// 4. Split-Album Diagnostic & One-Click Merge Sheet
// ============================================================================

public struct SplitAlbumMergeSheet: View {
    @ObservedObject var vm: TagEditorViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var editedAlbum: [String: String] = [:]
    @State private var editedAlbumArtist: [String: String] = [:]

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("专辑体检与拆分合并")
                        .font(.system(size: 15, weight: .semibold))
                    Text(vm.anomalies.isEmpty ? "当前列表未发现拆分专辑异常" : "检测到 \(vm.anomalies.count) 组疑似被拆分的专辑，统一「专辑」与「专辑艺术家」后即可归并")
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                }
                Spacer()
                if vm.anomalies.count > 1 {
                    Button("全部一键合并") {
                        vm.mergeAllAnomalies()
                    }
                    .buttonStyle(.borderedProminent)
                }
                Button("关闭") { dismiss() }
            }
            .padding(14)

            Divider()

            if vm.anomalies.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 36))
                        .foregroundColor(.green)
                    Text("所有曲目的专辑分组均保持一致")
                        .font(.system(size: 13, weight: .medium))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 12) {
                        ForEach(vm.anomalies) { group in
                            GroupBox {
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack {
                                        Label(group.reasonDetail, systemImage: "exclamationmark.triangle.fill")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundColor(.orange)
                                        Spacer()
                                        Button("合并此分组") {
                                            let alb = editedAlbum[group.id] ?? group.suggestedAlbum
                                            let aa = editedAlbumArtist[group.id] ?? group.suggestedAlbumArtist
                                            vm.mergeAnomalyGroup(group, album: alb, albumArtist: aa)
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .controlSize(.small)
                                    }

                                    // Current fragmented buckets
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("当前拆分为以下 \(group.buckets.count) 个分组：")
                                            .font(.system(size: 11))
                                            .foregroundColor(.secondary)
                                        ForEach(group.buckets) { bucket in
                                            HStack(spacing: 8) {
                                                Text("• 专辑：\(bucket.album.isEmpty ? "(空)" : bucket.album)")
                                                    .font(.system(size: 11.5))
                                                Text("专辑艺术家：\(bucket.albumArtist.isEmpty ? "(空)" : bucket.albumArtist)")
                                                    .font(.system(size: 11.5))
                                                    .foregroundColor(.secondary)
                                                Spacer()
                                                Text("\(bucket.trackCount) 首")
                                                    .font(.system(size: 11, design: .monospaced))
                                                    .foregroundColor(.secondary)
                                            }
                                            .padding(.leading, 4)
                                        }
                                    }

                                    Divider()

                                    // Target unified values
                                    HStack(spacing: 12) {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text("统一专辑名")
                                                .font(.system(size: 10.5))
                                                .foregroundColor(.secondary)
                                            TextField("专辑名", text: Binding(
                                                get: { editedAlbum[group.id] ?? group.suggestedAlbum },
                                                set: { editedAlbum[group.id] = $0 }
                                            ))
                                            .textFieldStyle(.roundedBorder)
                                            .font(.system(size: 12))
                                        }
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text("统一专辑艺术家")
                                                .font(.system(size: 10.5))
                                                .foregroundColor(.secondary)
                                            TextField("专辑艺术家", text: Binding(
                                                get: { editedAlbumArtist[group.id] ?? group.suggestedAlbumArtist },
                                                set: { editedAlbumArtist[group.id] = $0 }
                                            ))
                                            .textFieldStyle(.roundedBorder)
                                            .font(.system(size: 12))
                                        }
                                    }
                                }
                                .padding(6)
                            }
                        }
                    }
                    .padding(14)
                }
            }
        }
        .frame(width: 680, height: 500)
    }
}

// ============================================================================
// 5. Batch Toolbox Sheet (Filename -> Tags & Find/Replace)
// ============================================================================

public struct TagToolboxSheet: View {
    @ObservedObject var vm: TagEditorViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var tab: Int = 0
    @State private var template: String = "%artist% - %title%"
    @State private var onlySelected: Bool = true

    @State private var targetFieldChoice: String = "all"
    @State private var findText: String = ""
    @State private var replaceText: String = ""
    @State private var caseSensitive: Bool = false
    @State private var useRegex: Bool = false

    private let presetTemplates = [
        "%artist% - %title%",
        "%track%. %title%",
        "%track% - %artist% - %title%",
        "%track% %title%",
        "%artist% - %album% - %title%"
    ]

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("批量标签工具箱")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Button("关闭") { dismiss() }
            }
            .padding(14)

            Picker("", selection: $tab) {
                Text("文件名提取标签").tag(0)
                Text("批量查找与替换").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 14)
            .padding(.bottom, 10)

            Divider()

            if tab == 0 {
                filenameToTagsTab
            } else {
                findReplaceTab
            }
        }
        .frame(width: 580, height: 430)
    }

    private var filenameToTagsTab: some View {
        let previewRows = Array((onlySelected ? vm.selectedProposals : vm.proposals).prefix(4))

        return VStack(alignment: .leading, spacing: 12) {
            Text("支持占位符：%title% %artist% %album% %albumartist% %track% %disc% %year% %genre%（同样兼容 {artist} 写法）")
                .font(.system(size: 11))
                .foregroundColor(.secondary)

            TextField("提取模板", text: $template)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12.5, design: .monospaced))

            HStack(spacing: 6) {
                ForEach(presetTemplates, id: \.self) { pat in
                    Button(pat) { template = pat }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                }
            }

            GroupBox("前 \(previewRows.count) 首提取预览") {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(previewRows) { prop in
                        let fn = URL(fileURLWithPath: prop.track.filePath).lastPathComponent
                        let parsed = BatchTagEngine.extractTags(fromFilename: fn, template: template)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(fn)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                            if parsed.isEmpty {
                                Text("未匹配")
                                    .font(.system(size: 11))
                                    .foregroundColor(.orange)
                            } else {
                                Text(parsed.sorted(by: { $0.key < $1.key }).map { "\($0.key)=\($0.value)" }.joined(separator: "  ·  "))
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundColor(.accentColor)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Spacer()

            HStack {
                Toggle("仅作用于当前选中曲目 (\(vm.selectedIDs.count) 首)", isOn: $onlySelected)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))
                Spacer()
                Button("应用提取结果") {
                    vm.applyFilenameTemplate(template, onlySelected: onlySelected)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(template.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(14)
    }

    private var findReplaceTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("作用字段：")
                    .font(.system(size: 12))
                Picker("", selection: $targetFieldChoice) {
                    Text("全部文本字段").tag("all")
                    ForEach([TagFieldKey.title, .artist, .album, .albumArtist, .genre, .comment, .lyrics]) { f in
                        Text(f.displayName).tag(f.rawValue)
                    }
                }
                .frame(width: 160)
                Spacer()
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("查找内容")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                TextField("输入要查找的文本或正则…", text: $findText)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("替换为（留空即删除匹配项）")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                TextField("替换文本", text: $replaceText)
                    .textFieldStyle(.roundedBorder)
            }

            HStack(spacing: 16) {
                Toggle("区分大小写", isOn: $caseSensitive)
                Toggle("使用正则表达式", isOn: $useRegex)
            }
            .toggleStyle(.checkbox)
            .font(.system(size: 12))

            Spacer()

            HStack {
                Toggle("仅作用于当前选中曲目 (\(vm.selectedIDs.count) 首)", isOn: $onlySelected)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))
                Spacer()
                Button("执行替换") {
                    let field = targetFieldChoice == "all" ? nil : TagFieldKey(rawValue: targetFieldChoice)
                    vm.applyFindReplace(
                        field: field,
                        find: findText,
                        replace: replaceText,
                        caseSensitive: caseSensitive,
                        useRegex: useRegex,
                        onlySelected: onlySelected
                    )
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(findText.isEmpty)
            }
        }
        .padding(14)
    }
}
