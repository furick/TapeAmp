import Foundation

public struct UpdateHTTPResponse: Sendable {
    public let statusCode: Int
    public let headers: [String: String]
    public let body: Data

    public init(statusCode: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.statusCode = statusCode
        var normalized: [String: String] = [:]
        for (k, v) in headers {
            normalized[k.lowercased()] = v
        }
        self.headers = normalized
        self.body = body
    }
}

public protocol UpdateHTTPClient: Sendable {
    func get(url: URL, headers: [String: String]) async throws -> UpdateHTTPResponse
}

public enum TrustedUpdateHosts {
    public static func isTrustedDownloadURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.user == nil,
              url.password == nil,
              let host = url.host?.lowercased(),
              !host.isEmpty else {
            return false
        }
        if host == "github.com" || host == "api.github.com" {
            return true
        }
        if host.hasSuffix(".githubusercontent.com") && host.count > ".githubusercontent.com".count {
            return true
        }
        return false
    }
}

private final class TrustedRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let targetURL = request.url, TrustedUpdateHosts.isTrustedDownloadURL(targetURL) else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

public final class URLSessionUpdateHTTPClient: UpdateHTTPClient, @unchecked Sendable {
    private let session: URLSession
    private let delegate = TrustedRedirectDelegate()

    public init(timeoutInterval: TimeInterval = 20) {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeoutInterval
        cfg.timeoutIntervalForResource = max(timeoutInterval * 2, 45)
        cfg.waitsForConnectivity = false
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
    }

    public func get(url: URL, headers: [String: String]) async throws -> UpdateHTTPResponse {
        guard TrustedUpdateHosts.isTrustedDownloadURL(url) else {
            throw UpdateError.untrustedDownloadURL(url.absoluteString)
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw UpdateError.invalidResponse("非 HTTP 响应")
            }
            if let finalURL = http.url, !TrustedUpdateHosts.isTrustedDownloadURL(finalURL) {
                throw UpdateError.untrustedDownloadURL(finalURL.absoluteString)
            }
            var lowered: [String: String] = [:]
            for (k, v) in http.allHeaderFields {
                if let ks = k as? String, let vs = v as? String {
                    lowered[ks.lowercased()] = vs
                }
            }
            return UpdateHTTPResponse(statusCode: http.statusCode, headers: lowered, body: data)
        } catch let err as UpdateError {
            throw err
        } catch {
            throw UpdateError.networkFailure(error.localizedDescription)
        }
    }
}

public struct GitHubReleaseClient: Sendable {
    private struct GitHubReleaseDTO: Codable {
        struct AssetDTO: Codable {
            let name: String
            let browser_download_url: String
            let size: Int64
            let content_type: String?
        }

        let tag_name: String
        let name: String?
        let body: String?
        let draft: Bool
        let prerelease: Bool
        let published_at: String?
        let html_url: String
        let assets: [AssetDTO]
    }

    public let repository: String
    public let userAgent: String
    private let httpClient: UpdateHTTPClient
    private let cacheSuiteName: String?

    public init(
        repository: String = AppVersionInfo.defaultRepository,
        userAgent: String = "TapeAmp-Updater",
        httpClient: UpdateHTTPClient = URLSessionUpdateHTTPClient(),
        cacheSuiteName: String? = nil
    ) {
        self.repository = repository
        self.userAgent = userAgent
        self.httpClient = httpClient
        self.cacheSuiteName = cacheSuiteName
    }

    private func cacheDefaults() -> UserDefaults {
        if let cacheSuiteName, let suite = UserDefaults(suiteName: cacheSuiteName) {
            return suite
        }
        return .standard
    }

