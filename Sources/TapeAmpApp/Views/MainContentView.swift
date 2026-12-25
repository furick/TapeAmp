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
        let hasRemoteSources = !store.remoteSources.isEmpty

        VStack(alignment: .leading, spacing: 14) {
            // Section 1: Audio Spec Filter (always relevant for Hi-Fi albums/artists/tracks)
            VStack(alignment: .leading, spacing: 8) {
                Text("音质规格")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.secondary)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                    ForEach(LibrarySpecFilter.allCases) { spec in
                        scopePill(spec.rawValue, active: store.libraryFilter.specFilter == spec) {
                            store.applyLibraryFilter { $0.specFilter = spec }
                        }
                    }
                }
            }

            // Section 2: Source Scope — ONLY displayed when the user actually has NAS / cloud sources configured!
            if hasRemoteSources {
                Divider().opacity(0.3)

                VStack(alignment: .leading, spacing: 8) {
                    Text("音源范围")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.secondary)

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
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
            }

            Divider().opacity(0.3)

            HStack {
                Button(action: { store.resetLibraryFilter() }) {
                    Text("清除筛选")
                        .font(.system(size: 11.5))
                        .foregroundColor(store.libraryFilter.hasActiveFilters || store.libraryFilter.genre != nil ? palette.accent : .secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!store.libraryFilter.hasActiveFilters && store.libraryFilter.genre == nil)

                Spacer()

                Button("完成") { store.showFilterPopover = false }
                    .buttonStyle(.borderedProminent)
                    .tint(palette.accent)
                    .controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 268)
    }

    private func scopePill(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(active ? palette.accent : Color.secondary.opacity(0.12))
                .foregroundColor(active ? .white : .primary)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// Salt-Player & Apple-Music-inspired bidirectional 2-column sort popover:
/// - Top segmented Asc/Desc toggle showing contextual direction semantics (e.g. `旧 → 新` / `新 → 旧`, `A → Z` / `Z → A`)
/// - Clean 2-column grid of tailored sort fields for the active library view (All Tracks / Albums / Artists)
/// - Clicking an unselected field applies its natural default direction; clicking the active field flips Asc <-> Desc
public struct LibrarySortPopoverView: View {
    @ObservedObject var store: TapeAmpStore
    public let context: LibrarySortContext
    public let palette: SkinPalette
    public let onDismiss: () -> Void

    public init(
        store: TapeAmpStore,
        context: LibrarySortContext,
        palette: SkinPalette,
        onDismiss: @escaping () -> Void
    ) {
        self.store = store
        self.context = context
        self.palette = palette
        self.onDismiss = onDismiss
    }

    public var body: some View {
        let active = store.activeSortSpec(for: context)
        let defaultSpec = LibrarySortSpec.defaultSpec(for: context)
        let fields = LibrarySortField.availableFields(for: context)
        let isNonDefault = (active != defaultSpec)

        VStack(alignment: .leading, spacing: 11) {
            // Top Header + Direction Segmented Control (`↑ 升序` | `↓ 降序`)
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("排序方式")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.secondary)
                    Spacer()
                    if isNonDefault {
                        Button(action: {
                            store.resetSort(for: context)
                            onDismiss()
                        }) {
                            Text("恢复默认")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundColor(palette.accent)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 2)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }

                HStack(spacing: 4) {
                    directionButton(
                        direction: .ascending,
                        label: active.field.directionLabel(.ascending),
                        isActive: active.direction == .ascending
                    )
                    directionButton(
                        direction: .descending,
                        label: active.field.directionLabel(.descending),
                        isActive: active.direction == .descending
                    )
                }
                .padding(3)
                .background(Color.secondary.opacity(0.11))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            Divider().opacity(0.28)

            // 2-Column Field Grid (Salt Player scannability, zero scrolling)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                ForEach(fields) { field in
                    let isSelected = (active.field == field)
                    Button(action: {
                        let wasSelected = (store.activeSortSpec(for: context).field == field)
                        store.setSortField(field, for: context)
                        if !wasSelected {
                            onDismiss()
                        }
                    }) {
                        HStack(spacing: 4) {
                            Text(field.label(for: context))
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            if isSelected {
                                Image(systemName: active.direction.iconName)
                                    .font(.system(size: 9.5, weight: .bold))
                            }
                        }
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6.5)
                        .background(isSelected ? palette.accent : Color.secondary.opacity(0.10))
                        .foregroundColor(isSelected ? .white : .primary)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .frame(width: 268)
    }

    private func directionButton(direction: LibrarySortDirection, label: String, isActive: Bool) -> some View {
        Button(action: {
            store.setSortDirection(direction, for: context)
        }) {
            HStack(spacing: 4) {
                Image(systemName: direction.iconName)
                    .font(.system(size: 9.5, weight: .bold))
                Text(direction == .ascending ? "升序 · \(label)" : "降序 · \(label)")
                    .font(.system(size: 10.5, weight: isActive ? .semibold : .medium))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .padding(.horizontal, 6)
            .background(isActive ? palette.accent : Color.clear)
            .foregroundColor(isActive ? .white : .primary.opacity(0.8))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// Reusable two-part bidirectional sort capsule: `[ Field Picker ▾ | ↑/↓ 1-Click Flip ]`.
/// Used identically by both the top library bar (All Tracks / Albums / Artists) and Artist Profile sub-tabs
/// (`.artistAlbums` / `.artistTracks`) so every sort control sits strictly adjacent to the content it sorts.
public struct LibrarySortCapsuleButton: View {
    @ObservedObject var store: TapeAmpStore
    public let context: LibrarySortContext
    public let palette: SkinPalette
    public var compact: Bool = false
    public var externalShowPopover: Binding<Bool>? = nil
    public var onWillPresentPopover: (() -> Void)? = nil

    @State private var localShowPopover: Bool = false

    public init(
        store: TapeAmpStore,
        context: LibrarySortContext,
        palette: SkinPalette,
        compact: Bool = false,
        externalShowPopover: Binding<Bool>? = nil,
        onWillPresentPopover: (() -> Void)? = nil
    ) {
        self.store = store
        self.context = context
        self.palette = palette
        self.compact = compact
        self.externalShowPopover = externalShowPopover
        self.onWillPresentPopover = onWillPresentPopover
    }

    private var popoverBinding: Binding<Bool> {
        externalShowPopover ?? $localShowPopover
    }

    public var body: some View {
        let activeSort = store.activeSortSpec(for: context)
        let defaultSort = LibrarySortSpec.defaultSpec(for: context)
        let isNonDefaultSort = (activeSort != defaultSort)

        HStack(spacing: 0) {
            Button(action: {
                let willShow = !popoverBinding.wrappedValue
                if willShow {
                    onWillPresentPopover?()
                }
                popoverBinding.wrappedValue = willShow
            }) {
                HStack(spacing: 4) {
                    Text(activeSort.field.shortLabel(for: context))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                        .opacity(0.75)
                }
                .font(.system(size: compact ? 10.5 : 11, weight: isNonDefaultSort ? .semibold : .medium))
                .padding(.leading, compact ? 8 : 10)
                .padding(.trailing, 6)
                .padding(.vertical, compact ? 3.5 : 4.5)
                .foregroundColor(isNonDefaultSort ? palette.accent : palette.secondaryText)
                .contentShape(Rectangle())
                .fixedSize()
            }
            .buttonStyle(.plain)
            .help("选择排序依据（当前：\(activeSort.field.label(for: context)) · \(activeSort.field.directionLabel(activeSort.direction))）")
            .popover(isPresented: popoverBinding, arrowEdge: .bottom) {
                LibrarySortPopoverView(
                    store: store,
                    context: context,
                    palette: palette
                ) {
                    popoverBinding.wrappedValue = false
                }
            }

            Rectangle()
                .fill(isNonDefaultSort ? palette.accent.opacity(0.28) : palette.border)
                .frame(width: 1, height: 12)

            Button(action: {
                popoverBinding.wrappedValue = false
                store.toggleSortDirection(for: context)
            }) {
                Image(systemName: activeSort.direction.iconName)
                    .font(.system(size: compact ? 9.5 : 10, weight: .bold))
                    .foregroundColor(isNonDefaultSort ? palette.accent : palette.secondaryText)
                    .padding(.leading, 6)
                    .padding(.trailing, compact ? 7.5 : 9)
                    .padding(.vertical, compact ? 3.5 : 4.5)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("翻转升降序（当前：\(activeSort.field.directionLabel(activeSort.direction))）")
        }
        .background(isNonDefaultSort ? palette.accent.opacity(0.15) : palette.cardSurface)
        .clipShape(Capsule())
        .fixedSize()
        .onChange(of: store.destination) { _, _ in
            if localShowPopover { localShowPopover = false }
        }
        .onChange(of: store.showFilterPopover) { _, isOpen in
            if isOpen && localShowPopover { localShowPopover = false }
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
                        store.ensureTracksPromotedForCommit(trackIDs: trackIDs)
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
                    store.ensureTracksPromotedForCommit(trackIDs: trackIDs)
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
