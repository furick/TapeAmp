import Foundation
import CAudioBridge

/// Unified random-access byte stream abstraction shared across Local Disk, NAS (SMB/NFS/DLNA/WebDAV/Subsonic/Jellyfin/SFTP),
/// Cloud Drives (Alipan/Quark/Baidu/AList), and S3-compatible Object Storage.
public protocol AudioByteSource: Sendable {
    var identifier: String { get }
    var filenameHint: String { get }
    var totalSize: Int64? { get }
    var supportsRangeSeek: Bool { get }
    func read(offset: Int64, length: Int) async throws -> Data
}

public enum AudioSourceError: Error, LocalizedError {
    case invalidURL(String)
    case httpError(Int, String)
    case authenticationFailed(String)
    case notFound(String)
    case protocolError(String)
    case unsupportedOperation(String)
    case mountFailed(String)
    case ioFailed(String)
    case unreachableOffline(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let s): return "无效地址: \(s)"
        case .httpError(let code, let msg): return "HTTP 错误 (\(code)): \(msg)"
        case .authenticationFailed(let msg): return "认证失败: \(msg)"
        case .notFound(let msg): return "未找到资源: \(msg)"
        case .protocolError(let msg): return "协议错误: \(msg)"
        case .unsupportedOperation(let msg): return "不支持的操作: \(msg)"
        case .mountFailed(let msg): return "挂载失败: \(msg)"
        case .ioFailed(let msg): return "读取失败: \(msg)"
        case .unreachableOffline(let msg): return "音源离线不可达: \(msg)"
        }
    }
}

/// Thread-safe local POSIX pread() byte source (zero seek lock contention).
public final class LocalFileByteSource: AudioByteSource, @unchecked Sendable {
    public let identifier: String
    public let filenameHint: String
    public let totalSize: Int64?
    public let supportsRangeSeek: Bool = true

    private let fd: Int32

    public init(path: String) throws {
        let fd = open(path, O_RDONLY)
        guard fd >= 0 else {
            throw AudioSourceError.ioFailed("Cannot open \(path): \(String(cString: strerror(errno)))")
        }
        var st = stat()
        guard fstat(fd, &st) == 0 else {
            close(fd)
            throw AudioSourceError.ioFailed("Cannot stat \(path)")
        }
        self.fd = fd
        self.identifier = "file://\(path)"
        self.filenameHint = URL(fileURLWithPath: path).lastPathComponent
        self.totalSize = Int64(st.st_size)
    }

    deinit {
        close(fd)
    }

    public func read(offset: Int64, length: Int) async throws -> Data {
        guard length > 0 else { return Data() }
        var buf = Data(count: length)
        let bytesRead = buf.withUnsafeMutableBytes { raw -> Int in
            guard let ptr = raw.baseAddress else { return -1 }
            return pread(fd, ptr, length, off_t(offset))
        }
        if bytesRead < 0 {
            throw AudioSourceError.ioFailed("pread failed: \(String(cString: strerror(errno)))")
        }
        if bytesRead < length {
            buf.count = bytesRead
        }
        return buf
    }
}

/// Represents a resolved temporary direct download URL (e.g. Cloud Drives or S3 Presigned GET).
public struct ResolvedStreamURL: Sendable {
    public let url: URL
    public let headers: [String: String]
    public let expiresAt: Date?
    public let totalSize: Int64?

    public init(url: URL, headers: [String: String] = [:], expiresAt: Date? = nil, totalSize: Int64? = nil) {
        self.url = url
        self.headers = headers
        self.expiresAt = expiresAt
        self.totalSize = totalSize
    }
}

/// HTTP Range streaming byte source with automatic URL refresh on expiry / 401 / 403.
/// Powers DLNA, WebDAV, Subsonic, Jellyfin, S3/OSS/COS/R2/MinIO, and Cloud Drives (Alipan/Quark/Baidu).
public final class ExpiringURLByteSource: AudioByteSource, @unchecked Sendable {
    public let identifier: String
    public let filenameHint: String
    public let supportsRangeSeek: Bool = true

