import SwiftUI
import TapeAmpLibrary

// ============================================================================
// TapeAmp Shared Library Popovers & Playlist Modals
// (Main window routing now lives in `PlayerDeckRootView` & `LibraryWindowView`;
//  global sheets & shared skin controls live in `SharedSkinControls.swift`.)
// ============================================================================

/// Backward-compatible entry wrapper forwarding to the independent Skinned Player root.
public struct MainContentView: View {
    @ObservedObject var store: TapeAmpStore

    public init(store: TapeAmpStore) {
        self.store = store
    }

    public var body: some View {
        PlayerDeckRootView(store: store)
    }
}

public struct LibraryFilterPopoverView: View {
    @ObservedObject var store: TapeAmpStore
    public let palette: SkinPalette

    public init(store: TapeAmpStore, palette: SkinPalette) {
        self.store = store
        self.palette = palette
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Section 1: Source Scope (Roon Focus)
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("音源范围")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.secondary)
                    Spacer()
                    Button("+ 添加音源") {
                        store.showFilterPopover = false
                        store.showAddRemoteSourceSheet = true
                    }
                    .font(.system(size: 10.5))
                    .buttonStyle(.plain)
                    .foregroundColor(palette.accent)
                }

                FlowPillStack {
                    scopePill("全部音源", active: store.libraryFilter.sourceScope == .all) {
                        store.applyLibraryFilter { $0.sourceScope = .all }
                    }
                    scopePill("仅本地", active: store.libraryFilter.sourceScope == .localOnly) {
                        store.applyLibraryFilter { $0.sourceScope = .localOnly }
                    }
                    ForEach(store.remoteSources.filter(\.includeInUnifiedLibrary)) { src in
                        scopePill(src.name, active: store.libraryFilter.sourceScope == .source(id: src.id)) {
                            store.applyLibraryFilter { $0.sourceScope = .source(id: src.id) }
                        }
                    }
                }

                Toggle("离线时自动隐藏不可达远端音源", isOn: Binding(
                    get: { store.libraryFilter.hideOfflineRemote },
                    set: { val in store.applyLibraryFilter { $0.hideOfflineRemote = val } }
                ))
                .toggleStyle(.checkbox)
                .font(.system(size: 11.5))
                .padding(.top, 2)
            }

            Divider().opacity(0.3)

            // Section 2: Sort Order
            VStack(alignment: .leading, spacing: 7) {
                Text("排序方式")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.secondary)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                    ForEach(LibrarySortOrder.allCases) { order in
                        let active = store.libraryFilter.sortOrder == order
                        Button(order.rawValue) {
                            store.applyLibraryFilter { $0.sortOrder = order }
                        }
                        .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(active ? palette.accent : Color.secondary.opacity(0.12))
                        .foregroundColor(active ? .white : .primary)
                        .cornerRadius(7)
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider().opacity(0.3)

            // Section 3: Optional Audio Spec
            VStack(alignment: .leading, spacing: 7) {
                Text("按音质规格（可选）")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.secondary)
                FlowPillStack {
                    ForEach(LibrarySpecFilter.allCases) { spec in
                        scopePill(spec.rawValue, active: store.libraryFilter.specFilter == spec) {
                            store.applyLibraryFilter { $0.specFilter = spec }
                        }
                    }
                }
            }

            Divider().opacity(0.3)

            HStack {
                Button("全部重置") { store.resetLibraryFilter() }
                    .font(.system(size: 11.5))
                    .buttonStyle(.plain)
                    .foregroundColor(.secondary)
                Spacer()
                Button("完成") { store.showFilterPopover = false }
                    .buttonStyle(.borderedProminent)
                    .tint(palette.accent)
                    .controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 288)
    }

    private func scopePill(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.system(size: 11, weight: active ? .semibold : .regular))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(active ? palette.accent : Color.secondary.opacity(0.12))
            .foregroundColor(active ? .white : .primary)
            .cornerRadius(7)
            .buttonStyle(.plain)
    }
}

/// Compact wrapping grid for filter pills.
private struct FlowPillStack<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 74), spacing: 6)], alignment: .leading, spacing: 6) {
            content
        }
    }
}

