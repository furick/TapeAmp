import Foundation
import JavaScriptCore
import CommonCrypto
import CryptoKit
import TapeAmpSources
import TapeAmpLibrary

public enum PluginHostError: Error, LocalizedError {
    case pluginNotFound(String)
    case pluginDisabled(String)
    case domainNotAllowed(String, String)
    case scriptError(String)
    case invalidResponse(String)

    public var errorDescription: String? {
        switch self {
        case .pluginNotFound(let id): return "未找到插件: \(id)"
        case .pluginDisabled(let id): return "插件未启用: \(id)"
        case .domainNotAllowed(let plugin, let host): return "安全拦截：插件 \(plugin) 未声明允许访问域名 \(host)"
        case .scriptError(let msg): return "插件脚本错误: \(msg)"
        case .invalidResponse(let msg): return "插件返回数据格式无效: \(msg)"
        }
    }
}

/// Ultra-lightweight macOS native JavaScriptCore plugin runtime:
/// - Lazy-loads JSContext only when actively used; `unloadIdleContexts()` drops RAM back to 0 MB when panels close!
/// - Strictly enforces `manifest.json` `allowedDomains` sandbox on every HTTP call
/// - Provides native CommonCrypto/CryptoKit AES-CBC, MD5, SHA256 & Keychain-backed secure storage
/// - Supports all 5 extension points: inspectorTab, metadataProvider, cloudSource, trackAction, skinPack
public final class PluginHost: @unchecked Sendable {
    public let userPluginsDirectory: URL
    public let builtInPluginsDirectories: [URL]
    private let database: LibraryDatabase
    private let keychain: KeychainStore
    private let session: URLSession
    private let userDefaults: UserDefaults

    private let lock = NSLock()
    private var plugins: [String: InstalledPlugin] = [:]
    private var activeContexts: [String: (vm: JSVirtualMachine, ctx: JSContext, lastUsed: Date)] = [:]
    private var pluginQueues: [String: DispatchQueue] = [:]
    private let enabledStateKey = "com.tapeamp.plugins.enabledMap.v1"

