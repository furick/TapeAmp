import Foundation
import TapeAmpAudio

// ============================================================================
// EQ Preset, Offline AutoEQ Headphone Catalog, Device Auto-Switch & Community Feeds
// - Lazy on-demand catalog load (0 MB when EQ sheet hasn't been opened; purgeable on low-memory!)
// - Bilingual Chinese/English brand alias search (e.g. 水月雨 -> Moondrop, 森海 -> Sennheiser)
// - Persistent user custom presets, imported headphone profiles, per-device EQ bindings,
//   and subscribable online static JSON community sources (China no-VPN friendly!).
// ============================================================================

public struct DeviceEQBinding: Codable, Sendable, Equatable {
    public var deviceUID: String
    public var deviceName: String
    public var headphoneEQEnabled: Bool
    public var headphoneProfile: HeadphoneEQProfile?
    public var headphoneStrength: Double
    public var peqEnabled: Bool
    public var peqPreset: PEQPreset

    public init(
        deviceUID: String,
        deviceName: String,
        headphoneEQEnabled: Bool,
        headphoneProfile: HeadphoneEQProfile?,
        headphoneStrength: Double,
        peqEnabled: Bool,
        peqPreset: PEQPreset
    ) {
        self.deviceUID = deviceUID
        self.deviceName = deviceName
        self.headphoneEQEnabled = headphoneEQEnabled
        self.headphoneProfile = headphoneProfile
        self.headphoneStrength = headphoneStrength
        self.peqEnabled = peqEnabled
        self.peqPreset = peqPreset
    }
}

public struct CommunityEQFeedPayload: Codable, Sendable {
    public var name: String?
    public var description: String?
    public var updatedAt: String?
    public var presets: [PEQPreset]?
    public var headphones: [HeadphoneEQProfile]?
}

public struct CommunityEQSource: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public var name: String
    public var url: String
    public var lastSyncedAt: Date?
    public var cachedPresets: [PEQPreset]
    public var cachedHeadphones: [HeadphoneEQProfile]
    public var lastError: String?

    public init(
        id: String = UUID().uuidString,
        name: String,
        url: String,
        lastSyncedAt: Date? = nil,
        cachedPresets: [PEQPreset] = [],
        cachedHeadphones: [HeadphoneEQProfile] = [],
        lastError: String? = nil
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.lastSyncedAt = lastSyncedAt
        self.cachedPresets = cachedPresets
        self.cachedHeadphones = cachedHeadphones
        self.lastError = lastError
    }

    public var totalItemCount: Int {
        cachedPresets.count + cachedHeadphones.count
    }
}

/// Compact wire schema for bundled `Assets/EQ/headphone_autoeq_catalog.json.deflate`
private struct CompactHeadphoneCatalog: Decodable {
    struct Entry: Decodable {
        let id: String
        let b: String        // brand
        let m: String        // model
        let f: String?       // formFactor
        let s: String?       // source
        let p: Double        // preampDB
        let e: [[Double]]    // [[typeCode, freqHz, gainDB, q]]
    }
    let version: Int
    let license: String?
    let items: [Entry]
}

@MainActor
public final class EQPresetRepository: ObservableObject {
    @Published public private(set) var builtInHeadphones: [HeadphoneEQProfile] = []
    @Published public private(set) var isCatalogLoaded: Bool = false
    @Published public private(set) var isCatalogLoading: Bool = false
    @Published public private(set) var customPresets: [PEQPreset] = []
    @Published public private(set) var importedHeadphones: [HeadphoneEQProfile] = []
    @Published public private(set) var deviceBindings: [String: DeviceEQBinding] = [:]
    @Published public private(set) var communitySources: [CommunityEQSource] = []

    public let eqDirectory: URL