    /// Fetches the newest eligible release for the requested channel.
    /// Returns `nil` when the repository has no matching published releases yet.
    public func fetchLatestRelease(channel: UpdateChannel) async throws -> UpdateRelease? {
        let trimmedRepo = repository.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedRepo.split(separator: "/").count == 2 else {
            throw UpdateError.invalidRepository(repository)
        }

        let endpoint: String
        switch channel {
        case .stable:
            endpoint = "https://api.github.com/repos/\(trimmedRepo)/releases/latest"
        case .prerelease:
            endpoint = "https://api.github.com/repos/\(trimmedRepo)/releases?per_page=20"
        }

        guard let url = URL(string: endpoint) else {
            throw UpdateError.invalidRepository(repository)
        }

        let cacheKeyBase = "com.tapeamp.updater.ghcache.\(trimmedRepo).\(channel.rawValue)"
        let etagKey = "\(cacheKeyBase).etag"
        let bodyKey = "\(cacheKeyBase).body"
        let defaults = cacheDefaults()

        var headers: [String: String] = [
            "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28",
            "User-Agent": userAgent
        ]
        if let savedETag = defaults.string(forKey: etagKey),
           defaults.data(forKey: bodyKey) != nil {
            headers["If-None-Match"] = savedETag
        }

        let response = try await httpClient.get(url: url, headers: headers)

        let payloadData: Data
        switch response.statusCode {
        case 200:
            payloadData = response.body
            if let etag = response.headers["etag"], !etag.isEmpty {
                defaults.set(etag, forKey: etagKey)
                defaults.set(payloadData, forKey: bodyKey)
            }
        case 304:
            guard let cached = defaults.data(forKey: bodyKey) else {
                throw UpdateError.invalidResponse("收到 304 响应但本地无可用缓存")
            }
            payloadData = cached
        case 404:
            return nil
        case 403:
            if response.headers["x-ratelimit-remaining"] == "0" {
                let resetDate = response.headers["x-ratelimit-reset"]
                    .flatMap(TimeInterval.init)
                    .map { Date(timeIntervalSince1970: $0) }
                throw UpdateError.rateLimited(resetDate: resetDate)
            }
            throw UpdateError.httpError(statusCode: 403)
        default:
            throw UpdateError.httpError(statusCode: response.statusCode)
        }

        let decoder = JSONDecoder()
        switch channel {
        case .stable:
            let dto: GitHubReleaseDTO
            do {
                dto = try decoder.decode(GitHubReleaseDTO.self, from: payloadData)
            } catch {
                throw UpdateError.invalidResponse("JSON 解析失败: \(error.localizedDescription)")
            }
            guard !dto.draft, !dto.prerelease else { return nil }
            return try Self.parseRelease(from: dto, strictAssetError: true)

        case .prerelease:
            let dtos: [GitHubReleaseDTO]
            do {
                dtos = try decoder.decode([GitHubReleaseDTO].self, from: payloadData)
            } catch {
                throw UpdateError.invalidResponse("JSON 解析失败: \(error.localizedDescription)")
            }
            let candidates = dtos
                .filter { !$0.draft }
                .compactMap { try? Self.parseRelease(from: $0, strictAssetError: false) }
            return candidates.max(by: { $0.version < $1.version })
        }
    }

    public func fetchTextAsset(from asset: ReleaseAsset) async throws -> String {
        guard TrustedUpdateHosts.isTrustedDownloadURL(asset.downloadURL) else {
            throw UpdateError.untrustedDownloadURL(asset.downloadURL.absoluteString)
        }
        let response = try await httpClient.get(
            url: asset.downloadURL,
            headers: ["User-Agent": userAgent]
        )
        guard (200..<300).contains(response.statusCode) else {
            throw UpdateError.httpError(statusCode: response.statusCode)
        }
        guard let text = String(data: response.body, encoding: .utf8) else {
            throw UpdateError.invalidResponse("校验文件不是有效的 UTF-8 文本")
        }
        return text
    }

