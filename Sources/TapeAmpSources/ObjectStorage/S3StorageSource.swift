import Foundation
import CryptoKit

/// Pure Swift AWS Signature Version 4 signer using Apple CryptoKit (zero heavy AWS SDK dependencies).
/// Supports AWS S3, Aliyun OSS, Tencent COS, Huawei OBS, Qiniu Kodo, Cloudflare R2, Backblaze B2, and MinIO.
public struct AWSSigV4Signer: Sendable {
    public let accessKey: String
    public let secretKey: String
    public let region: String
    public let service: String

    public init(accessKey: String, secretKey: String, region: String, service: String = "s3") {
        self.accessKey = accessKey
        self.secretKey = secretKey
        self.region = region
        self.service = service
    }

    public static let emptyPayloadSHA256 = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"

    /// Produces signed headers (`Host`, `x-amz-date`, `x-amz-content-sha256`, `Authorization`) for a URLRequest.
    public func signedHeaders(
        method: String,
        url: URL,
        extraHeaders: [String: String] = [:],
        payloadSHA256: String = AWSSigV4Signer.emptyPayloadSHA256,
        date: Date = Date()
    ) -> [String: String] {
        let amzDate = Self.formatAMZDate(date)
        let dateStamp = String(amzDate.prefix(8))

        let hostHeader: String
        if let port = url.port, port != 80 && port != 443 {
            hostHeader = "\(url.host ?? ""):\(port)"
        } else {
            hostHeader = url.host ?? ""
        }

        var headersToSign: [String: String] = [
            "host": hostHeader,
            "x-amz-content-sha256": payloadSHA256,
            "x-amz-date": amzDate
        ]
        for (k, v) in extraHeaders {
            headersToSign[k.lowercased()] = v.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let sortedKeys = headersToSign.keys.sorted()
        let canonicalHeaders = sortedKeys.map { "\($0):\(headersToSign[$0]!)\n" }.joined()
        let signedHeadersStr = sortedKeys.joined(separator: ";")

        let canonicalURI = Self.awsURIEncodePath(url.path.isEmpty ? "/" : url.path)
        let canonicalQuery = Self.canonicalQueryString(from: url)

        let canonicalRequest = [
            method.uppercased(),
            canonicalURI,
            canonicalQuery,
            canonicalHeaders,
            signedHeadersStr,
            payloadSHA256
        ].joined(separator: "\n")

        let canonicalRequestHash = Self.sha256Hex(Data(canonicalRequest.utf8))
        let credentialScope = "\(dateStamp)/\(region)/\(service)/aws4_request"
        let stringToSign = [
            "AWS4-HMAC-SHA256",
            amzDate,
            credentialScope,
            canonicalRequestHash
        ].joined(separator: "\n")

        let kDate = Self.hmacSHA256(key: Data(("AWS4" + secretKey).utf8), message: Data(dateStamp.utf8))
        let kRegion = Self.hmacSHA256(key: kDate, message: Data(region.utf8))
        let kService = Self.hmacSHA256(key: kRegion, message: Data(service.utf8))
        let kSigning = Self.hmacSHA256(key: kService, message: Data("aws4_request".utf8))
        let signature = Self.hmacSHA256(key: kSigning, message: Data(stringToSign.utf8))
            .map { String(format: "%02x", $0) }.joined()

        let authorization = "AWS4-HMAC-SHA256 Credential=\(accessKey)/\(credentialScope), SignedHeaders=\(signedHeadersStr), Signature=\(signature)"

        var finalHeaders = extraHeaders
        finalHeaders["Host"] = hostHeader
        finalHeaders["x-amz-date"] = amzDate
        finalHeaders["x-amz-content-sha256"] = payloadSHA256
        finalHeaders["Authorization"] = authorization
        return finalHeaders
    }

    public static func formatAMZDate(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone(secondsFromGMT: 0)
        fmt.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return fmt.string(from: date)
    }

    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func hmacSHA256(key: Data, message: Data) -> Data {
        let symKey = SymmetricKey(data: key)
        let mac = HMAC<SHA256>.authenticationCode(for: message, using: symKey)
        return Data(mac)
    }

    /// Strict RFC 3986 unreserved percent-encoding required by AWS SigV4.
    public static func awsURIEncode(_ str: String, encodeSlash: Bool = true) -> String {
        var out = ""
        for byte in Data(str.utf8) {
            let isUnreserved = (byte >= 0x41 && byte <= 0x5A) // A-Z
                || (byte >= 0x61 && byte <= 0x7A) // a-z
                || (byte >= 0x30 && byte <= 0x39) // 0-9
                || byte == 0x2D || byte == 0x2E || byte == 0x5F || byte == 0x7E // - . _ ~
            if isUnreserved || (!encodeSlash && byte == 0x2F) {
                out.append(Character(UnicodeScalar(byte)))
            } else {
                out.append(String(format: "%%%02X", byte))
            }
        }
        return out
    }

    public static func awsURIEncodePath(_ path: String) -> String {
        let normalized = path.isEmpty ? "/" : path
        return awsURIEncode(normalized, encodeSlash: false)
    }

    public static func canonicalQueryString(from url: URL) -> String {
        guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = comps.queryItems, !items.isEmpty else {
            return ""
        }
        let pairs: [(String, String)] = items.map { item in
            let k = awsURIEncode(item.name, encodeSlash: true)
            let v = awsURIEncode(item.value ?? "", encodeSlash: true)
            return (k, v)
        }
        let sorted = pairs.sorted { a, b in
            if a.0 == b.0 { return a.1 < b.1 }
            return a.0 < b.0
        }
        return sorted.map { "\($0.0)=\($0.1)" }.joined(separator: "&")
    }
}

/// Universal S3-Compatible Object Storage Source (OSS / COS / OBS / Kodo / AWS S3 / R2 / B2 / MinIO).
/// Supports virtual folder browsing via ListObjectsV2 and lossless HTTP Range streaming via SigV4.
public final class S3StorageSource: RemoteSourceProvider, @unchecked Sendable {
    public let config: RemoteSourceConfig
    private let keychain: KeychainStore
    private let session: URLSession
    private let cache: RemoteStreamCache

