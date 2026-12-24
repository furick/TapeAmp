import Foundation

public enum RemoteSourceKind: String, Codable, Sendable, CaseIterable {
    case smb = "NAS · SMB2/3"
    case nfs = "NAS · NFS"
    case dlna = "NAS · DLNA / UPnP"
    case webdav = "WebDAV"
    case subsonic = "Subsonic / Navidrome"
    case jellyfin = "Jellyfin / Emby"
    case sftp = "NAS · SFTP"
    case openlist = "AList / OpenList"
    case s3 = "对象存储 (S3 / OSS / COS / R2)"
    case cloudPlugin = "云盘插件"

    public var systemIcon: String {
        switch self {
        case .smb, .nfs, .sftp: return "externaldrive.connected.to.line.below"
        case .dlna: return "dot.radiowaves.left.and.right"
        case .webdav, .openlist: return "server.rack"
        case .subsonic, .jellyfin: return "music.note.house"
        case .s3: return "archivebox"
        case .cloudPlugin: return "icloud"
        }
    }
}

public enum S3ProviderPreset: String, Codable, Sendable, CaseIterable, Identifiable {
    case aliyunOSS = "阿里云 OSS"
    case tencentCOS = "腾讯云 COS"
    case huaweiOBS = "华为云 OBS"
    case qiniuKodo = "七牛云 Kodo"
    case awsS3 = "AWS S3"
    case cloudflareR2 = "Cloudflare R2"
    case backblazeB2 = "Backblaze B2"
    case minio = "自建 MinIO / 通用 S3"

    public var id: String { rawValue }

    public var defaultRegion: String {
        switch self {
        case .aliyunOSS: return "oss-cn-hangzhou"
        case .tencentCOS: return "ap-shanghai"
        case .huaweiOBS: return "cn-east-3"
        case .qiniuKodo: return "cn-east-1"
        case .awsS3: return "us-east-1"
        case .cloudflareR2: return "auto"
        case .backblazeB2: return "us-west-004"
        case .minio: return "us-east-1"
        }
    }

    public var endpointPlaceholder: String {
        switch self {
        case .aliyunOSS: return "https://oss-cn-hangzhou.aliyuncs.com"
        case .tencentCOS: return "https://cos.ap-shanghai.myqcloud.com"
        case .huaweiOBS: return "https://obs.cn-east-3.myhuaweicloud.com"
        case .qiniuKodo: return "https://s3.cn-east-1.qiniucs.com"
        case .awsS3: return "https://s3.us-east-1.amazonaws.com"
        case .cloudflareR2: return "https://<account-id>.r2.cloudflarestorage.com"
        case .backblazeB2: return "https://s3.us-west-004.backblazeb2.com"
        case .minio: return "http://192.168.1.10:9000"
        }
    }

    public var defaultUsePathStyle: Bool {
        switch self {
        case .minio, .cloudflareR2: return true
        default: return false
        }
    }
}

public struct RemoteSourceConfig: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public var name: String
    public var kind: RemoteSourceKind
    public var endpointURL: String         // e.g. smb://192.168.1.10/Music, https://oss-cn-..., http://nas:4533
    public var host: String                // For SFTP/SMB/NFS
    public var port: Int                   // e.g. 22, 445, 4533, 5244
    public var username: String
    public var rootPath: String            // Sub-folder or Bucket prefix
    public var bucket: String              // For S3/OSS/COS
    public var region: String              // For S3/OSS/COS
    public var s3Preset: S3ProviderPreset?
    public var usePathStyle: Bool          // For S3/MinIO
    public var pluginId: String?           // For .cloudPlugin (e.g. "cloud-alipan", "cloud-quark", "cloud-baidu")
    public var privateKeyPath: String      // For SFTP
    public var indexedPaths: [String]      // Remote directories user opted into unified library indexing
    public var includeInUnifiedLibrary: Bool // Per-source switch: merge into Unified Library vs browse-only

    public var secretKeyRef: String { "source.secret.\(id)" }

    public static func defaultIncludeInLibrary(for kind: RemoteSourceKind) -> Bool {
        switch kind {
        case .smb, .nfs, .dlna, .webdav, .subsonic, .jellyfin, .sftp, .openlist:
            return true
        case .s3, .cloudPlugin:
            return false
        }
    }

    public init(
        id: String = UUID().uuidString,
        name: String,
        kind: RemoteSourceKind,
        endpointURL: String = "",
        host: String = "",
        port: Int = 0,
        username: String = "",
        rootPath: String = "/",
        bucket: String = "",
        region: String = "us-east-1",
        s3Preset: S3ProviderPreset? = nil,
        usePathStyle: Bool = false,
        pluginId: String? = nil,
        privateKeyPath: String = "",
        indexedPaths: [String] = [],
        includeInUnifiedLibrary: Bool? = nil
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.endpointURL = endpointURL
        self.host = host
        self.port = port
        self.username = username
        self.rootPath = rootPath
        self.bucket = bucket
        self.region = region
        self.s3Preset = s3Preset
        self.usePathStyle = usePathStyle
        self.pluginId = pluginId
        self.privateKeyPath = privateKeyPath
        self.indexedPaths = indexedPaths
        self.includeInUnifiedLibrary = includeInUnifiedLibrary ?? Self.defaultIncludeInLibrary(for: kind)
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, kind, endpointURL, host, port, username, rootPath, bucket, region
        case s3Preset, usePathStyle, pluginId, privateKeyPath, indexedPaths, includeInUnifiedLibrary
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        kind = try c.decode(RemoteSourceKind.self, forKey: .kind)
        endpointURL = try c.decodeIfPresent(String.self, forKey: .endpointURL) ?? ""
        host = try c.decodeIfPresent(String.self, forKey: .host) ?? ""
        port = try c.decodeIfPresent(Int.self, forKey: .port) ?? 0
        username = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
        rootPath = try c.decodeIfPresent(String.self, forKey: .rootPath) ?? "/"
        bucket = try c.decodeIfPresent(String.self, forKey: .bucket) ?? ""
        region = try c.decodeIfPresent(String.self, forKey: .region) ?? "us-east-1"
        s3Preset = try c.decodeIfPresent(S3ProviderPreset.self, forKey: .s3Preset)
        usePathStyle = try c.decodeIfPresent(Bool.self, forKey: .usePathStyle) ?? false
        pluginId = try c.decodeIfPresent(String.self, forKey: .pluginId)
        privateKeyPath = try c.decodeIfPresent(String.self, forKey: .privateKeyPath) ?? ""
        indexedPaths = try c.decodeIfPresent([String].self, forKey: .indexedPaths) ?? []
        includeInUnifiedLibrary = try c.decodeIfPresent(Bool.self, forKey: .includeInUnifiedLibrary)
            ?? Self.defaultIncludeInLibrary(for: kind)
    }
}

