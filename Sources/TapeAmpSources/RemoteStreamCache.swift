import Foundation
import CryptoKit

/// Two-tier bounded chunk cache (L1 Memory Sliding Window <= 6MB + L2 Optional Bounded Disk LRU Cache, default 2GB).
/// Enables instant seek, smooth lossless streaming on rate-limited cloud drives (e.g. Baidu Netdisk), and zero memory bloat.
public final class RemoteStreamCache: @unchecked Sendable {
    public static let shared = RemoteStreamCache()

    public let chunkSize: Int
    private let maxMemoryChunks: Int
    private var maxDiskBytes: Int64
    private let cacheDirectory: URL

    private let lock = NSLock()
    private var memCache: [String: Data] = [:]
    private var memOrder: [String] = [] // LRU order (most recent at tail)

    public init(
        chunkSize: Int = 256 * 1024, // 256 KB chunks
        maxMemoryBytes: Int = 6 * 1024 * 1024, // Strictly <= 6 MB in RAM
        maxDiskBytes: Int64 = 2 * 1024 * 1024 * 1024, // Default 2 GB disk cache
        cacheDirectory: URL? = nil
    ) {
        self.chunkSize = max(16 * 1024, chunkSize)
        self.maxMemoryChunks = max(4, maxMemoryBytes / self.chunkSize)
        self.maxDiskBytes = max(0, maxDiskBytes)
        if let dir = cacheDirectory {
            self.cacheDirectory = dir
        } else {
            let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.cacheDirectory = base.appendingPathComponent("TapeAmp/StreamCache", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: self.cacheDirectory, withIntermediateDirectories: true)
    }

    public func setMaxDiskBytes(_ bytes: Int64) {
        lock.lock()
        maxDiskBytes = max(0, bytes)
        lock.unlock()
        if bytes == 0 {
            clearDiskCache()
        } else {
            evictDiskIfNeeded()
        }
    }

    public func currentMaxDiskBytes() -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        return maxDiskBytes
    }

    /// Immediately clears all L1 RAM chunks (called on window close / background low-memory guard).
    public func purgeMemoryCache() {
        lock.lock()
        memCache.removeAll(keepingCapacity: false)
        memOrder.removeAll(keepingCapacity: false)
        lock.unlock()
    }