    public init(
        config: RemoteSourceConfig,
        keychain: KeychainStore = .shared,
        session: URLSession = .shared,
        cache: RemoteStreamCache = .shared
    ) {
        self.config = config
        self.keychain = keychain
        self.session = session
        self.cache = cache
    }

    private func makeSigner() throws -> AWSSigV4Signer {
        let secret = keychain.get(forKey: config.secretKeyRef) ?? ""
        guard !config.username.isEmpty && !secret.isEmpty else {
            throw AudioSourceError.authenticationFailed("缺少对象存储 AccessKey / SecretKey")
        }
        return AWSSigV4Signer(
            accessKey: config.username,
            secretKey: secret,
            region: config.region.isEmpty ? "us-east-1" : config.region
        )
    }

    public func buildObjectURL(key: String, queryItems: [URLQueryItem] = []) throws -> URL {
        let rawEndpoint = config.endpointURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let ep = URL(string: rawEndpoint), let scheme = ep.scheme, let host = ep.host else {
            throw AudioSourceError.invalidURL(config.endpointURL)
        }
        let portSuffix = ep.port.map { ":\($0)" } ?? ""
        let cleanKey = key.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let encodedKey = cleanKey.isEmpty ? "" : AWSSigV4Signer.awsURIEncode(cleanKey, encodeSlash: false)

        let baseStr: String
        if config.usePathStyle {
            baseStr = "\(scheme)://\(host)\(portSuffix)/\(config.bucket)/\(encodedKey)"
        } else {
            let bucketHost = host.hasPrefix("\(config.bucket).") ? host : "\(config.bucket).\(host)"
            baseStr = "\(scheme)://\(bucketHost)\(portSuffix)/\(encodedKey)"
        }

        guard var comps = URLComponents(string: baseStr) else {
            throw AudioSourceError.invalidURL(baseStr)
        }
        if !queryItems.isEmpty {
            comps.queryItems = queryItems
        }
        guard let finalURL = comps.url else {
            throw AudioSourceError.invalidURL(baseStr)
        }
        return finalURL
    }

    public func testConnection() async throws -> String {
        let items = try await listDirectory(path: config.rootPath)
        let label = config.s3Preset?.rawValue ?? "S3 对象存储"
        return "\(label) Bucket「\(config.bucket)」连接成功（发现 \(items.count) 项）"
    }

    public func listDirectory(path: String) async throws -> [RemoteEntry] {
        let signer = try makeSigner()
        let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let prefix = trimmed.isEmpty ? "" : "\(trimmed)/"

        var qItems = [
            URLQueryItem(name: "delimiter", value: "/"),
            URLQueryItem(name: "list-type", value: "2"),
            URLQueryItem(name: "max-keys", value: "1000")
        ]
        if !prefix.isEmpty {
            qItems.append(URLQueryItem(name: "prefix", value: prefix))
        }

        let url = try buildObjectURL(key: "", queryItems: qItems)
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 20
        let headers = signer.signedHeaders(method: "GET", url: url)
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw AudioSourceError.protocolError("S3 无有效响应")
        }
        guard (200...299).contains(http.statusCode) else {
            let bodySnippet = String(data: data.prefix(300), encoding: .utf8) ?? ""
            throw AudioSourceError.httpError(http.statusCode, "S3 ListObjectsV2 失败: \(bodySnippet)")
        }

