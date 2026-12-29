import Foundation

public enum UpdateChannel: String, Codable, CaseIterable, Sendable, Identifiable {
    case stable
    case prerelease

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .stable: return "正式版"
        case .prerelease: return "测试版（含 Pre-release）"
        }
    }

    public var shortName: String {
        switch self {
        case .stable: return "正式版"
        case .prerelease: return "测试版"
        }
    }
}

public struct UpdatePreferences: Codable, Equatable, Sendable {
    public static let defaultCheckInterval: TimeInterval = 24 * 60 * 60

    public var automaticallyChecksForUpdates: Bool
    public var channel: UpdateChannel
    public var skippedVersion: String?
    public var lastCheckedAt: Date?
    public var checkIntervalSeconds: TimeInterval

    public init(
        automaticallyChecksForUpdates: Bool = true,
        channel: UpdateChannel = .stable,
        skippedVersion: String? = nil,
        lastCheckedAt: Date? = nil,
        checkIntervalSeconds: TimeInterval = UpdatePreferences.defaultCheckInterval
    ) {
        self.automaticallyChecksForUpdates = automaticallyChecksForUpdates
        self.channel = channel
        self.skippedVersion = skippedVersion
        self.lastCheckedAt = lastCheckedAt
        self.checkIntervalSeconds = max(60, checkIntervalSeconds)
    }

    public func isCheckDue(now: Date = Date()) -> Bool {
        guard automaticallyChecksForUpdates else { return false }
        guard let last = lastCheckedAt else { return true }
        return now.timeIntervalSince(last) >= checkIntervalSeconds
    }

    public func nextCheckDate(now: Date = Date()) -> Date {
        guard let last = lastCheckedAt else { return now }
        let target = last.addingTimeInterval(checkIntervalSeconds)
        return target > now ? target : now
    }
}

public struct UpdatePreferencesStore: Sendable {
    private let defaultsKey = "com.tapeamp.updater.preferences.v1"
    private let suiteName: String?

    public init(suiteName: String? = nil) {
        self.suiteName = suiteName
    }

    private func resolveDefaults() -> UserDefaults {
        if let suiteName, let suite = UserDefaults(suiteName: suiteName) {
            return suite
        }
        return .standard
    }

    public func load() -> UpdatePreferences {
        guard let data = resolveDefaults().data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode(UpdatePreferences.self, from: data) else {
            return UpdatePreferences()
        }
        return decoded
    }

    public func save(_ prefs: UpdatePreferences) {
        if let data = try? JSONEncoder().encode(prefs) {
            resolveDefaults().set(data, forKey: defaultsKey)
        }
    }
}

public struct AppVersionInfo: Equatable, Sendable {
    public static let defaultRepository = "furick/TapeAmp"
    public static let defaultBundleIdentifier = "com.tapeamp.app"

    public let version: SemanticVersion
    public let buildNumber: String
    public let bundleIdentifier: String
    public let githubRepository: String
    public let bundleURL: URL

    public init(
        version: SemanticVersion,
        buildNumber: String,
        bundleIdentifier: String = AppVersionInfo.defaultBundleIdentifier,
        githubRepository: String = AppVersionInfo.defaultRepository,
        bundleURL: URL = Bundle.main.bundleURL
    ) {
        self.version = version
        self.buildNumber = buildNumber
        self.bundleIdentifier = bundleIdentifier
        self.githubRepository = githubRepository
        self.bundleURL = bundleURL
    }