    public func clearDiskCache() {
        purgeMemoryCache()
        let fm = FileManager.default
        if let files = try? fm.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil) {
            for f in files {
                try? fm.removeItem(at: f)
            }
        }
    }

    public func currentDiskUsageBytes() -> Int64 {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        var total: Int64 = 0
        for f in files {
            if let sz = try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += Int64(sz)
            }
        }
        return total
    }

    public func currentMemoryUsageBytes() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return memCache.values.reduce(0) { $0 + $1.count }
    }

    private func chunkKey(sourceId: String, chunkIndex: Int64) -> String {
        let digest = SHA256.hash(data: Data(sourceId.utf8))
        let prefix = digest.prefix(8).map { String(format: "%02x", $0) }.joined()
        return "\(prefix)_\(chunkIndex)"
    }

    private func diskURL(for key: String) -> URL {
        cacheDirectory.appendingPathComponent("\(key).chk")
    }

    public func getChunk(sourceId: String, chunkIndex: Int64) -> Data? {
        let key = chunkKey(sourceId: sourceId, chunkIndex: chunkIndex)

        // 1. Check L1 RAM cache
        lock.lock()
        if let data = memCache[key] {
            if let idx = memOrder.firstIndex(of: key) {
                memOrder.remove(at: idx)
            }
            memOrder.append(key)
            lock.unlock()
            return data
        }
        let diskEnabled = maxDiskBytes > 0
        lock.unlock()

        // 2. Check L2 Disk cache
        if diskEnabled {
            let url = diskURL(for: key)
            if let data = try? Data(contentsOf: url) {
                // Touch mtime for LRU tracking
                try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
                storeInMemory(key: key, data: data)
                return data
            }
        }
        return nil
    }

    public func putChunk(sourceId: String, chunkIndex: Int64, data: Data) {
        guard !data.isEmpty else { return }
        let key = chunkKey(sourceId: sourceId, chunkIndex: chunkIndex)
        storeInMemory(key: key, data: data)

        lock.lock()
        let diskLimit = maxDiskBytes
        lock.unlock()

        if diskLimit > 0 {
            let url = diskURL(for: key)
            try? data.write(to: url, options: .atomic)
            evictDiskIfNeeded()
        }
    }

    /// Writes a chunk directly to L2 Disk LRU cache (keeps L1 RAM budget clean during T-15s background prefetch!).
    public func putChunkDiskPreferred(sourceId: String, chunkIndex: Int64, data: Data) {
        guard !data.isEmpty else { return }
        let key = chunkKey(sourceId: sourceId, chunkIndex: chunkIndex)
        lock.lock()
        let diskLimit = maxDiskBytes
        lock.unlock()
        if diskLimit > 0 {
            let url = diskURL(for: key)
            try? data.write(to: url, options: .atomic)
            evictDiskIfNeeded()
        } else {
            storeInMemory(key: key, data: data)
        }
    }

    /// Zero-I/O check whether the leading chunks of a remote track are already warmed in L1 RAM or L2 Disk cache.
    public func hasCachedPrefix(sourceId: String, minChunks: Int = 1) -> Bool {
        let needed = max(1, minChunks)
        for idx in 0..<Int64(needed) {
            let key = chunkKey(sourceId: sourceId, chunkIndex: idx)
            lock.lock()
            let inRam = memCache[key] != nil
            let diskEnabled = maxDiskBytes > 0
            lock.unlock()
            if inRam { continue }
            if diskEnabled && FileManager.default.fileExists(atPath: diskURL(for: key).path) {
                continue
            }
            return false
        }
        return true
    }

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    private func isChunkPresentInMemoryOrDisk(key: String) -> Bool {
        let (inMem, diskOn) = withLock { (memCache[key] != nil, maxDiskBytes > 0) }
        if inMem { return true }
        return diskOn && FileManager.default.fileExists(atPath: diskURL(for: key).path)
    }

    /// T - 15s Hybrid Queue Pre-Warm: pulls the first `bytes` (default 1.5 MB = 6 × 256KB chunks) into L2 Disk Cache
    /// so transitioning from a Local FLAC to a Remote NAS/Cloud/OSS track starts with 0ms network stutter and <=6MB RAM!
    @discardableResult
    public func prefetchPrefix(source: AudioByteSource, bytes: Int = 1_572_864) async -> Int {
        // Unwrap CachedAudioByteSource so T-15s prefetch reads directly from origin and writes ONLY to L2 Disk (0 B L1 RAM!)
        let rawSource = (source as? CachedAudioByteSource)?.wrapped ?? source
        guard rawSource.supportsRangeSeek, bytes > 0 else { return 0 }
        let cs = Int64(chunkSize)
        let numChunks = max(1, (bytes + chunkSize - 1) / chunkSize)
        var totalPrefetched = 0

        for i in 0..<Int64(numChunks) {
            if Task.isCancelled { break }
            let offset = i * cs
            if let total = rawSource.totalSize, offset >= total { break }
            let key = chunkKey(sourceId: rawSource.identifier, chunkIndex: i)
            if isChunkPresentInMemoryOrDisk(key: key) {
                totalPrefetched += chunkSize
                continue
            }
            do {
                let chunk = try await rawSource.read(offset: offset, length: chunkSize)
                if chunk.isEmpty { break }
                putChunkDiskPreferred(sourceId: rawSource.identifier, chunkIndex: i, data: chunk)
                totalPrefetched += chunk.count
                if chunk.count < chunkSize { break } // Reached EOF
            } catch {
                break
            }
        }
        return totalPrefetched
    }

    private func storeInMemory(key: String, data: Data) {
        lock.lock()
        defer { lock.unlock() }
        memCache[key] = data
        if let idx = memOrder.firstIndex(of: key) {
            memOrder.remove(at: idx)
        }
        memOrder.append(key)
        while memOrder.count > maxMemoryChunks {
            let oldest = memOrder.removeFirst()
            memCache.removeValue(forKey: oldest)
        }
    }

    private func evictDiskIfNeeded() {
        lock.lock()
        let limit = maxDiskBytes
        lock.unlock()
        guard limit > 0 else { return }

        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: cacheDirectory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]
        ) else { return }

        var items: [(URL, Int64, Date)] = []
        var total: Int64 = 0
        for u in urls {
            if let vals = try? u.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) {
                let sz = Int64(vals.fileSize ?? 0)
                let mtime = vals.contentModificationDate ?? .distantPast
                items.append((u, sz, mtime))
                total += sz
            }
        }
        guard total > limit else { return }

        items.sort { $0.2 < $1.2 } // Oldest first
        let target = Int64(Double(limit) * 0.85)
        for (u, sz, _) in items {
            if total <= target { break }
            try? fm.removeItem(at: u)
            total -= sz
        }
    }
}