        return Self.parseListObjectsV2XML(data, currentPrefix: prefix, sourceId: config.id)
    }

    public static func parseListObjectsV2XML(_ data: Data, currentPrefix: String, sourceId: String) -> [RemoteEntry] {
        let extractor = SimpleXMLTagExtractor()
        guard let doc = extractor.parse(data: data) else { return [] }

        var entries: [RemoteEntry] = []

        for cp in doc.elements(named: "CommonPrefixes") {
            guard let rawPrefix = cp.firstValue(forTag: "Prefix") else { continue }
            let trimmed = rawPrefix.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !trimmed.isEmpty else { continue }
            let name = (trimmed as NSString).lastPathComponent
            entries.append(RemoteEntry(
                id: "\(sourceId):s3:dir:\(trimmed)",
                name: name,
                path: "/\(trimmed)",
                isDirectory: true
            ))
        }

        for obj in doc.elements(named: "Contents") {
            guard let key = obj.firstValue(forTag: "Key") else { continue }
            if key == currentPrefix || key.hasSuffix("/") { continue }
            let size = obj.firstValue(forTag: "Size").flatMap { Int64($0) }
            let name = (key as NSString).lastPathComponent
            let entry = RemoteEntry(
                id: "\(sourceId):s3:obj:\(key)",
                name: name,
                path: "/\(key)",
                isDirectory: false,
                size: size
            )
            if entry.isSupportedAudioFile {
                entries.append(entry)
            }
        }

        return entries.sorted {
            if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    public func openByteSource(for entry: RemoteEntry) async throws -> AudioByteSource {
        let signer = try makeSigner()
        let key = entry.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let url = try buildObjectURL(key: key)
        let raw = S3SignedByteSource(
            identifier: entry.id,
            filenameHint: entry.name,
            url: url,
            knownSize: entry.size,
            signer: signer,
            session: session
        )
        return CachedAudioByteSource(wrapped: raw, cache: cache)
    }
}

/// Signs every S3 HTTP Range GET request freshly with SigV4 so long paused playback sessions never expire.
private final class S3SignedByteSource: AudioByteSource, @unchecked Sendable {
    let identifier: String
    let filenameHint: String
    let supportsRangeSeek: Bool = true

    private let url: URL
    private let signer: AWSSigV4Signer
    private let session: URLSession
    private let lock = NSLock()
    private var cachedTotalSize: Int64?

    var totalSize: Int64? {
        lock.lock()
        defer { lock.unlock() }
        return cachedTotalSize
    }

    init(identifier: String, filenameHint: String, url: URL, knownSize: Int64?, signer: AWSSigV4Signer, session: URLSession) {
        self.identifier = identifier
        self.filenameHint = filenameHint
        self.url = url
        self.cachedTotalSize = knownSize
        self.signer = signer
        self.session = session
    }

    func read(offset: Int64, length: Int) async throws -> Data {
        guard length > 0 else { return Data() }
        if let total = totalSize, offset >= total { return Data() }

        let endByte: Int64
        if let total = totalSize, total > 0 {
            endByte = min(offset + Int64(length) - 1, total - 1)
        } else {
            endByte = offset + Int64(length) - 1
        }
        let rangeHeader = "bytes=\(offset)-\(endByte)"
        let headers = signer.signedHeaders(method: "GET", url: url, extraHeaders: ["Range": rangeHeader])

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 25
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw AudioSourceError.protocolError("S3 无有效响应")
        }
        if http.statusCode == 416 { return Data() }
        guard http.statusCode == 206 || http.statusCode == 200 else {
            throw AudioSourceError.httpError(http.statusCode, "S3 读取失败")
        }

        if let cr = http.value(forHTTPHeaderField: "Content-Range"),
           let slash = cr.lastIndex(of: "/"),
           let total = Int64(cr[cr.index(after: slash)...]),
           total > 0 {
            lock.lock(); cachedTotalSize = total; lock.unlock()
        } else if http.statusCode == 200 && http.expectedContentLength > 0 {
            lock.lock(); cachedTotalSize = http.expectedContentLength; lock.unlock()
        }

        return data
    }
}