    public init(
        database: LibraryDatabase,
        userPluginsDirectory: URL? = nil,
        builtInPluginsDirectories: [URL] = [],
        keychain: KeychainStore = .shared,
        session: URLSession = .shared,
        userDefaults: UserDefaults = .standard
    ) {
        self.database = database
        self.keychain = keychain
        self.session = session
        self.userDefaults = userDefaults

        if let userDir = userPluginsDirectory {
            self.userPluginsDirectory = userDir
        } else {
            let appSup = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.userPluginsDirectory = appSup.appendingPathComponent("TapeAmp/Plugins", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: self.userPluginsDirectory, withIntermediateDirectories: true)

        var dirs = builtInPluginsDirectories
        if let resURL = Bundle.main.resourceURL?.appendingPathComponent("Plugins", isDirectory: true) {
            dirs.append(resURL)
        }
        // Also discover repository-local Plugins/ directory when running via `swift run`
        let cwdPlugins = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Plugins", isDirectory: true)
        if FileManager.default.fileExists(atPath: cwdPlugins.path) {
            dirs.append(cwdPlugins)
        }
        self.builtInPluginsDirectories = dirs
        reloadPlugins()
    }

    // MARK: - Discovery, Enable/Disable & Zero-Memory Teardown

    public func reloadPlugins() {
        let enabledMap = userDefaults.dictionary(forKey: enabledStateKey) as? [String: Bool] ?? [:]
        var discovered: [String: InstalledPlugin] = [:]

        for dir in builtInPluginsDirectories {
            scanPluginDirectory(dir, isBuiltIn: true, enabledMap: enabledMap, into: &discovered)
        }
        // User plugins override built-in plugins with same ID (hot-patching without recompiling!)
        scanPluginDirectory(userPluginsDirectory, isBuiltIn: false, enabledMap: enabledMap, into: &discovered)

        lock.lock()
        plugins = discovered
        activeContexts.removeAll()
        lock.unlock()
    }

    private func scanPluginDirectory(_ root: URL, isBuiltIn: Bool, enabledMap: [String: Bool], into out: inout [String: InstalledPlugin]) {
        guard let children = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey]) else { return }
        for child in children {
            let manifestURL = child.appendingPathComponent("manifest.json")
            guard let data = try? Data(contentsOf: manifestURL),
                  let manifest = try? JSONDecoder().decode(PluginManifest.self, from: data) else {
                continue
            }
            let enabled = enabledMap[manifest.id] ?? (manifest.defaultEnabled ?? true)
            out[manifest.id] = InstalledPlugin(manifest: manifest, directoryURL: child, isBuiltIn: isBuiltIn, isEnabled: enabled)
        }
    }

    public func listPlugins() -> [InstalledPlugin] {
        lock.lock()
        defer { lock.unlock() }
        return plugins.values.sorted { $0.manifest.name < $1.manifest.name }
    }

    public func plugins(supporting point: PluginExtensionPoint) -> [InstalledPlugin] {
        listPlugins().filter { $0.isEnabled && $0.manifest.extensionPoints.contains(point) }
    }

    public func setPluginEnabled(_ id: String, enabled: Bool) {
        lock.lock()
        guard var p = plugins[id] else { lock.unlock(); return }
        p.isEnabled = enabled
        plugins[id] = p
        if !enabled {
            activeContexts.removeValue(forKey: id)
        }
        var map = userDefaults.dictionary(forKey: enabledStateKey) as? [String: Bool] ?? [:]
        map[id] = enabled
        lock.unlock()
        userDefaults.set(map, forKey: enabledStateKey)
    }

    /// Installs a plugin folder into `~/Library/Application Support/TapeAmp/Plugins/`.
    public func installPluginFolder(from sourceURL: URL) throws -> InstalledPlugin {
        let manifestURL = sourceURL.appendingPathComponent("manifest.json")
        let data = try Data(contentsOf: manifestURL)
        let manifest = try JSONDecoder().decode(PluginManifest.self, from: data)
        let dest = userPluginsDirectory.appendingPathComponent(manifest.id, isDirectory: true)
        let fm = FileManager.default
        if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
        try fm.copyItem(at: sourceURL, to: dest)
        reloadPlugins()
        guard let installed = listPlugins().first(where: { $0.id == manifest.id }) else {
            throw PluginHostError.pluginNotFound(manifest.id)
        }
        return installed
    }

    /// Immediately unloads all JSContexts to reclaim 100% of plugin memory when main window or panel closes.
    public func unloadIdleContexts(olderThan seconds: TimeInterval = 0) {
        lock.lock()
        defer { lock.unlock() }
        if seconds <= 0 {
            activeContexts.removeAll()
        } else {
            let cutoff = Date().addingTimeInterval(-seconds)
            activeContexts = activeContexts.filter { $0.value.lastUsed >= cutoff }
        }
    }

    public func activeContextCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return activeContexts.count
    }

    // MARK: - Domain Whitelist Sandbox Verification

    public static func isURLAllowed(_ url: URL, allowedDomains: [String]) -> Bool {
        guard let host = url.host?.lowercased(), !host.isEmpty else { return false }
        for pattern in allowedDomains {
            let clean = pattern.lowercased().trimmingCharacters(in: .whitespaces)
            if clean == host { return true }
            if clean.hasPrefix("*.") {
                let suffix = String(clean.dropFirst(1)) // ".music.163.com"
                if host.hasSuffix(suffix) || host == String(clean.dropFirst(2)) {
                    return true
                }
            }
        }
        return false
    }

    // MARK: - Core JS Invocation Engine

    /// Invokes a named function on `globalThis.TapeAmpPlugin.<method>(argJSON)` on a background queue,
    /// returning the JSON-decoded response cleanly without touching MainActor!
    public func callJSON<T: Decodable>(
        pluginId: String,
        method: String,
        payload: [String: Any] = [:]
    ) async throws -> T {
        let jsonStr = try await callRawJSON(pluginId: pluginId, method: method, payload: payload)
        guard let data = jsonStr.data(using: .utf8) else {
            throw PluginHostError.invalidResponse("UTF-8 编码错误")
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw PluginHostError.invalidResponse("\(error.localizedDescription) | raw: \(jsonStr.prefix(200))")
        }
    }

    private func serialQueue(for pluginId: String) -> DispatchQueue {
        lock.lock()
        defer { lock.unlock() }
        if let q = pluginQueues[pluginId] { return q }
        let q = DispatchQueue(label: "com.tapeamp.plugin.\(pluginId)", qos: .userInitiated)
        pluginQueues[pluginId] = q
        return q
    }

    public func callRawJSON(
        pluginId: String,
        method: String,
        payload: [String: Any] = [:]
    ) async throws -> String {
        let q = serialQueue(for: pluginId)
        return try await withCheckedThrowingContinuation { cont in
            q.async {
                do {
                    let result = try self.executeSync(pluginId: pluginId, method: method, payload: payload)
                    cont.resume(returning: result)
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    private func executeSync(pluginId: String, method: String, payload: [String: Any]) throws -> String {
        let plugin = try requireEnabledPlugin(pluginId)
        let ctx = try getOrCreateContext(for: plugin)

        var jsExceptionMessage: String?
        ctx.exceptionHandler = { _, exc in
            jsExceptionMessage = exc?.toString() ?? "Unknown JS Exception"
        }

        let payloadData = try JSONSerialization.data(withJSONObject: payload)
        let payloadStr = String(data: payloadData, encoding: .utf8) ?? "{}"

        guard let pluginObj = ctx.objectForKeyedSubscript("TapeAmpPlugin"), !pluginObj.isUndefined else {
            throw PluginHostError.scriptError("插件未导出 globalThis.TapeAmpPlugin 对象")
        }
        guard let fn = pluginObj.objectForKeyedSubscript(method), !fn.isUndefined else {
            throw PluginHostError.scriptError("插件未实现方法 \(method)")
        }

        let argObj = ctx.evaluateScript("JSON.parse")!.call(withArguments: [payloadStr])!
        let ret = fn.call(withArguments: [argObj])

        if let err = jsExceptionMessage {
            throw PluginHostError.scriptError(err)
        }
        guard let ret, !ret.isUndefined, !ret.isNull else {
            return "{}"
        }
        if ret.isString {
            return ret.toString()
        }
        let serialized = ctx.evaluateScript("JSON.stringify")!.call(withArguments: [ret])!
        return serialized.toString() ?? "{}"
    }

    private func requireEnabledPlugin(_ id: String) throws -> InstalledPlugin {
        lock.lock()
        defer { lock.unlock() }
        guard let p = plugins[id] else { throw PluginHostError.pluginNotFound(id) }
        guard p.isEnabled else { throw PluginHostError.pluginDisabled(id) }
        return p
    }

    private func getOrCreateContext(for plugin: InstalledPlugin) throws -> JSContext {
        lock.lock()
        if var existing = activeContexts[plugin.id] {
            existing.lastUsed = Date()
            activeContexts[plugin.id] = existing
            lock.unlock()
            return existing.ctx
        }
        lock.unlock()

        let vm = JSVirtualMachine()!
        let ctx = JSContext(virtualMachine: vm)!
        injectHostBridge(into: ctx, plugin: plugin)

        let entryURL = plugin.directoryURL.appendingPathComponent(plugin.manifest.entry)
        let script = try String(contentsOf: entryURL, encoding: .utf8)
        var loadError: String?
        ctx.exceptionHandler = { _, exc in
            loadError = exc?.toString()
        }
        ctx.evaluateScript(script, withSourceURL: entryURL)
        if let loadError {
            throw PluginHostError.scriptError("加载 \(plugin.id) 失败: \(loadError)")
        }

        lock.lock()
        activeContexts[plugin.id] = (vm, ctx, Date())
        lock.unlock()
        return ctx
    }

    // MARK: - Sandboxed Host Bridge APIs (HTTP + CommonCrypto + Keychain + SQLite Cache)

    private func injectHostBridge(into ctx: JSContext, plugin: InstalledPlugin) {
        let pluginId = plugin.id
        let allowedDomains = plugin.manifest.allowedDomains
        let db = self.database
        let kc = self.keychain
        let urlSession = self.session

        // 1. Sandboxed synchronous HTTP client enforcing allowedDomains whitelist!
        let httpFetch: @convention(block) (String, [String: Any]?) -> [String: Any] = { urlStr, opts in
            guard let url = URL(string: urlStr) else {
                return ["ok": false, "status": 0, "error": "Invalid URL"]
            }
            guard PluginHost.isURLAllowed(url, allowedDomains: allowedDomains) else {
                return ["ok": false, "status": 403, "error": "Domain not allowed by plugin manifest: \(url.host ?? "")"]
            }

            var req = URLRequest(url: url)
            req.httpMethod = (opts?["method"] as? String) ?? "GET"
            req.timeoutInterval = (opts?["timeout"] as? Double) ?? 15.0
            if let headers = opts?["headers"] as? [String: String] {
                for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
            }
            if let bodyStr = opts?["body"] as? String {
                req.httpBody = bodyStr.data(using: .utf8)
            }

            let sem = DispatchSemaphore(value: 0)
            var outDict: [String: Any] = ["ok": false, "status": 0, "body": "", "headers": [String: String]()]

            urlSession.dataTask(with: req) { data, resp, err in
                if let err {
                    outDict["error"] = err.localizedDescription
                } else if let http = resp as? HTTPURLResponse {
                    outDict["status"] = http.statusCode
                    outDict["ok"] = (200...299).contains(http.statusCode)
                    if let d = data {
                        outDict["body"] = String(data: d, encoding: .utf8) ?? String(data: d, encoding: .isoLatin1) ?? ""
                    }
                    var respHeaders: [String: String] = [:]
                    for (k, v) in http.allHeaderFields {
                        respHeaders[String(describing: k).lowercased()] = String(describing: v)
                    }
                    outDict["headers"] = respHeaders
                }
                sem.signal()
            }.resume()
            sem.wait()
            return outDict
        }

        // 2. Native CommonCrypto AES-128-CBC (Base64 out) + MD5 + SHA256 + Base64
        let aesCbcEncryptBase64: @convention(block) (String, String, String) -> String = { plaintext, keyStr, ivStr in
            Self.aes128CBCEncrypt(plaintext: plaintext, key: keyStr, iv: ivStr) ?? ""
        }
        let md5Hex: @convention(block) (String) -> String = { input in
            Insecure.MD5.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        let sha256Hex: @convention(block) (String) -> String = { input in
            SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        let base64Decode: @convention(block) (String) -> String = { input in
            guard let data = Data(base64Encoded: input, options: [.ignoreUnknownCharacters]) else { return "" }
            return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        }

        // 3. Keychain-backed plugin-scoped secure storage (e.g. NetEase MUSIC_U, Cloud Drive tokens)
        let secureGet: @convention(block) (String) -> String = { key in
            kc.get(forKey: "plugin.\(pluginId).\(key)") ?? ""
        }
        let secureSet: @convention(block) (String, String) -> Bool = { key, val in
            if val.isEmpty { return kc.delete(forKey: "plugin.\(pluginId).\(key)") }
            return kc.set(val, forKey: "plugin.\(pluginId).\(key)")
        }

        // 4. SQLite TTL cache scoped to plugin
        let cacheGet: @convention(block) (String) -> String = { key in
            db.getCacheValue(forKey: "plugin.\(pluginId).\(key)") ?? ""
        }
        let cacheSet: @convention(block) (String, String, Double) -> Void = { key, val, ttl in
            db.setCacheValue(val, forKey: "plugin.\(pluginId).\(key)", ttlSeconds: ttl)
        }

        let hostObj = JSValue(newObjectIn: ctx)!
        hostObj.setObject(unsafeBitCast(httpFetch, to: AnyObject.self), forKeyedSubscript: "fetch" as NSString)
        hostObj.setObject(unsafeBitCast(aesCbcEncryptBase64, to: AnyObject.self), forKeyedSubscript: "aes128CbcEncrypt" as NSString)
        hostObj.setObject(unsafeBitCast(md5Hex, to: AnyObject.self), forKeyedSubscript: "md5" as NSString)
        hostObj.setObject(unsafeBitCast(sha256Hex, to: AnyObject.self), forKeyedSubscript: "sha256" as NSString)
        hostObj.setObject(unsafeBitCast(base64Decode, to: AnyObject.self), forKeyedSubscript: "base64Decode" as NSString)
        hostObj.setObject(unsafeBitCast(secureGet, to: AnyObject.self), forKeyedSubscript: "secureGet" as NSString)
        hostObj.setObject(unsafeBitCast(secureSet, to: AnyObject.self), forKeyedSubscript: "secureSet" as NSString)
        hostObj.setObject(unsafeBitCast(cacheGet, to: AnyObject.self), forKeyedSubscript: "cacheGet" as NSString)
        hostObj.setObject(unsafeBitCast(cacheSet, to: AnyObject.self), forKeyedSubscript: "cacheSet" as NSString)
        ctx.setObject(hostObj, forKeyedSubscript: "tapeamp" as NSString)
    }

    public static func aes128CBCEncrypt(plaintext: String, key: String, iv: String) -> String? {
        guard let data = plaintext.data(using: .utf8),
              let keyData = key.data(using: .utf8),
              let ivData = iv.data(using: .utf8),
              keyData.count == kCCKeySizeAES128,
              ivData.count == kCCBlockSizeAES128 else {
            return nil
        }

        let outCap = data.count + kCCBlockSizeAES128
        var outBytes = Data(count: outCap)
        var numEncrypted: size_t = 0

        let status = outBytes.withUnsafeMutableBytes { outPtr in
            data.withUnsafeBytes { inPtr in
                keyData.withUnsafeBytes { keyPtr in
                    ivData.withUnsafeBytes { ivPtr in
                        CCCrypt(
                            CCOperation(kCCEncrypt),
                            CCAlgorithm(kCCAlgorithmAES),
                            CCOptions(kCCOptionPKCS7Padding),
                            keyPtr.baseAddress, kCCKeySizeAES128,
                            ivPtr.baseAddress,
                            inPtr.baseAddress, data.count,
                            outPtr.baseAddress, outCap,
                            &numEncrypted
                        )
                    }
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        outBytes.count = numEncrypted
        return outBytes.base64EncodedString()
    }

    // MARK: - High-Level Typed Extension Point Callers

    public func fetchComments(
        pluginId: String,
        trackId: String,
        title: String,
        artist: String,
        album: String,
        duration: Double,
        overrideSongId: String? = nil,
        page: Int = 1
    ) async throws -> PluginCommentFeedResponse {
        var payload: [String: Any] = [
            "trackId": trackId,
            "title": title,
            "artist": artist,
            "album": album,
            "duration": duration,
            "page": page
        ]
        if let sid = overrideSongId { payload["overrideSongId"] = sid }
        return try await callJSON(pluginId: pluginId, method: "fetchComments", payload: payload)
    }

    public func startQRLogin(pluginId: String) async throws -> PluginQRLoginStart {
        try await callJSON(pluginId: pluginId, method: "startQRLogin", payload: [:])
    }

    public func pollQRLogin(pluginId: String, unikey: String) async throws -> PluginQRLoginPoll {
        try await callJSON(pluginId: pluginId, method: "pollQRLogin", payload: ["unikey": unikey])
    }

    public func logoutPlugin(pluginId: String) async throws {
        _ = try await callRawJSON(pluginId: pluginId, method: "logout", payload: [:])
    }

    public func toggleCommentLike(pluginId: String, songId: String, commentId: String, like: Bool) async throws -> Bool {
        struct Resp: Decodable { let ok: Bool }
        let r: Resp = try await callJSON(pluginId: pluginId, method: "toggleLike", payload: [
            "songId": songId,
            "commentId": commentId,
            "like": like
        ])
        return r.ok
    }

    public func postComment(pluginId: String, songId: String, content: String, replyToCommentId: String? = nil) async throws -> Bool {
        struct Resp: Decodable { let ok: Bool }
        var payload: [String: Any] = ["songId": songId, "content": content]
        if let rid = replyToCommentId { payload["replyToCommentId"] = rid }
        let r: Resp = try await callJSON(pluginId: pluginId, method: "postComment", payload: payload)
        return r.ok
    }

    /// Creates OnlineMetadataScraperProvider adapters for all enabled `metadataProvider` plugins (feeds directly into MusicTag!).
    public func makeMetadataScrapers() -> [OnlineMetadataScraperProvider] {
        plugins(supporting: .metadataProvider).map { plugin in
            JSPluginMetadataScraper(pluginId: plugin.id, providerName: plugin.manifest.name, host: self)
        }
    }

    /// Creates a RemoteSourceProvider adapter for a `.cloudPlugin` RemoteSourceConfig (Alipan / Quark / Baidu / etc.).
    public func makeCloudSourceProvider(for config: RemoteSourceConfig, cache: RemoteStreamCache = .shared) -> RemoteSourceProvider? {
        guard let pid = config.pluginId else { return nil }
        return JSPluginCloudSourceProvider(config: config, pluginId: pid, host: self, cache: cache)
    }
}

/// Bridges any JS `metadataProvider` plugin into MusicTag's BatchTagEngine.
private final class JSPluginMetadataScraper: OnlineMetadataScraperProvider, @unchecked Sendable {
    let pluginId: String
    var providerId: String { pluginId }
    let providerName: String
    let host: PluginHost

    init(pluginId: String, providerName: String, host: PluginHost) {
        self.pluginId = pluginId
        self.providerName = providerName
        self.host = host
    }

    private struct CandidateDTO: Decodable {
        let title: String
        let artist: String
        let album: String?
        let albumArtist: String?
        let year: Int?
        let genre: String?
        let trackNumber: Int?
        let discNumber: Int?
        let coverURL: String?
        let syncedLyrics: String?
        let duration: Double?
        let confidence: Double?
    }
    private struct RespDTO: Decodable { let candidates: [CandidateDTO] }

    func search(title: String, artist: String, album: String, duration: Double) async -> [OnlineMetadataCandidate] {
        await search(title: title, artist: artist, album: album, duration: duration, mode: .all)
    }

    func search(title: String, artist: String, album: String, duration: Double, mode: ScrapeScope) async -> [OnlineMetadataCandidate] {
        guard let resp: RespDTO = try? await host.callJSON(pluginId: pluginId, method: "searchMetadata", payload: [
            "title": title, "artist": artist, "album": album, "duration": duration, "mode": mode.rawValue
        ]) else {
            return []
        }
        return resp.candidates.map { c in
            OnlineMetadataCandidate(
                sourceName: providerName,
                title: c.title,
                artist: c.artist,
                album: c.album ?? "",
                albumArtist: c.albumArtist ?? "",
                year: c.year ?? 0,
                genre: c.genre ?? "",
                trackNumber: c.trackNumber ?? 0,
                discNumber: c.discNumber ?? 0,
                duration: c.duration ?? 0,
                coverURL: c.coverURL.flatMap(URL.init(string:)),
                syncedLyrics: c.syncedLyrics,
                confidence: c.confidence ?? 0.75
            )
        }
    }
}

/// Bridges any JS `cloudSource` plugin (阿里云盘 / 夸克网盘 / 百度网盘) directly into TapeAmpSources' RemoteSourceProvider!
public final class JSPluginCloudSourceProvider: RemoteSourceProvider, @unchecked Sendable {
    public let config: RemoteSourceConfig
    public let pluginId: String
    private let host: PluginHost
    private let cache: RemoteStreamCache
    private let keychain: KeychainStore

    public init(
        config: RemoteSourceConfig,
        pluginId: String,
        host: PluginHost,
        cache: RemoteStreamCache = .shared,
        keychain: KeychainStore = .shared
    ) {
        self.config = config
        self.pluginId = pluginId
        self.host = host
        self.cache = cache
        self.keychain = keychain
    }

    private func authCredential() -> String {
        keychain.get(forKey: config.secretKeyRef) ?? ""
    }

    public func testConnection() async throws -> String {
        struct Resp: Decodable { let ok: Bool; let message: String? }
        let r: Resp = try await host.callJSON(pluginId: pluginId, method: "testConnection", payload: [
            "sourceId": config.id,
            "credential": authCredential(),
            "rootPath": config.rootPath
        ])
        guard r.ok else {
            throw AudioSourceError.authenticationFailed(r.message ?? "云盘连接或授权验证失败")
        }
        return r.message ?? "云盘连接成功"
    }

    public func listDirectory(path: String) async throws -> [RemoteEntry] {
        struct Resp: Decodable { let entries: [PluginCloudEntryDTO]; let error: String? }
        let r: Resp = try await host.callJSON(pluginId: pluginId, method: "listDirectory", payload: [
            "sourceId": config.id,
            "credential": authCredential(),
            "path": path
        ])
        if let err = r.error, !err.isEmpty {
            throw AudioSourceError.protocolError(err)
        }
        return r.entries.compactMap { dto in
            let entry = RemoteEntry(
                id: "\(config.id):cloud:\(dto.id)",
                name: dto.name,
                path: dto.path,
                isDirectory: dto.isDirectory,
                size: dto.size,
                coverURL: dto.coverURL.flatMap(URL.init(string:)),
                extraId: dto.id
            )
            return (entry.isDirectory || entry.isSupportedAudioFile) ? entry : nil
        }
    }

    public func openByteSource(for entry: RemoteEntry) async throws -> AudioByteSource {
        let raw = ExpiringURLByteSource(
            identifier: entry.id,
            filenameHint: entry.name,
            knownSize: entry.size
        ) { [self] in
            let dto: PluginCloudStreamDTO = try await self.host.callJSON(
                pluginId: self.pluginId,
                method: "resolveStreamURL",
                payload: [
                    "sourceId": self.config.id,
                    "credential": self.authCredential(),
                    "fileId": entry.extraId ?? entry.id,
                    "path": entry.path
                ]
            )
            guard let url = URL(string: dto.url) else {
                throw AudioSourceError.invalidURL(dto.url)
            }
            let exp = dto.expiresInSeconds.map { Date().addingTimeInterval($0) } ?? Date().addingTimeInterval(600)
            return ResolvedStreamURL(
                url: url,
                headers: dto.headers ?? [:],
                expiresAt: exp,
                totalSize: dto.size ?? entry.size
            )
        }
        return CachedAudioByteSource(wrapped: raw, cache: cache)
    }
}
