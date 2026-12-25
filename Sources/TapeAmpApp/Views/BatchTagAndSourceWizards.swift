import SwiftUI
import AppKit
import UniformTypeIdentifiers
import TapeAmpAudio
import TapeAmpSources
import TapeAmpLibrary
import TapeAmpPlugins

// ============================================================================
// 1. MusicTag-Style Batch Tag Studio & One-Click Online Scraper Sheet
// ============================================================================

public struct BatchTagStudioSheet: View {
    @ObservedObject var store: TapeAmpStore
    public let initialTracks: [TrackRecord]
    @Environment(\.dismiss) private var dismiss

    @State private var proposals: [BatchTagProposal] = []
    @State private var sourcePrefs: [ScraperSourcePreference] = []
    @State private var missingFieldsOnly: Bool = true
    @State private var writeToAudioFiles: Bool = true
    @State private var exportSidecarCover: Bool = false
    @State private var exportSidecarLyrics: Bool = false
    @State private var compressCoverMaxPx: Int = 1000
    @State private var filenameTemplate: String = "{artist} - {title}"
    @State private var batchAlbum: String = ""
    @State private var batchArtist: String = ""
    @State private var batchYear: String = ""
    @State private var batchGenre: String = ""
    @State private var findText: String = ""
    @State private var replaceText: String = ""
    @State private var isScraping: Bool = false
    @State private var scrapingTrackID: String?
    @State private var scrapeProgressText: String = ""
    @State private var isCommitting: Bool = false
    @State private var statusMessage: String?

    public init(store: TapeAmpStore, tracks: [TrackRecord]) {
        self.store = store
        self.initialTracks = tracks
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("批量标签与在线刮削")
                        .font(.system(size: 16, weight: .bold))
                    Text("已加载 \(proposals.count) 首曲目 · 已勾选 \(proposals.filter(\.isChecked).count) 首")
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button(action: runOneClickMagicMatch) {
                    Label(isScraping ? scrapeProgressText : "一键在线刮削", systemImage: "sparkles")
                }
                .buttonStyle(.borderedProminent)
                .disabled(isScraping || proposals.filter(\.isChecked).isEmpty || sourcePrefs.filter(\.isEnabled).isEmpty)
            }
            .padding(16)

            Divider()

            HSplitView {
                // Left Toolbox: Batch Field Edit, Template Extract, Text/Encoding Tools
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        GroupBox("刮削音源与优先级") {
                            VStack(alignment: .leading, spacing: 5) {
                                ForEach(Array(sourcePrefs.enumerated()), id: \.element.id) { idx, pref in
                                    HStack(spacing: 6) {
                                        Toggle(isOn: Binding(
                                            get: { sourcePrefs[idx].isEnabled },
                                            set: { newVal in
                                                sourcePrefs[idx].isEnabled = newVal
                                                store.batchTagEngine.updateSourcePreferences(sourcePrefs)
                                            }
                                        )) {
                                            HStack(spacing: 5) {
                                                Text("\(idx + 1)")
                                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                                    .foregroundColor(.secondary)
                                                    .frame(width: 14, alignment: .trailing)
                                                Text(pref.name)
                                                    .font(.system(size: 12))
                                            }
                                        }
                                        .toggleStyle(.checkbox)
                                        Spacer()
                                        Button(action: { moveSource(at: idx, by: -1) }) {
                                            Image(systemName: "chevron.up").font(.system(size: 9.5, weight: .semibold))
                                        }
                                        .buttonStyle(.borderless)
                                        .disabled(idx == 0)
                                        Button(action: { moveSource(at: idx, by: 1) }) {
                                            Image(systemName: "chevron.down").font(.system(size: 9.5, weight: .semibold))
                                        }
                                        .buttonStyle(.borderless)
                                        .disabled(idx == sourcePrefs.count - 1)
                                    }
                                }
                            }
                            .padding(6)
                        }

                        GroupBox("刮削选项") {
                            VStack(alignment: .leading, spacing: 8) {
                                Toggle("仅补全缺失字段", isOn: $missingFieldsOnly)
                                    .onChange(of: missingFieldsOnly) { _, newValue in
                                        reapplySelectedCandidates(missingOnly: newValue)
                                    }
                                Toggle("同时写入音频文件", isOn: $writeToAudioFiles)
                                Toggle("导出目录封面 (cover.jpg)", isOn: $exportSidecarCover)
                                Toggle("导出外挂歌词 (.lrc)", isOn: $exportSidecarLyrics)
                                HStack {
                                    Text("封面最大边长:")
                                    Picker("", selection: $compressCoverMaxPx) {
                                        Text("不压缩").tag(0)
                                        Text("600 px").tag(600)
                                        Text("1000 px (推荐)").tag(1000)
                                    }
                                    .labelsHidden()
                                }
                            }
                            .font(.system(size: 12))
                            .padding(6)
                        }

                        GroupBox("文件名 → 标签模板提取") {
                            VStack(alignment: .leading, spacing: 6) {
                                TextField("{artist} - {title}", text: $filenameTemplate)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12, design: .monospaced))
                                HStack {
                                    Button("套用模板提取") { applyFilenameTemplate() }
                                    Button("{track}. {title}") { filenameTemplate = "{track}. {title}"; applyFilenameTemplate() }
                                        .font(.system(size: 11))
                                }
                            }
                            .padding(6)
                        }

                        GroupBox("批量修改共同字段") {
                            VStack(spacing: 6) {
                                TextField("统一专辑名（留空不改）", text: $batchAlbum).textFieldStyle(.roundedBorder)
                                TextField("统一艺术家（留空不改）", text: $batchArtist).textFieldStyle(.roundedBorder)
                                HStack {
                                    TextField("年份", text: $batchYear).textFieldStyle(.roundedBorder)
                                    TextField("流派", text: $batchGenre).textFieldStyle(.roundedBorder)
                                }
                                HStack {
                                    Button("应用到勾选曲目") { applyBatchCommonFields() }
                                    Button("自动编轨号 01..N") { applyAutoTrackNumbers() }
                                }
                            }
                            .font(.system(size: 12))
                            .padding(6)
                        }

                        GroupBox("批量文本清理 & 繁简转换") {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    TextField("查找", text: $findText).textFieldStyle(.roundedBorder)
                                    TextField("替换为", text: $replaceText).textFieldStyle(.roundedBorder)
                                }
                                HStack {
                                    Button("批量替换") { applyFindReplace() }
                                    Button("全部转简体") { applyChineseConvert(.simplified) }
                                    Button("全部转繁体") { applyChineseConvert(.traditional) }
                                }
                            }
                            .font(.system(size: 12))
                            .padding(6)
                        }
                    }
                    .padding(12)
                }
                .frame(minWidth: 270, maxWidth: 310)

                // Right Side: Diff Preview Table with Live Cover Art Preview
                VStack(spacing: 0) {
                    HStack {
                        Text("变更预览（仅勾选且有改动的曲目会被保存）")
                            .font(.system(size: 12, weight: .semibold))
                        Spacer()
                        let changedCount = proposals.filter { $0.isChecked && $0.hasChanges }.count
                        Text("\(changedCount) 首待写入")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundColor(.accentColor)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.secondary.opacity(0.08))

                    List {
                        ForEach($proposals) { $prop in
                            HStack(alignment: .center, spacing: 10) {
                                Toggle("", isOn: $prop.isChecked).labelsHidden()

                                // Cover preview: shows newly scraped cover immediately, or existing track cover
                                Group {
                                    if let coverURL = prop.proposedCoverURL {
                                        AsyncImage(url: coverURL) { phase in
                                            switch phase {
                                            case .success(let img):
                                                img.resizable().aspectRatio(contentMode: .fill)
                                            case .failure:
                                                Color.secondary.opacity(0.18)
                                                    .overlay(Image(systemName: "photo").font(.system(size: 12)).foregroundColor(.secondary))
                                            default:
                                                ProgressView().scaleEffect(0.55)
                                            }
                                        }
                                        .frame(width: 42, height: 42)
                                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Color.green.opacity(0.75), lineWidth: 1.5))
                                    } else {
                                        AsyncArtworkView(
                                            artworkKey: prop.track.artworkKey,
                                            localAudioPath: prop.track.originType == .local ? prop.track.filePath : nil,
                                            size: 42,
                                            cornerRadius: 6
                                        )
                                    }
                                }

                                VStack(alignment: .leading, spacing: 5) {
                                    HStack(spacing: 8) {
                                        TextField("标题", text: $prop.proposedTitle).textFieldStyle(.roundedBorder)
                                        TextField("歌手", text: $prop.proposedArtist).textFieldStyle(.roundedBorder).frame(width: 118)
                                        TextField("专辑", text: $prop.proposedAlbum).textFieldStyle(.roundedBorder).frame(width: 132)
                                        TextField("年份", value: $prop.proposedYear, format: .number).textFieldStyle(.roundedBorder).frame(width: 56)
                                        Button(action: { runSingleTrackMatch(trackId: prop.id, onlySourceId: nil) }) {
                                            if scrapingTrackID == prop.id {
                                                ProgressView().scaleEffect(0.55).frame(width: 16, height: 16)
                                            } else {
                                                Image(systemName: "arrow.clockwise")
                                                    .font(.system(size: 11))
                                            }
                                        }
                                        .buttonStyle(.borderless)
                                        .disabled(isScraping || scrapingTrackID != nil)
                                        .help("按当前标题与歌手重新刮削此曲")
                                    }
                                    HStack(spacing: 8) {
                                        if prop.hasChanges {
                                            Text("已修改")
                                                .font(.system(size: 9.5, weight: .bold))
                                                .padding(.horizontal, 5).padding(.vertical, 1)
                                                .background(Color.orange.opacity(0.22)).foregroundColor(.orange).cornerRadius(3)
                                        }
                                        if prop.proposedCoverURL != nil {
                                            Text("新封面")
                                                .font(.system(size: 9.5, weight: .bold))
                                                .padding(.horizontal, 5).padding(.vertical, 1)
                                                .background(Color.green.opacity(0.2)).foregroundColor(.green).cornerRadius(3)
                                        }
                                        if prop.proposedLyrics != prop.track.embeddedLyrics && !prop.proposedLyrics.isEmpty {
                                            Text("新歌词")
                                                .font(.system(size: 9.5, weight: .bold))
                                                .padding(.horizontal, 5).padding(.vertical, 1)
                                                .background(Color.blue.opacity(0.2)).foregroundColor(.blue).cornerRadius(3)
                                        }
                                        Text(prop.statusNote.isEmpty ? (prop.track.filePath as NSString).lastPathComponent : prop.statusNote)
                                            .font(.system(size: 10.5))
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                        Spacer()
                                        Menu("指定源") {
                                            ForEach(sourcePrefs) { src in
                                                Button("用 \(src.name) 重搜") {
                                                    runSingleTrackMatch(trackId: prop.id, onlySourceId: src.id)
                                                }
                                            }
                                        }
                                        .menuStyle(.borderlessButton)
                                        .font(.system(size: 10.5))
                                        .fixedSize()
                                        .disabled(isScraping || scrapingTrackID != nil)

                                        if prop.candidates.count > 1 {
                                            Menu("切换匹配 (\(prop.candidates.count))") {
                                                ForEach(prop.candidates) { cand in
                                                    Button("\(cand.sourceName): \(cand.artist) - \(cand.title) [\(cand.album)]\(cand.year > 0 ? " (\(cand.year))" : "")") {
                                                        let artMissing = !prop.track.hasArtwork || ArtworkCache.shared.hasKnownMissing(key: prop.track.artworkKey)
                                                        prop.applyCandidate(cand, missingFieldsOnly: missingFieldsOnly, artworkMissingOnDisk: artMissing)
                                                    }
                                                }
                                            }
                                            .menuStyle(.borderlessButton)
                                            .font(.system(size: 10.5))
                                            .fixedSize()
                                        }
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }

            Divider()

            // Footer Action Bar
            HStack {
                if let msg = statusMessage {
                    Text(msg).font(.system(size: 12)).foregroundColor(.accentColor)
                }
                Spacer()
                Button("取消") { dismiss() }
                Button(action: commitAll) {
                    Text(isCommitting ? "写入中..." : (writeToAudioFiles ? "保存并写入文件" : "仅保存至曲库"))
                }
                .buttonStyle(.borderedProminent)
                .disabled(isCommitting || proposals.filter({ $0.isChecked && $0.hasChanges }).isEmpty)
            }
            .padding(14)
        }
        .frame(width: 1000, height: 650)
        .onAppear {
            proposals = initialTracks.map { BatchTagProposal(track: $0) }
            sourcePrefs = store.batchTagEngine.currentSourcePreferences()
        }
    }

    private func moveSource(at index: Int, by offset: Int) {
        let target = index + offset
        guard sourcePrefs.indices.contains(index), sourcePrefs.indices.contains(target) else { return }
        sourcePrefs.swapAt(index, target)
        store.batchTagEngine.updateSourcePreferences(sourcePrefs)
    }

    private func reapplySelectedCandidates(missingOnly: Bool) {
        for i in proposals.indices {
            if let cand = proposals[i].selectedCandidate {
                let artMissing = !proposals[i].track.hasArtwork || ArtworkCache.shared.hasKnownMissing(key: proposals[i].track.artworkKey)
                proposals[i].applyCandidate(cand, missingFieldsOnly: missingOnly, artworkMissingOnDisk: artMissing)
            }
        }
        updateSummaryMessage()
    }

    private func updateSummaryMessage() {
        let checked = proposals.filter(\.isChecked)
        let matched = checked.filter { !$0.candidates.isEmpty }.count
        let changed = checked.filter(\.hasChanges).count
        if matched == 0 {
            statusMessage = "未匹配到在线结果，请检查网络或微调标题/歌手后重搜"
        } else if changed == 0 && missingFieldsOnly {
            statusMessage = "已匹配 \(matched)/\(checked.count) 首，原标签均完整；取消「仅补全缺失字段」即可覆盖"
        } else {
            statusMessage = "已匹配 \(matched)/\(checked.count) 首，共 \(changed) 首待写入"
        }
    }

    private func applyFilenameTemplate() {
        for i in proposals.indices where proposals[i].isChecked {
            let fn = (proposals[i].track.filePath as NSString).lastPathComponent
            let map = BatchTagEngine.extractTags(fromFilename: fn, template: filenameTemplate)
            if let t = map["title"], !t.isEmpty { proposals[i].proposedTitle = t }
            if let a = map["artist"], !a.isEmpty { proposals[i].proposedArtist = a }
            if let al = map["album"], !al.isEmpty { proposals[i].proposedAlbum = al }
            if let tr = map["track"], let n = Int(tr) { proposals[i].proposedTrackNumber = n }
            if let yr = map["year"], let y = Int(yr) { proposals[i].proposedYear = y }
            if !map.isEmpty { proposals[i].statusNote = "已从文件名提取 \(map.count) 个字段" }
        }
    }

    private func applyBatchCommonFields() {
        for i in proposals.indices where proposals[i].isChecked {
            if !batchAlbum.isEmpty { proposals[i].proposedAlbum = batchAlbum }
            if !batchArtist.isEmpty { proposals[i].proposedArtist = batchArtist }
            if let y = Int(batchYear), y > 0 { proposals[i].proposedYear = y }
            if !batchGenre.isEmpty { proposals[i].proposedGenre = batchGenre }
        }
    }

    private func applyAutoTrackNumbers() {
        var n = 1
        for i in proposals.indices where proposals[i].isChecked {
            proposals[i].proposedTrackNumber = n
            n += 1
        }
    }

    private func applyFindReplace() {
        guard !findText.isEmpty else { return }
        for i in proposals.indices where proposals[i].isChecked {
            proposals[i].proposedTitle = proposals[i].proposedTitle.replacingOccurrences(of: findText, with: replaceText)
            proposals[i].proposedArtist = proposals[i].proposedArtist.replacingOccurrences(of: findText, with: replaceText)
            proposals[i].proposedAlbum = proposals[i].proposedAlbum.replacingOccurrences(of: findText, with: replaceText)
        }
    }

    private func applyChineseConvert(_ mode: EncodingFixer.ChineseScriptMode) {
        for i in proposals.indices where proposals[i].isChecked {
            proposals[i].proposedTitle = EncodingFixer.convertChineseScript(proposals[i].proposedTitle, to: mode)
            proposals[i].proposedArtist = EncodingFixer.convertChineseScript(proposals[i].proposedArtist, to: mode)
            proposals[i].proposedAlbum = EncodingFixer.convertChineseScript(proposals[i].proposedAlbum, to: mode)
            if !proposals[i].proposedLyrics.isEmpty {
                proposals[i].proposedLyrics = EncodingFixer.convertChineseScript(proposals[i].proposedLyrics, to: mode)
            }
        }
    }

    private func runSingleTrackMatch(trackId: String, onlySourceId: String?) {
        guard let idx = proposals.firstIndex(where: { $0.id == trackId }) else { return }
        scrapingTrackID = trackId
        let current = proposals[idx]
        let missingOnly = missingFieldsOnly
        let filterSet: Set<String>? = onlySourceId.map { [$0] }
        Task {
            let updated = await store.batchTagEngine.autoMatchSingle(
                current,
                missingFieldsOnly: missingOnly,
                onlySourceIds: filterSet
            )
            if let targetIdx = proposals.firstIndex(where: { $0.id == trackId }) {
                proposals[targetIdx] = updated
            }
            scrapingTrackID = nil
            updateSummaryMessage()
        }
    }

    private func runOneClickMagicMatch() {
        isScraping = true
        let checkedTotal = proposals.filter(\.isChecked).count
        let enabledNames = sourcePrefs.filter(\.isEnabled).map(\.name).joined(separator: " → ")
        scrapeProgressText = "0/\(checkedTotal)"
        statusMessage = "正在按优先级刮削（\(enabledNames)）..."
        let snapshot = proposals
        let missingOnly = missingFieldsOnly
        Task {
            let updated = await store.batchTagEngine.batchAutoMatch(
                proposals: snapshot,
                missingFieldsOnly: missingOnly
            ) { done, total in
                Task { @MainActor in
                    self.scrapeProgressText = "刮削中 \(done)/\(total)"
                }
            }
            self.proposals = updated
            self.isScraping = false
            self.updateSummaryMessage()
        }
    }

    private func commitAll() {
        isCommitting = true
        statusMessage = writeToAudioFiles ? "正在下载封面并安全写入音频文件..." : "正在保存至本地曲库..."
        Task {
            let res = await store.batchTagEngine.commitProposals(
                proposals,
                writeToAudioFiles: writeToAudioFiles,
                compressCoverMaxPx: compressCoverMaxPx,
                exportSidecarCover: exportSidecarCover,
                exportSidecarLyrics: exportSidecarLyrics
            )
            self.isCommitting = false
            store.didCommitTagEdits(res.updatedTracks)
            if res.failed.isEmpty {
                store.showTemporaryBanner("已更新 \(res.succeeded) 首曲目标签")
                dismiss()
            } else {
                statusMessage = "成功 \(res.succeeded) 首，失败 \(res.failed.count) 首：\(res.failed.first?.error ?? "")"
            }
        }
    }
}