    /// Chinese brand alias map so users can search e.g. "森海", "大法", "水月雨", "拜雅", "漫步者", "铁三角", "苹果".
    nonisolated public static let brandAliases: [String: [String]] = [
        "Apple": ["苹果", "airpods", "earpods"],
        "Sony": ["索尼", "大法"],
        "Sennheiser": ["森海塞尔", "森海"],
        "Moondrop": ["水月雨", "水家"],
        "Audio-Technica": ["铁三角", "老铁"],
        "Beyerdynamic": ["拜雅", "拜亚", "拜亚动力"],
        "AKG": ["爱科技"],
        "Bose": ["博士"],
        "HiFiMAN": ["海菲曼", "男人家"],
        "FiiO": ["飞傲"],
        "Edifier": ["漫步者"],
        "Huawei": ["华为"],
        "OPPO": ["欧珀"],
        "Xiaomi": ["小米"],
        "Tanchjim": ["天使吉米"],
        "DUNU": ["达音科"],
        "Shanling": ["山灵"],
        "Simgot": ["兴戈"],
        "Truthear": ["真谛"],
        "Shure": ["舒尔"],
        "Focal": ["劲浪"],
        "Grado": ["歌德"],
        "Koss": ["高斯"],
        "Westone": ["威士顿"],
        "Etymotic": ["音特美", "小四"],
        "7Hz": ["七赫兹"],
        "KZ": ["知识 Zenith"],
        "Soundcore": ["声阔"],
        "Samsung": ["三星"],
        "OnePlus": ["一加"],
        "Beats": ["魔声"],
        "JBL": ["杰宝"],
        "Philips": ["飞利浦"],
        "Meze": ["米泽"],
        "Audeze": ["奥蒂兹"],
        "Final": ["斐乐", "final audio"],
        "Softears": ["软耳"],
        "NF Audio": ["宁梵"],
        "Rose Technics": ["弱水", "弱水时砂"],
        "Kinera": ["王者时代"],
        "Letshuoer": ["铄耳"],
        "Kiwi Ears": ["猕猴桃"],
        "Dunu": ["达音科"]
    ]

    public static let featuredBrands: [String] = [
        "Apple", "Sony", "Sennheiser", "Moondrop", "Audio-Technica",
        "Beyerdynamic", "AKG", "HiFiMAN", "Bose", "FiiO",
        "Edifier", "Huawei", "Truthear", "7Hz", "Focal", "Shure", "Koss", "KZ"
    ]

    public static func brandDisplayLabel(_ brand: String) -> String {
        switch brand {
        case "Sennheiser": return "森海塞尔"
        case "Moondrop": return "水月雨"
        case "Audio-Technica": return "铁三角"
        case "Beyerdynamic": return "拜雅"
        case "FiiO": return "飞傲"
        case "Edifier": return "漫步者"
        case "Huawei": return "华为"
        case "Shure": return "舒尔"
        case "Focal": return "劲浪"
        default: return brand
        }
    }

    public init(dataDirectory: URL? = nil) {
        let baseDir: URL
        if let dir = dataDirectory {
            baseDir = dir
        } else {
            let appSup = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            baseDir = appSup.appendingPathComponent("TapeAmp", isDirectory: true)
        }
        self.eqDirectory = baseDir.appendingPathComponent("EQ", isDirectory: true)
        try? FileManager.default.createDirectory(at: eqDirectory, withIntermediateDirectories: true)
        loadPersistedUserData()
    }

    // MARK: - 1. Lazy Headphone Catalog Loading & Memory Release

