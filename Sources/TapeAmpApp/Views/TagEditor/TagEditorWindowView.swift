import SwiftUI
import AppKit
import TapeAmpLibrary

public enum TagEditorSelectAllTarget: Equatable, Sendable {
    case focusedTextEditor
    case visibleTrackTable
    case ignore
}

public enum TagEditorSelectAllRouter {
    /// Routes Cmd+A in the Tag Editor window: always preserves native Select All inside focused
    /// text inputs (`TextField` / `TextEditor` / search bar) and only selects track rows when focus
    /// is outside text editing and no modal sheet is open.
    public static func resolve(isFirstResponderTextInput: Bool, hasOpenModalSheet: Bool) -> TagEditorSelectAllTarget {
        if isFirstResponderTextInput {
            return .focusedTextEditor
        }
        if hasOpenModalSheet {
            return .ignore
        }
        return .visibleTrackTable
    }
}

public struct TagEditorWindowView: View {
    @StateObject private var vm: TagEditorViewModel

    public init(store: TapeAmpStore, tracks: [TrackRecord], onClose: (() -> Void)? = nil) {
        let model = TagEditorViewModel(store: store, tracks: tracks)
        model.onRequestClose = onClose
        _vm = StateObject(wrappedValue: model)
    }

    public var body: some View {
        VStack(spacing: 0) {
            toolbarBar

            if let banner = vm.statusBanner {
                statusBannerBar(message: banner, isError: vm.statusBannerIsError)
            }

            Divider()

            if vm.isHydrating {
                VStack(spacing: 10) {
                    ProgressView()
                    Text("正在读取音频标签与外挂文件状态…")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HSplitView {
                    TagInspectorPanelView(vm: vm)
                        .frame(minWidth: 330, idealWidth: 375, maxWidth: 440)
                        .frame(maxHeight: .infinity)

                    TagTrackTableView(vm: vm)
                        .frame(minWidth: 580, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(minWidth: 960, minHeight: 600)
        .sheet(isPresented: $vm.showPolicySheet) {
            TagScrapePolicySheet(vm: vm)
        }
        .sheet(isPresented: $vm.showCoverPickerSheet) {
            if let seed = vm.pickerSeedProposal {
                OnlineCoverPickerSheet(vm: vm, seedProposal: seed, targetIDs: vm.pickerTargetIDs)
            }
        }
        .sheet(isPresented: $vm.showLyricsPickerSheet) {
            if let seed = vm.pickerSeedProposal {
                OnlineLyricsPickerSheet(vm: vm, seedProposal: seed, targetIDs: vm.pickerTargetIDs)
            }
        }
        .sheet(isPresented: $vm.showSplitAlbumSheet) {
            SplitAlbumMergeSheet(vm: vm)
        }
        .sheet(isPresented: $vm.showToolboxSheet) {
            TagToolboxSheet(vm: vm)
        }
        .background(
            Group {
                Button("") { vm.saveChanges() }
                    .keyboardShortcut("s", modifiers: .command)
                    .opacity(0)
                Button("") {
                    let responder = NSApp.keyWindow?.firstResponder
                    let isTextInput = (responder is NSText) || (responder is NSTextField)
                    let hasModal = vm.showPolicySheet
                        || vm.showCoverPickerSheet
                        || vm.showLyricsPickerSheet
                        || vm.showSplitAlbumSheet
                        || vm.showToolboxSheet
                    switch TagEditorSelectAllRouter.resolve(
                        isFirstResponderTextInput: isTextInput,
                        hasOpenModalSheet: hasModal
                    ) {
                    case .focusedTextEditor:
                        NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
                    case .visibleTrackTable:
                        vm.selectAllVisible()
                    case .ignore:
                        break
                    }
                }
                .keyboardShortcut("a", modifiers: .command)
                .opacity(0)
            }
            .frame(width: 0, height: 0)
        )
    }

    private var toolbarBar: some View {
        HStack(spacing: 10) {
            // Left summary & undo
            VStack(alignment: .leading, spacing: 2) {
                Text("元信息编辑器")
                    .font(.system(size: 14, weight: .semibold))
                Text(verbatim: "共 \(vm.proposals.count) 首 · 已选 \(vm.selectedIDs.count) 首 · \(vm.modifiedCount) 首待保存")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .monospacedDigit()
            }

            Divider().frame(height: 24)

            // Center: Split online scraping menu + Split-Album audit + Batch toolbox
            Menu {
                Button("一键综合匹配（按策略规则）") {
                    vm.runOnlineMatch(scope: .all)
                }
                Divider()
                Button("仅匹配标签（元信息）") {
                    vm.runOnlineMatch(scope: .metadataOnly)
                }
                Button(vm.selectedIDs.count == 1 ? "仅匹配封面（选图）…" : "仅匹配封面（批量）") {
                    vm.runOnlineMatch(scope: .coverOnly)
                }
                Button(vm.selectedIDs.count == 1 ? "仅匹配歌词（预览挑选）…" : "仅匹配歌词（批量）") {
                    vm.runOnlineMatch(scope: .lyricsOnly)
                }
                Divider()
                Button("单曲可视化挑选封面…") {
                    vm.openCoverPicker()
                }
                .disabled(vm.primaryProposal == nil)
                Button("单曲可视化预览歌词…") {
                    vm.openLyricsPicker()
                }
                .disabled(vm.primaryProposal == nil)
                Divider()
                Button("匹配规则与音源优先级…") {
                    vm.showPolicySheet = true
                }
            } label: {
                Label(vm.isScraping ? vm.scrapeProgressText : "在线匹配", systemImage: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
            }
            .menuStyle(.borderedButton)
            .fixedSize()
            .disabled(vm.isScraping || vm.proposals.isEmpty)

            Button(action: { vm.showSplitAlbumSheet = true }) {
                HStack(spacing: 5) {
                    Image(systemName: vm.anomalies.isEmpty ? "checkmark.seal" : "exclamationmark.triangle.fill")
                        .foregroundColor(vm.anomalies.isEmpty ? .secondary : .orange)
                    Text("专辑体检")
                    if !vm.anomalies.isEmpty {
                        Text(verbatim: String(vm.anomalies.count))
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.2))
                            .foregroundColor(.orange)
                            .cornerRadius(8)
                    }
                }
                .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.bordered)
            .disabled(vm.proposals.count < 2)

            Menu {
                Button("文件名提取标签…") { vm.showToolboxSheet = true }
                Button("批量查找与替换…") { vm.showToolboxSheet = true }
                Divider()
                Button("按当前列表顺序自动编轨号 (01…N)") { vm.autoNumberSelectedTracks() }
                    .disabled(vm.selectedIDs.isEmpty)
                Button("选中项转为简体中文") { vm.convertChinese(to: .simplified) }
                    .disabled(vm.selectedIDs.isEmpty)
                Button("选中项转为繁体中文") { vm.convertChinese(to: .traditional) }
                    .disabled(vm.selectedIDs.isEmpty)
                Divider()
                Button("清空选中曲目歌词") { vm.clearLyrics(forIDs: vm.selectedIDs) }
                    .disabled(vm.selectedIDs.isEmpty)
                Button("清空选中曲目封面") { vm.clearArtwork(forIDs: vm.selectedIDs) }
                    .disabled(vm.selectedIDs.isEmpty)
                Button("清空选中曲目全部文本标签", role: .destructive) {
                    vm.clearAllTextTags(forIDs: vm.selectedIDs)
                }
                .disabled(vm.selectedIDs.isEmpty)
            } label: {
                Label("批量工具", systemImage: "wrench.and.screwdriver")
                    .font(.system(size: 12, weight: .medium))
            }
            .menuStyle(.borderedButton)
            .fixedSize()
            .disabled(vm.proposals.isEmpty)

            Button(action: { vm.showPolicySheet = true }) {
                Image(systemName: "gearshape")
                    .font(.system(size: 12.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .help("匹配规则与音源优先级…")
            .accessibilityLabel("匹配规则与音源优先级")

            Spacer()

            // Right: Undo + Write target + Save
            if vm.modifiedCount > 0 {
                Button("撤销全部") {
                    vm.revertAll()
                }
                .buttonStyle(.bordered)
                .font(.system(size: 12))
                .disabled(vm.isCommitting)
            }

            Toggle("写入音频文件", isOn: $vm.writeToAudioFiles)
                .toggleStyle(.checkbox)
                .font(.system(size: 12))

            Button(action: { vm.saveChanges() }) {
                if vm.isCommitting {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("写入中…")
                    }
                } else {
                    Text(verbatim: vm.modifiedCount > 0 ? "保存并写入 (\(vm.modifiedCount))" : "保存")
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(vm.isCommitting || vm.modifiedCount == 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func statusBannerBar(message: String, isError: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: isError ? "exclamationmark.circle.fill" : "info.circle.fill")
                .foregroundColor(isError ? .red : .accentColor)
                .font(.system(size: 12))
            Text(message)
                .font(.system(size: 11.5))
                .foregroundColor(isError ? .red : .primary)
                .lineLimit(2)
            Spacer()
            Button(action: { vm.dismissBanner() }) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(isError ? Color.red.opacity(0.10) : Color.accentColor.opacity(0.08))
    }
}