    private static func parseRelease(from dto: GitHubReleaseDTO, strictAssetError: Bool) throws -> UpdateRelease? {
        guard let version = SemanticVersion(dto.tag_name) else {
            return nil
        }
        guard let htmlURL = URL(string: dto.html_url),
              TrustedUpdateHosts.isTrustedDownloadURL(htmlURL) else {
            if strictAssetError {
                throw UpdateError.untrustedDownloadURL(dto.html_url)
            }
            return nil
        }

        let mappedAssets: [ReleaseAsset] = dto.assets.compactMap { item in
            guard let downloadURL = URL(string: item.browser_download_url) else { return nil }
            return ReleaseAsset(
                name: item.name,
                downloadURL: downloadURL,
                size: item.size,
                contentType: item.content_type
            )
        }

        guard let archive = selectArm64ArchiveAsset(from: mappedAssets) else {
            if strictAssetError {
                throw UpdateError.noCompatibleArchive(tag: dto.tag_name)
            }
            return nil
        }
        guard TrustedUpdateHosts.isTrustedDownloadURL(archive.downloadURL) else {
            throw UpdateError.untrustedDownloadURL(archive.downloadURL.absoluteString)
        }

        let checksum = selectChecksumAsset(from: mappedAssets, matchingArchive: archive)
        if let checksum, !TrustedUpdateHosts.isTrustedDownloadURL(checksum.downloadURL) {
            throw UpdateError.untrustedDownloadURL(checksum.downloadURL.absoluteString)
        }

        let signature = selectSignatureAsset(from: mappedAssets, matchingArchive: archive)

        let isoWithFractional = ISO8601DateFormatter()
        isoWithFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoBasic = ISO8601DateFormatter()
        isoBasic.formatOptions = [.withInternetDateTime]

        let publishedDate: Date? = dto.published_at.flatMap {
            isoWithFractional.date(from: $0) ?? isoBasic.date(from: $0)
        }

        let cleanTitle = dto.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = (cleanTitle?.isEmpty == false) ? cleanTitle! : dto.tag_name

        return UpdateRelease(
            tagName: dto.tag_name,
            version: version,
            title: resolvedTitle,
            releaseNotes: dto.body ?? "",
            publishedAt: publishedDate,
            htmlURL: htmlURL,
            isPrerelease: dto.prerelease || version.isPrerelease,
            archiveAsset: archive,
            checksumAsset: checksum,
            signatureAsset: signature
        )
    }

    private static func selectArm64ArchiveAsset(from assets: [ReleaseAsset]) -> ReleaseAsset? {
        let candidates = assets.filter { asset in
            let lower = asset.name.lowercased()
            guard lower.hasSuffix(".zip") else { return false }
            if lower.contains("dsym") || lower.contains("symbol") || lower.contains("x86_64") || lower.contains("intel") {
                return false
            }
            return true
        }
        return candidates.max { a, b in
            archiveScore(a.name) < archiveScore(b.name)
        }
    }

    private static func archiveScore(_ name: String) -> Int {
        let lower = name.lowercased()
        var score = 0
        if lower.contains("arm64") || lower.contains("apple-silicon") || lower.contains("aarch64") {
            score += 10
        } else if lower.contains("universal") {
            score += 5
        }
        if lower.contains("tapeamp") {
            score += 4
        }
        return score
    }

    private static func selectChecksumAsset(from assets: [ReleaseAsset], matchingArchive archive: ReleaseAsset) -> ReleaseAsset? {
        let archiveLower = archive.name.lowercased()
        if let exact = assets.first(where: { $0.name.lowercased() == "\(archiveLower).sha256" }) {
            return exact
        }
        if let sums = assets.first(where: {
            let l = $0.name.lowercased()
            return l == "sha256sums.txt" || l == "sha256sums"
        }) {
            return sums
        }
        return assets.first(where: { $0.name.lowercased().hasSuffix(".sha256") })
    }

    private static func selectSignatureAsset(from assets: [ReleaseAsset], matchingArchive archive: ReleaseAsset) -> ReleaseAsset? {
        let archiveLower = archive.name.lowercased()
        return assets.first(where: {
            let l = $0.name.lowercased()
            return l == "\(archiveLower).sig" || l == "sha256sums.txt.sig" || l == "sha256sums.sig"
        })
    }
}
