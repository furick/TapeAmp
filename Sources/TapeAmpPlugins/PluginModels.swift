import Foundation

public enum PluginExtensionPoint: String, Codable, Sendable, CaseIterable {
    case inspectorTab
    case metadataProvider
    case cloudSource
    case trackAction
    case skinPack
}

public struct PluginManifest: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let version: String
    public let author: String
    public let description: String
    public let entry: String
    public let extensionPoints: [PluginExtensionPoint]
    public let allowedDomains: [String]
    public let tabTitle: String?
    public let tabIcon: String?
    public let defaultEnabled: Bool?

    public init(
        id: String,
        name: String,
        version: String,
        author: String,
        description: String,
        entry: String = "main.js",
        extensionPoints: [PluginExtensionPoint],
        allowedDomains: [String],
        tabTitle: String? = nil,
        tabIcon: String? = nil,
        defaultEnabled: Bool? = true
    ) {
        self.id = id
        self.name = name
        self.version = version
        self.author = author
        self.description = description
        self.entry = entry
        self.extensionPoints = extensionPoints
        self.allowedDomains = allowedDomains
        self.tabTitle = tabTitle
        self.tabIcon = tabIcon
        self.defaultEnabled = defaultEnabled
    }
}

public struct InstalledPlugin: Identifiable, Sendable, Equatable {
    public var id: String { manifest.id }
    public let manifest: PluginManifest
    public let directoryURL: URL
    public let isBuiltIn: Bool
    public var isEnabled: Bool
}

// MARK: - Declarative Native UI Models Rendered by SwiftUI (Inherits All 6 TapeAmp Skins!)

public struct PluginCommentItem: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let authorName: String
    public let authorAvatarURL: String?
    public let content: String
    public let timeDisplay: String
    public var likedCount: Int
    public var isLiked: Bool
    public let repliedAuthor: String?
    public let repliedContent: String?

    public init(
        id: String,
        authorName: String,
        authorAvatarURL: String? = nil,
        content: String,
        timeDisplay: String,
        likedCount: Int = 0,
        isLiked: Bool = false,
        repliedAuthor: String? = nil,
        repliedContent: String? = nil
    ) {
        self.id = id
        self.authorName = authorName
        self.authorAvatarURL = authorAvatarURL
        self.content = content
        self.timeDisplay = timeDisplay
        self.likedCount = likedCount
        self.isLiked = isLiked
        self.repliedAuthor = repliedAuthor
        self.repliedContent = repliedContent
    }
}

public struct PluginSongMatchCandidate: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let artist: String
    public let album: String
    public let durationSeconds: Double
}

public struct PluginAuthUser: Codable, Sendable, Equatable {
    public let userId: String
    public let nickname: String
    public let avatarURL: String?
}

public struct PluginCommentFeedResponse: Codable, Sendable, Equatable {
    public let matchedSongId: String?
    public let matchedSongTitle: String?
    public let matchedSongArtist: String?
    public let totalCount: Int
    public let hotComments: [PluginCommentItem]
    public let latestComments: [PluginCommentItem]
    public let candidates: [PluginSongMatchCandidate]
    public let loggedInUser: PluginAuthUser?
    public let notice: String?

    public static let empty = PluginCommentFeedResponse(
        matchedSongId: nil, matchedSongTitle: nil, matchedSongArtist: nil,
        totalCount: 0, hotComments: [], latestComments: [], candidates: [],
        loggedInUser: nil, notice: nil
    )
}

public struct PluginQRLoginStart: Codable, Sendable, Equatable {
    public let unikey: String
    public let qrURL: String
}

public struct PluginQRLoginPoll: Codable, Sendable, Equatable {
    /// 800 = expired, 801 = waiting scan, 802 = scanned awaiting confirm, 803 = logged in
    public let code: Int
    public let message: String
    public let user: PluginAuthUser?
}

public struct PluginCloudEntryDTO: Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let path: String
    public let isDirectory: Bool
    public let size: Int64?
    public let coverURL: String?
}

public struct PluginCloudStreamDTO: Codable, Sendable, Equatable {
    public let url: String
    public let headers: [String: String]?
    public let expiresInSeconds: Double?
    public let size: Int64?
}
