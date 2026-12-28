import Foundation
import Darwin
import NetFS

/// Parsed NetFS endpoint representation supporting direct `/Volumes/...` paths,
/// SMB share root + optional subpath splitting, UTF-8 Chinese share/path encoding, and NFS exports.
public struct ParsedNetFSEndpoint: Sendable, Equatable {
    public let isLocalPath: Bool
    public let localPath: String?
    public let scheme: String
    public let host: String
    public let port: Int?
    public let shareName: String?
    public let mountURL: URL?
    public let subpath: String

    public init(
        isLocalPath: Bool,
        localPath: String? = nil,
        scheme: String = "",
        host: String = "",
        port: Int? = nil,
        shareName: String? = nil,
        mountURL: URL? = nil,
        subpath: String = ""
    ) {
        self.isLocalPath = isLocalPath
        self.localPath = localPath
        self.scheme = scheme
        self.host = host
        self.port = port
        self.shareName = shareName
        self.mountURL = mountURL
        self.subpath = subpath
    }
}

/// Native macOS kernel-level SMB2/3 and NFS NAS source backed by Apple's NetFS.framework.
/// Mounts shares cleanly via system-managed `/Volumes` mounts (no root needed, compatible with modern macOS),
/// stores credentials in Keychain, supports SMB subpath URLs & Chinese share names,
/// and leverages macOS kernel SMB3 multichannel / NFS page-cache for instant lossless seeking.
public final class NetFSMountSource: MountedFileResolvingProvider, @unchecked Sendable {
    public let config: RemoteSourceConfig
    private let keychain: KeychainStore
    private let lock = NSLock()
    private var mountedShareRoot: URL?
    private var mountedLocalURL: URL?
    private var lastMountVerifiedAt: CFAbsoluteTime = 0
    private var didCreateMount: Bool = false
    private var inFlightMountTask: Task<URL, Error>?

    public init(config: RemoteSourceConfig, keychain: KeychainStore = .shared) {
        self.config = config
        self.keychain = keychain
    }

    /// Pure endpoint parser (unit-testable without a live NAS):
    /// - Direct `/Volumes/...` local paths pass through untouched.
    /// - `smb://host/Share/Sub/Dir` splits into share mount `smb://host/<Share>` + subpath `Sub/Dir`
    ///   (avoids Samba/fnOS `status=80` authentication errors on direct subpath mounts).
    /// - `smb://host` (no share) throws an actionable `invalidURL` error.
    /// - Safely percent-encodes Chinese/UTF-8 and spaces without double-encoding existing `%XX`.
    public static func parseEndpoint(_ rawEndpoint: String, kind: RemoteSourceKind) throws -> ParsedNetFSEndpoint {
        let trimmed = rawEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw AudioSourceError.invalidURL("NAS 地址不能为空")
        }

        if trimmed.hasPrefix("/") {
            return ParsedNetFSEndpoint(isLocalPath: true, localPath: trimmed)
        }

        guard let schemeRange = trimmed.range(of: "://") else {
            throw AudioSourceError.invalidURL("无效的 NAS 地址：\(trimmed)（请以 smb:// 或 nfs:// 开头，或填已挂载的 /Volumes/路径）")
        }

        let scheme = String(trimmed[..<schemeRange.lowerBound]).lowercased()
        let allowedSchemes: Set<String> = kind == .nfs ? ["nfs"] : ["smb", "cifs"]
        guard allowedSchemes.contains(scheme) else {
            throw AudioSourceError.invalidURL("协议不匹配：当前选择为 \(kind.rawValue)，收到 \(scheme)://")
        }

        let afterScheme = String(trimmed[schemeRange.upperBound...])
        let slashIndex = afterScheme.firstIndex(of: "/")
        let authorityRaw = slashIndex.map { String(afterScheme[..<$0]) } ?? afterScheme
        let pathRaw = slashIndex.map { String(afterScheme[$0...]) } ?? ""

