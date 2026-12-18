import Foundation
import CAudioBridge

/// Native NAS SFTP source backed by Homebrew libssh (`CAudioBridge/SFTPBridge.c`).
/// Supports password & SSH private key authentication, directory browsing, and random-access lossless streaming.
public final class SFTPSource: RemoteSourceProvider, @unchecked Sendable {
    public let config: RemoteSourceConfig
    private let keychain: KeychainStore
    private let cache: RemoteStreamCache

    public init(config: RemoteSourceConfig, keychain: KeychainStore = .shared, cache: RemoteStreamCache = .shared) {
        self.config = config
        self.keychain = keychain
        self.cache = cache
    }

    private func connectSession() throws -> OpaquePointer {
        let host = config.host.isEmpty ? (URL(string: config.endpointURL)?.host ?? config.endpointURL) : config.host
        let port = config.port > 0 ? config.port : 22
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
        return "SFTP 连接成功（\(config.host)，发现 \(items.count) 项）"
    }

    public func listDirectory(path: String) async throws -> [RemoteEntry] {
        try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let sess = try self.connectSession()
                    defer { pd_sftp_disconnect(sess) }

                    let target = path.isEmpty ? "/" : path
                    let maxEntries = 2048
                    var rawEntries = [PDSFTPEntry](repeating: PDSFTPEntry(), count: maxEntries)
                    let count = pd_sftp_list_dir(sess, target, &rawEntries, Int32(maxEntries))
                    if count < 0 {
                        throw AudioSourceError.ioFailed("无法列出 SFTP 目录: \(target)")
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
        let raw = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<SFTPByteSource, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let sess = try self.connectSession()
                    var sz: UInt64 = UInt64(entry.size ?? 0)
                    var isDir = false
                    _ = pd_sftp_stat(sess, entry.path, &sz, &isDir)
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
        self.totalSize = totalSize
        self.session = session
        self.file = file
    }

    deinit {
        pd_sftp_close_file(file)
        pd_sftp_disconnect(session)
    }

    func read(offset: Int64, length: Int) async throws -> Data {
        try await withCheckedThrowingContinuation { cont in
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