/// Wraps any remote AudioByteSource with two-tier bounded 256KB chunk caching + 1-chunk lookahead prefetch.
public final class CachedAudioByteSource: AudioByteSource, @unchecked Sendable {
    public let wrapped: AudioByteSource
    public let cache: RemoteStreamCache
    public let enablePrefetch: Bool

    public var identifier: String { wrapped.identifier }
    public var filenameHint: String { wrapped.filenameHint }
    public var totalSize: Int64? { wrapped.totalSize }
    public var supportsRangeSeek: Bool { wrapped.supportsRangeSeek }

    private let inFlightLock = NSLock()
    private var prefetchingChunks: Set<Int64> = []

    public init(wrapped: AudioByteSource, cache: RemoteStreamCache = .shared, enablePrefetch: Bool = true) {
        self.wrapped = wrapped
        self.cache = cache
        self.enablePrefetch = enablePrefetch
    }

    public func read(offset: Int64, length: Int) async throws -> Data {
        guard length > 0 else { return Data() }
        if !wrapped.supportsRangeSeek {
            return try await wrapped.read(offset: offset, length: length)
        }

        let cs = Int64(cache.chunkSize)
        var result = Data()
        result.reserveCapacity(length)

        var cursor = offset
        var remaining = length

        while remaining > 0 {
            if let total = wrapped.totalSize, cursor >= total { break }

            let chunkIdx = cursor / cs
            let chunkOffset = Int(cursor % cs)

            let chunkData: Data
            if let hit = cache.getChunk(sourceId: wrapped.identifier, chunkIndex: chunkIdx) {
                chunkData = hit
            } else {
                let fetched = try await wrapped.read(offset: chunkIdx * cs, length: Int(cs))
                if fetched.isEmpty { break }
                cache.putChunk(sourceId: wrapped.identifier, chunkIndex: chunkIdx, data: fetched)
                chunkData = fetched
            }

            if chunkOffset >= chunkData.count { break }
            let avail = chunkData.count - chunkOffset
            let take = min(avail, remaining)
            result.append(chunkData.subdata(in: chunkOffset..<(chunkOffset + take)))
            cursor += Int64(take)
            remaining -= take

            if chunkData.count < Int(cs) { break } // Hit EOF
        }

        // Background lookahead prefetch of next 1 chunk (256KB) for jitter-free lossless playback
        if enablePrefetch {
            let nextChunk = cursor / cs
            schedulePrefetch(chunkIndex: nextChunk)
        }

        return result
    }

    private func withInFlightLock<T>(_ body: () -> T) -> T {
        inFlightLock.lock()
        defer { inFlightLock.unlock() }
        return body()
    }

    private func schedulePrefetch(chunkIndex: Int64) {
        let cs = Int64(cache.chunkSize)
        if let total = wrapped.totalSize, chunkIndex * cs >= total { return }
        if cache.getChunk(sourceId: wrapped.identifier, chunkIndex: chunkIndex) != nil { return }

        let already = withInFlightLock { () -> Bool in
            if prefetchingChunks.contains(chunkIndex) {
                return true
            }
            prefetchingChunks.insert(chunkIndex)
            return false
        }
        if already { return }

        Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            defer {
                self.withInFlightLock {
                    _ = self.prefetchingChunks.remove(chunkIndex)
                }
            }
            if let data = try? await self.wrapped.read(offset: chunkIndex * cs, length: Int(cs)), !data.isEmpty {
                self.cache.putChunk(sourceId: self.wrapped.identifier, chunkIndex: chunkIndex, data: data)
            }
        }
    }
}