// ============================================================================
// 2. Add Remote Source Wizard (NAS / Cloud Drives / Object Storage S3/OSS/COS)
// ============================================================================

public struct AddRemoteSourceSheet: View {
    @ObservedObject var store: TapeAmpStore
    @Environment(\.dismiss) private var dismiss

    @State private var selectedKind: RemoteSourceKind = .smb
    @State private var name: String = ""
    @State private var endpointURL: String = ""
    @State private var host: String = ""
    @State private var port: String = "22"
    @State private var username: String = ""
    @State private var secret: String = ""
    @State private var rootPath: String = "/"
    @State private var bucket: String = ""
    @State private var region: String = "oss-cn-hangzhou"
    @State private var s3Preset: S3ProviderPreset = .aliyunOSS
    @State private var usePathStyle: Bool = false
    @State private var selectedCloudPluginId: String = "cloud-alipan"
    @State private var dlnaServers: [DLNADiscoveredServer] = []
    @State private var isScanningDLNA: Bool = false

    // Unified LAN Multi-Protocol Auto-Discovery state
    @State private var discoveredHosts: [DiscoveredLANHost] = []
    @State private var isScanningLAN: Bool = false
    @State private var hasCompletedInitialScan: Bool = false
    @State private var manualProbeHost: String = ""
    @State private var isProbingManualHost: Bool = false
    @State private var selectedServiceID: String?
    @State private var suppressKindDefaultsOnce: Bool = false
    @State private var discoveredSMBShares: [String] = []
    @State private var isEnumeratingSMBShares: Bool = false

    @State private var isTesting: Bool = false
    @State private var testStatus: String?
    @State private var testSucceeded: Bool = false
    @State private var includeInUnifiedLibrary: Bool = true

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("添加 NAS / 网盘 / 对象存储音源")
                    .font(.system(size: 16, weight: .bold))
                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            Divider()

