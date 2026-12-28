import Foundation
import Darwin
import Network

// ============================================================================
// Unified Zero-Config LAN Multi-Protocol NAS Discovery Engine
// Discovers SMB, NFS (with auto `showmount -e` exports), DLNA/UPnP,
// Navidrome/Subsonic, Jellyfin/Emby, OpenList/AList, WebDAV, and SFTP
// via parallel Bonjour (mDNS) + SSDP + Kernel Mounts + Fast TCP/HTTP Fingerprinting.
// ============================================================================

public struct DiscoveredLANService: Identifiable, Sendable, Equatable {
    public let id: String
    public let kind: RemoteSourceKind
    public let displayName: String
    public let hostName: String
    public let ipAddress: String
    public let port: Int
    public let endpointURL: String
    public let rootPath: String
    public let detailSubtitle: String
    public let badgeLabel: String
    public let needsAuth: Bool
    public let isAlreadyMounted: Bool

    public init(
        id: String,
        kind: RemoteSourceKind,
        displayName: String,
        hostName: String,
        ipAddress: String,
        port: Int,
        endpointURL: String,
        rootPath: String = "/",
        detailSubtitle: String,
        badgeLabel: String,
        needsAuth: Bool,
        isAlreadyMounted: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.displayName = displayName
        self.hostName = hostName
        self.ipAddress = ipAddress
        self.port = port
        self.endpointURL = endpointURL
        self.rootPath = rootPath
        self.detailSubtitle = detailSubtitle
        self.badgeLabel = badgeLabel
        self.needsAuth = needsAuth
        self.isAlreadyMounted = isAlreadyMounted
    }
}

public struct DiscoveredLANHost: Identifiable, Sendable, Equatable {
    public let id: String          // Canonical IPv4 or host key
    public let hostName: String    // Friendly device name (e.g., "FNOS" / "DiskStation")
    public let ipAddress: String
    public let services: [DiscoveredLANService]

    public init(id: String, hostName: String, ipAddress: String, services: [DiscoveredLANService]) {
        self.id = id
        self.hostName = hostName
        self.ipAddress = ipAddress
        self.services = services
    }
}

public enum LANProtocolDiscovery {

    // MARK: - Public Entry Points

