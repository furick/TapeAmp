import Foundation
import CryptoKit

/// Native Subsonic / OpenSubsonic / Navidrome client streaming original lossless files (`format=raw`).
public final class SubsonicSource: RemoteSourceProvider, @unchecked Sendable {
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

    private func buildURL(endpoint: String, extraParams: [String: String] = [:]) throws -> URL {
        let base = config.endpointURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard var comps = URLComponents(string: "\(base)/rest/\(endpoint)") else {
            throw AudioSourceError.invalidURL(config.endpointURL)
        }
        let password = keychain.get(forKey: config.secretKeyRef) ?? ""
        let salt = String(UUID().uuidString.prefix(12).lowercased())
        let md5Hex = Insecure.MD5.hash(data: Data((password + salt).utf8))
            .map { String(format: "%02x", $0) }.joined()

        var items: [URLQueryItem] = [
            URLQueryItem(name: "u", value: config.username),
            URLQueryItem(name: "t", value: md5Hex),
            URLQueryItem(name: "s", value: salt),
            URLQueryItem(name: "v", value: "1.16.1"),
            URLQueryItem(name: "c", value: "TapeAmp"),
            URLQueryItem(name: "f", value: "json")
        ]
        for (k, v) in extraParams {
            items.append(URLQueryItem(name: k, value: v))
        }
        comps.queryItems = items
        guard let url = comps.url else { throw AudioSourceError.invalidURL(endpoint) }
        return url
    }

    public func testConnection() async throws -> String {
        let url = try buildURL(endpoint: "ping")
        let (data, _) = try await session.data(from: url)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sub = root["subsonic-response"] as? [String: Any],
              let status = sub["status"] as? String else {
            throw AudioSourceError.protocolError("Subsonic 响应无效")
        }
        if status == "ok" {
            let ver = sub["serverVersion"] as? String ?? (sub["version"] as? String ?? "")
            return "Subsonic / Navidrome 连接成功 (\(ver))"
        }
        let errMsg = (sub["error"] as? [String: Any])?["message"] as? String ?? "认证失败"
        throw AudioSourceError.authenticationFailed(errMsg)
    }

    /// Virtual path layout:
    /// "/" or "" -> Root: Albums list (or Music Indexes)
    /// "/albums" -> Album list (up to 500)
    /// "/album/<id>" -> Songs inside album
    /// "/dir/<id>" -> Subsonic music directory
    public func listDirectory(path: String) async throws -> [RemoteEntry] {
        let clean = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        if clean.isEmpty || clean == "albums" {
            var allAlbums: [RemoteEntry] = []
            let pageSize = 500
            for page in 0..<4 {
                let url = try buildURL(endpoint: "getAlbumList2", extraParams: [
                    "type": "alphabeticalByName",
                    "size": "\(pageSize)",
                    "offset": "\(page * pageSize)"
                ])
                let (data, _) = try await session.data(from: url)
                let batch = try Self.parseAlbumListJSON(data, sourceId: config.id) { coverId in
                    try? self.buildURL(endpoint: "getCoverArt", extraParams: ["id": coverId, "size": "600"])
                }
                allAlbums.append(contentsOf: batch)
                if batch.count < pageSize { break }
            }
            return allAlbums
        }

        if clean.hasPrefix("album/") {
            let albumId = String(clean.dropFirst("album/".count))
            let url = try buildURL(endpoint: "getAlbum", extraParams: ["id": albumId])
            let (data, _) = try await session.data(from: url)
            return try Self.parseAlbumSongsJSON(data, sourceId: config.id, coverURLBuilder: { coverId in
                try? self.buildURL(endpoint: "getCoverArt", extraParams: ["id": coverId, "size": "600"])
            }, streamURLBuilder: { songId in
                try? self.buildURL(endpoint: "stream", extraParams: ["id": songId, "format": "raw"])
            })
        }

        return []
    }