            Form {
                // Section 1: Automatic Multi-Protocol LAN Discovery (Bonjour + SSDP + Kernel Mounts + Port Fingerprints)
                lanAutoDiscoverySection

                // Section 2: Protocol & Connection Details (crisp single-line labels)
                Section("连接配置") {
                    Picker("音源协议", selection: $selectedKind) {
                        ForEach(RemoteSourceKind.allCases, id: \.self) { k in
                            Label(k.rawValue, systemImage: k.systemIcon).tag(k)
                        }
                    }
                    .accessibilityIdentifier("remoteSourceKindPicker")
                    .onChange(of: selectedKind) { _, newKind in
                        if suppressKindDefaultsOnce {
                            suppressKindDefaultsOnce = false
                            return
                        }
                        selectedServiceID = nil
                        applyKindDefaults(newKind)
                    }

                    TextField("显示名称", text: $name, prompt: Text("例如：群晖无损音乐 / 阿里云盘 HiFi"))
                        .accessibilityIdentifier("remoteSourceNameField")

                    if selectedKind == .dlna {
                        HStack {
                            Button(action: scanLANForDLNA) {
                                Label(isScanningDLNA ? "正在扫描 DLNA..." : "单独扫描 DLNA / UPnP", systemImage: "dot.radiowaves.left.and.right")
                            }
                            .disabled(isScanningDLNA)
                            .accessibilityIdentifier("scanDLNAButton")
                            Spacer()
                        }
                        if !dlnaServers.isEmpty {
                            ForEach(dlnaServers) { srv in
                                HStack {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(srv.friendlyName).font(.system(size: 12.5, weight: .semibold))
                                        Text(srv.contentDirectoryControlURL.absoluteString).font(.system(size: 10)).foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    Button("选用") {
                                        name = srv.friendlyName
                                        endpointURL = srv.contentDirectoryControlURL.absoluteString
                                    }
                                    .accessibilityIdentifier("selectDLNAServerButton")
                                }
                            }
                        }
                        TextField("控制地址", text: $endpointURL, prompt: Text("例如：http://192.168.1.10:8200/ctl/ContentDir"))
                            .accessibilityIdentifier("remoteSourceEndpointField")
                    } else if selectedKind == .s3 {
                        Picker("对象存储预设", selection: $s3Preset) {
                            ForEach(S3ProviderPreset.allCases) { p in
                                Text(p.rawValue).tag(p)
                            }
                        }
                        .onChange(of: s3Preset) { _, p in
                            region = p.defaultRegion
                            endpointURL = p.endpointPlaceholder
                            usePathStyle = p.defaultUsePathStyle
                            if name.isEmpty { name = p.rawValue }
                        }
                        TextField("Endpoint", text: $endpointURL, prompt: Text(s3Preset.endpointPlaceholder))
                        TextField("Bucket 名称", text: $bucket, prompt: Text("例如：my-hifi-music"))
                        TextField("Region 地域", text: $region, prompt: Text(s3Preset.defaultRegion))
                        TextField("Access Key ID", text: $username)
                        SecureField("Secret Access Key", text: $secret)
                        TextField("根目录前缀", text: $rootPath, prompt: Text("可选，例如 /Lossless"))
                        Toggle("Path-Style 模式（MinIO / R2 推荐）", isOn: $usePathStyle)
                    } else if selectedKind == .cloudPlugin {
                        Picker("云盘插件", selection: $selectedCloudPluginId) {
                            Text("阿里云盘 (cloud-alipan)").tag("cloud-alipan")
                            Text("夸克网盘 (cloud-quark)").tag("cloud-quark")
                            Text("百度网盘 (cloud-baidu)").tag("cloud-baidu")
                            ForEach(store.pluginHost.plugins(supporting: .cloudSource).filter {
                                !["cloud-alipan", "cloud-quark", "cloud-baidu"].contains($0.id)
                            }) { p in
                                Text("\(p.manifest.name) (\(p.id))").tag(p.id)
                            }
                        }
                        SecureField("认证凭证", text: $secret, prompt: Text(cloudCredentialPlaceholder))
                        Text(cloudCredentialHint)
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    } else if selectedKind == .sftp {
                        TextField("主机地址", text: $host, prompt: Text("例如：192.168.1.10"))
                            .accessibilityIdentifier("sftpHostField")
                        TextField("端口", text: $port, prompt: Text("22"))
                            .accessibilityIdentifier("sftpPortField")
                        TextField("用户名", text: $username, prompt: Text("SSH 登录用户名"))
                            .accessibilityIdentifier("sftpUsernameField")
                        SecureField("密码", text: $secret, prompt: Text("留空则使用 ~/.ssh 默认私钥"))
                            .accessibilityIdentifier("sftpSecretField")
                        TextField("起始目录", text: $rootPath, prompt: Text("例如：/volume1/music"))
                            .accessibilityIdentifier("sftpRootPathField")
                    } else {
                        HStack(spacing: 8) {
                            TextField(endpointLabel, text: $endpointURL, prompt: Text(endpointPrompt))
                                .accessibilityIdentifier("remoteSourceEndpointField")
                            if selectedKind == .smb {
                                Button(isEnumeratingSMBShares ? "枚举中…" : "枚举共享") {
                                    enumerateSMBSharesForCurrentHost()
                                }
                                .controlSize(.small)
                                .disabled(isEnumeratingSMBShares || LANProtocolDiscovery.extractHostFromUserInput(endpointURL).isEmpty)
                                .help("使用当前用户名（配合系统钥匙串）或访客列出此主机的 SMB 共享目录")
                            }
                        }

                        if selectedKind == .smb && !discoveredSMBShares.isEmpty {
                            HStack(alignment: .top, spacing: 6) {
                                Text("可用共享")
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                                    .padding(.top, 3)
                                LANPillFlowLayout(spacing: 6) {
                                    ForEach(discoveredSMBShares, id: \.self) { share in
                                        smbShareChip(share)
                                    }
                                }
                            }
                        }

                        if selectedKind != .nfs {
                            TextField("用户名", text: $username, prompt: Text(usernamePrompt))
                                .accessibilityIdentifier("remoteSourceUsernameField")
                            SecureField("密码", text: $secret, prompt: Text(secretPrompt))
                                .accessibilityIdentifier("remoteSourceSecretField")
                        }
                        if selectedKind == .nfs || selectedKind == .webdav || selectedKind == .openlist {
                            TextField("起始目录", text: $rootPath, prompt: Text("可选，例如 /Music/Lossless"))
                                .accessibilityIdentifier("remoteRootPathField")
                        }
                    }

                    Toggle("并入统一曲库", isOn: $includeInUnifiedLibrary)
                        .font(.system(size: 12))
                }
            }
            .formStyle(.grouped)