        // Strip optional userinfo (`user@host`) if user pasted Finder-style URL
        let hostPortPart: String
        if let atIdx = authorityRaw.lastIndex(of: "@") {
            hostPortPart = String(authorityRaw[authorityRaw.index(after: atIdx)...])
        } else {
            hostPortPart = authorityRaw
        }

        let host: String
        var port: Int? = nil
        if hostPortPart.hasPrefix("["), let closeBracket = hostPortPart.firstIndex(of: "]") {
            host = String(hostPortPart[hostPortPart.index(after: hostPortPart.startIndex)..<closeBracket])
            let remainder = hostPortPart[hostPortPart.index(after: closeBracket)...]
            if remainder.hasPrefix(":"), let p = Int(remainder.dropFirst()), p > 0 {
                port = p
            }
        } else if let colonIdx = hostPortPart.lastIndex(of: ":"),
                  let p = Int(hostPortPart[hostPortPart.index(after: colonIdx)...]), p > 0 {
            host = String(hostPortPart[..<colonIdx])
            port = p
        } else {
            host = hostPortPart
        }

        guard !host.isEmpty else {
            throw AudioSourceError.invalidURL("NAS 地址缺少主机 IP 或域名：\(trimmed)")
        }

        // Decode percent-escapes once per segment so URLComponents encodes UTF-8 cleanly without double-encoding
        let rawSegments = pathRaw.split(separator: "/").map(String.init)
        let decodedSegments = rawSegments.map { $0.removingPercentEncoding ?? $0 }.filter { !$0.isEmpty }

