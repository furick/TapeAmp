import Foundation

/// Central manager persisting configured remote sources (NAS, Cloud Drives, Object Storage)
/// and instantiating live RemoteSourceProvider handles (including JS Cloud Drive plugins).
public final class RemoteSourceManager: @unchecked Sendable {
    public typealias CloudPluginProviderFactory = @Sendable (RemoteSourceConfig) -> RemoteSourceProvider?

    private let storageURL: URL
    private let keychain: KeychainStore
    private let cache: RemoteStreamCache
    private let lock = NSLock()
    private var configs: [RemoteSourceConfig] = []
    private var liveProviders: [String: RemoteSourceProvider] = [:]
    private var cloudPluginFactory: CloudPluginProviderFactory?

    public init(storageURL: URL? = nil, keychain: KeychainStore = .shared, cache: RemoteStreamCache = .shared) {
        self.keychain = keychain
        self.cache = cache
        if let url = storageURL {
            self.storageURL = url
        } else {
            let appSup = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            let dir = appSup.appendingPathComponent("TapeAmp", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            self.storageURL = dir.appendingPathComponent("remote_sources.json")
        }
        loadConfigs()
    }

    public func registerCloudPluginFactory(_ factory: @escaping CloudPluginProviderFactory) {
        lock.lock()
        cloudPluginFactory = factory
        liveProviders.removeAll()
        lock.unlock()
    }

    public func allConfigs() -> [RemoteSourceConfig] {
        lock.lock()
        defer { lock.unlock() }
        return configs
    }

    public func config(id: String) -> RemoteSourceConfig? {
        lock.lock()
        defer { lock.unlock() }
        return configs.first { $0.id == id }
    }

    public func upsert(_ config: RemoteSourceConfig, secret: String?) {
        if let secret = secret, !secret.isEmpty {
            keychain.set(secret, forKey: config.secretKeyRef)
        }
        lock.lock()
        if let idx = configs.firstIndex(where: { $0.id == config.id }) {
            configs[idx] = config
        } else {
            configs.append(config)
        }
        liveProviders.removeValue(forKey: config.id)
        let snapshot = configs
        lock.unlock()
        saveConfigs(snapshot)
    }

    public func remove(id: String) {
        lock.lock()
        if let existing = configs.first(where: { $0.id == id }) {
            keychain.delete(forKey: existing.secretKeyRef)
        }
        configs.removeAll { $0.id == id }
        liveProviders.removeValue(forKey: id)
        let snapshot = configs
        lock.unlock()
        saveConfigs(snapshot)
    }

    /// Idempotently records a remote directory path as indexed in the unified library.
    @discardableResult
    public func addIndexedPath(sourceId: String, path: String) -> Bool {
        lock.lock()
        guard let idx = configs.firstIndex(where: { $0.id == sourceId }) else {
            lock.unlock()
            return false
        }
        let added: Bool
        if configs[idx].indexedPaths.contains(path) {
            added = false
        } else {
            configs[idx].indexedPaths.append(path)
            added = true
        }
        let snapshot = configs
        lock.unlock()
        if added {
            saveConfigs(snapshot)
        }
        return added
    }

    public func toggleIndexedPath(sourceId: String, path: String) -> Bool {
        lock.lock()
        guard let idx = configs.firstIndex(where: { $0.id == sourceId }) else {
            lock.unlock()
            return false
        }
        let added: Bool
        if let existingIdx = configs[idx].indexedPaths.firstIndex(of: path) {
            configs[idx].indexedPaths.remove(at: existingIdx)
            added = false
        } else {
            configs[idx].indexedPaths.append(path)
            added = true
        }
        let snapshot = configs
        lock.unlock()
        saveConfigs(snapshot)
        return added
    }

    public func provider(for sourceId: String) -> RemoteSourceProvider? {
        lock.lock()
        if let cached = liveProviders[sourceId] {
            lock.unlock()
            return cached
        }
        guard let cfg = configs.first(where: { $0.id == sourceId }) else {
            lock.unlock()
            return nil
        }
        let factory = cloudPluginFactory
        lock.unlock()

        let created = buildProvider(for: cfg, cloudFactory: factory)
        if let created {
            lock.lock()
            liveProviders[sourceId] = created
            lock.unlock()
        }
        return created
    }

    public func provider(for config: RemoteSourceConfig) -> RemoteSourceProvider? {
        lock.lock()
        let factory = cloudPluginFactory
        lock.unlock()
        return buildProvider(for: config, cloudFactory: factory)
    }

    /// Runs a self-contained connection test using this manager's own Keychain store
    /// and automatically cleans up temporary secrets and newly-created NetFS mounts afterward.
    public func testConnection(for config: RemoteSourceConfig, secret: String?) async throws -> String {
        if let secret, !secret.isEmpty {
            keychain.set(secret, forKey: config.secretKeyRef)
        }
        defer {
            keychain.delete(forKey: config.secretKeyRef)
        }
        guard let prov = provider(for: config) else {
            throw AudioSourceError.protocolError("无法创建音源驱动")
        }
        defer {
            if let netfs = prov as? NetFSMountSource {
                _ = netfs.unmountIfOwned()
            }
        }
        return try await prov.testConnection()
    }

    private func buildProvider(for config: RemoteSourceConfig, cloudFactory: CloudPluginProviderFactory?) -> RemoteSourceProvider? {
        switch config.kind {
        case .smb, .nfs:
            return NetFSMountSource(config: config, keychain: keychain)
        case .dlna:
            return DLNABrowserSource(config: config, cache: cache)
        case .webdav:
            return WebDAVSource(config: config, keychain: keychain, cache: cache)
        case .openlist:
            return OpenListSource(config: config, keychain: keychain, cache: cache)
        case .subsonic:
            return SubsonicSource(config: config, keychain: keychain, cache: cache)
        case .jellyfin:
            return JellyfinSource(config: config, keychain: keychain, cache: cache)
        case .sftp:
            return SFTPSource(config: config, keychain: keychain, cache: cache)
        case .s3:
            return S3StorageSource(config: config, keychain: keychain, cache: cache)
        case .cloudPlugin:
            return cloudFactory?(config)
        }
    }

    private func loadConfigs() {
        guard let data = try? Data(contentsOf: storageURL),
              let decoded = try? JSONDecoder().decode([RemoteSourceConfig].self, from: data) else {
            return
        }
        lock.lock()
        configs = decoded
        lock.unlock()
    }

    private func saveConfigs(_ snapshot: [RemoteSourceConfig]) {
        if let data = try? JSONEncoder().encode(snapshot) {
            try? data.write(to: storageURL, options: .atomic)
        }
    }
}
