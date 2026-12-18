import Foundation

/// Native Swift WebDAV client supporting PROPFIND browsing, Basic/Bearer auth (Keychain),
/// and lossless HTTP Range streaming (also seamlessly works with Synology WebDAV, Nextcloud, AList WebDAV, etc.).
public final class WebDAVSource: RemoteSourceProvider, @unchecked Sendable {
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

    private func authHeaders() -> [String: String] {
        let secret = keychain.get(forKey: config.secretKeyRef) ?? ""
        if config.username.isEmpty && !secret.isEmpty {
            return ["Authorization": "Bearer \(secret)"]
        }
        if !config.username.isEmpty {
            let cred = Data("\(config.username):\(secret)".utf8).base64EncodedString()
            return ["Authorization": "Basic \(cred)"]
        }
        return [:]
    }

    private func resolveURL(for path: String) throws -> URL {
        let baseStr = config.endpointURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !baseStr.isEmpty else { throw AudioSourceError.invalidURL("WebDAV 地址为空") }
        let cleanPath = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let fullStr: String
        if cleanPath.isEmpty {
            fullStr = baseStr + "/"
        } else {
            let encodedSegments = cleanPath.split(separator: "/").map { seg in
                String(seg).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String(seg)
            }.joined(separator: "/")
            fullStr = "\(baseStr)/\(encodedSegments)"
        }
        guard let url = URL(string: fullStr) else {
            throw AudioSourceError.invalidURL(fullStr)
        }
        return url
    }

    public func testConnection() async throws -> String {
        let items = try await listDirectory(path: config.rootPath)
        return "WebDAV 连接成功（发现 \(items.count) 项）"
    }

    public func listDirectory(path: String) async throws -> [RemoteEntry] {
        let url = try resolveURL(for: path)
        var req = URLRequest(url: url)
        req.httpMethod = "PROPFIND"
        req.timeoutInterval = 20
        req.setValue("1", forHTTPHeaderField: "Depth")
        req.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        for (k, v) in authHeaders() { req.setValue(v, forHTTPHeaderField: k) }
        req.httpBody = """
        <?xml version="1.0" encoding="utf-8"?>
        <d:propfind xmlns:d="DAV:">
          <d:prop>
            <d:displayname/>
            <d:resourcetype/>
            <d:getcontentlength/>
            <d:getlastmodified/>
          </d:prop>
        </d:propfind>
        """.data(using: .utf8)

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw AudioSourceError.protocolError("WebDAV 无有效 HTTP 响应")
        }
        guard http.statusCode == 207 || (200...299).contains(http.statusCode) else {
            if http.statusCode == 401 || http.statusCode == 403 {
                throw AudioSourceError.authenticationFailed("WebDAV 认证失败 (\(http.statusCode))")
            }
            throw AudioSourceError.httpError(http.statusCode, "WebDAV PROPFIND 失败")
        }