    public static func parseAlbumListJSON(
        _ data: Data,
        sourceId: String,
        coverURLBuilder: (String) -> URL?
    ) throws -> [RemoteEntry] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sub = root["subsonic-response"] as? [String: Any] else {
            throw AudioSourceError.protocolError("Subsonic 专辑列表响应无效")
        }
        if (sub["status"] as? String) == "failed" {
            let errMsg = (sub["error"] as? [String: Any])?["message"] as? String ?? "Subsonic 认证失败"
            throw AudioSourceError.authenticationFailed(errMsg)
        }
        guard let list = sub["albumList2"] as? [String: Any],
              let albums = list["album"] as? [[String: Any]] else {
            return []
        }
        return albums.compactMap { a in
            guard let id = a["id"] as? String else { return nil }
            let rawName = a["name"] as? String ?? (a["title"] as? String ?? "Album")
            let cleanedName = RemoteTextSanitizer.repairMojibakeIfNeeded(rawName)
            let name = cleanedName.isEmpty ? "未命名专辑" : cleanedName
            let rawArtist = a["artist"] as? String
            let artist = rawArtist.map(RemoteTextSanitizer.repairMojibakeIfNeeded).flatMap { $0.isEmpty ? nil : $0 }
            let coverId = a["coverArt"] as? String
            let label = artist.map { "\($0) - \(name)" } ?? name
            return RemoteEntry(
                id: "\(sourceId):subsonic:album:\(id)",
                name: label,
                path: "/album/\(id)",
                isDirectory: true,
                artist: artist,
                album: name,
                coverURL: coverId.flatMap(coverURLBuilder),
                extraId: id
            )
        }
    }

    public static func parseAlbumSongsJSON(
        _ data: Data,
        sourceId: String,
        coverURLBuilder: (String) -> URL?,
        streamURLBuilder: (String) -> URL?
    ) throws -> [RemoteEntry] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sub = root["subsonic-response"] as? [String: Any] else {
            throw AudioSourceError.protocolError("Subsonic 曲目列表响应无效")
        }
        if (sub["status"] as? String) == "failed" {
            let errMsg = (sub["error"] as? [String: Any])?["message"] as? String ?? "Subsonic 认证失败"
            throw AudioSourceError.authenticationFailed(errMsg)
        }
        guard let album = sub["album"] as? [String: Any],
              let songs = album["song"] as? [[String: Any]] else {
            return []
        }
        return songs.compactMap { s in
            guard let id = s["id"] as? String else { return nil }
            let rawTitle = s["title"] as? String ?? "Untitled"
            let cleanedTitle = RemoteTextSanitizer.repairMojibakeIfNeeded(rawTitle)
            let title = cleanedTitle.isEmpty ? "Untitled" : cleanedTitle
            let artist = (s["artist"] as? String).map(RemoteTextSanitizer.repairMojibakeIfNeeded).flatMap { $0.isEmpty ? nil : $0 }
            let albumName = (s["album"] as? String).map(RemoteTextSanitizer.repairMojibakeIfNeeded).flatMap { $0.isEmpty ? nil : $0 }
            let suffix = (s["suffix"] as? String)?.lowercased() ?? "flac"
            let size = (s["size"] as? NSNumber)?.int64Value
            let dur = (s["duration"] as? NSNumber)?.doubleValue
            let coverId = s["coverArt"] as? String
            return RemoteEntry(
                id: "\(sourceId):subsonic:song:\(id)",
                name: "\(title).\(suffix)",
                path: "/song/\(id)",
                isDirectory: false,
                size: size,
                title: title,
                artist: artist,
                album: albumName,
                duration: dur,
                coverURL: coverId.flatMap(coverURLBuilder),
                directStreamURL: streamURLBuilder(id),
                extraId: id
            )
        }
    }

    public func openByteSource(for entry: RemoteEntry) async throws -> AudioByteSource {
        let songId = entry.extraId ?? entry.path.replacingOccurrences(of: "/song/", with: "")
        let streamURL = try buildURL(endpoint: "stream", extraParams: ["id": songId, "format": "raw"])
        let raw = ExpiringURLByteSource(
            identifier: entry.id,
            filenameHint: entry.name,
            url: streamURL,
            knownSize: entry.size,
            session: session
        )
        return CachedAudioByteSource(wrapped: raw, cache: cache)
    }
}

/// Native Jellyfin / Emby music server client streaming lossless original files (`static=true`).
public final class JellyfinSource: RemoteSourceProvider, @unchecked Sendable {
    public let config: RemoteSourceConfig
    private let keychain: KeychainStore
    private let session: URLSession
    private let cache: RemoteStreamCache
    private let lock = NSLock()
    private var accessToken: String?
    private var userId: String?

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