public struct RemoteEntry: Identifiable, Sendable, Equatable, Hashable {
    public let id: String
    public let name: String
    public let path: String
    public let isDirectory: Bool
    public let size: Int64?
    public let modifiedAt: Date?
    // Optional server-provided metadata (Subsonic / Jellyfin / DLNA)
    public let title: String?
    public let artist: String?
    public let album: String?
    public let duration: Double?
    public let coverURL: URL?
    public let directStreamURL: URL?
    public let extraId: String?

    public init(
        id: String,
        name: String,
        path: String,
        isDirectory: Bool,
        size: Int64? = nil,
        modifiedAt: Date? = nil,
        title: String? = nil,
        artist: String? = nil,
        album: String? = nil,
        duration: Double? = nil,
        coverURL: URL? = nil,
        directStreamURL: URL? = nil,
        extraId: String? = nil
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.isDirectory = isDirectory
        self.size = size
        self.modifiedAt = modifiedAt
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.coverURL = coverURL
        self.directStreamURL = directStreamURL
        self.extraId = extraId
    }

    public var isSupportedAudioFile: Bool {
        if isDirectory { return false }
        let ext = (name as NSString).pathExtension.lowercased()
        return RemoteEntry.supportedAudioExtensions.contains(ext)
    }

    public static let supportedAudioExtensions: Set<String> = [
        "flac", "wav", "ape", "m4a", "alac", "aiff", "aif", "wv", "mp3", "aac", "ogg", "opus", "dsf", "dff"
    ]
}

public protocol RemoteSourceProvider: Sendable {
    var config: RemoteSourceConfig { get }
    func testConnection() async throws -> String
    func listDirectory(path: String) async throws -> [RemoteEntry]
    func openByteSource(for entry: RemoteEntry) async throws -> AudioByteSource
}

/// Optional capability for kernel-mounted NAS providers (SMB / NFS) whose remote paths map
/// directly onto local VFS files once mounted, enabling lazy cover extraction and sidecar `.lrc` lookup.
public protocol MountedFileResolvingProvider: RemoteSourceProvider {
    /// Non-blocking check returning the mounted local path if the share is already mounted.
    func resolvedLocalFilePath(forRemotePath remotePath: String) -> String?
    /// Async mount-and-resolve helper for background playback artwork/lyrics hydration.
    func resolveMountedLocalFilePath(forRemotePath remotePath: String) async throws -> String
}

/// Lightweight metadata sanitizer for DLNA / Subsonic / Jellyfin responses:
/// strips control bytes (e.g. `\x01`) and repairs classic GBK-as-Latin1 mojibake (e.g. `ÀîÏãÀ¼` -> `李香兰`)
/// while preserving valid European accented characters (e.g. `Beyoncé`).
public enum RemoteTextSanitizer {
    private static let gb18030Encoding: String.Encoding = {
        let cfEnc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        return String.Encoding(rawValue: cfEnc)
    }()

    public static func repairMojibakeIfNeeded(_ raw: String) -> String {
        let cleaned = String(raw.unicodeScalars.filter { s in
            s.value >= 0x20 || s.value == 0x09 || s.value == 0x0A || s.value == 0x0D
        }).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "" }

        let hasHighLatin1 = cleaned.unicodeScalars.contains { $0.value >= 0x80 && $0.value <= 0xFF }
        let allFitLatin1 = cleaned.unicodeScalars.allSatisfy { $0.value <= 0xFF }
        guard hasHighLatin1 && allFitLatin1, let rawBytes = cleaned.data(using: .isoLatin1) else {
            return cleaned
        }

        if let decoded = String(data: rawBytes, encoding: gb18030Encoding) {
            let origScore = plausibilityScore(cleaned)
            let newScore = plausibilityScore(decoded)
            let hasCJK = decoded.unicodeScalars.contains {
                (0x4E00...0x9FFF).contains($0.value) || (0x3000...0x303F).contains($0.value) || $0.value == 0x00B7
            }
            if hasCJK && newScore > origScore {
                return decoded.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return cleaned
    }

    private static func plausibilityScore(_ s: String) -> Int {
        var score = 0
        for sc in s.unicodeScalars {
            let v = sc.value
            if v == 0xFFFD { score -= 50 }
            else if (0x4E00...0x9FFF).contains(v) { score += 5 }
            else if (0x3000...0x303F).contains(v) || (0xFF00...0xFFEF).contains(v) || v == 0x00B7 { score += 3 }
            else if (0x20...0x7E).contains(v) { score += 1 }
            else if (0x80...0xFF).contains(v) { score -= 2 }
        }
        return score
    }
}
