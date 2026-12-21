import SwiftUI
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
    @State private var endpointURL: String = "smb://192.168.1.10/Music"
    @State private var host: String = ""
    @State private var port: String = ""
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
            .padding(16)

            Divider()

            Form {
                Picker("音源协议 / 类型", selection: $selectedKind) {
                    ForEach(RemoteSourceKind.allCases, id: \.self) { k in
                        Label(k.rawValue, systemImage: k.systemIcon).tag(k)
                    }
                }
                .accessibilityIdentifier("remoteSourceKindPicker")
                .onChange(of: selectedKind) { _, newKind in applyKindDefaults(newKind) }

                TextField("显示名称", text: $name, prompt: Text("例如：群晖无损音乐 / 阿里云盘 HiFi"))
                    .accessibilityIdentifier("remoteSourceNameField")

                if selectedKind == .dlna {
                    HStack {
                        Button(action: scanLANForDLNA) {
                            Label(isScanningDLNA ? "正在局域网 SSDP 扫描..." : "扫描局域网 DLNA / UPnP 服务器", systemImage: "dot.radiowaves.left.and.right")
                        }
                        .disabled(isScanningDLNA)
                        .accessibilityIdentifier("scanDLNAButton")
                        Spacer()
                    }
                    if !dlnaServers.isEmpty {
                        ForEach(dlnaServers) { srv in
                            HStack {
                                VStack(alignment: .leading) {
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
                    TextField("ContentDirectory 控制地址", text: $endpointURL)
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
                    TextField("Endpoint URL", text: $endpointURL)
                    TextField("Bucket 存储桶名称", text: $bucket)
                    TextField("Region 地域", text: $region)
                    TextField("Access Key ID", text: $username)
                    SecureField("Secret Access Key", text: $secret)
                    TextField("根目录前缀（可选）", text: $rootPath)
                    Toggle("使用 Path-Style 路径模式（MinIO / R2 推荐开启）", isOn: $usePathStyle)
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
                    SecureField(cloudCredentialPlaceholder, text: $secret)
                    Text(cloudCredentialHint)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                } else if selectedKind == .sftp {
                    TextField("NAS / 服务器主机地址", text: $host)
                        .accessibilityIdentifier("sftpHostField")
                    TextField("端口", text: $port)
                        .accessibilityIdentifier("sftpPortField")
                    TextField("SSH 用户名", text: $username)
                        .accessibilityIdentifier("sftpUsernameField")
                    SecureField("密码（或留空使用 ~/.ssh 默认私钥）", text: $secret)
                        .accessibilityIdentifier("sftpSecretField")
                    TextField("远程音乐目录", text: $rootPath)
                        .accessibilityIdentifier("sftpRootPathField")
                } else {
                    TextField(endpointLabel, text: $endpointURL)
                        .accessibilityIdentifier("remoteSourceEndpointField")
                    TextField("用户名（可选 / SMB 留空将使用系统钥匙串）", text: $username)
                        .accessibilityIdentifier("remoteSourceUsernameField")
                    SecureField(selectedKind == .smb ? "密码（可选，留空自动使用 macOS 钥匙串）" : "密码 / Token / API Key", text: $secret)
                        .accessibilityIdentifier("remoteSourceSecretField")
                    if selectedKind == .nfs || selectedKind == .webdav || selectedKind == .openlist {
                        TextField("起始目录路径（可选，如 /Music/Lossless）", text: $rootPath)
                            .accessibilityIdentifier("remoteRootPathField")
                    }
                }

                Toggle("并入曲库", isOn: $includeInUnifiedLibrary)
                    .font(.system(size: 12))
            }
            .formStyle(.grouped)

            if let testStatus {
                HStack {
                    Image(systemName: testSucceeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundColor(testSucceeded ? .green : .orange)
                    Text(testStatus)
                        .font(.system(size: 12))
                        .accessibilityIdentifier("remoteSourceTestStatus")
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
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
        .frame(width: 580, height: 540)
    }

    private var endpointLabel: String {
        switch selectedKind {
        case .smb: return "SMB 共享地址（如 smb://192.168.1.10/Music 或 /Volumes/Music）"
        case .nfs: return "NFS 地址（如 nfs://192.168.1.10/volume1/music）"
        case .webdav: return "WebDAV 地址（如 https://nas.local:5006/music）"
        case .subsonic: return "Subsonic / Navidrome 地址（如 http://192.168.1.10:4533）"
        case .jellyfin: return "Jellyfin / Emby 地址（如 http://192.168.1.10:8096）"
        case .openlist: return "AList / OpenList 地址（如 http://127.0.0.1:5244）"
        default: return "服务地址"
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
        host = ""
        port = ""
        rootPath = "/"
        includeInUnifiedLibrary = RemoteSourceConfig.defaultIncludeInLibrary(for: kind)
        switch kind {
        case .smb: endpointURL = "smb://192.168.1.10/Music"; name = "NAS (SMB)"
        case .nfs: endpointURL = "nfs://192.168.1.10/volume1/music"; name = "NAS (NFS)"
        case .dlna: endpointURL = ""; name = "DLNA 媒体服务器"
        case .webdav: endpointURL = "https://192.168.1.10:5006/music"; name = "NAS WebDAV"
        case .subsonic: endpointURL = "http://192.168.1.10:4533"; name = "Navidrome"
        case .jellyfin: endpointURL = "http://192.168.1.10:8096"; name = "Jellyfin 音乐库"
        case .openlist: endpointURL = "http://127.0.0.1:5244"; name = "AList / OpenList"
        case .sftp: host = "192.168.1.10"; port = "22"; rootPath = "/volume1/music"; name = "NAS SFTP"
        case .s3: endpointURL = s3Preset.endpointPlaceholder; region = s3Preset.defaultRegion; name = s3Preset.rawValue
        case .cloudPlugin: name = "我的网盘音乐"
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
// 3. Intuitive「均衡器 (EQ) 与声音设置」Sheet (Mainstream EQ + Collapsed Audiophile Specs)
// ============================================================================

public struct AudioSettingsAndSignalPathSheet: View {
    @ObservedObject var store: TapeAmpStore
    @Environment(\.dismiss) private var dismiss
    @State private var showAdvancedAudiophile: Bool = false

    private var activeDevice: AudioOutputDevice? {
        store.outputDevices.first(where: { $0.uid == store.selectedDeviceUID })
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
        let eqOn = store.isEQEnabled

        VStack(spacing: 0) {
            // Top Clean Header
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(eqOn ? Color.accentColor : .secondary)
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
                VStack(alignment: .leading, spacing: 16) {
                    // 1. Intuitive 10-Band EQ Module Card (Always Visible!)
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .center, spacing: 10) {
                            Toggle(isOn: Binding(
                                get: { store.isEQEnabled },
                                set: { store.setEQEnabled($0) }
                            )) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("开启均衡器 (10 段 EQ)")
                                        .font(.system(size: 13.5, weight: .bold))
                                    Text(eqOn
                                         ? "当前预设：\(store.matchedEQPreset?.name ?? "自定义均衡")"
                                         : "已关闭")
                                        .font(.system(size: 11))
                                        .foregroundColor(eqOn ? Color.accentColor : .secondary)
                                }
                            }
                            .toggleStyle(.switch)

                            Spacer()

                            Button("重置平直") {
                                store.resetEQToFlat()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(isFlatBands)
                        }

                        // 8 Built-in Music Style Presets (Clean 4x2 Grid)
                        LazyVGrid(
                            columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4),
                            spacing: 8
                        ) {
                            ForEach(PEQPreset.builtInPresets) { p in
                                let active = eqOn && store.matchedEQPreset?.id == p.id
                                Button(action: { store.selectEQPreset(p) }) {
                                    Text(p.name)
                                        .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.85)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 6)
                                        .padding(.horizontal, 6)
                                        .background(active ? Color.accentColor : Color.secondary.opacity(0.12))
                                        .foregroundColor(active ? .white : .primary)
                                        .cornerRadius(8)
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        // Live 10-Band Frequency Response Curve
                        PEQResponseCurveCanvas(preset: store.dspConfig.peqPreset, isEnabled: eqOn)
                            .frame(height: 98)
                            .background(Color.black.opacity(0.24))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(Color.secondary.opacity(0.18), lineWidth: 1)
                            )
                            .cornerRadius(8)

                        // Always-Visible 10-Band Vertical Sliders (Dragging any band auto-enables EQ!)
                        HStack(spacing: 6) {
                            ForEach(store.dspConfig.peqPreset.bands.indices, id: \.self) { idx in
                                let band = store.dspConfig.peqPreset.bands[idx]
                                VStack(spacing: 3) {
                                    Text(String(format: "%+.0f", eqOn ? band.gainDB : 0))
                                        .font(.system(size: 9.5, weight: eqOn && abs(band.gainDB) > 0.1 ? .semibold : .regular, design: .monospaced))
                                        .foregroundColor(eqOn && abs(band.gainDB) > 0.1 ? Color.accentColor : .secondary)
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
                                    .frame(width: 44, height: 78)
                                    Text(band.frequency >= 1000 ? "\(Int(band.frequency / 1000))k" : "\(Int(band.frequency))")
                                        .font(.system(size: 9.5, design: .monospaced))
                                        .foregroundColor(.secondary)
                                }
                                .frame(maxWidth: .infinity)
                            }
                        }
                        .opacity(eqOn ? 1.0 : 0.55)
                    }
                    .padding(14)
                    .background(Color.secondary.opacity(0.07))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.18), lineWidth: 1))
                    .cornerRadius(12)

                    // 2. Clean Single-Row Output Device & Stereo Channel Balance
                    GroupBox("输出设备与声道平衡") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Picker("播放设备", selection: Binding(
                                    get: { store.selectedDeviceUID ?? "" },
                                    set: { store.selectOutputDevice($0) }
                                )) {
                                    ForEach(store.outputDevices) { dev in
                                        Text("\(dev.name)（\(dev.transport.rawValue)）").tag(dev.uid)
                                    }
                                }
                                Button("刷新") { store.refreshDevices() }
                                    .controlSize(.small)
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
                                .help("调整左右声道平衡（双击归中恢复 Bit-Perfect 直出）")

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

                    // 3. Collapsed-by-Default Audiophile Hardware & Signal Path Details
                    DisclosureGroup("进阶音频与硬件设置", isExpanded: $showAdvancedAudiophile) {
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

                            HStack(spacing: 16) {
                                Picker("响度平衡 (ReplayGain)", selection: Binding(
                                    get: { store.dspConfig.replayGainMode },
                                    set: { store.dspConfig.replayGainMode = $0; if $0 != .off { store.dspConfig.isPureDirectBypass = false }; store.applyDSPConfig() }
                                )) {
                                    ForEach(ReplayGainMode.allCases, id: \.self) { m in Text(m.rawValue).tag(m) }
                                }
                                Picker("重采样 (libsoxr)", selection: Binding(
                                    get: { store.dspConfig.upsampleMode },
                                    set: { store.dspConfig.upsampleMode = $0; if $0 != .autoOnly { store.dspConfig.isPureDirectBypass = false }; store.applyDSPConfig() }
                                )) {
                                    ForEach(SoxrUpsampleMode.allCases, id: \.self) { m in Text(m.rawValue).tag(m) }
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
        .frame(width: 660, height: 520)
    }

    private func purityColor(_ p: SignalPathPurity) -> Color {
        switch p {
        case .bitPerfect: return Color(red: 0.96, green: 0.76, blue: 0.18)
        case .highQuality: return .cyan
        case .resampled: return .orange
        }
    }
}

private struct PEQResponseCurveCanvas: View {
    let preset: PEQPreset
    let isEnabled: Bool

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

            if !isEnabled {
                var flat = Path()
                flat.move(to: CGPoint(x: 0, y: size.height / 2))
                flat.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                ctx.stroke(flat, with: .color(.white.opacity(0.4)), style: StrokeStyle(lineWidth: 1.8, dash: [5, 4]))
                return
            }

            let eq = ParametricEQ(sampleRate: 48000, channels: 2)
            eq.configure(bands: preset.bands, preampDB: 0, sampleRate: 48000, channels: 2)

            var curve = Path()
            var fillPath = Path()
            let steps = 120
            let midY = size.height / 2
            for i in 0...steps {
                let frac = Double(i) / Double(steps)
                let freq = 20.0 * pow(1000.0, frac) // 20 Hz .. 20 kHz logarithmic
                let db = max(-15.0, min(15.0, eq.magnitudeDB(atFrequency: freq)))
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

            let strokeColor = Color(red: 0.25, green: 0.85, blue: 0.95)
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
                            store.customTheme = nil
                            store.activeSkin = skin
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
            store.activeSkin = spec.baseSkin
            store.customTheme = spec
        }
    }
}