public struct CreatePlaylistSheet: View {
    @ObservedObject var store: TapeAmpStore
    @Environment(\.dismiss) private var dismiss

    @State private var isSmart: Bool = false
    @State private var name: String = ""
    @State private var ruleField: SmartRuleField = .bitDepth
    @State private var ruleOp: SmartRuleOp = .greaterOrEqual
    @State private var ruleValue: String = "24"

    public init(store: TapeAmpStore) {
        self.store = store
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("新建歌单")
                .font(.system(size: 16, weight: .bold))

            Picker("类型", selection: $isSmart) {
                Text("自建歌单").tag(false)
                Text("智能自动歌单").tag(true)
            }
            .pickerStyle(.segmented)

            TextField(isSmart ? "例如：深夜爵士无损" : "例如：深夜华语精选", text: $name)
                .textFieldStyle(.roundedBorder)

            if isSmart {
                GroupBox("自动匹配规则") {
                    HStack(spacing: 8) {
                        Picker("", selection: $ruleField) {
                            ForEach(SmartRuleField.allCases, id: \.self) { f in Text(f.rawValue).tag(f) }
                        }.labelsHidden()
                        Picker("", selection: $ruleOp) {
                            ForEach(SmartRuleOp.allCases, id: \.self) { op in Text(op.rawValue).tag(op) }
                        }.labelsHidden()
                        TextField("匹配值", text: $ruleValue)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 90)
                    }
                    .padding(6)
                }
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("创建") {
                    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    if isSmart {
                        let sp = SmartPlaylistRecord(
                            name: trimmed,
                            matchAll: true,
                            rules: [SmartPlaylistRule(field: ruleField, op: ruleOp, value: ruleValue)]
                        )
                        store.database.saveSmartPlaylist(sp)
                        store.refreshLibraryState()
                        store.destination = .smartPlaylist(sp.id)
                    } else {
                        let pl = store.database.createPlaylist(name: trimmed)
                        store.refreshLibraryState()
                        store.destination = .playlist(pl.id)
                    }
                    store.reloadTracksForCurrentDestination()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 390)
    }
}

public struct AddToPlaylistSheet: View {
    @ObservedObject var store: TapeAmpStore
    public let trackIDs: [String]
    @Environment(\.dismiss) private var dismiss
    @State private var quickName: String = ""

    public init(store: TapeAmpStore, trackIDs: [String]) {
        self.store = store
        self.trackIDs = trackIDs
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("将 \(trackIDs.count) 首歌曲添加到歌单")
                .font(.system(size: 15, weight: .bold))

            if store.playlists.isEmpty {
                Text("还没有自建歌单，可以直接在下方新建并加入：")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            } else {
                List(store.playlists) { pl in
                    Button(action: {
                        store.database.addTracks(trackIDs, toPlaylist: pl.id)
                        store.refreshLibraryState()
                        store.clearTrackSelection()
                        store.showTemporaryBanner("已添加 \(trackIDs.count) 首曲目至「\(pl.name)」")
                        dismiss()
                    }) {
                        HStack {
                            Image(systemName: "music.note.list").foregroundColor(.accentColor)
                            Text(pl.name).font(.system(size: 13, weight: .medium))
                            Spacer()
                            Text("\(pl.trackCount) 首").font(.system(size: 11)).foregroundColor(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .frame(height: 160)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            HStack(spacing: 8) {
                TextField("或输入新歌单名直接创建…", text: $quickName)
                    .textFieldStyle(.roundedBorder)
                Button("新建并加入") {
                    let n = quickName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !n.isEmpty else { return }
                    let pl = store.database.createPlaylist(name: n)
                    store.database.addTracks(trackIDs, toPlaylist: pl.id)
                    store.refreshLibraryState()
                    store.clearTrackSelection()
                    store.showTemporaryBanner("已新建歌单「\(pl.name)」并加入 \(trackIDs.count) 首曲目")
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(quickName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            HStack {
                Spacer()
                Button("关闭") { dismiss() }
            }
        }
        .padding(18)
        .frame(width: 380)
    }
}