    private func ensureAuthenticated() async throws -> (token: String, userId: String) {
        if let cached: (String, String) = lock.withLock({
            if let t = accessToken, let u = userId { return (t, u) }
            return nil
        }) {
            return cached
        }

        let secret = keychain.get(forKey: config.secretKeyRef) ?? ""
        let base = try baseURL()

        // If username is empty, treat secret directly as Jellyfin API Key
        if config.username.isEmpty && !secret.isEmpty {
            var req = URLRequest(url: base.appendingPathComponent("Users"))
            req.setValue(secret, forHTTPHeaderField: "X-Emby-Token")
            let (data, _) = try await session.data(for: req)
            if let users = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
               let firstId = users.first?["Id"] as? String {
                lock.withLock {
                    accessToken = secret
                    userId = firstId
                }
                return (secret, firstId)
            }
            throw AudioSourceError.authenticationFailed("Jellyfin API Key 无效")
        }

        // Standard Username + Password login
        var req = URLRequest(url: base.appendingPathComponent("Users/AuthenticateByName"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("MediaBrowser Client=\"TapeAmp\", Device=\"Mac\", DeviceId=\"tapeamp-mac\", Version=\"1.0\"", forHTTPHeaderField: "X-Emby-Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "Username": config.username,
            "Pw": secret
        ])
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tok = json["AccessToken"] as? String,
              let user = json["User"] as? [String: Any],
              let uid = user["Id"] as? String else {
            throw AudioSourceError.authenticationFailed("Jellyfin / Emby 登录失败")
        }
        lock.withLock {
            accessToken = tok
            userId = uid
        }
        return (tok, uid)
    }

    public func testConnection() async throws -> String {
        _ = try await ensureAuthenticated()
        let items = try await listDirectory(path: "/")
        return "Jellyfin / Emby 连接成功（发现 \(items.count) 张专辑）"
    }

    public func listDirectory(path: String) async throws -> [RemoteEntry] {
        let auth = try await ensureAuthenticated()
        let base = try baseURL()
        let clean = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        var comps = URLComponents(url: base.appendingPathComponent("Users/\(auth.userId)/Items"), resolvingAgainstBaseURL: false)!
        if clean.isEmpty {
            comps.queryItems = [
                URLQueryItem(name: "IncludeItemTypes", value: "MusicAlbum"),
                URLQueryItem(name: "Recursive", value: "true"),
                URLQueryItem(name: "SortBy", value: "SortName"),
                URLQueryItem(name: "Limit", value: "500")
            ]
        } else {
            let parentId = clean.replacingOccurrences(of: "album/", with: "")
            comps.queryItems = [
                URLQueryItem(name: "ParentId", value: parentId),
                URLQueryItem(name: "IncludeItemTypes", value: "Audio"),
                URLQueryItem(name: "SortBy", value: "IndexNumber,SortName")
            ]
        }

        var req = URLRequest(url: comps.url!)
        req.setValue(auth.token, forHTTPHeaderField: "X-Emby-Token")
        let (data, _) = try await session.data(for: req)

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = json["Items"] as? [[String: Any]] else {
            return []
        }

        return items.compactMap { item in
            guard let id = item["Id"] as? String else { return nil }
            let name = item["Name"] as? String ?? "Untitled"
            let type = item["Type"] as? String ?? ""
            let artist = (item["Artists"] as? [String])?.first ?? (item["AlbumArtist"] as? String)
            let album = item["Album"] as? String
            let ticks = (item["RunTimeTicks"] as? NSNumber)?.doubleValue
            let dur = ticks.map { $0 / 10_000_000.0 }
            let coverURL = base.appendingPathComponent("Items/\(id)/Images/Primary")

            if type == "MusicAlbum" {
                return RemoteEntry(
                    id: "\(config.id):jf:album:\(id)",
                    name: artist.map { "\($0) - \(name)" } ?? name,
                    path: "/album/\(id)",
                    isDirectory: true,
                    artist: artist,
                    album: name,
                    coverURL: coverURL,
                    extraId: id
                )
            } else {
                let container = (item["Container"] as? String) ?? "flac"
                var streamComps = URLComponents(url: base.appendingPathComponent("Audio/\(id)/stream"), resolvingAgainstBaseURL: false)!
                streamComps.queryItems = [
                    URLQueryItem(name: "static", value: "true"),
                    URLQueryItem(name: "api_key", value: auth.token)
                ]
                return RemoteEntry(
                    id: "\(config.id):jf:audio:\(id)",
                    name: "\(name).\(container)",
                    path: "/audio/\(id)",
                    isDirectory: false,
                    title: name,
                    artist: artist,
                    album: album,
                    duration: dur,
                    coverURL: coverURL,
                    directStreamURL: streamComps.url,
                    extraId: id
                )
            }
        }
    }

    public func openByteSource(for entry: RemoteEntry) async throws -> AudioByteSource {
        let auth = try await ensureAuthenticated()
        guard let url = entry.directStreamURL else {
            throw AudioSourceError.notFound("Jellyfin 音频流地址缺失")
        }
        let raw = ExpiringURLByteSource(
            identifier: entry.id,
            filenameHint: entry.name,
            url: url,
            headers: ["X-Emby-Token": auth.token],
            knownSize: entry.size,
            session: session
        )
        return CachedAudioByteSource(wrapped: raw, cache: cache)
    }
}