            if let testStatus {
                HStack(spacing: 8) {
                    Image(systemName: testSucceeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundColor(testSucceeded ? .green : .orange)
                    Text(testStatus)
                        .font(.system(size: 12))
                        .lineLimit(2)
                        .accessibilityIdentifier("remoteSourceTestStatus")
                    Spacer()
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 7)
            }

            Divider()

            HStack {
                Button(action: runConnectionTest) {
                    Text(isTesting ? "连接测试中..." : "测试连接")
                }
                .disabled(isTesting)
                .accessibilityIdentifier("testRemoteSourceButton")
                Spacer()
                Button("取消") { dismiss() }
                Button("保存音源") { saveSource() }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("saveRemoteSourceButton")
            }
            .padding(14)
        }
        .frame(width: 640, height: 620)
        .task {
            if !hasCompletedInitialScan {
                await runLANDiscovery()
            }
        }
    }

    // MARK: - Unified LAN Auto-Discovery Section

    private var lanAutoDiscoverySection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.accentColor)
                    if isScanningLAN {
                        ProgressView().controlSize(.mini)
                        Text("正在自动探测局域网 NAS 与可用协议…")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.secondary)
                    } else if discoveredHosts.isEmpty {
                        Text(hasCompletedInitialScan ? "未自动发现局域网 NAS，可输入主机 IP 精准探测" : "准备扫描局域网…")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    } else {
                        let protoTotal = discoveredHosts.reduce(0) { $0 + $1.services.count }
                        Text("发现 \(discoveredHosts.count) 台设备 · \(protoTotal) 个可用协议（点选自动填入）")
                            .font(.system(size: 12, weight: .medium))
                    }
                    Spacer()

                    Button(action: {
                        Task { await runLANDiscovery() }
                    }) {
                        Label("重新扫描", systemImage: "arrow.clockwise")
                            .font(.system(size: 11))
                    }
                    .controlSize(.small)
                    .disabled(isScanningLAN)
                    .accessibilityIdentifier("scanLANAllButton")
                }

                // Quick manual IP / hostname probe bar (for NAS without Bonjour/SSDP broadcast)
                HStack(spacing: 6) {
                    TextField("指定主机 IP 探测（如 192.168.1.10）", text: $manualProbeHost)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5))
                        .onSubmit {
                            Task { await probeManualHost() }
                        }
                        .accessibilityIdentifier("manualLANProbeHostField")

                    Button(action: {
                        Task { await probeManualHost() }
                    }) {
                        Text(isProbingManualHost ? "探测中…" : "探测协议")
                            .font(.system(size: 11.5))
                    }
                    .controlSize(.small)
                    .disabled(isProbingManualHost || manualProbeHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("manualLANProbeButton")
                }

                // Discovered NAS device cards with clickable protocol capsules
                if !discoveredHosts.isEmpty {
                    VStack(spacing: 8) {
                        ForEach(discoveredHosts) { hostCard in
                            lanHostCardView(hostCard)
                        }
                    }
                }
            }
            .padding(.vertical, 2)
        } header: {
            Text("局域网自动探测")
        }
    }

    private func smbShareChip(_ share: String) -> some View {
        Button(action: {
            let h = LANProtocolDiscovery.extractHostFromUserInput(endpointURL)
            if !h.isEmpty {
                endpointURL = "smb://\(h)/\(share)"
                if name.isEmpty || name.hasSuffix("(SMB)") {
                    name = "\(h) · \(share)"
                }
            }
        }) {
            HStack(spacing: 4) {
                Image(systemName: "folder.fill")
                    .font(.system(size: 9.5))
                Text(share)
                    .font(.system(size: 11, weight: .medium))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(Color.accentColor.opacity(0.14))
            .foregroundColor(.accentColor)
            .cornerRadius(7)
        }
        .buttonStyle(.plain)
    }

    private func lanHostCardView(_ hostCard: DiscoveredLANHost) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "externaldrive.connected.to.line.below")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(.accentColor)
                Text(hostCard.hostName)
                    .font(.system(size: 12.5, weight: .semibold))
                Text(hostCard.ipAddress)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Color.secondary.opacity(0.12))
                    .cornerRadius(4)
                Spacer()
                Text("\(hostCard.services.count) 项可用")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            }

            LANPillFlowLayout(spacing: 6) {
                ForEach(hostCard.services) { svc in
                    lanServicePill(svc)
                }
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.035))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 0.8)
        )
        .cornerRadius(10)
    }

    private func lanServicePill(_ svc: DiscoveredLANService) -> some View {
        let isPicked = selectedServiceID == svc.id
        return Button(action: { applyDiscoveredService(svc) }) {
            HStack(spacing: 5) {
                Image(systemName: svc.kind.systemIcon)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(svc.badgeLabel)
                    .font(.system(size: 11, weight: isPicked ? .semibold : .medium))
                    .lineLimit(1)
                if isPicked {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                } else if !svc.needsAuth || svc.isAlreadyMounted {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 5.5, height: 5.5)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(isPicked ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.06))
            .foregroundColor(isPicked ? .accentColor : .primary)
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(isPicked ? Color.accentColor.opacity(0.75) : Color.primary.opacity(0.10), lineWidth: 1)
            )
            .cornerRadius(8)
        }
        .buttonStyle(.plain)
        .help("\(svc.detailSubtitle)（点击自动填入）")
    }

    private func runLANDiscovery() async {
        isScanningLAN = true
        let extra = manualProbeHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let results = await LANProtocolDiscovery.discoverLAN(extraHost: extra.isEmpty ? nil : extra, timeoutSeconds: 2.0)
        discoveredHosts = results
        hasCompletedInitialScan = true
        isScanningLAN = false
    }

    private func probeManualHost() async {
        let raw = manualProbeHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        isProbingManualHost = true
        if let found = await LANProtocolDiscovery.probeHost(raw) {
            discoveredHosts.removeAll { $0.id == found.id }
            discoveredHosts.insert(found, at: 0)
            testSucceeded = true
            testStatus = "已在 \(found.ipAddress) 探测到 \(found.services.count) 个可用协议"
        } else {
            testSucceeded = false
            testStatus = "未在 \(raw) 探测到常见 NAS / 音乐服务端口，可手动填写地址"
        }
        isProbingManualHost = false
    }

    private func applyDiscoveredService(_ svc: DiscoveredLANService) {
        selectedServiceID = svc.id
        discoveredSMBShares = []
        if selectedKind != svc.kind {
            suppressKindDefaultsOnce = true
            selectedKind = svc.kind
        }
        name = svc.displayName
        includeInUnifiedLibrary = RemoteSourceConfig.defaultIncludeInLibrary(for: svc.kind)
        if svc.kind == .sftp {
            host = svc.ipAddress
            port = String(svc.port)
            endpointURL = svc.endpointURL
            rootPath = svc.rootPath
        } else {
            host = ""
            port = ""
            endpointURL = svc.endpointURL
            rootPath = svc.rootPath
        }
        testSucceeded = true
        if !svc.needsAuth || svc.isAlreadyMounted {
            testStatus = "已自动填入「\(svc.detailSubtitle)」，可直接测试连接或保存"
        } else if svc.kind == .smb && svc.endpointURL.hasSuffix("/") {
            testStatus = "已填入主机 \(svc.ipAddress)，请补全共享名（如 /音乐）或填写用户名后点「枚举共享」"
            enumerateSMBSharesForCurrentHost()
        } else {
            testStatus = "已自动填入「\(svc.detailSubtitle)」，补充账号密码后测试连接"
        }
    }

    private func enumerateSMBSharesForCurrentHost() {
        let h = LANProtocolDiscovery.extractHostFromUserInput(endpointURL)
        guard !h.isEmpty else { return }
        isEnumeratingSMBShares = true
        let userArg = username.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            let shares = await LANProtocolDiscovery.enumerateSMBShares(host: h, username: userArg.isEmpty ? nil : userArg)
            discoveredSMBShares = shares
            isEnumeratingSMBShares = false
            if shares.isEmpty && !userArg.isEmpty {
                testSucceeded = false
                testStatus = "未能自动列出共享目录（可能需要先输入密码或在路径末尾手动补充共享名，如 smb://\(h)/Music）"
            } else if !shares.isEmpty {
                testSucceeded = true
                testStatus = "已枚举到 \(shares.count) 个 SMB 共享目录，点击下方目录名即可自动填入"
            }
        }
    }

    private var endpointLabel: String {
        switch selectedKind {
        case .smb: return "共享地址"
        case .nfs: return "导出地址"
        case .webdav: return "服务地址"
        case .subsonic: return "服务地址"
        case .jellyfin: return "服务地址"
        case .openlist: return "服务地址"
        default: return "服务地址"
        }
    }

    private var endpointPrompt: String {
        switch selectedKind {
        case .smb: return "例如：smb://192.168.1.10/Music 或 /Volumes/Music"
        case .nfs: return "例如：nfs://192.168.1.10/volume1/music"
        case .webdav: return "例如：https://nas.local:5006/music"
        case .subsonic: return "例如：http://192.168.1.10:4533"
        case .jellyfin: return "例如：http://192.168.1.10:8096"
        case .openlist: return "例如：http://127.0.0.1:5244"
        default: return "输入服务端地址"
        }
    }

    private var usernamePrompt: String {
        switch selectedKind {
        case .smb: return "可选，留空自动使用系统钥匙串"
        case .subsonic, .jellyfin, .openlist, .webdav: return "登录账号"
        default: return "用户名"
        }
    }

    private var secretPrompt: String {
        switch selectedKind {
        case .smb: return "可选，留空自动使用 macOS 钥匙串"
        case .jellyfin: return "密码或 API Key"
        default: return "登录密码 / Token"
        }
    }

    private var cloudCredentialPlaceholder: String {
        switch selectedCloudPluginId {
        case "cloud-alipan": return "粘贴阿里云盘 Refresh Token 或 Access Token"
        case "cloud-quark": return "粘贴夸克网盘网页版 Cookie"
        case "cloud-baidu": return "粘贴百度网盘 Access Token 或包含 BDUSS 的 Cookie"
        default: return "认证 Token / Cookie"
        }
    }

    private var cloudCredentialHint: String {
        switch selectedCloudPluginId {
        case "cloud-alipan": return "填写阿里云盘 Refresh Token 或 Access Token。"
        case "cloud-quark": return "从 pan.quark.cn 开发者工具复制 Cookie。"
        case "cloud-baidu": return "填写百度网盘 Access Token 或包含 BDUSS 的 Cookie。"
        default: return "填写对应网盘插件的认证凭证。"
        }
    }

    private func applyKindDefaults(_ kind: RemoteSourceKind) {
        testStatus = nil
        discoveredSMBShares = []
        host = ""
        port = kind == .sftp ? "22" : ""
        endpointURL = ""
        rootPath = "/"
        includeInUnifiedLibrary = RemoteSourceConfig.defaultIncludeInLibrary(for: kind)
        switch kind {
        case .s3:
            endpointURL = s3Preset.endpointPlaceholder
            region = s3Preset.defaultRegion
            if name.isEmpty { name = s3Preset.rawValue }
        default:
            break
        }
    }

    private func buildConfig(id: String = UUID().uuidString) -> RemoteSourceConfig {
        let trimmedEndpoint = endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedHost: String
        let resolvedPort: Int

        switch selectedKind {
        case .sftp:
            resolvedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
            resolvedPort = Int(port.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 22
        case .smb, .nfs:
            if let parsed = try? NetFSMountSource.parseEndpoint(trimmedEndpoint, kind: selectedKind), !parsed.isLocalPath {
                resolvedHost = parsed.host
                resolvedPort = parsed.port ?? 0
            } else {
                resolvedHost = ""
                resolvedPort = 0
            }
        default:
            if let url = URL(string: trimmedEndpoint), let h = url.host {
                resolvedHost = h
                resolvedPort = url.port ?? 0
            } else {
                resolvedHost = ""
                resolvedPort = 0
            }
        }

        return RemoteSourceConfig(
            id: id,
            name: name.isEmpty ? selectedKind.rawValue : name,
            kind: selectedKind,
            endpointURL: trimmedEndpoint,
            host: resolvedHost,
            port: resolvedPort,
            username: username.trimmingCharacters(in: .whitespacesAndNewlines),
            rootPath: rootPath.isEmpty ? "/" : rootPath,
            bucket: bucket.trimmingCharacters(in: .whitespacesAndNewlines),
            region: region.trimmingCharacters(in: .whitespacesAndNewlines),
            s3Preset: selectedKind == .s3 ? s3Preset : nil,
            usePathStyle: usePathStyle,
            pluginId: selectedKind == .cloudPlugin ? selectedCloudPluginId : nil,
            includeInUnifiedLibrary: includeInUnifiedLibrary
        )
    }

    private func scanLANForDLNA() {
        isScanningDLNA = true
        Task {
            dlnaServers = await DLNABrowserSource.discoverMediaServers(timeoutSeconds: 2.5)
            isScanningDLNA = false
            if dlnaServers.isEmpty {
                testSucceeded = false
                testStatus = "局域网内暂未发现广播中的 DLNA MediaServer，也可手动填写 Control URL"
            }
        }
    }

    private func runConnectionTest() {
        isTesting = true
        testStatus = nil
        let tmpId = "test-\(UUID().uuidString)"
        let cfg = buildConfig(id: tmpId)
        let manager = store.remoteManager
        let secretValue = secret
        Task {
            do {
                let msg = try await manager.testConnection(for: cfg, secret: secretValue)
                testSucceeded = true
                testStatus = msg
            } catch {
                testSucceeded = false
                testStatus = error.localizedDescription
            }
            isTesting = false
        }
    }

    private func saveSource() {
        let cfg = buildConfig()
        store.remoteManager.upsert(cfg, secret: secret)
        store.refreshRemoteSources()
        store.destination = .remoteSource(cfg.id)
        store.refreshLibraryState()
        Task { await store.probeAllRemoteSources() }
        store.showTemporaryBanner("已添加音源「\(cfg.name)」")
        dismiss()
    }
}

// ============================================================================
// 3. Restrained 3-Tab EQ Studio & Audio Settings Sheet
//    Tabs: 声音风格 (22 Presets + 10-Band) | 耳机适配 (Offline AutoEQ) | 导入与社区
// ============================================================================

/// True variable-width horizontal wrapping flow layout for discovered protocol & share capsules.
private struct LANPillFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? 520
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowH: CGFloat = 0
        var totalW: CGFloat = 0
        for sub in subviews {
            let sz = sub.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > maxW {
                x = 0
                y += rowH + spacing
                rowH = 0
            }
            x += sz.width + spacing
            totalW = max(totalW, x - spacing)
            rowH = max(rowH, sz.height)
        }
        return CGSize(width: max(totalW, min(maxW, totalW)), height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowH: CGFloat = 0
        for sub in subviews {
            let sz = sub.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX {
                x = bounds.minX
                y += rowH + spacing
                rowH = 0
            }
            sub.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
    }
}

private enum EQStudioTab: String, CaseIterable {
    case style = "声音风格"
    case headphone = "耳机适配"
    case community = "导入与社区"
}