        return Self.parsePropfindXML(data, basePath: url.path, endpointBasePath: URL(string: config.endpointURL)?.path ?? "", sourceId: config.id)
    }

    public static func parsePropfindXML(
        _ data: Data,
        basePath: String,
        endpointBasePath: String,
        sourceId: String
    ) -> [RemoteEntry] {
        let extractor = SimpleXMLTagExtractor()
        guard let doc = extractor.parse(data: data) else { return [] }

        let normBase = basePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let normEndpoint = endpointBasePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var entries: [RemoteEntry] = []

        for resp in doc.elements(named: "response") {
            guard let rawHref = resp.firstValue(forTag: "href") else { continue }
            let hrefPath: String
            if let u = URL(string: rawHref), u.scheme != nil {
                hrefPath = u.path
            } else {
                hrefPath = rawHref.removingPercentEncoding ?? rawHref
            }

            let normHref = hrefPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            // Skip self directory item
            if normHref == normBase { continue }

            let isCollection = !resp.elements(named: "collection").isEmpty || rawHref.hasSuffix("/")
            let size = resp.firstValue(forTag: "getcontentlength").flatMap { Int64($0) }
            let displayName = resp.firstValue(forTag: "displayname")
            let fallbackName = (normHref as NSString).lastPathComponent
            let name = (displayName?.isEmpty == false ? displayName! : fallbackName)

            // Compute relative path inside this WebDAV source
            var relPath = normHref
            if !normEndpoint.isEmpty && relPath.hasPrefix(normEndpoint) {
                relPath = String(relPath.dropFirst(normEndpoint.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            }
            let normalizedRel = "/" + relPath

            let entry = RemoteEntry(
                id: "\(sourceId):dav:\(normalizedRel)",
                name: name,
                path: normalizedRel,
                isDirectory: isCollection,
                size: size
            )
            if isCollection || entry.isSupportedAudioFile {
                entries.append(entry)
            }
        }

        return entries.sorted {
            if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    public func openByteSource(for entry: RemoteEntry) async throws -> AudioByteSource {
        let url = try resolveURL(for: entry.path)
        let raw = ExpiringURLByteSource(
            identifier: entry.id,
            filenameHint: entry.name,
            url: url,
            headers: authHeaders(),
            knownSize: entry.size,
            session: session
        )
        return CachedAudioByteSource(wrapped: raw, cache: cache)
    }
}

/// Native AList / OpenList v3 REST API connector — unlocks 30+ cloud drives (Baidu/Quark/Alipan/115/123/OneDrive/etc.) in one shot!
public final class OpenListSource: RemoteSourceProvider, @unchecked Sendable {
    public let config: RemoteSourceConfig
    private let keychain: KeychainStore
    private let session: URLSession
    private let cache: RemoteStreamCache
    private let lock = NSLock()
    private var jwtToken: String?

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

    private func baseURL() throws -> URL {
        let clean = config.endpointURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let u = URL(string: clean) else { throw AudioSourceError.invalidURL(config.endpointURL) }
        return u
    }

    private func ensureToken() async throws -> String? {
        lock.lock()
        if let tok = jwtToken { lock.unlock(); return tok }
        lock.unlock()

        let password = keychain.get(forKey: config.secretKeyRef) ?? ""
        guard !config.username.isEmpty && !password.isEmpty else { return nil }

        let url = try baseURL().appendingPathComponent("api/auth/login")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "username": config.username,
            "password": password
        ])

        let (data, _) = try await session.data(for: req)
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let code = json["code"] as? Int, code == 200,
           let d = json["data"] as? [String: Any],
           let token = d["token"] as? String {
            lock.lock(); jwtToken = token; lock.unlock()
            return token
        }
        throw AudioSourceError.authenticationFailed("AList / OpenList 登录失败")
    }

    public func testConnection() async throws -> String {
        let items = try await listDirectory(path: config.rootPath)
        return "AList / OpenList 连接成功（发现 \(items.count) 项）"
    }

    public func listDirectory(path: String) async throws -> [RemoteEntry] {
        let token = try await ensureToken()
        let url = try baseURL().appendingPathComponent("api/fs/list")
        let normPath = path.isEmpty ? "/" : (path.hasPrefix("/") ? path : "/\(path)")

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { req.setValue(token, forHTTPHeaderField: "Authorization") }
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "path": normPath,
            "page": 1,
            "per_page": 500,
            "refresh": false
        ])

        let (data, _) = try await session.data(for: req)
        return try Self.parseListResponse(data, parentPath: normPath, sourceId: config.id)
    }

    public static func parseListResponse(_ data: Data, parentPath: String, sourceId: String) throws -> [RemoteEntry] {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let code = json["code"] as? Int else {
            throw AudioSourceError.protocolError("AList / OpenList 响应格式无效")
        }
        guard code == 200 else {
            let msg = json["message"] as? String ?? "错误码 \(code)"
            throw AudioSourceError.protocolError("AList / OpenList: \(msg)")
        }
        guard let d = json["data"] as? [String: Any],
              let content = d["content"] as? [[String: Any]] else {
            return []
        }

        let cleanParent = parentPath == "/" ? "" : parentPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var entries: [RemoteEntry] = []
        for item in content {
            guard let name = item["name"] as? String else { continue }
            let isDir = item["is_dir"] as? Bool ?? false
            let size = (item["size"] as? NSNumber)?.int64Value
            let thumb = (item["thumb"] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }
            let itemPath = cleanParent.isEmpty ? "/\(name)" : "/\(cleanParent)/\(name)"

            let entry = RemoteEntry(
                id: "\(sourceId):openlist:\(itemPath)",
                name: name,
                path: itemPath,
                isDirectory: isDir,
                size: size,
                coverURL: thumb
            )
            if isDir || entry.isSupportedAudioFile {
                entries.append(entry)
            }
        }
        return entries.sorted {
            if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    public func openByteSource(for entry: RemoteEntry) async throws -> AudioByteSource {
        let base = try baseURL()
        let raw = ExpiringURLByteSource(
            identifier: entry.id,
            filenameHint: entry.name,
            knownSize: entry.size,
            session: session
        ) { [self] in
            let token = try await self.ensureToken()
            var req = URLRequest(url: base.appendingPathComponent("api/fs/get"))
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if let token { req.setValue(token, forHTTPHeaderField: "Authorization") }
            req.httpBody = try JSONSerialization.data(withJSONObject: ["path": entry.path])

            let (data, _) = try await self.session.data(for: req)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let d = json["data"] as? [String: Any],
                  let rawURLStr = d["raw_url"] as? String,
                  let streamURL = URL(string: rawURLStr) else {
                throw AudioSourceError.notFound("AList 未返回文件直链")
            }
            let sz = (d["size"] as? NSNumber)?.int64Value ?? entry.size
            // Refresh after 10 minutes automatically
            return ResolvedStreamURL(url: streamURL, headers: [:], expiresAt: Date().addingTimeInterval(600), totalSize: sz)
        }
        return CachedAudioByteSource(wrapped: raw, cache: cache)
    }
}