    public func ensureCatalogLoaded() {
        guard !isCatalogLoaded, !isCatalogLoading else { return }
        isCatalogLoading = true
        let eqDir = self.eqDirectory

        Task.detached(priority: .userInitiated) {
            let loaded = Self.loadCatalogFromDisk(userEQDir: eqDir)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.builtInHeadphones = loaded
                self.isCatalogLoaded = true
                self.isCatalogLoading = false
            }
        }
    }

    /// Releases in-memory catalog array when entering background low-memory mode (0 MB idle overhead).
    public func purgeCatalogMemory() {
        builtInHeadphones = []
        isCatalogLoaded = false
        isCatalogLoading = false
    }

    public var allAvailableHeadphones: [HeadphoneEQProfile] {
        var result: [HeadphoneEQProfile] = []
        result.reserveCapacity(importedHeadphones.count + builtInHeadphones.count + 32)
        result.append(contentsOf: importedHeadphones)
        for src in communitySources {
            result.append(contentsOf: src.cachedHeadphones)
        }
        result.append(contentsOf: builtInHeadphones)
        return result
    }

    public var allCommunityStylePresets: [PEQPreset] {
        communitySources.flatMap(\.cachedPresets)
    }

    /// Instant bilingual brand + model search (supports Chinese aliases like "森海 650", "水月雨", "大法 xm5").
    public func searchHeadphones(query: String, brandFilter: String?, limit: Int = 120) -> [HeadphoneEQProfile] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let tokens = trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let pool = allAvailableHeadphones

        var matches: [(score: Int, item: HeadphoneEQProfile)] = []
        matches.reserveCapacity(min(pool.count, limit * 2))

        for hp in pool {
            if let bf = brandFilter, !bf.isEmpty {
                if hp.brand.caseInsensitiveCompare(bf) != .orderedSame {
                    continue
                }
            }
            if tokens.isEmpty {
                matches.append((0, hp))
                if matches.count >= limit { break }
                continue
            }

            let haystack = buildSearchHaystack(for: hp)
            var matchedAll = true
            var score = 0
            for tok in tokens {
                if haystack.contains(tok) {
                    if hp.model.lowercased().hasPrefix(tok) || hp.brand.lowercased().hasPrefix(tok) {
                        score += 3
                    } else {
                        score += 1
                    }
                } else {
                    matchedAll = false
                    break
                }
            }
            if matchedAll {
                matches.append((score, hp))
            }
        }

        if !tokens.isEmpty {
            matches.sort {
                if $0.score != $1.score { return $0.score > $1.score }
                return $0.item.displayName.localizedCaseInsensitiveCompare($1.item.displayName) == .orderedAscending
            }
        }
        return Array(matches.prefix(limit).map(\.item))
    }

    private func buildSearchHaystack(for hp: HeadphoneEQProfile) -> String {
        var parts = [hp.brand.lowercased(), hp.model.lowercased(), hp.formFactor.lowercased()]
        for a in hp.aliases { parts.append(a.lowercased()) }
        if let mapped = Self.brandAliases[hp.brand] {
            parts.append(contentsOf: mapped)
        }
        return parts.joined(separator: " ")
    }

    // MARK: - 2. User Custom Presets & Imported Headphone Profiles

    public func saveCustomPreset(_ preset: PEQPreset) {
        if let idx = customPresets.firstIndex(where: { $0.id == preset.id }) {
            customPresets[idx] = preset
        } else {
            customPresets.insert(preset, at: 0)
        }
        persistJSON(customPresets, filename: "custom_presets.json")
    }

    public func deleteCustomPreset(id: String) {
        customPresets.removeAll { $0.id == id }
        persistJSON(customPresets, filename: "custom_presets.json")
    }

    public func saveImportedHeadphone(_ profile: HeadphoneEQProfile) {
        if let idx = importedHeadphones.firstIndex(where: { $0.id == profile.id }) {
            importedHeadphones[idx] = profile
        } else {
            importedHeadphones.insert(profile, at: 0)
        }
        persistJSON(importedHeadphones, filename: "custom_headphones.json")
    }

    public func deleteImportedHeadphone(id: String) {
        importedHeadphones.removeAll { $0.id == id }
        persistJSON(importedHeadphones, filename: "custom_headphones.json")
    }

    // MARK: - 3. Per-Device Auto-Switch Bindings

    public func saveDeviceBinding(_ binding: DeviceEQBinding) {
        deviceBindings[binding.deviceUID] = binding
        persistJSON(deviceBindings, filename: "device_eq_bindings.json")
    }

    public func removeDeviceBinding(forDeviceUID uid: String) {
        deviceBindings.removeValue(forKey: uid)
        persistJSON(deviceBindings, filename: "device_eq_bindings.json")
    }

    public func binding(forDeviceUID uid: String) -> DeviceEQBinding? {
        deviceBindings[uid]
    }

    // MARK: - 4. Online Community EQ Sources (Static JSON Feeds — No-VPN / Custom Mirror Ready)

    public func addCommunitySource(name: String, urlString: String) -> CommunityEQSource {
        let trimmedURL = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = trimmedName.isEmpty ? (URL(string: trimmedURL)?.host ?? "在线预设源") : trimmedName
        let src = CommunityEQSource(name: resolvedName, url: trimmedURL)
        communitySources.insert(src, at: 0)
        persistJSON(communitySources, filename: "community_sources.json")
        return src
    }

    public func removeCommunitySource(id: String) {
        communitySources.removeAll { $0.id == id }
        persistJSON(communitySources, filename: "community_sources.json")
    }

    public func refreshCommunitySource(id: String) async -> (ok: Bool, message: String) {
        guard let idx = communitySources.firstIndex(where: { $0.id == id }) else {
            return (false, "未找到该预设源")
        }
        let source = communitySources[idx]
        guard let url = URL(string: source.url),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            communitySources[idx].lastError = "无效的链接地址"
            persistJSON(communitySources, filename: "community_sources.json")
            return (false, "无效的链接地址")
        }

        do {
            var req = URLRequest(url: url, timeoutInterval: 12.0)
            req.cachePolicy = .reloadIgnoringLocalCacheData
            let (data, resp) = try await URLSession.shared.data(for: req)
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw NSError(domain: "EQFeed", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"])
            }
            let parsed = try Self.parseCommunityFeedData(data, sourceName: source.name)
            if let curIdx = communitySources.firstIndex(where: { $0.id == id }) {
                if let feedName = parsed.feedName, !feedName.isEmpty, communitySources[curIdx].name == (url.host ?? "") {
                    communitySources[curIdx].name = feedName
                }
                communitySources[curIdx].cachedPresets = parsed.presets
                communitySources[curIdx].cachedHeadphones = parsed.headphones
                communitySources[curIdx].lastSyncedAt = Date()
                communitySources[curIdx].lastError = nil
                persistJSON(communitySources, filename: "community_sources.json")
            }
            return (true, "已同步 \(parsed.presets.count) 个预设与 \(parsed.headphones.count) 款耳机配置")
        } catch {
            if let curIdx = communitySources.firstIndex(where: { $0.id == id }) {
                communitySources[curIdx].lastError = error.localizedDescription
                persistJSON(communitySources, filename: "community_sources.json")
            }
            return (false, "同步失败：\(error.localizedDescription)")
        }
    }

    /// Parses a remote community feed supporting:
    /// 1) TapeAmp structured feed JSON (`{ name, presets: [...], headphones: [...] }`)
    /// 2) Poweramp JSON array (`[{ name, preamp, bands: [...] }]`)
    /// 3) Plain AutoEQ / Equalizer APO `.txt` file hosted at any URL!
    public static func parseCommunityFeedData(_ data: Data, sourceName: String) throws -> (feedName: String?, presets: [PEQPreset], headphones: [HeadphoneEQProfile]) {
        let decoder = JSONDecoder()
        if let feed = try? decoder.decode(CommunityEQFeedPayload.self, from: data),
           (feed.presets != nil || feed.headphones != nil) {
            return (feed.name, feed.presets ?? [], feed.headphones ?? [])
        }
        if let text = String(data: data, encoding: .utf8) {
            switch EQPresetCodec.detectAndParse(text, fallbackName: sourceName) {
            case .success(let single):
                return (nil, [single.asStylePreset()], [])
            case .failure:
                break
            }
        }
        throw NSError(domain: "EQFeed", code: 2, userInfo: [NSLocalizedDescriptionKey: "不支持的在线预设源格式"])
    }

    // MARK: - 5. Private Disk Helpers

    private func loadPersistedUserData() {
        customPresets = loadJSON([PEQPreset].self, filename: "custom_presets.json") ?? []
        importedHeadphones = loadJSON([HeadphoneEQProfile].self, filename: "custom_headphones.json") ?? []
        deviceBindings = loadJSON([String: DeviceEQBinding].self, filename: "device_eq_bindings.json") ?? [:]
        communitySources = loadJSON([CommunityEQSource].self, filename: "community_sources.json") ?? []
    }

    private func persistJSON<T: Encodable>(_ value: T, filename: String) {
        let url = eqDirectory.appendingPathComponent(filename)
        if let data = try? JSONEncoder().encode(value) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private func loadJSON<T: Decodable>(_ type: T.Type, filename: String) -> T? {
        let url = eqDirectory.appendingPathComponent(filename)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private nonisolated static func loadCatalogFromDisk(userEQDir: URL) -> [HeadphoneEQProfile] {
        let candidateURLs = resolveCatalogCandidateURLs(userEQDir: userEQDir)
        for url in candidateURLs {
            guard FileManager.default.fileExists(atPath: url.path),
                  let rawData = try? Data(contentsOf: url) else { continue }

            let jsonData: Data
            if url.pathExtension.lowercased() == "deflate" {
                guard let inflated = try? (rawData as NSData).decompressed(using: .zlib) as Data else { continue }
                jsonData = inflated
            } else {
                jsonData = rawData
            }

            if let compact = try? JSONDecoder().decode(CompactHeadphoneCatalog.self, from: jsonData) {
                return compact.items.map { item in
                    let bands = item.e.enumerated().compactMap { idx, arr -> PEQBand? in
                        guard arr.count >= 4 else { return nil }
                        let fType: PEQFilterType
                        switch Int(arr[0].rounded()) {
                        case 1: fType = .lowShelf
                        case 2: fType = .highShelf
                        case 3: fType = .lowPass
                        case 4: fType = .highPass
                        default: fType = .peak
                        }
                        return PEQBand(
                            id: idx,
                            enabled: true,
                            type: fType,
                            frequency: arr[1],
                            gainDB: arr[2],
                            q: arr[3]
                        )
                    }
                    let aliases = brandAliases[item.b] ?? []
                    return HeadphoneEQProfile(
                        id: item.id,
                        brand: item.b,
                        model: item.m,
                        aliases: aliases,
                        formFactor: item.f ?? "耳机",
                        source: item.s ?? "AutoEQ",
                        preampDB: item.p,
                        bands: bands
                    )
                }
            }
        }
        return []
    }

    private nonisolated static func resolveCatalogCandidateURLs(userEQDir: URL) -> [URL] {
        let names = ["headphone_autoeq_catalog.json", "headphone_autoeq_catalog.json.deflate"]
        var urls: [URL] = []

        // 1. User override directory
        for n in names { urls.append(userEQDir.appendingPathComponent(n)) }

        // 2. Bundled app Resources/EQ/
        if let resURL = Bundle.main.resourceURL {
            let eqRes = resURL.appendingPathComponent("EQ", isDirectory: true)
            for n in names { urls.append(eqRes.appendingPathComponent(n)) }
            for n in names { urls.append(resURL.appendingPathComponent(n)) }
        }

        // 3. Dev / SwiftPM workspace paths
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        for n in names { urls.append(cwd.appendingPathComponent("Assets/EQ/\(n)")) }

        var probe = Bundle.main.bundleURL
        for _ in 0..<6 {
            for n in names { urls.append(probe.appendingPathComponent("Assets/EQ/\(n)")) }
            probe.deleteLastPathComponent()
        }
        return urls
    }
}