    public static var current: AppVersionInfo {
        let info = Bundle.main.infoDictionary ?? [:]
        let rawVersion = (info["CFBundleShortVersionString"] as? String) ?? "0.9.0"
        let parsedVersion = SemanticVersion(rawVersion) ?? SemanticVersion(major: 0, minor: 9, patch: 0)
        let build = (info["CFBundleVersion"] as? String) ?? "0"
        let bundleID = (info["CFBundleIdentifier"] as? String) ?? defaultBundleIdentifier
        let repo = (info["TapeAmpGitHubRepo"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedRepo = (repo?.isEmpty == false) ? repo! : defaultRepository
        return AppVersionInfo(
            version: parsedVersion,
            buildNumber: build,
            bundleIdentifier: bundleID,
            githubRepository: resolvedRepo,
            bundleURL: Bundle.main.bundleURL
        )
    }

    public var displayVersion: String {
        if buildNumber.isEmpty || buildNumber == "0" {
            return "v\(version.normalizedString)"
        }
        return "v\(version.normalizedString) (\(buildNumber))"
    }

    public var releasesPageURL: URL {
        URL(string: "https://github.com/\(githubRepository)/releases")!
    }
}

public struct ReleaseAsset: Equatable, Codable, Sendable {
    public let name: String
    public let downloadURL: URL
    public let size: Int64
    public let contentType: String?

    public init(name: String, downloadURL: URL, size: Int64, contentType: String? = nil) {
        self.name = name
        self.downloadURL = downloadURL
        self.size = size
        self.contentType = contentType
    }
}

public struct UpdateRelease: Equatable, Sendable {
    public let tagName: String
    public let version: SemanticVersion
    public let title: String
    public let releaseNotes: String
    public let publishedAt: Date?
    public let htmlURL: URL
    public let isPrerelease: Bool
    public let archiveAsset: ReleaseAsset
    public let checksumAsset: ReleaseAsset?
    public let signatureAsset: ReleaseAsset?

    public init(
        tagName: String,
        version: SemanticVersion,
        title: String,
        releaseNotes: String,
        publishedAt: Date?,
        htmlURL: URL,
        isPrerelease: Bool,
        archiveAsset: ReleaseAsset,
        checksumAsset: ReleaseAsset? = nil,
        signatureAsset: ReleaseAsset? = nil
    ) {
        self.tagName = tagName
        self.version = version
        self.title = title
        self.releaseNotes = releaseNotes
        self.publishedAt = publishedAt
        self.htmlURL = htmlURL
        self.isPrerelease = isPrerelease
        self.archiveAsset = archiveAsset
        self.checksumAsset = checksumAsset
        self.signatureAsset = signatureAsset
    }
}

public enum UpdateInstallCapability: Equatable, Sendable {
    case directSwap(appURL: URL)
    case requiresAdminAuthorization(appURL: URL)
    case translocated(appURL: URL)
    case unbundledExecutable(executableURL: URL)

    public var canInstallInPlace: Bool {
        switch self {
        case .directSwap, .requiresAdminAuthorization:
            return true
        case .translocated, .unbundledExecutable:
            return false
        }
    }
}

public enum UpdateState: Equatable, Sendable {
    case idle
    case checking(userInitiated: Bool)
    case upToDate(checkedAt: Date, noReleasesYet: Bool)
    case available(UpdateRelease)
    case downloading(release: UpdateRelease, receivedBytes: Int64, totalBytes: Int64, progress: Double)
    case verifying(release: UpdateRelease)
    case extracting(release: UpdateRelease)
    case readyToInstall(release: UpdateRelease, stagedAppURL: URL, stagingRootURL: URL, archiveURL: URL, capability: UpdateInstallCapability)
    case installing(release: UpdateRelease)
    case failed(message: String, recoveryURL: URL?)
}

public enum UpdateError: LocalizedError, Equatable, Sendable {
    case invalidRepository(String)
    case untrustedDownloadURL(String)
    case networkFailure(String)
    case rateLimited(resetDate: Date?)
    case httpError(statusCode: Int)
    case invalidResponse(String)
    case noCompatibleArchive(tag: String)
    case missingChecksumAsset(archiveName: String)
    case checksumNotFoundInManifest(archiveName: String)
    case checksumMismatch(expected: String, actual: String)
    case signatureVerificationFailed(String)
    case extractionFailed(String)
    case invalidAppBundle(String)
    case bundleIdentifierMismatch(expected: String, actual: String)
    case versionMismatch(expected: String, actual: String)
    case unsupportedArchitecture(String)
    case codeSignatureInvalid(String)
    case installFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidRepository(let repo):
            return "更新仓库配置无效：\(repo)"
        case .untrustedDownloadURL(let url):
            return "拒绝不受信任的下载地址：\(url)"
        case .networkFailure(let detail):
            return "网络连接失败：\(detail)"
        case .rateLimited(let reset):
            if let reset {
                let fmt = DateFormatter()
                fmt.dateFormat = "HH:mm"
                return "GitHub API 请求频率受限，预计 \(fmt.string(from: reset)) 恢复，或前往 GitHub 手动下载。"
            }
            return "GitHub API 请求频率受限，请稍后重试或前往 GitHub 手动下载。"
        case .httpError(let code):
            return "更新服务器返回异常状态（HTTP \(code)）。"
        case .invalidResponse(let detail):
            return "无法解析更新响应：\(detail)"
        case .noCompatibleArchive(let tag):
            return "版本 \(tag) 未提供兼容 Apple Silicon (arm64) 的 .zip 安装包。"
        case .missingChecksumAsset(let name):
            return "发布版本缺少 \(name) 对应的 SHA256SUMS.txt 校验文件，已中止自动安装。"
        case .checksumNotFoundInManifest(let name):
            return "校验文件中未找到 \(name) 的 SHA-256 记录。"
        case .checksumMismatch:
            return "安装包 SHA-256 校验未通过，文件可能损坏或已被篡改，已删除临时文件。"
        case .signatureVerificationFailed(let detail):
            return "安装包数字签名验证失败：\(detail)"
        case .extractionFailed(let detail):
            return "解压安装包失败：\(detail)"
        case .invalidAppBundle(let detail):
            return "解压后的应用包结构无效：\(detail)"
        case .bundleIdentifierMismatch(let expected, let actual):
            return "应用包标识符不匹配（期望 \(expected)，实际 \(actual)）。"
        case .versionMismatch(let expected, let actual):
            return "应用包版本号与发布版本不一致（期望 \(expected)，实际 \(actual)）。"
        case .unsupportedArchitecture(let detail):
            return "应用包不包含当前 Apple Silicon (arm64) 架构：\(detail)"
        case .codeSignatureInvalid(let detail):
            return "应用包代码签名校验未通过：\(detail)"
        case .installFailed(let detail):
            return "应用更新安装失败：\(detail)"
        }
    }
}
