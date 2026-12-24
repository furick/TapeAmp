import Foundation
import CAudioBridge

/// Native NAS SFTP source backed by Homebrew libssh (`CAudioBridge/SFTPBridge.c`).
/// Supports password, keyboard-interactive & SSH private key authentication, pooled directory browsing,
/// 1.5s offline fast-fail pre-check, and random-access lossless streaming.
public final class SFTPSource: RemoteSourceProvider, @unchecked Sendable {
    public let config: RemoteSourceConfig
    private let keychain: KeychainStore
    private let cache: RemoteStreamCache
    private let metaLock = NSLock()
    private var pooledMetaSession: OpaquePointer?

    public init(config: RemoteSourceConfig, keychain: KeychainStore = .shared, cache: RemoteStreamCache = .shared) {
        self.config = config
        self.keychain = keychain
        self.cache = cache
    }

    deinit {
        closePooledMetaSession()
    }

    public func closePooledMetaSession() {
        metaLock.withLock {
            if let s = pooledMetaSession {
                pd_sftp_disconnect(s)
                pooledMetaSession = nil
            }
        }
    }

    private func resolvedHostAndPort() -> (host: String, port: Int) {
        let host = config.host.isEmpty ? (URL(string: config.endpointURL)?.host ?? config.endpointURL) : config.host
        let port = config.port > 0 ? config.port : 22
        return (host.trimmingCharacters(in: .whitespacesAndNewlines), port)
    }

    private func ensureTCPReachable() async throws {
        let (host, port) = resolvedHostAndPort()
        guard !host.isEmpty else {
            throw AudioSourceError.invalidURL("SFTP 主机地址不能为空")
        }
        let ok = await SourceReachabilityMonitor.shared.quickTCPProbe(
            host: host,
            port: UInt16(clamping: port),
            timeoutSeconds: 1.5
        )
        if !ok {
            closePooledMetaSession()
            throw AudioSourceError.unreachableOffline("SFTP 主机 \(host):\(port) 离线或端口不可达")
        }
    }

    private func connectSession() throws -> OpaquePointer {
        let (host, port) = resolvedHostAndPort()
        let password = keychain.get(forKey: config.secretKeyRef)
        let keyPath = config.privateKeyPath.isEmpty ? nil : config.privateKeyPath
        var errBuf = [CChar](repeating: 0, count: 256)

        guard let sess = pd_sftp_connect(host, Int32(port), config.username, password, keyPath, &errBuf, errBuf.count) else {
            let msg = String(cString: errBuf)
            throw AudioSourceError.authenticationFailed(msg.isEmpty ? "SFTP 连接失败" : msg)
        }
        return sess
    }

    public func testConnection() async throws -> String {
        let items = try await listDirectory(path: config.rootPath)
        let (host, _) = resolvedHostAndPort()
        return "SFTP 连接成功（\(host)，发现 \(items.count) 项）"
    }

    public func listDirectory(path: String) async throws -> [RemoteEntry] {
        try await ensureTCPReachable()
        return try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let target = path.isEmpty ? "/" : path
                    let maxEntries = 2048
                    var rawEntries = [PDSFTPEntry](repeating: PDSFTPEntry(), count: maxEntries)

                    // Reuse pooled metadata session with transparent reconnect on stale handle
                    let count: Int32 = try self.metaLock.withLock {
                        if let existing = self.pooledMetaSession {
                            let c = pd_sftp_list_dir(existing, target, &rawEntries, Int32(maxEntries))
                            if c >= 0 { return c }
                            pd_sftp_disconnect(existing)
                            self.pooledMetaSession = nil
                        }
                        let fresh = try self.connectSession()
                        let c = pd_sftp_list_dir(fresh, target, &rawEntries, Int32(maxEntries))
                        if c < 0 {
                            pd_sftp_disconnect(fresh)
                            throw AudioSourceError.ioFailed("无法列出 SFTP 目录: \(target)")
                        }
                        self.pooledMetaSession = fresh
                        return c
                    }

                    let cleanParent = target == "/" ? "" : target.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    var entries: [RemoteEntry] = []
                    for i in 0..<Int(count) {
                        var item = rawEntries[i]
                        let name = withUnsafePointer(to: &item.name) {
                            $0.withMemoryRebound(to: CChar.self, capacity: 512) { String(cString: $0) }
                        }
                        if name.hasPrefix(".") { continue }
                        let fullPath = cleanParent.isEmpty ? "/\(name)" : "/\(cleanParent)/\(name)"
                        let entry = RemoteEntry(
                            id: "\(self.config.id):sftp:\(fullPath)",
                            name: name,
                            path: fullPath,
                            isDirectory: item.is_directory,
                            size: Int64(item.size),
                            modifiedAt: item.mtime > 0 ? Date(timeIntervalSince1970: TimeInterval(item.mtime)) : nil
                        )
                        if entry.isDirectory || entry.isSupportedAudioFile {
                            entries.append(entry)
                        }
                    }
                    entries.sort {
                        if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
                        return $0.name.localizedStandardCompare($1.name) == .orderedAscending
                    }
                    cont.resume(returning: entries)
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    public func openByteSource(for entry: RemoteEntry) async throws -> AudioByteSource {
        try await ensureTCPReachable()
        let raw = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<SFTPByteSource, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let sess = try self.connectSession()
                    var sz: UInt64 = UInt64(max(0, entry.size ?? 0))
                    var isDir = false
                    if pd_sftp_stat(sess, entry.path, &sz, &isDir) != 0 {
                        sz = UInt64(max(0, entry.size ?? 0))
                    }
                    guard let file = pd_sftp_open_file(sess, entry.path) else {
                        pd_sftp_disconnect(sess)
                        throw AudioSourceError.notFound("无法打开远程 SFTP 文件: \(entry.path)")
                    }
                    cont.resume(returning: SFTPByteSource(
                        identifier: entry.id,
                        filenameHint: entry.name,
                        totalSize: Int64(sz),
                        session: sess,
                        file: file
                    ))
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
        return CachedAudioByteSource(wrapped: raw, cache: cache)
    }
}

private final class SFTPByteSource: AudioByteSource, @unchecked Sendable {
    let identifier: String
    let filenameHint: String
    let totalSize: Int64?
    let supportsRangeSeek: Bool = true

    private let session: OpaquePointer
    private let file: OpaquePointer
    private let lock = NSLock()

    init(identifier: String, filenameHint: String, totalSize: Int64, session: OpaquePointer, file: OpaquePointer) {
        self.identifier = identifier
        self.filenameHint = filenameHint
        self.totalSize = totalSize > 0 ? totalSize : nil
        self.session = session
        self.file = file
    }

    deinit {
        lock.lock()
        pd_sftp_close_file(file)
        pd_sftp_disconnect(session)
        lock.unlock()
    }

    func read(offset: Int64, length: Int) async throws -> Data {
        guard length > 0 else { return Data() }
        if let total = totalSize, offset >= total {
            return Data()
        }
        return try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                self.lock.lock()
                defer { self.lock.unlock() }
                var buf = Data(count: length)
                let n = buf.withUnsafeMutableBytes { raw -> Int64 in
                    guard let ptr = raw.bindMemory(to: UInt8.self).baseAddress else { return -1 }
                    return pd_sftp_read_at(self.file, UInt64(max(0, offset)), ptr, length)
                }
                if n < 0 {
                    cont.resume(throwing: AudioSourceError.ioFailed("SFTP 读取失败"))
                    return
                }
                if Int(n) < length { buf.count = Int(n) }
                cont.resume(returning: buf)
            }
        }
    }
}
