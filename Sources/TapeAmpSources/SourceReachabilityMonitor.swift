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
            // Check already mounted /Volumes path first (instant 0ms)
            if let url = URL(string: config.endpointURL), !url.lastPathComponent.isEmpty {
                let candidate = "/Volumes/\(url.lastPathComponent)"
                if FileManager.default.fileExists(atPath: candidate) {
                    return .online
                }
            }
            let targetHost = resolveHost(config: config)
            let targetPort = config.port > 0 ? config.port : (config.kind == .smb ? 445 : 2049)
            guard !targetHost.isEmpty else { return .offline }
            return await tcpReachable(host: targetHost, port: UInt16(clamping: targetPort), timeoutSeconds: 1.5) ? .online : .offline

        case .sftp:
            let targetHost = resolveHost(config: config)
            let targetPort = config.port > 0 ? config.port : 22
            guard !targetHost.isEmpty else { return .offline }
            return await tcpReachable(host: targetHost, port: UInt16(clamping: targetPort), timeoutSeconds: 1.5) ? .online : .offline

        case .webdav, .subsonic, .jellyfin, .openlist, .s3, .dlna:
            guard let url = URL(string: config.endpointURL), let host = url.host, !host.isEmpty else {
                let targetHost = resolveHost(config: config)
                if targetHost.isEmpty { return .offline }
                let p = config.port > 0 ? config.port : 80
                return await tcpReachable(host: targetHost, port: UInt16(clamping: p), timeoutSeconds: 1.5) ? .online : .offline
            }
            let port = url.port ?? (url.scheme?.lowercased() == "https" ? 443 : 80)
            return await tcpReachable(host: host, port: UInt16(clamping: port), timeoutSeconds: 1.5) ? .online : .offline
        }
    }

    private func resolveHost(config: RemoteSourceConfig) -> String {
        if !config.host.isEmpty { return config.host }
        if let url = URL(string: config.endpointURL), let h = url.host { return h }
        return ""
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
                case .failed, .cancelled:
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