    /// Full automatic LAN scan (Bonjour + SSDP + Kernel Mounts + Parallel Protocol Fingerprinting).
    /// Completes in ~2.2–3.0s with zero hardcoded IPs or personal paths.
    public static func discoverLAN(
        extraHost: String? = nil,
        timeoutSeconds: Double = 2.0
    ) async -> [DiscoveredLANHost] {
        let localIPs = currentLocalIPv4Addresses()

        // Phase 1: Collect candidate LAN hosts, DLNA endpoints, Bonjour hints, and mounted shares in parallel
        async let bonjourTask = discoverBonjourServices(timeoutSeconds: min(1.8, timeoutSeconds))
        async let dlnaTask = DLNABrowserSource.discoverMediaServers(timeoutSeconds: timeoutSeconds)
        let mountedShares = discoverMountedNetworkShares()

        let bonjourEntries = await bonjourTask
        let dlnaServers = await dlnaTask

        // Merge discovered hosts keyed by IPv4 address
        struct CandidateHost {
            var ip: String
            var friendlyName: String
            var bonjourKinds: Set<RemoteSourceKind> = []
            var webdavEndpoints: [(url: String, port: Int)] = []
            var dlnaServers: [DLNADiscoveredServer] = []
            var mountedSMBShares: [(share: String, url: String, mountPath: String)] = []
            var mountedNFSShares: [(exportPath: String, url: String, mountPath: String)] = []
        }

        var hostMap: [String: CandidateHost] = [:]

        func upsertHost(ip: String, name: String) {
            let cleanIP = ip.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanIP.isEmpty else { return }
            if var existing = hostMap[cleanIP] {
                if existing.friendlyName == cleanIP && !name.isEmpty && name != cleanIP {
                    existing.friendlyName = name
                }
                hostMap[cleanIP] = existing
            } else {
                hostMap[cleanIP] = CandidateHost(ip: cleanIP, friendlyName: name.isEmpty ? cleanIP : name)
            }
        }

        // Feed mounted network shares (only resolved IPv4 hosts so bogus/unresolvable mount tokens are never probed)
        for m in mountedShares {
            guard let resolvedIP = resolveIPv4Sync(host: m.host) else { continue }
            upsertHost(ip: resolvedIP, name: m.host)
            if m.kind == .smb {
                hostMap[resolvedIP]?.mountedSMBShares.append((m.path, m.endpointURL, m.mountPath))
            } else if m.kind == .nfs {
                hostMap[resolvedIP]?.mountedNFSShares.append((m.path, m.endpointURL, m.mountPath))
            }
        }

        // Feed Bonjour services (skip local machine unless explicitly probed)
        for b in bonjourEntries {
            if localIPs.contains(b.ip) { continue }
            upsertHost(ip: b.ip, name: b.displayName)
            hostMap[b.ip]?.bonjourKinds.insert(b.kind)
            if b.kind == .webdav {
                let scheme = b.isTLS ? "https" : "http"
                hostMap[b.ip]?.webdavEndpoints.append(("\(scheme)://\(b.ip):\(b.port)/", b.port))
            }
        }

        // Feed SSDP DLNA MediaServers
        for srv in dlnaServers {
            guard let host = srv.contentDirectoryControlURL.host else { continue }
            let ip = resolveIPv4Sync(host: host) ?? host
            if localIPs.contains(ip) { continue }
            upsertHost(ip: ip, name: srv.friendlyName)
            hostMap[ip]?.dlnaServers.append(srv)
        }

        // Feed explicit user-supplied host/IP (allows probing hosts without Bonjour/SSDP or localhost)
        if let rawExtra = extraHost?.trimmingCharacters(in: .whitespacesAndNewlines), !rawExtra.isEmpty {
            let cleanedHost = extractHostFromUserInput(rawExtra)
            if !cleanedHost.isEmpty {
                let ip = resolveIPv4Sync(host: cleanedHost) ?? cleanedHost
                upsertHost(ip: ip, name: cleanedHost)
            }
        }

        // Cap concurrent deep probes to 8 LAN hosts so discovery stays fast and light
        let candidates = Array(hostMap.values.sorted { $0.ip < $1.ip }.prefix(8))
        guard !candidates.isEmpty else { return [] }

        // Phase 2: Fingerprint all protocols on each candidate host in parallel
        return await withTaskGroup(of: DiscoveredLANHost?.self) { group in
            for cand in candidates {
                group.addTask {
                    let services = await probeAllProtocols(
                        ip: cand.ip,
                        friendlyName: cand.friendlyName,
                        dlnaServers: cand.dlnaServers,
                        bonjourWebDAV: cand.webdavEndpoints,
                        mountedSMB: cand.mountedSMBShares,
                        mountedNFS: cand.mountedNFSShares
                    )
                    guard !services.isEmpty else { return nil }
                    return DiscoveredLANHost(
                        id: cand.ip,
                        hostName: cand.friendlyName,
                        ipAddress: cand.ip,
                        services: services
                    )
                }
            }

            var results: [DiscoveredLANHost] = []
            for await host in group {
                if let host { results.append(host) }
            }
            return results.sorted { a, b in
                if a.services.count != b.services.count { return a.services.count > b.services.count }
                return a.hostName.localizedCaseInsensitiveCompare(b.hostName) == .orderedAscending
            }
        }
    }

    /// Probes a single host/IP across all supported NAS & media server protocols (used by the manual IP probe bar).
    public static func probeHost(_ rawHost: String) async -> DiscoveredLANHost? {
        let cleaned = extractHostFromUserInput(rawHost)
        guard !cleaned.isEmpty else { return nil }
        let ip = resolveIPv4Sync(host: cleaned) ?? cleaned

        // Also run a short SSDP check filtered to this host so DLNA is found when probing by IP
        async let dlnaAll = DLNABrowserSource.discoverMediaServers(timeoutSeconds: 1.2)
        let mounted = discoverMountedNetworkShares().filter {
            $0.host.caseInsensitiveCompare(cleaned) == .orderedSame ||
            $0.host.caseInsensitiveCompare(ip) == .orderedSame
        }
        let matchingDLNA = (await dlnaAll).filter { srv in
            guard let h = srv.contentDirectoryControlURL.host else { return false }
            return h == ip || h.caseInsensitiveCompare(cleaned) == .orderedSame
        }
        let services = await probeAllProtocols(
            ip: ip,
            friendlyName: matchingDLNA.first?.friendlyName ?? cleaned,
            dlnaServers: matchingDLNA,
            bonjourWebDAV: [],
            mountedSMB: mounted.filter { $0.kind == .smb }.map { ($0.path, $0.endpointURL, $0.mountPath) },
            mountedNFS: mounted.filter { $0.kind == .nfs }.map { ($0.path, $0.endpointURL, $0.mountPath) }
        )
        guard !services.isEmpty else { return nil }
        return DiscoveredLANHost(
            id: ip,
            hostName: matchingDLNA.first?.friendlyName ?? cleaned,
            ipAddress: ip,
            services: services
        )
    }