    private let session: URLSession
    private let resolver: @Sendable () async throws -> ResolvedStreamURL
    private let lock = NSLock()
    private var currentResolved: ResolvedStreamURL?
    private var cachedTotalSize: Int64?

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    public var totalSize: Int64? {
        withLock { cachedTotalSize ?? currentResolved?.totalSize }
    }

    public init(
        identifier: String,
        filenameHint: String,
        knownSize: Int64? = nil,
        initial: ResolvedStreamURL? = nil,
        session: URLSession = .shared,
        resolver: @escaping @Sendable () async throws -> ResolvedStreamURL
    ) {
        self.identifier = identifier
        self.filenameHint = filenameHint
        self.cachedTotalSize = knownSize ?? initial?.totalSize
        self.currentResolved = initial
        self.session = session
        self.resolver = resolver
    }

    /// Convenience initializer for static URL + headers (WebDAV / DLNA / Subsonic / S3 signed request builder).
    public convenience init(
        identifier: String,
        filenameHint: String,
        url: URL,
        headers: [String: String] = [:],
        knownSize: Int64? = nil,
        session: URLSession = .shared
    ) {
        let resolved = ResolvedStreamURL(url: url, headers: headers, expiresAt: nil, totalSize: knownSize)
        self.init(identifier: identifier, filenameHint: filenameHint, knownSize: knownSize, initial: resolved, session: session) {
            resolved
        }
    }

    private func getValidResolution(forceRefresh: Bool) async throws -> ResolvedStreamURL {
        if !forceRefresh {
            let existing = withLock { currentResolved }
            if let existing = existing {
                if let exp = existing.expiresAt {
                    if exp.timeIntervalSinceNow > 30 {
                        return existing
                    }
                } else {
                    return existing
                }
            }
        }
        let fresh = try await resolver()
        withLock {
            currentResolved = fresh
            if let sz = fresh.totalSize, sz > 0 {
                cachedTotalSize = sz
            }
        }
        return fresh
    }

    public func read(offset: Int64, length: Int) async throws -> Data {
        guard length > 0 else { return Data() }
        if let known = totalSize, offset >= known {
            return Data()
        }

        for attempt in 0..<2 {
            let resolved = try await getValidResolution(forceRefresh: attempt > 0)
            var req = URLRequest(url: resolved.url)
            req.httpMethod = "GET"
            req.cachePolicy = .reloadIgnoringLocalCacheData
            req.timeoutInterval = 25
            for (k, v) in resolved.headers {
                req.setValue(v, forHTTPHeaderField: k)
            }
            let endByte: Int64
            if let known = totalSize, known > 0 {
                endByte = min(offset + Int64(length) - 1, known - 1)
            } else {
                endByte = offset + Int64(length) - 1
            }
            req.setValue("bytes=\(offset)-\(endByte)", forHTTPHeaderField: "Range")

            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                throw AudioSourceError.protocolError("Non-HTTP response")
            }

            if (http.statusCode == 401 || http.statusCode == 403) && attempt == 0 {
                // URL expired — transparently refresh and retry once
                continue
            }

            if http.statusCode == 416 {
                return Data()
            }

            guard http.statusCode == 206 || http.statusCode == 200 else {
                throw AudioSourceError.httpError(http.statusCode, HTTPURLResponse.localizedString(forStatusCode: http.statusCode))
            }

            // Parse total size from Content-Range: bytes 0-262143/42831920
            if let contentRange = http.value(forHTTPHeaderField: "Content-Range"),
               let slashIdx = contentRange.lastIndex(of: "/"),
               let total = Int64(contentRange[contentRange.index(after: slashIdx)...]),
               total > 0 {
                withLock { cachedTotalSize = total }
            } else if http.statusCode == 200 && http.expectedContentLength > 0 {
                let expectedLength = http.expectedContentLength
                withLock { cachedTotalSize = expectedLength }
            }

            if http.statusCode == 200 {
                // Server ignored Range header; slice requested range
                let start = Int(offset)
                guard start < data.count else { return Data() }
                let end = min(start + length, data.count)
                return data.subdata(in: start..<end)
            }

            return data
        }

