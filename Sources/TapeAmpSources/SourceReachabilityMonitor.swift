import Foundation
import Network

public enum SourceReachabilityState: String, Sendable, Equatable {
    case online
    case offline
    case checking
}

/// Zero-polling macOS Network.framework (`NWPathMonitor`) + lightweight 1.5s TCP/mount reachability prober
/// keeping Unified Library offline protection and remote fast-skip accurate with virtually zero CPU/energy overhead.
public final class SourceReachabilityMonitor: @unchecked Sendable {
    public static let shared = SourceReachabilityMonitor()

    private let monitor: NWPathMonitor
    private let monitorQueue = DispatchQueue(label: "com.tapeamp.reachability", qos: .utility)
    private let lock = NSLock()
    private var _isNetworkSatisfied: Bool = true
    private var _states: [String: SourceReachabilityState] = [:]

    public var onNetworkPathChanged: (@Sendable (Bool) -> Void)?

    public init() {
        self.monitor = NWPathMonitor()
        self.monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let satisfied = (path.status == .satisfied)
            self.lock.lock()
            self._isNetworkSatisfied = satisfied
            let cb = self.onNetworkPathChanged
            self.lock.unlock()
            cb?(satisfied)
        }
        self.monitor.start(queue: monitorQueue)
    }

    deinit {
        monitor.cancel()
    }

    public var isNetworkSatisfied: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isNetworkSatisfied
    }

    public func state(for sourceId: String) -> SourceReachabilityState {
        lock.lock()
        defer { lock.unlock() }
        return _states[sourceId] ?? .online
    }

    public func onlineSourceIds() -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        return Set(_states.compactMap { $0.value == .online ? $0.key : nil })
    }

    public func setManualOverride(sourceId: String, state: SourceReachabilityState) {
        lock.lock()
        _states[sourceId] = state
        lock.unlock()
    }

    /// Probes all configured remote sources concurrently with a strict 1.5s fast timeout per host.
    public func probeAll(_ configs: [RemoteSourceConfig]) async -> [String: SourceReachabilityState] {
        var results: [String: SourceReachabilityState] = [:]
        await withTaskGroup(of: (String, SourceReachabilityState).self) { group in
            for cfg in configs {
                group.addTask {
                    let st = await self.probe(config: cfg)
                    return (cfg.id, st)
                }
            }
            for await (id, st) in group {
                results[id] = st
            }
        }
        storeStates(results)
        return results
    }

    private func storeStates(_ results: [String: SourceReachabilityState]) {
        lock.withLock {
            for (id, st) in results {
                _states[id] = st
            }
        }
    }

    public func probe(config: RemoteSourceConfig) async -> SourceReachabilityState {
        if !isNetworkSatisfied {
            return .offline
        }

        switch config.kind {
        case .cloudPlugin:
            // Cloud drive plugins talk to public HTTPS endpoints; satisfied internet suffices without spamming APIs
            return isNetworkSatisfied ? .online : .offline

        case .smb, .nfs:
            if config.endpointURL.hasPrefix("/") {
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: config.endpointURL, isDirectory: &isDir),
                   isDir.boolValue,
                   (try? FileManager.default.contentsOfDirectory(atPath: config.endpointURL)) != nil {
                    return .online
                }
                return .offline
            }
            let endpoint = Self.resolveProbeEndpoint(for: config)
            guard !endpoint.host.isEmpty else { return .offline }
            return await quickTCPProbe(host: endpoint.host, port: UInt16(clamping: endpoint.port), timeoutSeconds: 1.5) ? .online : .offline

        case .sftp:
            let endpoint = Self.resolveProbeEndpoint(for: config)
            guard !endpoint.host.isEmpty else { return .offline }
            return await quickTCPProbe(host: endpoint.host, port: UInt16(clamping: endpoint.port), timeoutSeconds: 1.5) ? .online : .offline

        case .webdav, .subsonic, .jellyfin, .openlist, .s3, .dlna:
            let endpoint = Self.resolveProbeEndpoint(for: config)
            guard !endpoint.host.isEmpty else { return .offline }
            return await quickTCPProbe(host: endpoint.host, port: UInt16(clamping: endpoint.port), timeoutSeconds: 1.5) ? .online : .offline
        }
    }

    /// Pure host & port resolver (unit-testable):
    /// Always prefers `endpointURL` for URL-based protocols (SMB/NFS/WebDAV/Subsonic/etc.) so legacy
    /// stale SFTP defaults (`host="192.168.1.10"`, `port=22`) never hijack reachability probes!
    public static func resolveProbeEndpoint(for config: RemoteSourceConfig) -> (host: String, port: Int) {
        switch config.kind {
        case .smb, .nfs:
            if let parsed = try? NetFSMountSource.parseEndpoint(config.endpointURL, kind: config.kind),
               !parsed.isLocalPath,
               !parsed.host.isEmpty {
                let defaultPort = (config.kind == .smb ? 445 : 2049)
                return (parsed.host, parsed.port ?? defaultPort)
            }
            let fallbackHost = extractHostFromURL(config.endpointURL) ?? config.host
            let defaultPort = (config.kind == .smb ? 445 : 2049)
            let explicitPort = extractPortFromURL(config.endpointURL)
            // Ignore legacy leaked default port 22 from AddRemoteSourceSheet on SMB/NFS
            let resolvedPort = explicitPort ?? ((config.port > 0 && config.port != 22) ? config.port : defaultPort)
            return (fallbackHost, resolvedPort)

        case .sftp:
            let host = !config.host.isEmpty ? config.host : (extractHostFromURL(config.endpointURL) ?? "")
            let port = config.port > 0 ? config.port : 22
            return (host, port)

        case .webdav, .subsonic, .jellyfin, .openlist, .s3, .dlna:
            if let url = URL(string: config.endpointURL), let host = url.host, !host.isEmpty {
                let defaultPort = (url.scheme?.lowercased() == "https" ? 443 : 80)
                return (host, url.port ?? defaultPort)
            }
            let fallbackHost = extractHostFromURL(config.endpointURL) ?? config.host
            let fallbackPort = config.port > 0 ? config.port : 80
            return (fallbackHost, fallbackPort)

        case .cloudPlugin:
            return ("", 443)
        }
    }

    private static func extractHostFromURL(_ raw: String) -> String? {
        if let url = URL(string: raw), let h = url.host, !h.isEmpty { return h }
        guard let range = raw.range(of: "://") else { return nil }
        let after = raw[range.upperBound...]
        let authority = after.split(separator: "/").first.map(String.init) ?? ""
        let hostPort = authority.split(separator: "@").last.map(String.init) ?? authority
        let host = hostPort.split(separator: ":").first.map(String.init) ?? ""
        return host.isEmpty ? nil : host
    }

    private static func extractPortFromURL(_ raw: String) -> Int? {
        if let url = URL(string: raw), let p = url.port { return p }
        return nil
    }

    public func quickTCPProbe(host: String, port: UInt16, timeoutSeconds: Double = 1.5) async -> Bool {
        await tcpReachable(host: host, port: port, timeoutSeconds: timeoutSeconds)
    }

    private func tcpReachable(host: String, port: UInt16, timeoutSeconds: Double) async -> Bool {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return false }
        return await withCheckedContinuation { continuation in
            let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
            final class ResumeBox: @unchecked Sendable {
                let lock = NSLock()
                var done = false
                let cont: CheckedContinuation<Bool, Never>
                let conn: NWConnection
                init(cont: CheckedContinuation<Bool, Never>, conn: NWConnection) {
                    self.cont = cont
                    self.conn = conn
                }
                func finish(_ ok: Bool) {
                    lock.lock()
                    defer { lock.unlock() }
                    guard !done else { return }
                    done = true
                    conn.cancel()
                    cont.resume(returning: ok)
                }
            }
            let box = ResumeBox(cont: continuation, conn: conn)
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    box.finish(true)
                case .waiting, .failed, .cancelled:
                    box.finish(false)
                default:
                    break
                }
            }
            conn.start(queue: monitorQueue)
            monitorQueue.asyncAfter(deadline: .now() + timeoutSeconds) {
                box.finish(false)
            }
        }
    }
}