    /// Enumerates SMB disk shares on `host` using guest or macOS Keychain (`smbutil view -N`, never prompts or passes passwords in argv).
    public static func enumerateSMBShares(host: String, username: String? = nil) async -> [String] {
        let cleanHost = extractHostFromUserInput(host)
        guard !cleanHost.isEmpty else { return [] }
        let target: String
        if let u = username?.trimmingCharacters(in: .whitespacesAndNewlines), !u.isEmpty {
            let encodedUser = u.addingPercentEncoding(withAllowedCharacters: .urlUserAllowed) ?? u
            target = "//\(encodedUser)@\(cleanHost)"
        } else {
            target = "//guest@\(cleanHost)"
        }
        guard let output = await runQuickCommand("/usr/bin/smbutil", arguments: ["view", "-N", target], timeoutSeconds: 2.0) else {
            return []
        }
        return parseSMBUtilShares(output)
    }

    // MARK: - Pure Parsers (Deterministic & Unit-Tested)

    /// Extracts exported directory paths from `showmount -e <host>` output.
    public static func parseShowmountExports(_ output: String) -> [String] {
        var exports: [String] = []
        var seen: Set<String> = []
        for rawLine in output.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("/") else { continue }
            // Export path is the leading path token before whitespace + client ACL mask (e.g. "/fs/1001/nfs   *")
            let pathToken = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" }).first.map(String.init) ?? ""
            guard pathToken.hasPrefix("/"), !seen.contains(pathToken) else { continue }
            seen.insert(pathToken)
            exports.append(pathToken)
        }
        return exports
    }

    /// Extracts non-hidden Disk share names from `smbutil view` output.
    public static func parseSMBUtilShares(_ output: String) -> [String] {
        var shares: [String] = []
        var seen: Set<String> = []
        for rawLine in output.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  !trimmed.hasPrefix("Share"),
                  !trimmed.hasPrefix("---"),
                  !trimmed.contains("shares listed") else { continue }
            // Format: "<ShareName>   Disk   <Optional Comment>"
            guard let diskRange = trimmed.range(of: #"\s+Disk(\s+|$)"#, options: .regularExpression) else {
                continue
            }
            let name = String(trimmed[..<diskRange.lowerBound]).trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !name.hasSuffix("$"), name.lowercased() != "ipc$", !seen.contains(name) else {
                continue
            }
            seen.insert(name)
            shares.append(name)
        }
        return shares
    }

    /// Extracts server name/version from a Subsonic / Navidrome `ping.view?f=json` response.
    public static func parseSubsonicPingFingerprint(_ data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sub = root["subsonic-response"] as? [String: Any] else {
            return nil
        }
        let type = (sub["type"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let serverVer = (sub["serverVersion"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let apiVer = (sub["version"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let t = type, !t.isEmpty {
            let shortVer = serverVer?.split(separator: " ").first.map(String.init) ?? apiVer ?? ""
            return shortVer.isEmpty ? t.capitalized : "\(t.capitalized) \(shortVer)"
        }
        if let v = apiVer, !v.isEmpty {
            return "Subsonic API \(v)"
        }
        return "Subsonic"
    }

    /// Extracts server name/version from a Jellyfin / Emby `/System/Info/Public` response.
    public static func parseJellyfinPublicInfo(_ data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let serverName = root["ServerName"] as? String,
              !serverName.isEmpty else {
            return nil
        }
        let product = (root["ProductName"] as? String) ?? "Jellyfin"
        let version = (root["Version"] as? String) ?? ""
        return version.isEmpty ? "\(product) (\(serverName))" : "\(product) \(version)"
    }

    public static func extractHostFromUserInput(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.contains("://"), let u = URL(string: trimmed), let h = u.host {
            return h
        }
        if let slash = trimmed.firstIndex(of: "/") {
            let beforeSlash = String(trimmed[..<slash])
            if let colon = beforeSlash.firstIndex(of: ":") {
                return String(beforeSlash[..<colon])
            }
            return beforeSlash
        }
        if let colon = trimmed.firstIndex(of: ":") {
            return String(trimmed[..<colon])
        }
        return trimmed
    }

    // MARK: - Parallel Per-Host Protocol Fingerprinting

    private static func probeAllProtocols(
        ip: String,
        friendlyName: String,
        dlnaServers: [DLNADiscoveredServer],
        bonjourWebDAV: [(url: String, port: Int)],
        mountedSMB: [(share: String, url: String, mountPath: String)],
        mountedNFS: [(exportPath: String, url: String, mountPath: String)]
    ) async -> [DiscoveredLANService] {
        var services: [DiscoveredLANService] = []

        // 1. DLNA / UPnP (already discovered via SSDP, zero credentials!)
        for srv in dlnaServers {
            let ctrl = srv.contentDirectoryControlURL.absoluteString
            let port = srv.contentDirectoryControlURL.port ?? 8200
            services.append(DiscoveredLANService(
                id: "dlna:\(ctrl)",
                kind: .dlna,
                displayName: "\(srv.friendlyName) · DLNA",
                hostName: friendlyName,
                ipAddress: ip,
                port: port,
                endpointURL: ctrl,
                detailSubtitle: "DLNA / UPnP 免密即连",
                badgeLabel: "DLNA · 免密",
                needsAuth: false
            ))
        }

        // Parallel TCP + service probes on this host
        async let smbOpen = quickTCPProbe(host: ip, port: 445, timeout: 0.75)
        async let nfsOpen = quickTCPProbe(host: ip, port: 2049, timeout: 0.75)
        async let navidrome4533 = probeSubsonicEndpoint(ip: ip, port: 4533)
        async let subsonic4040 = probeSubsonicEndpoint(ip: ip, port: 4040)
        async let jellyfin8096 = probeJellyfinEndpoint(ip: ip, port: 8096)
        async let openlist5244 = probeOpenListEndpoint(ip: ip, port: 5244)
        async let webdav5005 = probeWebDAVEndpoint(ip: ip, port: 5005, tls: false)
        async let webdav5006 = probeWebDAVEndpoint(ip: ip, port: 5006, tls: true)
        async let sftpOpen = quickTCPProbe(host: ip, port: 22, timeout: 0.75)

        let isSMB = await smbOpen
        let isNFS = await nfsOpen
        let nav4533 = await navidrome4533
        let sub4040 = await subsonic4040
        let navResult = nav4533 ?? sub4040
        let jfResult = await jellyfin8096
        let olResult = await openlist5244
        let wd5005 = await webdav5005
        let wd5006 = await webdav5006
        let wdResult = wd5005 ?? wd5006
        let isSFTP = await sftpOpen

        // 2. NFS (auto-discover exact exports via `showmount -e`!)
        if isNFS || !mountedNFS.isEmpty {
            var exportPaths: [String] = []
            var seenExports: Set<String> = []
            for m in mountedNFS {
                if !seenExports.contains(m.exportPath) {
                    seenExports.insert(m.exportPath)
                    exportPaths.append(m.exportPath)
                }
            }
            if isNFS, let out = await runQuickCommand("/usr/bin/showmount", arguments: ["-e", ip], timeoutSeconds: 1.2) {
                for p in parseShowmountExports(out) where !seenExports.contains(p) {
                    seenExports.insert(p)
                    exportPaths.append(p)
                }
            }
            if exportPaths.isEmpty {
                services.append(DiscoveredLANService(
                    id: "nfs:\(ip)",
                    kind: .nfs,
                    displayName: "\(friendlyName) (NFS)",
                    hostName: friendlyName,
                    ipAddress: ip,
                    port: 2049,
                    endpointURL: "nfs://\(ip)/",
                    detailSubtitle: "NFS 端口 2049 在线",
                    badgeLabel: "NFS",
                    needsAuth: false
                ))
            } else {
                for exp in exportPaths.prefix(4) {
                    let isMounted = mountedNFS.contains { $0.exportPath == exp }
                    let shortExp = exp.count > 20 ? "…" + String(exp.suffix(18)) : exp
                    services.append(DiscoveredLANService(
                        id: "nfs:\(ip)\(exp)",
                        kind: .nfs,
                        displayName: "\(friendlyName) NFS",
                        hostName: friendlyName,
                        ipAddress: ip,
                        port: 2049,
                        endpointURL: "nfs://\(ip)\(exp)",
                        detailSubtitle: isMounted ? "已挂载导出目录 \(exp)" : "自动发现导出 \(exp) · 免密",
                        badgeLabel: "NFS · \(shortExp)",
                        needsAuth: false,
                        isAlreadyMounted: isMounted
                    ))
                }
            }
        }

        // 3. Navidrome / Subsonic
        if let nav = navResult {
            services.append(DiscoveredLANService(
                id: "subsonic:\(nav.url)",
                kind: .subsonic,
                displayName: "\(friendlyName) · \(nav.label)",
                hostName: friendlyName,
                ipAddress: ip,
                port: nav.port,
                endpointURL: nav.url,
                detailSubtitle: "检测到 \(nav.label) 音乐库服务",
                badgeLabel: nav.label,
                needsAuth: true
            ))
        }

        // 4. Jellyfin / Emby
        if let jf = jfResult {
            services.append(DiscoveredLANService(
                id: "jellyfin:\(jf.url)",
                kind: .jellyfin,
                displayName: "\(friendlyName) · \(jf.label)",
                hostName: friendlyName,
                ipAddress: ip,
                port: jf.port,
                endpointURL: jf.url,
                detailSubtitle: "检测到 \(jf.label) 媒体服务器",
                badgeLabel: jf.label,
                needsAuth: true
            ))
        }

        // 5. OpenList / AList
        if let ol = olResult {
            services.append(DiscoveredLANService(
                id: "openlist:\(ol.url)",
                kind: .openlist,
                displayName: "\(friendlyName) · OpenList",
                hostName: friendlyName,
                ipAddress: ip,
                port: ol.port,
                endpointURL: ol.url,
                detailSubtitle: "检测到 OpenList / AList 服务",
                badgeLabel: "OpenList",
                needsAuth: true
            ))
        }

        // 6. SMB2/3 (prefer already-mounted shares or guest-enumerated shares, fallback to host root)
        if isSMB || !mountedSMB.isEmpty {
            var addedShare = false
            for m in mountedSMB {
                addedShare = true
                let shareTitle = m.share.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                services.append(DiscoveredLANService(
                    id: "smb:\(ip)/\(shareTitle)",
                    kind: .smb,
                    displayName: "\(friendlyName) · \(shareTitle)",
                    hostName: friendlyName,
                    ipAddress: ip,
                    port: 445,
                    endpointURL: "smb://\(ip)/\(shareTitle)",
                    detailSubtitle: "Finder 已挂载（\(m.mountPath)）",
                    badgeLabel: "SMB · \(shareTitle)",
                    needsAuth: false,
                    isAlreadyMounted: true
                ))
            }
            if !addedShare && isSMB {
                let guestShares = await enumerateSMBShares(host: ip, username: nil)
                for sh in guestShares.prefix(4) {
                    addedShare = true
                    services.append(DiscoveredLANService(
                        id: "smb:\(ip)/\(sh)",
                        kind: .smb,
                        displayName: "\(friendlyName) · \(sh)",
                        hostName: friendlyName,
                        ipAddress: ip,
                        port: 445,
                        endpointURL: "smb://\(ip)/\(sh)",
                        detailSubtitle: "发现共享目录 \(sh)",
                        badgeLabel: "SMB · \(sh)",
                        needsAuth: true
                    ))
                }
            }
            if !addedShare {
                services.append(DiscoveredLANService(
                    id: "smb:\(ip)",
                    kind: .smb,
                    displayName: "\(friendlyName) (SMB)",
                    hostName: friendlyName,
                    ipAddress: ip,
                    port: 445,
                    endpointURL: "smb://\(ip)/",
                    detailSubtitle: "SMB2/3 在线 · 补全共享名或点「枚举共享」",
                    badgeLabel: "SMB2/3",
                    needsAuth: true
                ))
            }
        }

        // 7. WebDAV
        if let wd = bonjourWebDAV.first ?? wdResult {
            services.append(DiscoveredLANService(
                id: "webdav:\(wd.url)",
                kind: .webdav,
                displayName: "\(friendlyName) WebDAV",
                hostName: friendlyName,
                ipAddress: ip,
                port: wd.port,
                endpointURL: wd.url,
                detailSubtitle: "WebDAV 端口 \(wd.port) 可用",
                badgeLabel: "WebDAV :\(wd.port)",
                needsAuth: true
            ))
        }

        // 8. SFTP / SSH
        if isSFTP {
            services.append(DiscoveredLANService(
                id: "sftp:\(ip):22",
                kind: .sftp,
                displayName: "\(friendlyName) SFTP",
                hostName: friendlyName,
                ipAddress: ip,
                port: 22,
                endpointURL: "sftp://\(ip):22",
                rootPath: "/",
                detailSubtitle: "SSH / SFTP 端口 22 在线",
                badgeLabel: "SFTP :22",
                needsAuth: true
            ))
        }

        return services
    }

    // MARK: - HTTP Service Fingerprints

    private static func probeSubsonicEndpoint(ip: String, port: Int) async -> (url: String, port: Int, label: String)? {
        guard await quickTCPProbe(host: ip, port: port, timeout: 0.65) else { return nil }
        let base = "http://\(ip):\(port)"
        guard let url = URL(string: "\(base)/rest/ping.view?f=json&v=1.16.1&c=TapeAmp") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 1.0)
        req.httpMethod = "GET"
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200..<500).contains(http.statusCode),
              let label = parseSubsonicPingFingerprint(data) else {
            return nil
        }
        return (base, port, label)
    }

    private static func probeJellyfinEndpoint(ip: String, port: Int) async -> (url: String, port: Int, label: String)? {
        guard await quickTCPProbe(host: ip, port: port, timeout: 0.65) else { return nil }
        let base = "http://\(ip):\(port)"
        guard let url = URL(string: "\(base)/System/Info/Public") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 1.0)
        req.httpMethod = "GET"
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let label = parseJellyfinPublicInfo(data) else {
            return nil
        }
        return (base, port, label)
    }

    private static func probeOpenListEndpoint(ip: String, port: Int) async -> (url: String, port: Int)? {
        guard await quickTCPProbe(host: ip, port: port, timeout: 0.65) else { return nil }
        let base = "http://\(ip):\(port)"
        guard let url = URL(string: "\(base)/api/public/settings") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 1.0)
        req.httpMethod = "GET"
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (json["code"] as? Int) == 200 else {
            return nil
        }
        return (base, port)
    }

    private static func probeWebDAVEndpoint(ip: String, port: Int, tls: Bool) async -> (url: String, port: Int)? {
        guard await quickTCPProbe(host: ip, port: port, timeout: 0.65) else { return nil }
        let scheme = tls ? "https" : "http"
        let base = "\(scheme)://\(ip):\(port)/"
        if tls {
            // Self-signed NAS HTTPS certificates may fail URLSession trust; open port 5006 is Synology/QNAP/fnOS WebDAV HTTPS default.
            return (base, port)
        }
        guard let url = URL(string: base) else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 1.0)
        req.httpMethod = "OPTIONS"
        guard let (_, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse else {
            return nil
        }
        let hasDAV = http.value(forHTTPHeaderField: "DAV") != nil || http.statusCode == 401
        return hasDAV ? (base, port) : nil
    }

    // MARK: - Bonjour (mDNS) Discovery via NetServiceBrowser

    private struct BonjourHint: Sendable {
        let displayName: String
        let ip: String
        let port: Int
        let kind: RemoteSourceKind
        let isTLS: Bool
    }

    private static func discoverBonjourServices(timeoutSeconds: Double) async -> [BonjourHint] {
        await withCheckedContinuation { cont in
            let queue = DispatchQueue(label: "com.tapeamp.bonjour.discovery", qos: .userInitiated)
            queue.async {
                let collector = BonjourCollector()
                let results = collector.run(timeoutSeconds: timeoutSeconds)
                cont.resume(returning: results)
            }
        }
    }

    private final class BonjourCollector: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
        private let serviceSpecs: [(type: String, kind: RemoteSourceKind, isTLS: Bool)] = [
            ("_smb._tcp.", .smb, false),
            ("_nfs._tcp.", .nfs, false),
            ("_sftp-ssh._tcp.", .sftp, false),
            ("_webdav._tcp.", .webdav, false),
            ("_webdavs._tcp.", .webdav, true)
        ]
        private var browsers: [NetServiceBrowser] = []
        private var resolving: [NetService] = []
        private var kindByType: [String: (RemoteSourceKind, Bool)] = [:]
        private var hints: [BonjourHint] = []

        func run(timeoutSeconds: Double) -> [BonjourHint] {
            let rl = RunLoop.current
            for spec in serviceSpecs {
                kindByType[spec.type] = (spec.kind, spec.isTLS)
                let browser = NetServiceBrowser()
                browser.delegate = self
                browser.schedule(in: rl, forMode: .default)
                browser.searchForServices(ofType: spec.type, inDomain: "local.")
                browsers.append(browser)
            }

            let deadline = Date().addingTimeInterval(timeoutSeconds)
            while Date() < deadline {
                rl.run(mode: .default, before: Date().addingTimeInterval(0.08))
            }

            for b in browsers { b.stop() }
            for s in resolving { s.stop() }
            browsers.removeAll()
            resolving.removeAll()
            return hints
        }

        func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
            service.delegate = self
            service.schedule(in: RunLoop.current, forMode: .default)
            service.resolve(withTimeout: 1.2)
            resolving.append(service)
        }

        func netServiceDidResolveAddress(_ sender: NetService) {
            guard let (kind, isTLS) = kindByType[sender.type] else { return }
            var ip: String?
            if let addrs = sender.addresses {
                for addrData in addrs {
                    if let found = extractIPv4(from: addrData) {
                        ip = found
                        break
                    }
                }
            }
            if ip == nil, let hn = sender.hostName {
                ip = LANProtocolDiscovery.resolveIPv4Sync(host: hn)
            }
            guard let resolvedIP = ip, !resolvedIP.isEmpty else { return }
            hints.append(BonjourHint(
                displayName: sender.name,
                ip: resolvedIP,
                port: sender.port > 0 ? sender.port : (kind == .smb ? 445 : (kind == .nfs ? 2049 : 22)),
                kind: kind,
                isTLS: isTLS
            ))
        }

        private func extractIPv4(from data: Data) -> String? {
            data.withUnsafeBytes { raw in
                guard let base = raw.baseAddress, raw.count >= MemoryLayout<sockaddr>.size else { return nil }
                let sa = base.assumingMemoryBound(to: sockaddr.self).pointee
                guard sa.sa_family == sa_family_t(AF_INET), raw.count >= MemoryLayout<sockaddr_in>.size else { return nil }
                var addr = base.assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr
                var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                guard inet_ntop(AF_INET, &addr, &buf, socklen_t(INET_ADDRSTRLEN)) != nil else { return nil }
                let str = String(cString: buf)
                return str == "127.0.0.1" ? nil : str
            }
        }
    }

    // MARK: - Kernel Mounted SMB / NFS Discovery (Instant, 0.2ms)

    private struct MountedShareHint: Sendable {
        let kind: RemoteSourceKind
        let host: String
        let path: String
        let endpointURL: String
        let mountPath: String
    }

    private static func discoverMountedNetworkShares() -> [MountedShareHint] {
        var count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0 else { return [] }
        var mounts = Array<Darwin.statfs>(repeating: Darwin.statfs(), count: Int(count) + 4)
        let bufSize = Int32(mounts.count * MemoryLayout<Darwin.statfs>.stride)
        count = getfsstat(&mounts, bufSize, MNT_NOWAIT)
        guard count > 0 else { return [] }

        var results: [MountedShareHint] = []
        for i in 0..<Int(count) {
            var m = mounts[i]
            let fsType = withUnsafePointer(to: &m.f_fstypename) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MFSTYPENAMELEN)) { String(cString: $0) }
            }.lowercased()
            guard fsType == "smbfs" || fsType == "nfs" else { continue }

            let fromStr = withUnsafePointer(to: &m.f_mntfromname) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
            }
            let onStr = withUnsafePointer(to: &m.f_mntonname) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
            }

            if fsType == "smbfs" {
                // Format: "//user@192.168.x.x/ShareName" or "//192.168.x.x/ShareName"
                let stripped = fromStr.hasPrefix("//") ? String(fromStr.dropFirst(2)) : fromStr
                let withoutUser = stripped.split(separator: "@", maxSplits: 1).last.map(String.init) ?? stripped
                let comps = withoutUser.split(separator: "/", maxSplits: 1)
                guard comps.count == 2 else { continue }
                let hostPart = String(comps[0]).split(separator: ":").first.map(String.init) ?? String(comps[0])
                let shareDecoded = String(comps[1]).removingPercentEncoding ?? String(comps[1])
                results.append(MountedShareHint(
                    kind: .smb,
                    host: hostPart,
                    path: shareDecoded,
                    endpointURL: "smb://\(hostPart)/\(shareDecoded)",
                    mountPath: onStr
                ))
            } else if fsType == "nfs" {
                // macOS Finder mounts read-only FTP volumes as loopback `nfs` with `ftp://...` in f_mntfromname!
                guard let parsed = parseKernelNFSMountFrom(fromStr) else { continue }
                results.append(MountedShareHint(
                    kind: .nfs,
                    host: parsed.host,
                    path: parsed.exportPath,
                    endpointURL: "nfs://\(parsed.host)\(parsed.exportPath)",
                    mountPath: onStr
                ))
            }
        }
        return results
    }

    /// Parses Darwin kernel `f_mntfromname` for real NFS mounts (`host:/export/path`),
    /// explicitly rejecting macOS Finder loopback `ftp://` mounts that also report `f_fstypename == "nfs"`.
    public static func parseKernelNFSMountFrom(_ fromStr: String) -> (host: String, exportPath: String)? {
        let trimmed = fromStr.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("://") else { return nil }
        let comps = trimmed.split(separator: ":", maxSplits: 1)
        guard comps.count == 2 else { return nil }
        let hostPart = String(comps[0]).trimmingCharacters(in: .whitespaces)
        let exportPath = String(comps[1]).trimmingCharacters(in: .whitespaces)
        guard !hostPart.isEmpty, exportPath.hasPrefix("/"), !exportPath.hasPrefix("//") else { return nil }
        return (hostPart, exportPath)
    }

    // MARK: - Low-Level Network & Subprocess Utilities

    private static func quickTCPProbe(host: String, port: Int, timeout: Double) async -> Bool {
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else { return false }
        final class OnceFlag: @unchecked Sendable {
            private let lock = NSLock()
            private var done = false
            func tryConsume() -> Bool {
                lock.withLock {
                    if done { return false }
                    done = true
                    return true
                }
            }
        }
        return await withCheckedContinuation { cont in
            let queue = DispatchQueue(label: "com.tapeamp.lanprobe.\(host).\(port)")
            let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
            let flag = OnceFlag()
            let finish: @Sendable (Bool) -> Void = { ok in
                guard flag.tryConsume() else { return }
                conn.cancel()
                cont.resume(returning: ok)
            }
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(true)
                case .failed, .waiting, .cancelled: finish(false)
                default: break
                }
            }
            conn.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) {
                finish(false)
            }
        }
    }

    private static func resolveIPv4Sync(host: String) -> String? {
        // Fast path if already IPv4
        var addr = in_addr()
        if inet_pton(AF_INET, host, &addr) == 1 {
            return host
        }
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_STREAM
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &res) == 0, let first = res else {
            return nil
        }
        defer { freeaddrinfo(res) }
        var cur: UnsafeMutablePointer<addrinfo>? = first
        while let info = cur {
            if info.pointee.ai_family == AF_INET, let sa = info.pointee.ai_addr {
                var sin = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                if inet_ntop(AF_INET, &sin, &buf, socklen_t(INET_ADDRSTRLEN)) != nil {
                    return String(cString: buf)
                }
            }
            cur = info.pointee.ai_next
        }
        return nil
    }

    private static func currentLocalIPv4Addresses() -> Set<String> {
        var ips: Set<String> = ["127.0.0.1"]
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return ips }
        defer { freeifaddrs(ifaddr) }
        var cur: UnsafeMutablePointer<ifaddrs>? = first
        while let ptr = cur {
            if let sa = ptr.pointee.ifa_addr, sa.pointee.sa_family == sa_family_t(AF_INET) {
                var sin = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                if inet_ntop(AF_INET, &sin, &buf, socklen_t(INET_ADDRSTRLEN)) != nil {
                    ips.insert(String(cString: buf))
                }
            }
            cur = ptr.pointee.ifa_next
        }
        return ips
    }

    private static func runQuickCommand(_ launchPath: String, arguments: [String], timeoutSeconds: Double) async -> String? {
        guard FileManager.default.isExecutableFile(atPath: launchPath) else { return nil }
        return await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: launchPath)
                proc.arguments = arguments
                let pipe = Pipe()
                proc.standardOutput = pipe
                proc.standardError = Pipe()
                do {
                    try proc.run()
                } catch {
                    cont.resume(returning: nil)
                    return
                }
                let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
                timer.schedule(deadline: .now() + timeoutSeconds)
                timer.setEventHandler {
                    if proc.isRunning { proc.terminate() }
                }
                timer.resume()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                proc.waitUntilExit()
                timer.cancel()
                guard proc.terminationStatus == 0 else {
                    cont.resume(returning: nil)
                    return
                }
                cont.resume(returning: String(data: data, encoding: .utf8))
            }
        }
    }
}
