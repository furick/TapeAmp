import Foundation
import NetFS

/// Native macOS kernel-level SMB2/3 and NFS NAS source backed by Apple's NetFS.framework.
/// Mounts shares cleanly under user permissions (no root needed), stores credentials in Keychain,
/// and leverages macOS kernel SMB3 multichannel / NFS page-cache for instant lossless seeking.
public final class NetFSMountSource: RemoteSourceProvider, @unchecked Sendable {
    public let config: RemoteSourceConfig
    private let keychain: KeychainStore
    private let mountRoot: URL
    private let lock = NSLock()
    private var mountedLocalURL: URL?

    public init(config: RemoteSourceConfig, keychain: KeychainStore = .shared) {
        self.config = config
        self.keychain = keychain
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        self.mountRoot = caches.appendingPathComponent("TapeAmp/Mounts/\(config.id)", isDirectory: true)
    }

    public func ensureMounted() async throws -> URL {
        lock.lock()
        if let existing = mountedLocalURL, FileManager.default.fileExists(atPath: existing.path) {
            // Verify mount is still responsive
            if (try? FileManager.default.contentsOfDirectory(atPath: existing.path)) != nil {
                lock.unlock()
                return existing
            }
        }
        lock.unlock()

        // If user pointed directly at an already mounted /Volumes path, use it directly
        if config.endpointURL.hasPrefix("/") && FileManager.default.fileExists(atPath: config.endpointURL) {
            let url = URL(fileURLWithPath: config.endpointURL)
            lock.lock(); mountedLocalURL = url; lock.unlock()
            return url
        }

        guard let shareURL = URL(string: config.endpointURL) else {
            throw AudioSourceError.invalidURL(config.endpointURL)
        }

        try? FileManager.default.createDirectory(at: mountRoot, withIntermediateDirectories: true)

        let password = keychain.get(forKey: config.secretKeyRef)
        let user: CFString? = config.username.isEmpty ? nil : (config.username as CFString)
        let pass: CFString? = (password?.isEmpty ?? true) ? nil : (password! as CFString)

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let self else {
                    continuation.resume(throwing: AudioSourceError.mountFailed("Source deallocated"))
                    return
                }
                var mountPoints: Unmanaged<CFArray>?
                let openOpts: NSMutableDictionary = [
                    kNAUIOptionKey: kNAUIOptionNoUI,
                    kNetFSAllowSubMountsKey: true
                ]
                let mountOpts: NSMutableDictionary = [
                    kNetFSSoftMountKey: true
                ]
                let status = NetFSMountURLSync(
                    shareURL as CFURL,
                    self.mountRoot as CFURL,
                    user,
                    pass,
                    openOpts as CFMutableDictionary,
                    mountOpts as CFMutableDictionary,
                    &mountPoints
                )

                if status == 0,
                   let arr = mountPoints?.takeRetainedValue() as? [String],
                   let firstPath = arr.first {
                    let localURL = URL(fileURLWithPath: firstPath)
                    self.lock.lock()
                    self.mountedLocalURL = localURL
                    self.lock.unlock()
                    continuation.resume(returning: localURL)
                } else {
                    continuation.resume(throwing: AudioSourceError.mountFailed(
                        "NetFS 挂载 \(self.config.endpointURL) 失败 (错误码 \(status))。请确认 NAS 地址、共享名称及账号密码正确。"
                    ))
                }
            }
        }
    }

    public func testConnection() async throws -> String {
        let localURL = try await ensureMounted()
        let items = try FileManager.default.contentsOfDirectory(atPath: localURL.path)
        return "挂载成功（\(localURL.path)，发现 \(items.count) 个顶层项目）"
    }

    public func listDirectory(path: String) async throws -> [RemoteEntry] {
        let baseURL = try await ensureMounted()
        let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let targetURL = trimmed.isEmpty ? baseURL : baseURL.appendingPathComponent(trimmed)

        let fm = FileManager.default
        let urls = try fm.contentsOfDirectory(
            at: targetURL,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )

        var entries: [RemoteEntry] = []
        for u in urls {
            let vals = try? u.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
            let isDir = vals?.isDirectory ?? false
            let name = u.lastPathComponent
            let relPath = trimmed.isEmpty ? "/\(name)" : "/\(trimmed)/\(name)"
            let entry = RemoteEntry(
                id: "\(config.id):\(relPath)",
                name: name,
                path: relPath,
                isDirectory: isDir,
                size: vals?.fileSize.map { Int64($0) },
                modifiedAt: vals?.contentModificationDate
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
        let baseURL = try await ensureMounted()
        let trimmed = entry.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let fullURL = baseURL.appendingPathComponent(trimmed)
        return try LocalFileByteSource(path: fullURL.path)
    }
}