public struct AudioSettingsAndSignalPathSheet: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject private var eqRepo: EQPresetRepository
    @Environment(\.dismiss) private var dismiss

    @State private var activeTab: EQStudioTab = .style
    @State private var selectedStyleCategory: PEQPresetCategory = .reference
    @State private var showSavePresetPopover: Bool = false
    @State private var showQRSharePopover: Bool = false
    @State private var newPresetName: String = ""

    // Headphone AutoEQ tab state
    @State private var headphoneSearch: String = ""
    @State private var selectedBrandFilter: String? = nil
    @State private var showHeadphoneBandDetails: Bool = false

    // Import & Community tab state
    @State private var importRawText: String = ""
    @State private var importPreview: ParsedEQImport? = nil
    @State private var importDetectedViaQR: Bool = false
    @State private var importCustomName: String = ""
    @State private var importError: String? = nil
    @State private var isImportDropTargeted: Bool = false
    @State private var newSourceName: String = ""
    @State private var newSourceURL: String = ""
    @State private var refreshingSourceID: String? = nil

    @State private var showAdvancedAudiophile: Bool = false

    public init(store: TapeAmpStore) {
        self.store = store
        self._eqRepo = ObservedObject(wrappedValue: store.eqRepository)
    }

    private var activeDevice: AudioOutputDevice? {
        store.activeOutputDevice()
    }

    private var isFlatBands: Bool {
        store.dspConfig.peqPreset.bands.allSatisfy { abs($0.gainDB) < 0.05 }
    }

    private var channelBalanceLabel: String {
        let b = store.channelBalance
        if abs(b) < 0.01 { return "居中 · 直出" }
        let pct = Int((abs(b) * 100).rounded())
        return b < 0 ? "偏左 \(pct)%" : "偏右 \(pct)%"
    }

    public var body: some View {
        let anyEQOn = store.isEQEnabled

        VStack(spacing: 0) {
            // Top Clean Header
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(anyEQOn ? Color.accentColor : .secondary)
                    Text("均衡器 (EQ) 与声音设置")
                        .font(.system(size: 16, weight: .bold))
                }
                Spacer()
                if let track = store.currentTrack {
                    Text(track.specBadge)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.secondary.opacity(0.12))
                        .cornerRadius(6)
                }
                Button("完成") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
            .padding(16)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // 1. Unified 3-Tab EQ Studio Card
                    VStack(alignment: .leading, spacing: 12) {
                        // Top Live Dual-Layer Curve + Active Status Bar
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Picker("", selection: $activeTab) {
                                    ForEach(EQStudioTab.allCases, id: \.self) { tab in
                                        Text(tab.rawValue).tag(tab)
                                    }
                                }
                                .pickerStyle(.segmented)
                                .labelsHidden()
                                .frame(width: 264)

                                Spacer()

                                Button(action: { showQRSharePopover.toggle() }) {
                                    Label("分享二维码", systemImage: "qrcode")
                                        .font(.system(size: 11, weight: .medium))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(!anyEQOn)
                                .help("浮出 EQ 二维码卡片（右键可复制图片或导出 PNG）")
                                .popover(isPresented: $showQRSharePopover, arrowEdge: .bottom) {
                                    EQQRCodeSharePopover(store: store) {
                                        showQRSharePopover = false
                                    }
                                }

                                Button(action: { store.exportCurrentEQAsAutoEQFile() }) {
                                    Label("导出 .txt", systemImage: "square.and.arrow.up")
                                        .font(.system(size: 11, weight: .medium))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(!anyEQOn)
                                .help("导出为通用 AutoEQ / Equalizer APO (.txt) 文件")
                            }

                            // Dual-Layer Real-Time Frequency Response Graph
                            PEQResponseCurveCanvas(
                                stylePreset: store.dspConfig.peqPreset,
                                styleEnabled: store.isStyleEQEnabled,
                                headphoneProfile: store.dspConfig.headphoneProfile,
                                headphoneEnabled: store.isHeadphoneEQActive,
                                headphoneStrength: store.dspConfig.headphoneStrength
                            )
                            .frame(height: 88)
                            .background(Color.black.opacity(0.24))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(Color.secondary.opacity(0.18), lineWidth: 1)
                            )
                            .cornerRadius(8)

                            // Compact Active Layer Badges
                            HStack(spacing: 8) {
                                if store.isHeadphoneEQActive, let hp = store.dspConfig.headphoneProfile {
                                    HStack(spacing: 4) {
                                        Circle().fill(Color.orange).frame(width: 6, height: 6)
                                        Text("耳机校准：\(hp.displayName) (\(Int((store.dspConfig.headphoneStrength * 100).rounded()))%)")
                                            .font(.system(size: 10.5, weight: .medium))
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.orange.opacity(0.14))
                                    .cornerRadius(6)
                                }
                                if store.isStyleEQEnabled {
                                    HStack(spacing: 4) {
                                        Circle().fill(Color.cyan).frame(width: 6, height: 6)
                                        Text("声音风格：\(store.matchedEQPreset?.name ?? store.dspConfig.peqPreset.name)")
                                            .font(.system(size: 10.5, weight: .medium))
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.cyan.opacity(0.14))
                                    .cornerRadius(6)
                                }
                                if !anyEQOn {
                                    Text("当前均衡器已关闭（原样直出）")
                                        .font(.system(size: 10.5))
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                            }
                        }

                        Divider().opacity(0.45)

                        // Active Tab Body
                        switch activeTab {
                        case .style:
                            styleEQTabBody
                        case .headphone:
                            headphoneAutoEQTabBody
                        case .community:
                            importAndCommunityTabBody
                        }
                    }
                    .padding(14)
                    .background(Color.secondary.opacity(0.07))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.18), lineWidth: 1))
                    .cornerRadius(12)

                    // 2. Clean Output Device, Auto-Switch & Stereo Channel Balance
                    GroupBox("输出设备与声道平衡") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Picker("播放设备", selection: Binding(
                                    get: { store.selectedDeviceUID ?? "" },
                                    set: { store.selectOutputDevice($0.isEmpty ? nil : $0) }
                                )) {
                                    let sysDefaultName = store.outputDevices.first(where: { $0.isDefault })?.name
                                    Text(sysDefaultName.map { "跟随系统（当前：\($0)）" } ?? "跟随系统默认输出")
                                        .tag("")
                                    Divider()
                                    if let pinnedUID = store.selectedDeviceUID,
                                       !store.outputDevices.contains(where: { $0.uid == pinnedUID }) {
                                        Text("已断开设备（自动回退系统默认）").tag(pinnedUID)
                                    }
                                    ForEach(store.outputDevices) { dev in
                                        Text("\(dev.name)（\(dev.transport.rawValue)）").tag(dev.uid)
                                    }
                                }
                                Button("刷新") { store.refreshDevices() }
                                    .controlSize(.small)
                            }

                            HStack(spacing: 10) {
                                Toggle("切换设备时自动恢复对应均衡配置", isOn: $store.autoSwitchEQByDevice)
                                    .font(.system(size: 11.5))

                                Spacer()

                                if store.isCurrentDeviceEQBound {
                                    Button("取消当前设备记忆") {
                                        store.unbindCurrentDeviceEQ()
                                    }
                                    .controlSize(.small)
                                    .buttonStyle(.bordered)
                                } else {
                                    Button("为当前设备记住此配置") {
                                        store.bindCurrentEQToActiveDevice()
                                    }
                                    .controlSize(.small)
                                    .buttonStyle(.bordered)
                                    .disabled(activeDevice == nil)
                                }
                            }

                            Divider().opacity(0.45)

                            HStack(spacing: 10) {
                                Text("声道平衡")
                                    .font(.system(size: 12, weight: .medium))
                                    .frame(width: 56, alignment: .leading)

                                Text("左")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundColor(.secondary)

                                Slider(
                                    value: Binding(
                                        get: { Double(store.channelBalance) },
                                        set: { raw in
                                            let snapped = abs(raw) < 0.04 ? 0.0 : raw
                                            store.setChannelBalance(Float(snapped))
                                        }
                                    ),
                                    in: -1.0...1.0
                                )
                                .onTapGesture(count: 2) {
                                    store.setChannelBalance(0.0)
                                }
                                .help("调整左右声道平衡（双击归中恢复直出）")

                                Text("右")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundColor(.secondary)

                                Text(channelBalanceLabel)
                                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                    .foregroundColor(abs(store.channelBalance) < 0.01 ? .secondary : Color.accentColor)
                                    .frame(width: 72, alignment: .trailing)

                                Button("居中") {
                                    store.setChannelBalance(0.0)
                                }
                                .controlSize(.small)
                                .disabled(abs(store.channelBalance) < 0.01)
                            }
                        }
                        .padding(6)
                    }

                    // 3. Collapsed-by-Default Advanced Audio & Hardware Settings (Restrained, Zero Hype Copy)
                    DisclosureGroup("高级音频设置", isExpanded: $showAdvancedAudiophile) {
                        VStack(alignment: .leading, spacing: 12) {
                            if let dev = activeDevice {
                                let profBinding = Binding<DeviceAudioProfile>(
                                    get: { store.audioEngine.deviceManager.profile(for: dev) },
                                    set: { store.audioEngine.deviceManager.saveProfile($0) }
                                )
                                Text("支持采样率：\(dev.supportedSampleRates.map { "\(Int($0/1000))kHz" }.joined(separator: " / ")) · Integer：\(dev.supportsIntegerMode ? "支持" : "不支持")")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(.secondary)

                                Toggle("独占输出模式 (Hog Mode)", isOn: profBinding.exclusiveHogMode)
                                    .disabled(dev.transport.isWireless)
                                Toggle("整数直通模式 (Integer Mode)", isOn: profBinding.integerMode)
                                    .disabled(!dev.supportsIntegerMode || dev.transport.isWireless)
                                Toggle("自动采样率跟随 (Auto Sample Rate)", isOn: profBinding.autoSampleRate)
                                    .disabled(dev.transport.isWireless)
                                Toggle("原生 DoP (DSD over PCM)", isOn: profBinding.enableDoP)
                                    .disabled(dev.transport.isWireless)
                                Toggle("固定满幅输出（由外置 DAC 控制音量）", isOn: profBinding.fixedVolumeBypass)
                            }

                            Divider()

                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 16) {
                                    Picker("内部处理精度", selection: Binding(
                                        get: { store.dspConfig.processingPrecision },
                                        set: { store.dspConfig.processingPrecision = $0; store.applyDSPConfig() }
                                    )) {
                                        ForEach(DSPProcessingPrecision.allCases, id: \.self) { p in
                                            Text(p.rawValue).tag(p)
                                        }
                                    }
                                    Picker("量化抖动 (Dither)", selection: Binding(
                                        get: { store.dspConfig.ditherMode },
                                        set: { store.dspConfig.ditherMode = $0; store.applyDSPConfig() }
                                    )) {
                                        ForEach(DitherMode.allCases, id: \.self) { d in
                                            Text(d.rawValue).tag(d)
                                        }
                                    }
                                }

                                HStack(spacing: 16) {
                                    Picker("重采样质量", selection: Binding(
                                        get: { store.dspConfig.resamplerQuality },
                                        set: { store.dspConfig.resamplerQuality = $0; store.applyDSPConfig() }
                                    )) {
                                        ForEach(SoxrQualityTier.allCases, id: \.self) { q in
                                            Text(q.rawValue).tag(q)
                                        }
                                    }
                                    Picker("重采样相位", selection: Binding(
                                        get: { store.dspConfig.soxrMinimumPhase },
                                        set: { store.dspConfig.soxrMinimumPhase = $0; store.applyDSPConfig() }
                                    )) {
                                        Text("线性相位").tag(false)
                                        Text("最小相位").tag(true)
                                    }
                                }

                                HStack(spacing: 16) {
                                    Picker("响度平衡 (ReplayGain)", selection: Binding(
                                        get: { store.dspConfig.replayGainMode },
                                        set: { store.dspConfig.replayGainMode = $0; store.syncPureDirectBypassState() }
                                    )) {
                                        ForEach(ReplayGainMode.allCases, id: \.self) { m in Text(m.rawValue).tag(m) }
                                    }
                                    Picker("重采样触发", selection: Binding(
                                        get: { store.dspConfig.upsampleMode },
                                        set: { store.dspConfig.upsampleMode = $0; store.syncPureDirectBypassState() }
                                    )) {
                                        ForEach(SoxrUpsampleMode.allCases, id: \.self) { m in Text(m.rawValue).tag(m) }
                                    }
                                }
                            }

                            Divider()

                            Toggle("整轨内存预加载", isOn: $store.fullMemoryPreload)
                                .onChange(of: store.fullMemoryPreload) { _, _ in store.applyMemoryPreloadSetting() }

                            HStack {
                                Text("远端磁盘缓存上限：\(store.streamCacheLimitGB == 0 ? "已关闭" : String(format: "%.1f GB", store.streamCacheLimitGB))")
                                Slider(value: $store.streamCacheLimitGB, in: 0...10, step: 0.5)
                                    .onChange(of: store.streamCacheLimitGB) { _, _ in store.applyStreamCacheLimit() }
                            }
                            HStack {
                                let used = ByteCountFormatter.string(fromByteCount: store.streamCache.currentDiskUsageBytes(), countStyle: .file)
                                Text("已用磁盘缓存：\(used)").foregroundColor(.secondary)
                                Spacer()
                                Button("清理缓存") {
                                    store.streamCache.clearDiskCache()
                                    store.artworkCache.purgeMemory()
                                    store.showTemporaryBanner("已清理缓存")
                                }
                                .controlSize(.small)
                            }

                            if !store.signalPath.steps.isEmpty {
                                Divider()
                                Text("实时信号链路：")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(.secondary)
                                ForEach(store.signalPath.steps) { step in
                                    HStack(spacing: 8) {
                                        Circle().fill(purityColor(step.purity)).frame(width: 6, height: 6)
                                        Text("\(step.title)：\(step.detail)")
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundColor(.secondary)
                                    }
                                }
                            }
                        }
                        .font(.system(size: 11.5))
                        .padding(.top, 10)
                    }
                    .padding(12)
                    .background(Color.secondary.opacity(0.06))
                    .cornerRadius(10)
                }
                .padding(18)
            }
        }
        .frame(width: 690, height: 610)
    }

    // MARK: - Tab 1: Style Presets (22 Built-In + Custom) & 10-Band Manual Sliders

    private var styleEQTabBody: some View {
        let styleOn = store.isStyleEQEnabled
        let categories: [PEQPresetCategory] = [.reference, .genre, .tuning, .custom]
        let presetsForTab: [PEQPreset] = {
            if selectedStyleCategory == .custom {
                return eqRepo.customPresets + eqRepo.allCommunityStylePresets
            }
            return PEQPreset.builtInPresets(in: selectedStyleCategory)
        }()

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                Toggle(isOn: Binding(
                    get: { store.isStyleEQEnabled },
                    set: { store.setEQEnabled($0) }
                )) {
                    Text("开启声音风格 / 手动均衡")
                        .font(.system(size: 13, weight: .bold))
                }
                .toggleStyle(.switch)

                Spacer()

                Button("保存预设") {
                    newPresetName = store.matchedEQPreset == nil ? "" : "\(store.matchedEQPreset!.shortName) 微调"
                    showSavePresetPopover = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isFlatBands)
                .popover(isPresented: $showSavePresetPopover, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("保存当前均衡为自建预设")
                            .font(.system(size: 12, weight: .semibold))
                        TextField("输入预设名称", text: $newPresetName)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 200)
                        HStack {
                            Spacer()
                            Button("取消") { showSavePresetPopover = false }
                                .controlSize(.small)
                            Button("保存") {
                                store.saveCurrentStyleAsCustomPreset(name: newPresetName)
                                selectedStyleCategory = .custom
                                showSavePresetPopover = false
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(newPresetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                    .padding(12)
                }

                Button("重置平直") {
                    store.resetEQToFlat()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isFlatBands)
            }

            // Category Filter Pills
            HStack(spacing: 6) {
                ForEach(categories, id: \.self) { cat in
                    let isSel = selectedStyleCategory == cat
                    let count = cat == .custom
                        ? (eqRepo.customPresets.count + eqRepo.allCommunityStylePresets.count)
                        : PEQPreset.builtInPresets(in: cat).count
                    Button(action: { selectedStyleCategory = cat }) {
                        Text("\(cat.rawValue) (\(count))")
                            .font(.system(size: 11, weight: isSel ? .semibold : .regular))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4.5)
                            .background(isSel ? Color.accentColor : Color.secondary.opacity(0.12))
                            .foregroundColor(isSel ? .white : .primary)
                            .cornerRadius(14)
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }

            // Categorized Beginner-Friendly Preset Cards (Name + Plain Listening Subtitle)
            if presetsForTab.isEmpty {
                Text("暂无自建预设。拖动下方滑块微调后点「保存预设」，或在「导入与社区」导入他人配置。")
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                    .padding(.vertical, 12)
            } else {
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3),
                    spacing: 8
                ) {
                    ForEach(presetsForTab) { p in
                        let active = styleOn && store.matchedEQPreset?.id == p.id
                        HStack(spacing: 4) {
                            Button(action: { store.selectEQPreset(p) }) {
                                VStack(alignment: .leading, spacing: 2.5) {
                                    Text(p.name)
                                        .font(.system(size: 11.5, weight: active ? .bold : .semibold))
                                        .foregroundColor(active ? .white : .primary)
                                        .lineLimit(1)
                                    if !p.subtitle.isEmpty {
                                        Text(p.subtitle)
                                            .font(.system(size: 9.8))
                                            .foregroundColor(active ? .white.opacity(0.84) : .secondary)
                                            .lineLimit(1)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 7)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if selectedStyleCategory == .custom && eqRepo.customPresets.contains(where: { $0.id == p.id }) {
                                Button(action: { eqRepo.deleteCustomPreset(id: p.id) }) {
                                    Image(systemName: "trash")
                                        .font(.system(size: 10))
                                        .foregroundColor(active ? .white.opacity(0.85) : .secondary)
                                        .padding(.trailing, 8)
                                }
                                .buttonStyle(.plain)
                                .help("删除此自建预设")
                            }
                        }
                        .background(active ? Color.accentColor : Color.secondary.opacity(0.11))
                        .cornerRadius(8)
                    }
                }
            }

            // Manual 10-Band Vertical Sliders (with safe fallback for arbitrary-band imported PEQ presets)
            if store.dspConfig.peqPreset.bands.count == 10 {
                HStack(spacing: 6) {
                    ForEach(store.dspConfig.peqPreset.bands.indices, id: \.self) { idx in
                        let band = store.dspConfig.peqPreset.bands[idx]
                        VStack(spacing: 3) {
                            Text(String(format: "%+.0f", styleOn ? band.gainDB : 0))
                                .font(.system(size: 9.5, weight: styleOn && abs(band.gainDB) > 0.1 ? .semibold : .regular, design: .monospaced))
                                .foregroundColor(styleOn && abs(band.gainDB) > 0.1 ? Color.accentColor : .secondary)
                            Slider(
                                value: Binding(
                                    get: { store.dspConfig.peqPreset.bands[idx].gainDB },
                                    set: { val in
                                        store.updateEQBandGain(index: idx, gainDB: val)
                                    }
                                ),
                                in: -12...12
                            )
                            .rotationEffect(.degrees(-90))
                            .frame(width: 44, height: 74)
                            Text(band.frequency >= 1000 ? "\(Int(band.frequency / 1000))k" : "\(Int(band.frequency))")
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .opacity(styleOn ? 1.0 : 0.55)
            } else {
                HStack {
                    Text("当前正在使用 \(store.dspConfig.peqPreset.bands.count) 段任意频点参数均衡（\(store.dspConfig.peqPreset.name)）")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    Spacer()
                    Button("切回标准 10 段滑块") {
                        store.resetEQToFlat()
                    }
                    .controlSize(.small)
                }
                .padding(8)
                .background(Color.secondary.opacity(0.08))
                .cornerRadius(8)
            }
        }
    }

    // MARK: - Tab 2: Headphone AutoEQ Calibration (6,006 Offline Models + Strength Slider)

    private var headphoneAutoEQTabBody: some View {
        let filteredHeadphones = eqRepo.searchHeadphones(query: headphoneSearch, brandFilter: selectedBrandFilter, limit: 120)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Toggle(isOn: Binding(
                    get: { store.dspConfig.headphoneEQEnabled },
                    set: { store.setHeadphoneEQEnabled($0) }
                )) {
                    Text("启用耳机型号校准")
                        .font(.system(size: 13, weight: .bold))
                }
                .toggleStyle(.switch)
                .disabled(store.dspConfig.headphoneProfile == nil)

                Spacer()

                if let hp = store.dspConfig.headphoneProfile {
                    HStack(spacing: 6) {
                        Text(hp.displayName)
                            .font(.system(size: 11.5, weight: .semibold))
                            .lineLimit(1)
                        Button(action: { store.clearHeadphoneProfile() }) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("清除当前耳机校准")
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.14))
                    .cornerRadius(7)
                }
            }

            // Compensation Strength Slider (0% - 100%)
            if let hp = store.dspConfig.headphoneProfile {
                HStack(spacing: 10) {
                    Text("补偿强度")
                        .font(.system(size: 11.5, weight: .medium))
                        .frame(width: 56, alignment: .leading)
                    Slider(
                        value: Binding(
                            get: { store.dspConfig.headphoneStrength },
                            set: { store.setHeadphoneStrength($0) }
                        ),
                        in: 0.0...1.0,
                        step: 0.05
                    )
                    Text("\(Int((store.dspConfig.headphoneStrength * 100).rounded()))%")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .frame(width: 38, alignment: .trailing)

                    Button(showHeadphoneBandDetails ? "收起频点" : "查看频点") {
                        showHeadphoneBandDetails.toggle()
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                }

                if showHeadphoneBandDetails {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(hp.source) · Preamp \(String(format: "%.1f dB", hp.scaledPreampDB(strength: store.dspConfig.headphoneStrength))) · 共 \(hp.bands.count) 个滤波频点")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(.secondary)
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 3) {
                            ForEach(hp.scaledBands(strength: store.dspConfig.headphoneStrength)) { b in
                                Text(String(format: "%@ %5.0f Hz  %+5.1f dB  Q %.2f", shortFilterTypeCode(b.type), b.frequency, b.gainDB, b.q))
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundColor(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    .padding(8)
                    .background(Color.secondary.opacity(0.08))
                    .cornerRadius(8)
                }
            }

            // Bilingual Search Field + Featured Brand Filter Pills
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                    TextField("搜索耳机品牌或型号（支持中文，如 森海 650 / 水月雨 / AirPods）", text: $headphoneSearch)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                    if !headphoneSearch.isEmpty {
                        Button(action: { headphoneSearch = "" }) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Color.secondary.opacity(0.11))
                .cornerRadius(8)

                if eqRepo.isCatalogLoaded {
                    Text("内置 \(eqRepo.builtInHeadphones.count) 款")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(.secondary)
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    brandPill(title: "全部", brand: nil)
                    ForEach(EQPresetRepository.featuredBrands, id: \.self) { brand in
                        brandPill(title: EQPresetRepository.brandDisplayLabel(brand), brand: brand)
                    }
                }
                .padding(.vertical, 1)
            }

            // Virtualized Headphone Model List (Instant A/B Auditioning)
            if eqRepo.isCatalogLoading && !eqRepo.isCatalogLoaded {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在加载离线耳机数据库…")
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 160)
            } else if filteredHeadphones.isEmpty {
                Text("未找到匹配的耳机型号。可尝试输入英文型号，或在「导入与社区」粘贴该耳机的 AutoEQ 参数。")
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 140)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(filteredHeadphones) { hp in
                            let isSelected = store.dspConfig.headphoneProfile?.id == hp.id
                            HStack(spacing: 8) {
                                Button(action: { store.selectHeadphoneProfile(hp) }) {
                                    HStack(spacing: 8) {
                                        Image(systemName: isSelected && store.dspConfig.headphoneEQEnabled ? "checkmark.circle.fill" : "headphones")
                                            .font(.system(size: 12))
                                            .foregroundColor(isSelected ? Color.accentColor : .secondary)
                                            .frame(width: 16)

                                        VStack(alignment: .leading, spacing: 1.5) {
                                            Text(hp.displayName)
                                                .font(.system(size: 12, weight: isSelected ? .bold : .medium))
                                                .foregroundColor(.primary)
                                                .lineLimit(1)
                                            Text("\(hp.formFactor) · \(hp.bands.count) 段 PEQ · \(hp.source)")
                                                .font(.system(size: 10))
                                                .foregroundColor(.secondary)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                    }
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 6)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if eqRepo.importedHeadphones.contains(where: { $0.id == hp.id }) {
                                    Button(action: { eqRepo.deleteImportedHeadphone(id: hp.id) }) {
                                        Image(systemName: "trash")
                                            .font(.system(size: 10.5))
                                            .foregroundColor(.secondary)
                                            .padding(.trailing, 8)
                                    }
                                    .buttonStyle(.plain)
                                    .help("删除此导入耳机配置")
                                }
                            }
                            .background(isSelected ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.07))
                            .cornerRadius(7)
                        }
                    }
                }
                .frame(height: 196)
            }
        }
        .onAppear {
            eqRepo.ensureCatalogLoaded()
        }
    }

    private func brandPill(title: String, brand: String?) -> some View {
        let active = selectedBrandFilter == brand
        return Button(action: { selectedBrandFilter = brand }) {
            Text(title)
                .font(.system(size: 10.5, weight: active ? .semibold : .regular))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(active ? Color.accentColor : Color.secondary.opacity(0.12))
                .foregroundColor(active ? .white : .primary)
                .cornerRadius(12)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Tab 3: Auto-Detect Import (Clipboard / File / Drag) & Subscribable Online Sources

    private var importAndCommunityTabBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 1. Auto-Detect Import Area (QR Code Image First + Clipboard Screenshot/Text + .txt/.json)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text("导入 EQ 二维码 / 参数")
                        .font(.system(size: 12.5, weight: .bold))
                    Spacer()
                    Button(action: pickAndImportEQFile) {
                        Label("导入二维码 / 文件…", systemImage: "qrcode")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button(action: pasteAndDetectFromClipboard) {
                        Label("识别剪贴板", systemImage: "doc.on.clipboard")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("自动识别剪贴板中的 EQ 二维码截图/图片，或参数文本")
                }

                ZStack(alignment: .topLeading) {
                    TextEditor(text: $importRawText)
                        .font(.system(size: 11, design: .monospaced))
                        .frame(height: 76)
                        .padding(4)
                        .background(Color.black.opacity(0.14))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(isImportDropTargeted ? Color.accentColor : Color.secondary.opacity(0.22), lineWidth: isImportDropTargeted ? 2 : 1)
                        )
                        .cornerRadius(8)
                        .onChange(of: importRawText) { _, newText in
                            if !newText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                importDetectedViaQR = false
                                parseImportInput(newText, fallbackName: nil)
                            } else if !importDetectedViaQR {
                                importPreview = nil
                                importError = nil
                            }
                        }
                        .onDrop(of: [.fileURL, .png, .tiff, .image], isTargeted: $isImportDropTargeted) { providers in
                            handleDroppedEQFile(providers)
                        }

                    if importRawText.isEmpty {
                        Text("拖入 EQ 二维码图片（PNG/JPG/截图）或参数文件，也可粘贴文本…")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary.opacity(0.7))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 10)
                            .allowsHitTesting(false)
                    }
                }

                Text("支持识别 TapeAmp 二维码图片与截图，兼容 AutoEQ (.txt) 与 Poweramp (.json)")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)

                if let err = importError {
                    Text(err)
                        .font(.system(size: 11))
                        .foregroundColor(.orange)
                }

                // Live Preview & One-Click Save Card
                if let preview = importPreview {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text("已识别：\(importDetectedViaQR ? "EQ 二维码" : preview.format.rawValue)")
                                .font(.system(size: 10.5, weight: .semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(Color.green.opacity(0.18))
                                .foregroundColor(.green)
                                .cornerRadius(5)
                            Text("\(preview.bands.count) 个频点 · Preamp \(String(format: "%.1f dB", preview.preampDB))")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundColor(.secondary)
                            Spacer()
                            Button("清空") {
                                importRawText = ""
                                importPreview = nil
                                importDetectedViaQR = false
                                importError = nil
                            }
                            .font(.system(size: 10.5))
                            .buttonStyle(.plain)
                            .foregroundColor(.secondary)
                        }

                        PEQResponseCurveCanvas(
                            stylePreset: preview.asStylePreset(),
                            styleEnabled: true,
                            headphoneProfile: nil,
                            headphoneEnabled: false,
                            headphoneStrength: 0
                        )
                        .frame(height: 52)
                        .background(Color.black.opacity(0.22))
                        .cornerRadius(6)

                        HStack(spacing: 8) {
                            TextField("输入预设名称", text: $importCustomName)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11.5))

                            Button("存为耳机校准并启用") {
                                let hp = preview.asHeadphoneProfile(customName: importCustomName)
                                eqRepo.saveImportedHeadphone(hp)
                                store.selectHeadphoneProfile(hp)
                                store.showTemporaryBanner("已导入并启用耳机校准「\(hp.displayName)」")
                                importRawText = ""
                                importPreview = nil
                                activeTab = .headphone
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)

                            Button("存为声音预设并启用") {
                                let preset = preview.asStylePreset(customName: importCustomName)
                                eqRepo.saveCustomPreset(preset)
                                store.selectEQPreset(preset)
                                store.showTemporaryBanner("已导入并启用预设「\(preset.name)」")
                                importRawText = ""
                                importPreview = nil
                                selectedStyleCategory = .custom
                                activeTab = .style
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    .padding(10)
                    .background(Color.secondary.opacity(0.09))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.green.opacity(0.32), lineWidth: 1))
                    .cornerRadius(8)
                }
            }

            Divider().opacity(0.45)

            // 2. Subscribable Online Community Preset Sources (Supports Direct Domestic Mirrors / Gitee / Static JSON)
            VStack(alignment: .leading, spacing: 8) {
                Text("在线预设源订阅")
                    .font(.system(size: 12.5, weight: .bold))

                HStack(spacing: 6) {
                    TextField("名称（可选）", text: $newSourceName)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5))
                        .frame(width: 120)
                    TextField("粘贴社区 JSON 或 AutoEQ 链接（支持 Gitee / 国内镜像直连）", text: $newSourceURL)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5))
                    Button("添加并同步") {
                        let created = eqRepo.addCommunitySource(name: newSourceName, urlString: newSourceURL)
                        newSourceName = ""
                        newSourceURL = ""
                        refreshingSourceID = created.id
                        Task {
                            let res = await eqRepo.refreshCommunitySource(id: created.id)
                            refreshingSourceID = nil
                            store.showTemporaryBanner(res.message)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(newSourceURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if eqRepo.communitySources.isEmpty {
                    Text("尚未订阅在线源。添加任意公开 JSON 或 AutoEQ 文本直链后，同步到的预设会自动出现在「声音风格 · 我的预设」与「耳机适配」中并本地缓存。")
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                } else {
                    VStack(spacing: 6) {
                        ForEach(eqRepo.communitySources) { src in
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(src.name)
                                        .font(.system(size: 11.5, weight: .semibold))
                                    Text(src.lastError ?? "\(src.url) · 已缓存 \(src.totalItemCount) 项")
                                        .font(.system(size: 10))
                                        .foregroundColor(src.lastError != nil ? .orange : .secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                if refreshingSourceID == src.id {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Button("刷新") {
                                        refreshingSourceID = src.id
                                        Task {
                                            let res = await eqRepo.refreshCommunitySource(id: src.id)
                                            refreshingSourceID = nil
                                            store.showTemporaryBanner(res.message)
                                        }
                                    }
                                    .controlSize(.small)
                                }
                                Button(action: { eqRepo.removeCommunitySource(id: src.id) }) {
                                    Image(systemName: "trash")
                                        .font(.system(size: 11))
                                        .foregroundColor(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(8)
                            .background(Color.secondary.opacity(0.08))
                            .cornerRadius(7)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Import Helpers (QR Image + Clipboard Screenshot + Text/JSON Files)

    private func pasteAndDetectFromClipboard() {
        let pb = NSPasteboard.general

        // 1. Check clipboard image first (copied QR card, WeChat image, or macOS screenshot)
        if let imgData = pb.data(forType: .png) ?? pb.data(forType: .tiff) {
            importFromQRImageData(imgData, fallbackName: nil, sourceLabel: "剪贴板图片")
            return
        }
        if let nsImg = NSImage(pasteboard: pb),
           let cgImg = nsImg.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            importFromQRCGImage(cgImg, fallbackName: nil, sourceLabel: "剪贴板图片")
            return
        }

        // 2. Check copied image/text file URL on clipboard
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let firstURL = urls.first {
            loadEQFile(firstURL)
            return
        }

        // 3. Fallback to clipboard text (share code / Poweramp JSON / AutoEQ .txt)
        guard let str = pb.string(forType: .string), !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            importError = "剪贴板中没有二维码图片或文本内容"
            return
        }
        importDetectedViaQR = false
        importRawText = str
        parseImportInput(str, fallbackName: nil)
    }

    private func pickAndImportEQFile() {
        let panel = NSOpenPanel()
        panel.title = "选择 EQ 二维码图片，或 AutoEQ (.txt) / Poweramp (.json) 文件"
        panel.allowedContentTypes = [.image, .png, .jpeg, .tiff, .plainText, .json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            loadEQFile(url)
        }
    }

    private func handleDroppedEQFile(_ providers: [NSItemProvider]) -> Bool {
        guard let p = providers.first else { return false }
        if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            p.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let url: URL?
                if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else {
                    url = item as? URL
                }
                if let url {
                    DispatchQueue.main.async { loadEQFile(url) }
                }
            }
            return true
        }
        for imgType in [UTType.png, UTType.tiff, UTType.image] {
            if p.hasItemConformingToTypeIdentifier(imgType.identifier) {
                p.loadDataRepresentation(forTypeIdentifier: imgType.identifier) { data, _ in
                    if let data {
                        DispatchQueue.main.async {
                            importFromQRImageData(data, fallbackName: nil, sourceLabel: "拖入图片")
                        }
                    }
                }
                return true
            }
        }
        return false
    }

    private func loadEQFile(_ url: URL) {
        let stem = url.deletingPathExtension().lastPathComponent
            .replacingOccurrences(of: " ParametricEQ", with: "")
            .replacingOccurrences(of: " QR", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = stem.isEmpty ? nil : stem

        if let ut = UTType(filenameExtension: url.pathExtension), ut.conforms(to: .image) {
            guard let data = try? Data(contentsOf: url) else {
                importError = "无法读取图片文件"
                return
            }
            importFromQRImageData(data, fallbackName: fallback, sourceLabel: url.lastPathComponent)
            return
        }

        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            importError = "无法读取文件（请确认是二维码图片或 UTF-8 文本/JSON 文件）"
            return
        }
        importDetectedViaQR = false
        importRawText = text
        parseImportInput(text, fallbackName: fallback)
    }

    private func importFromQRImageData(_ data: Data, fallbackName: String?, sourceLabel: String) {
        switch EQQRCodeCodec.decodeAndParseEQ(from: data, fallbackName: fallbackName) {
        case .success(let parsed):
            importRawText = ""
            importDetectedViaQR = true
            importPreview = parsed
            importCustomName = parsed.name
            importError = nil
        case .failure:
            importDetectedViaQR = false
            importPreview = nil
            importError = "未能在\(sourceLabel)中识别到有效的 TapeAmp EQ 二维码"
        }
    }

    private func importFromQRCGImage(_ cgImage: CGImage, fallbackName: String?, sourceLabel: String) {
        switch EQQRCodeCodec.decodeAndParseEQ(from: cgImage, fallbackName: fallbackName) {
        case .success(let parsed):
            importRawText = ""
            importDetectedViaQR = true
            importPreview = parsed
            importCustomName = parsed.name
            importError = nil
        case .failure:
            importDetectedViaQR = false
            importPreview = nil
            importError = "未能在\(sourceLabel)中识别到有效的 TapeAmp EQ 二维码"
        }
    }

    private func parseImportInput(_ text: String, fallbackName: String?) {
        switch EQPresetCodec.detectAndParse(text, fallbackName: fallbackName) {
        case .success(let parsed):
            importPreview = parsed
            importCustomName = parsed.name
            importError = nil
        case .failure(let err):
            importPreview = nil
            importError = (err == .emptyInput) ? nil : err.localizedDescription
        }
    }

    private func shortFilterTypeCode(_ type: PEQFilterType) -> String {
        switch type {
        case .peak: return "PK "
        case .lowShelf: return "LSC"
        case .highShelf: return "HSC"
        case .lowPass: return "LP "
        case .highPass: return "HP "
        }
    }

    private func purityColor(_ p: SignalPathPurity) -> Color {
        switch p {
        case .bitPerfect: return Color(red: 0.96, green: 0.76, blue: 0.18)
        case .highQuality: return .cyan
        case .resampled: return .orange
        }
    }
}

private struct EQQRCodeSharePopover: View {
    @ObservedObject var store: TapeAmpStore
    var onDismiss: () -> Void

    @State private var snapshot: TapeAmpStore.EQShareSnapshot?
    @State private var cardCGImage: CGImage?
    @State private var previewNSImage: NSImage?

    var body: some View {
        VStack(spacing: 10) {
            if let snap = snapshot, let img = previewNSImage, let cg = cardCGImage {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(snap.name)
                            .font(.system(size: 13, weight: .bold))
                            .lineLimit(1)
                        Text(snap.summary)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                }

                Image(nsImage: img)
                    .interpolation(.none)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 228)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Color.primary.opacity(0.12), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
                    .contextMenu {
                        Button {
                            store.copyEQQRImageToClipboard(cg)
                        } label: {
                            Label("复制二维码图片", systemImage: "doc.on.doc")
                        }

                        Button {
                            store.saveEQQRImageAsPNG(cg, suggestedName: snap.name)
                        } label: {
                            Label("导出二维码为 PNG…", systemImage: "square.and.arrow.down")
                        }

                        Divider()

                        Button {
                            store.copyCurrentEQShareCode()
                        } label: {
                            Label("复制纯文本分享码", systemImage: "link")
                        }
                    }
                    .help("右键二维码可复制图片或导出 PNG")

                Text("右键二维码可复制图片或导出 PNG")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)

                HStack(spacing: 8) {
                    Button(action: {
                        store.copyEQQRImageToClipboard(cg)
                    }) {
                        Label("复制图片", systemImage: "doc.on.doc")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button(action: {
                        store.saveEQQRImageAsPNG(cg, suggestedName: snap.name)
                    }) {
                        Label("导出 PNG…", systemImage: "square.and.arrow.down")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button(action: {
                        store.copyCurrentEQShareCode()
                    }) {
                        Image(systemName: "link")
                            .font(.system(size: 11.5))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("复制纯文本分享码")
                }
            } else {
                Text("当前未开启均衡器，无法生成二维码")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .padding(16)
            }
        }
        .padding(14)
        .frame(width: 266)
        .onAppear {
            regenerateQR()
        }
    }

    private func regenerateQR() {
        guard let snap = store.buildCurrentEQShareSnapshot() else {
            snapshot = nil
            cardCGImage = nil
            previewNSImage = nil
            return
        }
        snapshot = snap
        if let cg = EQQRCodeCodec.generateShareCardCGImage(
            payload: snap.shareCode,
            title: snap.name,
            subtitle: snap.summary,
            qrPixelSize: 560
        ) {
            cardCGImage = cg
            previewNSImage = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }
    }
}

private struct PEQResponseCurveCanvas: View {
    let stylePreset: PEQPreset
    let styleEnabled: Bool
    let headphoneProfile: HeadphoneEQProfile?
    let headphoneEnabled: Bool
    let headphoneStrength: Double

    var body: some View {
        Canvas { ctx, size in
            // Reference grid lines (+6dB, 0dB, -6dB)
            for dbLevel in [-6.0, 0.0, 6.0] {
                let y = size.height / 2 - CGFloat(dbLevel / 15.0) * (size.height * 0.44)
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y))
                line.addLine(to: CGPoint(x: size.width, y: y))
                ctx.stroke(
                    line,
                    with: .color(.white.opacity(dbLevel == 0 ? 0.24 : 0.08)),
                    lineWidth: dbLevel == 0 ? 0.9 : 0.6
                )
            }

            let hasHP = headphoneEnabled && headphoneProfile != nil && headphoneStrength > 0.001
            if !styleEnabled && !hasHP {
                var flat = Path()
                flat.move(to: CGPoint(x: 0, y: size.height / 2))
                flat.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                ctx.stroke(flat, with: .color(.white.opacity(0.4)), style: StrokeStyle(lineWidth: 1.8, dash: [5, 4]))
                return
            }

            let steps = 120
            let midY = size.height / 2

            // Optional dashed orange layer showing Headphone AutoEQ curve alone when both layers are stacked
            if hasHP, let hp = headphoneProfile, styleEnabled {
                let hpEQ = ParametricEQ(sampleRate: 48000, channels: 2)
                hpEQ.configure(bands: hp.scaledBands(strength: headphoneStrength), preampDB: 0, sampleRate: 48000, channels: 2)
                var hpCurve = Path()
                for i in 0...steps {
                    let frac = Double(i) / Double(steps)
                    let freq = 20.0 * pow(1000.0, frac)
                    let db = max(-15.0, min(15.0, hpEQ.magnitudeDB(atFrequency: freq)))
                    let x = CGFloat(frac) * size.width
                    let y = midY - CGFloat(db / 15.0) * (size.height * 0.44)
                    if i == 0 { hpCurve.move(to: CGPoint(x: x, y: y)) } else { hpCurve.addLine(to: CGPoint(x: x, y: y)) }
                }
                ctx.stroke(hpCurve, with: .color(Color.orange.opacity(0.75)), style: StrokeStyle(lineWidth: 1.3, dash: [4, 3]))
            }

            // Combined final effective frequency response (Headphone Calibration + Style EQ)
            let combinedEQ = ParametricEQ(sampleRate: 48000, channels: 2)
            var combinedBands: [PEQBand] = []
            if hasHP, let hp = headphoneProfile {
                combinedBands.append(contentsOf: hp.scaledBands(strength: headphoneStrength))
            }
            if styleEnabled {
                combinedBands.append(contentsOf: stylePreset.bands)
            }
            combinedEQ.configure(bands: combinedBands, preampDB: 0, sampleRate: 48000, channels: 2)

            var curve = Path()
            var fillPath = Path()
            for i in 0...steps {
                let frac = Double(i) / Double(steps)
                let freq = 20.0 * pow(1000.0, frac)
                let db = max(-15.0, min(15.0, combinedEQ.magnitudeDB(atFrequency: freq)))
                let x = CGFloat(frac) * size.width
                let y = midY - CGFloat(db / 15.0) * (size.height * 0.44)
                if i == 0 {
                    curve.move(to: CGPoint(x: x, y: y))
                    fillPath.move(to: CGPoint(x: x, y: midY))
                    fillPath.addLine(to: CGPoint(x: x, y: y))
                } else {
                    curve.addLine(to: CGPoint(x: x, y: y))
                    fillPath.addLine(to: CGPoint(x: x, y: y))
                }
            }
            fillPath.addLine(to: CGPoint(x: size.width, y: midY))
            fillPath.closeSubpath()

            let strokeColor = (hasHP && !styleEnabled) ? Color.orange : Color(red: 0.25, green: 0.85, blue: 0.95)
            ctx.fill(fillPath, with: .color(strokeColor.opacity(0.14)))
            ctx.stroke(curve, with: .color(strokeColor), lineWidth: 2.2)
        }
    }
}

// ============================================================================
// 4. Plugin Manager & Skin Center Sheets
// ============================================================================

public struct PluginManagerSheet: View {
    @ObservedObject var store: TapeAmpStore
    @Environment(\.dismiss) private var dismiss

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("插件中心")
                    .font(.system(size: 16, weight: .bold))
                Spacer()
                Button("安装插件...") { installPluginDialog() }
                Button("重新扫描") { store.pluginHost.reloadPlugins(); store.refreshPlugins() }
            }
            .padding(14)

            Divider()

            List(store.installedPlugins) { plugin in
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: plugin.manifest.tabIcon ?? "puzzlepiece.extension")
                        .font(.system(size: 18))
                        .foregroundColor(plugin.isEnabled ? .accentColor : .secondary)
                        .frame(width: 28)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(plugin.manifest.name).font(.system(size: 13.5, weight: .bold))
                            Text("v\(plugin.manifest.version)").font(.system(size: 10.5, design: .monospaced)).foregroundColor(.secondary)
                            if plugin.isBuiltIn {
                                Text("内置").font(.system(size: 9.5)).padding(.horizontal, 5).padding(.vertical, 1).background(Color.accentColor.opacity(0.16)).cornerRadius(3)
                            }
                        }
                        Text(plugin.manifest.description)
                            .font(.system(size: 11.5))
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { plugin.isEnabled },
                        set: { store.setPluginEnabled(plugin.id, enabled: $0) }
                    ))
                    .toggleStyle(.switch)
                }
                .padding(.vertical, 4)
            }

            Divider()
            HStack {
                Button("打开用户插件目录") {
                    NSWorkspace.shared.open(store.pluginHost.userPluginsDirectory)
                }
                Spacer()
                Button("完成") { dismiss() }
            }
            .padding(12)
        }
        .frame(width: 680, height: 480)
    }

    private func installPluginDialog() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "安装插件目录"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                let p = try store.pluginHost.installPluginFolder(from: url)
                store.refreshPlugins()
                store.showTemporaryBanner("已安装插件「\(p.manifest.name)」")
            } catch {
                store.showTemporaryBanner("安装插件失败: \(error.localizedDescription)")
            }
        }
    }
}