        if kind == .smb || scheme == "smb" || scheme == "cifs" {
            guard let shareName = decodedSegments.first, !shareName.isEmpty else {
                throw AudioSourceError.invalidURL("SMB 地址缺少共享名称，请填写如 smb://\(host)/音乐")
            }
            var comps = URLComponents()
            comps.scheme = "smb"
            comps.host = host
            comps.port = port
            comps.path = "/\(shareName)"
            guard let mountURL = comps.url else {
                throw AudioSourceError.invalidURL("无法编码 SMB 共享地址：\(trimmed)")
            }
            let subpath = decodedSegments.dropFirst().joined(separator: "/")
            return ParsedNetFSEndpoint(
                isLocalPath: false,
                scheme: "smb",
                host: host,
                port: port,
                shareName: shareName,
                mountURL: mountURL,
                subpath: subpath
            )
        } else {
            guard !decodedSegments.isEmpty else {
                throw AudioSourceError.invalidURL("NFS 地址缺少导出路径，请填写如 nfs://\(host)/export/music")
            }
            var comps = URLComponents()
            comps.scheme = "nfs"
            comps.host = host
            comps.port = port
            comps.path = "/" + decodedSegments.joined(separator: "/")
            guard let mountURL = comps.url else {
                throw AudioSourceError.invalidURL("无法编码 NFS 导出地址：\(trimmed)")
            }
            return ParsedNetFSEndpoint(
                isLocalPath: false,
                scheme: "nfs",
                host: host,
                port: port,
                shareName: decodedSegments.last,
                mountURL: mountURL,
                subpath: ""
            )
        }
    }

    public func ensureMounted() async throws -> URL {
        if let existing = cachedResponsiveMount() {
            return existing
        }

        let task: Task<URL, Error> = lock.withLock {
            if let existingTask = inFlightMountTask {
                return existingTask
            }
            let newTask = Task<URL, Error> { [self] in
                defer {
                    self.lock.withLock {
                        self.inFlightMountTask = nil
                    }
                }
                return try await self.performMount()
            }
            inFlightMountTask = newTask
            return newTask
        }

        return try await task.value
    }

    private func cachedResponsiveMount() -> URL? {
        let snapshot: (URL?, CFAbsoluteTime) = lock.withLock { (mountedLocalURL, lastMountVerifiedAt) }
        guard let existing = snapshot.0 else { return nil }
        let now = CFAbsoluteTimeGetCurrent()
        // Fast path: if verified within the last 5s, avoid a redundant SMB QUERY_DIRECTORY round-trip
        if now - snapshot.1 < 5.0 {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: existing.path, isDirectory: &isDir), isDir.boolValue {
                return existing
            }
        }
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: existing.path, isDirectory: &isDir),
           isDir.boolValue,
           (try? FileManager.default.contentsOfDirectory(atPath: existing.path)) != nil {
            lock.withLock { lastMountVerifiedAt = now }
            return existing
        }
        return nil
    }

    private func performMount() async throws -> URL {
        let parsed = try Self.parseEndpoint(config.endpointURL, kind: config.kind)

        // 1. Direct already-mounted local /Volumes path
        if parsed.isLocalPath, let localPath = parsed.localPath {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: localPath, isDirectory: &isDir), isDir.boolValue else {
                throw AudioSourceError.notFound("本地挂载目录不存在或未挂载：\(localPath)")
            }
            let url = URL(fileURLWithPath: localPath)
            lock.withLock {
                mountedShareRoot = url
                mountedLocalURL = url
                lastMountVerifiedAt = CFAbsoluteTimeGetCurrent()
                didCreateMount = false
            }
            return url
        }

        guard let shareURL = parsed.mountURL else {
            throw AudioSourceError.invalidURL(config.endpointURL)
        }

        // 1b. Reuse an already-mounted kernel SMB/NFS volume matching this host & share (prevents EEXIST status=17!)
        if let existingShareRoot = Self.findExistingKernelMount(for: parsed, kind: config.kind, matchHostStrictly: true),
           (try? FileManager.default.contentsOfDirectory(atPath: existingShareRoot.path)) != nil {
            let resolvedURL = try Self.resolveSubpath(parsed.subpath, inside: existingShareRoot, createdByUs: false)
            lock.withLock {
                mountedShareRoot = existingShareRoot
                mountedLocalURL = resolvedURL
                lastMountVerifiedAt = CFAbsoluteTimeGetCurrent()
                didCreateMount = false
            }
            return resolvedURL
        }

        // 2. Fast 1.5s TCP pre-check so offline NAS fails quickly without hanging NetFSMountURLSync
        let probePort = parsed.port ?? (config.kind == .nfs ? 2049 : 445)
        let reachable = await SourceReachabilityMonitor.shared.quickTCPProbe(
            host: parsed.host,
            port: UInt16(clamping: probePort),
            timeoutSeconds: 1.5
        )
        if !reachable {
            throw AudioSourceError.unreachableOffline(
                "NAS \(parsed.host):\(probePort) 离线或端口不可达"
            )
        }

        let usernameStr = config.username
        let passwordStr = keychain.get(forKey: config.secretKeyRef)

        let preExistingVolumes = Set(
            ((try? FileManager.default.contentsOfDirectory(atPath: "/Volumes")) ?? [])
                .map { "/Volumes/\($0)" }
        )

        let (mountPointPath, createdByUs): (String, Bool) = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let user: CFString? = usernameStr.isEmpty ? nil : (usernameStr as CFString)
                let pass: CFString? = (passwordStr?.isEmpty ?? true) ? nil : (passwordStr! as CFString)
                var mountPoints: Unmanaged<CFArray>?
                let openOpts: NSMutableDictionary = [
                    kNAUIOptionKey: kNAUIOptionNoUI,
                    kNetFSAllowSubMountsKey: true
                ]
                let mountOpts: NSMutableDictionary = [
                    kNetFSSoftMountKey: true
                ]
                // Pass `nil` for mountpath so macOS mounts cleanly under `/Volumes/<share>`
                // (custom paths under ~/Library/Caches trigger EPERM status=1 on modern macOS).
                let status = NetFSMountURLSync(
                    shareURL as CFURL,
                    nil,
                    user,
                    pass,
                    openOpts as CFMutableDictionary,
                    mountOpts as CFMutableDictionary,
                    &mountPoints
                )

                if status == 0,
                   let arr = mountPoints?.takeRetainedValue() as? [String],
                   let firstPath = arr.first {
                    let isNewlyMounted = !preExistingVolumes.contains(firstPath)
                    continuation.resume(returning: (firstPath, isNewlyMounted))
                } else if status == EEXIST,
                          let existingRoot = Self.findExistingKernelMount(for: parsed, kind: self.config.kind, matchHostStrictly: false) {
                    // Share is already mounted (e.g., via Finder mDNS alias or sibling TapeAmp source)
                    continuation.resume(returning: (existingRoot.path, false))
                } else {
                    continuation.resume(throwing: AudioSourceError.mountFailed(
                        Self.describeNetFSError(status: status, endpoint: self.config.endpointURL)
                    ))
                }
            }
        }

        let shareRootURL = URL(fileURLWithPath: mountPointPath)
        let resolvedURL = try Self.resolveSubpath(parsed.subpath, inside: shareRootURL, createdByUs: createdByUs)

        lock.withLock {
            mountedShareRoot = shareRootURL
            mountedLocalURL = resolvedURL
            lastMountVerifiedAt = CFAbsoluteTimeGetCurrent()
            didCreateMount = createdByUs
        }
        return resolvedURL
    }

    private static func resolveSubpath(_ subpath: String, inside shareRootURL: URL, createdByUs: Bool) throws -> URL {
        guard !subpath.isEmpty else { return shareRootURL }
        let candidate = shareRootURL.appendingPathComponent(subpath, isDirectory: true)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDir), isDir.boolValue else {
            if createdByUs {
                Self.unmountVolume(at: shareRootURL.path)
            }
            throw AudioSourceError.notFound("共享已挂载至 \(shareRootURL.path)，但子目录不存在：/\(subpath)")
        }
        return candidate
    }

    /// Queries macOS kernel mount table via `getfsstat` to detect already-mounted SMB/NFS shares.
    private static func findExistingKernelMount(
        for parsed: ParsedNetFSEndpoint,
        kind: RemoteSourceKind,
        matchHostStrictly: Bool
    ) -> URL? {
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0 else { return nil }
        let cap = Int(count) + 8
        let rawBuf = UnsafeMutablePointer<Darwin.statfs>.allocate(capacity: cap)
        defer { rawBuf.deallocate() }
        let bufSize = Int32(cap * MemoryLayout<Darwin.statfs>.stride)
        let actual = getfsstat(rawBuf, bufSize, MNT_NOWAIT)
        guard actual > 0 else { return nil }

        let wantFS = (kind == .nfs) ? "nfs" : "smbfs"
        let targetHost = parsed.host.lowercased()
        let targetShare = (parsed.shareName ?? "").lowercased()

        for i in 0..<Int(actual) {
            var st = rawBuf[i]
            let fsType = withUnsafePointer(to: &st.f_fstypename) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MFSTYPENAMELEN)) { String(cString: $0) }
            }
            guard fsType == wantFS else { continue }

            let mntFrom = withUnsafePointer(to: &st.f_mntfromname) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
            }
            let mntOn = withUnsafePointer(to: &st.f_mntonname) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
            }

            if kind == .nfs {
                // NFS `f_mntfromname` format: `host:/export/path`
                let decodedFrom = mntFrom.removingPercentEncoding ?? mntFrom
                let targetExport = parsed.mountURL?.path.removingPercentEncoding ?? ""
                if let colon = decodedFrom.firstIndex(of: ":") {
                    let fromHost = String(decodedFrom[..<colon]).lowercased()
                    let fromPath = String(decodedFrom[decodedFrom.index(after: colon)...])
                    if fromPath == targetExport && (!matchHostStrictly || fromHost == targetHost) {
                        return URL(fileURLWithPath: mntOn)
                    }
                }
            } else {
                // SMB `f_mntfromname` format: `//user@host/ShareName` or `//host/ShareName`
                var stripped = mntFrom
                if stripped.hasPrefix("//") { stripped = String(stripped.dropFirst(2)) }
                if let slash = stripped.firstIndex(of: "/") {
                    let auth = String(stripped[..<slash])
                    let rawShare = String(stripped[stripped.index(after: slash)...])
                    let fromShare = (rawShare.removingPercentEncoding ?? rawShare).lowercased()
                    let hostAndPort: String
                    if let atIdx = auth.lastIndex(of: "@") {
                        hostAndPort = String(auth[auth.index(after: atIdx)...])
                    } else {
                        hostAndPort = auth
                    }
                    let fromHost: String
                    if let colonIdx = hostAndPort.firstIndex(of: ":") {
                        fromHost = String(hostAndPort[..<colonIdx]).lowercased()
                    } else {
                        fromHost = hostAndPort.lowercased()
                    }
                    if fromShare == targetShare && (!matchHostStrictly || fromHost == targetHost) {
                        return URL(fileURLWithPath: mntOn)
                    }
                }
            }
        }
        return nil
    }

    /// Cleanly unmounts the volume ONLY if this instance mounted it during the current session.
    /// Never touches pre-existing Finder `/Volumes/...` mounts.
    @discardableResult
    public func unmountIfOwned() -> Bool {
        let target: String? = lock.withLock {
            guard didCreateMount, let root = mountedShareRoot else { return nil }
            let path = root.path
            mountedShareRoot = nil
            mountedLocalURL = nil
            didCreateMount = false
            return path
        }
        guard let path = target, path.hasPrefix("/Volumes/") else { return false }
        return Self.unmountVolume(at: path)
    }

    @discardableResult
    private static func unmountVolume(at path: String) -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/sbin/umount")
        proc.arguments = [path]
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }

    private static func describeNetFSError(status: Int32, endpoint: String) -> String {
        switch status {
        case 1:
            return "NetFS 挂载 \(endpoint) 被系统权限拒绝 (EPERM, 错误码 1)"
        case 2:
            return "未找到共享目录 \(endpoint) (ENOENT, 错误码 2)，请确认共享名称正确"
        case 13, 80:
            return "认证失败或无访问权限 \(endpoint) (错误码 \(status))，请检查 NAS 账号密码及共享权限"
        case 60, 61, 64, 65:
            return "无法连接到 NAS \(endpoint) (网络错误码 \(status))，请检查局域网连接与服务状态"
        default:
            return "NetFS 挂载 \(endpoint) 失败 (错误码 \(status))。请确认 NAS 地址、共享名称及账号密码正确。"
        }
    }

    // MARK: - MountedFileResolvingProvider

    public func resolvedLocalFilePath(forRemotePath remotePath: String) -> String? {
        guard let baseURL = lock.withLock({ mountedLocalURL }) else { return nil }
        let trimmed = remotePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let fullURL = trimmed.isEmpty ? baseURL : baseURL.appendingPathComponent(trimmed)
        return FileManager.default.fileExists(atPath: fullURL.path) ? fullURL.path : nil
    }

    public func resolveMountedLocalFilePath(forRemotePath remotePath: String) async throws -> String {
        let baseURL = try await ensureMounted()
        let trimmed = remotePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let fullURL = trimmed.isEmpty ? baseURL : baseURL.appendingPathComponent(trimmed)
        return fullURL.path
    }

    // MARK: - RemoteSourceProvider

    public func testConnection() async throws -> String {
        let localURL = try await ensureMounted()
        let items = try FileManager.default.contentsOfDirectory(atPath: localURL.path)
            .filter { !$0.hasPrefix(".") }
        return "挂载成功（\(localURL.path)，发现 \(items.count) 个项目）"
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
