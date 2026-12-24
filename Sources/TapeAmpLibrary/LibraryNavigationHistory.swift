import Foundation

// ============================================================================
// TapeAmpLibrary: Global Navigation History Stack & Artist View Mode Types
//
// Powers Safari / Roon / Apple Music-style `< >` Back/Forward history across
// all library destinations, artist sub-tabs, album detail drill-downs, and
// local subfolders with O(1) bounded memory (default 50 entries).
// ============================================================================

public enum ArtistDetailTab: String, CaseIterable, Sendable, Identifiable, Codable {
    case tracks = "歌曲"
    case albums = "专辑"

    public var id: String { rawValue }
}

public enum ArtistAlbumLayoutMode: String, CaseIterable, Sendable, Identifiable, Codable {
    case grid = "网格"
    case list = "清单"

    public var id: String { rawValue }

    public var iconName: String {
        switch self {
        case .grid: return "square.grid.2x2"
        case .list: return "list.bullet"
        }
    }
}

public enum ArtistIndexLayoutMode: String, CaseIterable, Sendable, Identifiable, Codable {
    case grid = "网格"
    case list = "列表"

    public var id: String { rawValue }

    public var iconName: String {
        switch self {
        case .grid: return "square.grid.2x2"
        case .list: return "list.bullet"
        }
    }
}

/// Bounded linear browser-style navigation history stack (`<` Back / `>` Forward).
public struct NavigationHistoryStack<Route: Equatable & Sendable>: Sendable, Equatable {
    public private(set) var entries: [Route] = []
    public private(set) var cursor: Int = -1
    public let maxEntries: Int

    public init(maxEntries: Int = 50) {
        self.maxEntries = max(2, maxEntries)
    }

    public var current: Route? {
        guard cursor >= 0 && cursor < entries.count else { return nil }
        return entries[cursor]
    }

    public var canGoBack: Bool {
        cursor > 0
    }

    public var canGoForward: Bool {
        cursor >= 0 && cursor < entries.count - 1
    }

    /// Seeds the initial route only if the stack is currently empty.
    public mutating func seedIfEmpty(_ route: Route) {
        guard entries.isEmpty else { return }
        entries = [route]
        cursor = 0
    }

    /// Pushes a new route, deduplicating identical consecutive entries, trimming any stale
    /// forward branch, and enforcing the bounded history capacity.
    public mutating func push(_ route: Route) {
        if current == route { return }

        if cursor >= 0 && cursor < entries.count - 1 {
            entries.removeSubrange((cursor + 1)..<entries.count)
        }
        entries.append(route)
        cursor = entries.count - 1

        if entries.count > maxEntries {
            let overflow = entries.count - maxEntries
            entries.removeFirst(overflow)
            cursor = max(0, cursor - overflow)
        }
    }

    /// Updates the current route in-place (used for implicit default selection such as auto-picking
    /// the first artist in Master-Detail so `<` returns cleanly to the prior destination).
    public mutating func replaceCurrent(_ route: Route) {
        guard cursor >= 0 && cursor < entries.count else {
            entries = [route]
            cursor = 0
            return
        }
        entries[cursor] = route
        // Collapse if replacement matches the immediately preceding entry
        if cursor > 0 && entries[cursor - 1] == route {
            entries.remove(at: cursor)
            cursor -= 1
        }
    }

    @discardableResult
    public mutating func goBack() -> Route? {
        guard canGoBack else { return nil }
        cursor -= 1
        return entries[cursor]
    }

    @discardableResult
    public mutating func goForward() -> Route? {
        guard canGoForward else { return nil }
        cursor += 1
        return entries[cursor]
    }
}