public struct SkinCenterSheet: View {
    @ObservedObject var store: TapeAmpStore
    @Environment(\.dismiss) private var dismiss

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("外观与主题")
                    .font(.system(size: 16, weight: .bold))
                Spacer()
                Button("导出主题 JSON") { exportThemeJSON() }
                Button("导入主题 JSON") { importThemeJSON() }
            }
            .padding(14)

            Divider()

            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                    ForEach(SkinKind.allCases) { skin in
                        let pal = SkinPalette.resolve(skin: skin, ambientPrimary: store.ambientPrimaryColor, ambientAccent: store.ambientAccentColor)
                        let selected = store.activeSkin == skin && store.customTheme == nil
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Image(systemName: skin.iconName).foregroundColor(pal.accent)
                                Text(skin.rawValue).font(.system(size: 14, weight: .bold)).foregroundColor(pal.primaryText)
                                Spacer()
                                if selected {
                                    Image(systemName: "checkmark.circle.fill").foregroundColor(pal.accent)
                                }
                            }
                            Text(skin.subtitle)
                                .font(.system(size: 11.5))
                                .foregroundColor(pal.secondaryText)
                                .lineLimit(2)
                            HStack(spacing: 6) {
                                Circle().fill(pal.windowBackground).frame(width: 14, height: 14).overlay(Circle().stroke(.white.opacity(0.3)))
                                Circle().fill(pal.cardSurface).frame(width: 14, height: 14)
                                Circle().fill(pal.accent).frame(width: 14, height: 14)
                                Circle().fill(pal.secondaryAccent).frame(width: 14, height: 14)
                            }
                        }
                        .padding(14)
                        .background(pal.windowBackground)
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(selected ? pal.accent : pal.border, lineWidth: selected ? 2 : 1))
                        .cornerRadius(10)
                        .onTapGesture {
                            store.switchSkin(to: skin, clearCustomTheme: true, deferred: true)
                        }
                    }
                }
                .padding(16)
            }

            Divider()
            HStack {
                Spacer()
                Button("完成") { dismiss() }
            }
            .padding(12)
        }
        .frame(width: 640, height: 480)
    }

    private func exportThemeJSON() {
        let spec = store.customTheme ?? CustomThemeSpec(name: "My TapeAmp Theme", baseSkin: store.activeSkin)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "tapeamp-theme.json"
        if panel.runModal() == .OK, let url = panel.url,
           let data = try? JSONEncoder().encode(spec) {
            try? data.write(to: url)
        }
    }

    private func importThemeJSON() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        if panel.runModal() == .OK, let url = panel.url,
           let data = try? Data(contentsOf: url),
           let spec = try? JSONDecoder().decode(CustomThemeSpec.self, from: data) {
            store.beginSkinTransitionInputGuard()
            DispatchQueue.main.async {
                store.activeSkin = spec.baseSkin
                store.customTheme = spec
            }
        }
    }
}