        throw AudioSourceError.authenticationFailed("直链已过期且自动续签失败")
    }
}

/// Bridges any Swift AudioByteSource into C FFmpeg AVIOContext callbacks (read_packet + seek).
/// Safe to pass opaque pointer to pd_decoder_open_custom / pd_probe_custom.
public final class RemoteAVIOBridge: @unchecked Sendable {
    public let source: AudioByteSource
    private var position: Int64 = 0
    private let lock = NSLock()
    private var cancelled = false

    public init(source: AudioByteSource) {
        self.source = source
    }

    public func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    fileprivate func syncRead(into buf: UnsafeMutablePointer<UInt8>, maxBytes: Int) -> Int32 {
        lock.lock()
        let isCancelled = cancelled
        let currentPos = position
        lock.unlock()
        if isCancelled { return -541478725 } // AVERROR_EOF

        if let total = source.totalSize, currentPos >= total {
            return -541478725 // AVERROR_EOF
        }

        let sem = DispatchSemaphore(value: 0)
        var resultData: Data?
        var readError: Error?

        Task.detached(priority: .userInitiated) { [source] in
            do {
                resultData = try await source.read(offset: currentPos, length: maxBytes)
            } catch {
                readError = error
            }
            sem.signal()
        }
        sem.wait()

        if readError != nil {
            return -5 // AVERROR(EIO)
        }
        guard let data = resultData, !data.isEmpty else {
            return -541478725 // AVERROR_EOF
        }

        let count = min(data.count, maxBytes)
        data.copyBytes(to: buf, count: count)

        lock.lock()
        position += Int64(count)
        lock.unlock()
        return Int32(count)
    }

    fileprivate func syncSeek(offset: Int64, whence: Int32) -> Int64 {
        if (whence & Int32(PD_SEEK_SIZE)) != 0 {
            if let sz = source.totalSize { return sz }
            // Probe first byte to discover Content-Range total size if unknown
            let sem = DispatchSemaphore(value: 0)
            Task.detached { [source] in
                _ = try? await source.read(offset: 0, length: 1)
                sem.signal()
            }
            sem.wait()
            return source.totalSize ?? -1
        }

        guard source.supportsRangeSeek else { return -1 }

        lock.lock()
        defer { lock.unlock() }
        let baseWhence = whence & ~Int32(PD_SEEK_SIZE)
        let newPos: Int64
        switch baseWhence {
        case Int32(PD_SEEK_SET):
            newPos = offset
        case Int32(PD_SEEK_CUR):
            newPos = position + offset
        case Int32(PD_SEEK_END):
            guard let total = source.totalSize else { return -1 }
            newPos = total + offset
        default:
            return -1
        }

        if newPos < 0 { return -1 }
        if let total = source.totalSize, newPos > total {
            position = total
        } else {
            position = newPos
        }
        return position
    }

    public static let readCallback: PDAVIOReadCallback = { opaque, buf, bufSize in
        guard let opaque else { return -5 }
        let bridge = Unmanaged<RemoteAVIOBridge>.fromOpaque(opaque).takeUnretainedValue()
        return bridge.syncRead(into: buf, maxBytes: Int(bufSize))
    }

    public static let seekCallback: PDAVIOSeekCallback = { opaque, offset, whence in
        guard let opaque else { return -1 }
        let bridge = Unmanaged<RemoteAVIOBridge>.fromOpaque(opaque).takeUnretainedValue()
        return bridge.syncSeek(offset: offset, whence: whence)
    }
}
