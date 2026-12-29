import Foundation
import CoreGraphics

// ============================================================================
// TapeAmpLibrary: Unified CN/EN Pinyin Collation, Acronym Search & Fast Sorter
//
// Design invariants:
// - Unified A–Z buckets for mixed Chinese (Simplified & Traditional), English,
//   accented Latin, and Japanese Kana; ONLY pure digits/untransliterable symbols
//   fall into `#`.
// - Within each A–Z bucket, English/Latin-led entries sort BEFORE Chinese Pinyin
//   entries (e.g. C: Coldplay -> 陈慧娴 -> 陈奕迅) for crisp visual scanning.
// - Strips leading noise punctuation (e.g. `¡TRE!` -> T, `《七里香》` -> Q) and
//   includes curated music-domain polyphone fixes (e.g. `朴树` -> P, `单依纯` -> S).
// - Thread-safe bounded caching + Schwartzian pre-keyed sorting: sorting 4,000+
//   tracks or 1,000+ albums completes in ~2–6 ms off the main thread.
// ============================================================================

public struct SortCollationKey: Sendable, Comparable, Hashable {
    /// Display bucket: `"A"`..."Z"` or `"#"`.
    public let bucket: String
    /// `0...25` for `A...Z`, `26` for `#`.
    public let bucketRank: UInt8
    /// `true` when the first meaningful character is Latin (`A–Z` / accented Latin),
    /// `false` for CJK/Kana/digits. Within an `A–Z` bucket, `true` sorts before `false`.
    public let isLatinLead: Bool
    /// Normalized lowercase ASCII sort key (English lowercase or Mandarin Pinyin without tone marks).
    public let primaryKey: String
    /// Compact acronym of word/character initials (e.g. `"周杰伦"` -> `"zjl"`, `"Linkin Park"` -> `"lp"`).
    public let acronym: String
    /// Deterministic tie-breaker when two distinct strings share identical primary keys.
    public let rawTieBreaker: String

    public init(
        bucket: String,
        bucketRank: UInt8,
        isLatinLead: Bool,
        primaryKey: String,
        acronym: String,
        rawTieBreaker: String
    ) {
        self.bucket = bucket
        self.bucketRank = bucketRank
        self.isLatinLead = isLatinLead
        self.primaryKey = primaryKey
        self.acronym = acronym
        self.rawTieBreaker = rawTieBreaker
    }

    public static func < (lhs: SortCollationKey, rhs: SortCollationKey) -> Bool {
        if lhs.bucketRank != rhs.bucketRank {
            return lhs.bucketRank < rhs.bucketRank
        }
        if lhs.bucketRank < 26 && lhs.isLatinLead != rhs.isLatinLead {
            return lhs.isLatinLead && !rhs.isLatinLead
        }
        if lhs.primaryKey != rhs.primaryKey {
            return lhs.primaryKey < rhs.primaryKey
        }
        return lhs.rawTieBreaker < rhs.rawTieBreaker
    }
}

public struct AlphabetSection<Item: Identifiable>: Identifiable {
    public let letter: String
    public let startIndex: Int
    public let items: [Item]
    public var id: String { letter }

    public init(letter: String, startIndex: Int, items: [Item]) {
        self.letter = letter
        self.startIndex = startIndex
        self.items = items
    }
}

extension AlphabetSection: Sendable where Item: Sendable {}

public struct LibraryAlphabetIndex<Item: Identifiable> {
    public let sections: [AlphabetSection<Item>]
    public let availableLetters: Set<String>
    public let countsByLetter: [String: Int]
    public let totalCount: Int

    public static var empty: LibraryAlphabetIndex<Item> {
        LibraryAlphabetIndex(sections: [], availableLetters: [], countsByLetter: [:], totalCount: 0)
    }

    public init(
        sections: [AlphabetSection<Item>],
        availableLetters: Set<String>,
        countsByLetter: [String: Int],
        totalCount: Int
    ) {
        self.sections = sections
        self.availableLetters = availableLetters
        self.countsByLetter = countsByLetter
        self.totalCount = totalCount
    }
}

extension LibraryAlphabetIndex: Sendable where Item: Sendable {}

/// Thread-safe, bounded-memory Chinese Pinyin & mixed-script collation indexer.
public final class ChinesePinyinIndexer: @unchecked Sendable {
    public static let shared = ChinesePinyinIndexer()

    public static let allBuckets: [String] = [
        "A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L", "M",
        "N", "O", "P", "Q", "R", "S", "T", "U", "V", "W", "X", "Y", "Z", "#"
    ]

    private let lock = NSLock()
    private var keyCache: [String: SortCollationKey] = [:]
    private var scalarPinyinCache: [UInt32: String] = [:]
    private let maxKeyCacheCount = 16_384
    private let maxScalarCacheCount = 12_288

    /// Curated music-domain multi-character prefix overrides for common polyphones.
    private static let leadingPhraseOverrides: [(prefix: String, pinyin: String, acronym: String)] = [
        ("朴树", "pushu", "ps"),
        ("单依纯", "shanyichun", "syc"),
        ("单田芳", "shantianfang", "stf"),
        ("曾轶可", "zengyike", "zyk"),
        ("曾沛慈", "zengpeici", "zpc"),
        ("曾比特", "zengbite", "zbt"),
        ("曾咏欣", "zengyongxin", "zyx"),
        ("解晓东", "xiexiaodong", "xxd"),
        ("重塑雕像", "chongsudiaoxiang", "csdx"),
        ("重塑", "chongsu", "cs"),
        ("重庆", "chongqing", "cq"),
        ("重生", "chongsheng", "cs"),
        ("重逢", "chongfeng", "cf"),
        ("重来", "chonglai", "cl"),
        ("长安", "changan", "ca"),
        ("长城", "changcheng", "cc"),
        ("长夜", "changye", "cy"),
        ("长恨", "changhen", "ch"),
        ("长相思", "changxiangsi", "cxs"),
        ("长亭", "changting", "ct"),
        ("长路", "changlu", "cl"),
        ("长街", "changjie", "cj"),
        ("长风", "changfeng", "cf"),
        ("长空", "changkong", "ck"),
        ("乐队", "yuedui", "yd"),
        ("乐团", "yuetuan", "yt"),
        ("乐章", "yuezhang", "yz"),
        ("乐府", "yuefu", "yf"),
        ("尉迟", "yuchi", "yc"),
        ("万俟", "moqi", "mq")
    ]

    /// High-frequency surname/leading-character polyphone overrides when appearing as the first Han character.
    private static let leadingSurnameOverrides: [UnicodeScalar: String] = [
        "朴": "pu",
        "单": "shan",
        "單": "shan",
        "曾": "zeng",
        "仇": "qiu",
        "查": "zha",
        "区": "ou",
        "區": "ou",
        "解": "xie",
        "翟": "zhai",
        "缪": "miao",
        "繆": "miao",
        "冼": "xian",
        "瞿": "qu",
        "褚": "chu",
        "沈": "shen",
        "盛": "sheng",
        "俞": "yu",
        "乐": "yue",
        "樂": "yue"
    ]

    private init() {}

    /// Computes (or retrieves cached) unified CN/EN `SortCollationKey` for any track title, album, or artist.
    public func sortKey(for rawText: String) -> SortCollationKey {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return SortCollationKey(
                bucket: "#",
                bucketRank: 26,
                isLatinLead: false,
                primaryKey: "",
                acronym: "",
                rawTieBreaker: ""
            )
        }

        lock.lock()
        if let hit = keyCache[trimmed] {
            lock.unlock()
            return hit
        }
        lock.unlock()

        let computed = computeSortKey(for: trimmed)

        lock.lock()
        if keyCache.count >= maxKeyCacheCount {
            keyCache.removeAll(keepingCapacity: true)
        }
        keyCache[trimmed] = computed
        lock.unlock()

        return computed
    }

    /// Bucket letter (`"A"..."Z"` or `"#"`) for quick grouping and alphabet jump bars.
    public func bucket(for rawText: String) -> String {
        sortKey(for: rawText).bucket
    }

    /// Returns `true` when `query` is composed purely of ASCII letters (`a-z`), ideal for Pinyin initial/full matching.
    public static func isAsciiLettersQuery(_ normalizedLowerQuery: String) -> Bool {
        guard !normalizedLowerQuery.isEmpty else { return false }
        for b in normalizedLowerQuery.utf8 {
            if b < 97 || b > 122 { return false }
        }
        return true
    }

    /// Unified search matcher supporting literal substring + Pinyin initials (`zjl` -> `周杰伦`) + full Pinyin (`zhoujie` -> `周杰伦`).
    public func matchesSearch(_ text: String, normalizedLowerQuery q: String) -> Bool {
        guard !q.isEmpty else { return true }
        guard !text.isEmpty else { return false }

        if text.lowercased().contains(q) {
            return true
        }

        guard Self.isAsciiLettersQuery(q) else { return false }
        let key = sortKey(for: text)
        if q.count == 1 {
            return key.acronym.hasPrefix(q) || key.primaryKey.hasPrefix(q)
        }
        if key.acronym.contains(q) {
            return true
        }
        if key.primaryKey.contains(q) {
            return true
        }
        return false
    }

    // MARK: - Core Computation

    private func computeSortKey(for text: String) -> SortCollationKey {
        let stem = stripLeadingNoise(text)
        let rawLower = text.lowercased()
        guard let firstScalar = stem.unicodeScalars.first else {
            return SortCollationKey(
                bucket: "#",
                bucketRank: 26,
                isLatinLead: false,
                primaryKey: rawLower,
                acronym: "",
                rawTieBreaker: rawLower
            )
        }

        // Fast path: pure ASCII string (zero CFStringTransform overhead!)
        if stem.utf8.allSatisfy({ $0 < 128 }) {
            let lower = stem.lowercased()
            let acronym = extractAsciiAcronym(from: lower)
            let firstByte = lower.utf8.first ?? 0
            if firstByte >= 97 && firstByte <= 122 {
                let rank = UInt8(firstByte - 97)
                let letter = Self.allBuckets[Int(rank)]
                return SortCollationKey(
                    bucket: letter,
                    bucketRank: rank,
                    isLatinLead: true,
                    primaryKey: lower,
                    acronym: acronym,
                    rawTieBreaker: rawLower
                )
            } else {
                return SortCollationKey(
                    bucket: "#",
                    bucketRank: 26,
                    isLatinLead: false,
                    primaryKey: lower,
                    acronym: acronym,
                    rawTieBreaker: rawLower
                )
            }
        }

        // Mixed / CJK / Accented Latin / Kana path
        let isLatinLead = Self.isLatinScalar(firstScalar)
        var primaryBuf = ""
        primaryBuf.reserveCapacity(stem.count * 3)
        var acronymBuf = ""
        acronymBuf.reserveCapacity(min(stem.count, 16))

        var remainder = stem[...]

        // 1. Check curated leading music-domain phrase overrides first
        var consumedOverride = false
        for rule in Self.leadingPhraseOverrides {
            if remainder.hasPrefix(rule.prefix) {
                primaryBuf.append(rule.pinyin)
                acronymBuf.append(rule.acronym)
                remainder = remainder.dropFirst(rule.prefix.count)
                consumedOverride = true
                break
            }
        }

        // 2. Check leading surname polyphone override if no multi-char phrase matched
        if !consumedOverride, let lead = remainder.unicodeScalars.first,
           let overridePinyin = Self.leadingSurnameOverrides[lead] {
            primaryBuf.append(overridePinyin)
            if let ch = overridePinyin.first {
                acronymBuf.append(ch)
            }
            remainder = remainder.dropFirst(1)
        }

        // 3. Process remaining scalars using per-scalar Pinyin cache
        var inLatinWord = false
        for scalar in remainder.unicodeScalars {
            let v = scalar.value
            if (v >= 65 && v <= 90) || (v >= 97 && v <= 122) {
                let lowerChar = Character(UnicodeScalar(v >= 65 && v <= 90 ? v + 32 : v)!)
                primaryBuf.append(lowerChar)
                if !inLatinWord {
                    acronymBuf.append(lowerChar)
                    inLatinWord = true
                }
            } else if v >= 48 && v <= 57 {
                let digit = Character(scalar)
                primaryBuf.append(digit)
                if !inLatinWord {
                    acronymBuf.append(digit)
                    inLatinWord = true
                }
            } else if CharacterSet.whitespacesAndNewlines.contains(scalar) || Self.isNoisePunctuation(scalar) {
                inLatinWord = false
            } else {
                inLatinWord = false
                let roman = transliterateScalar(scalar)
                if !roman.isEmpty {
                    primaryBuf.append(roman)
                    if let firstAscii = roman.first, firstAscii.isASCII {
                        acronymBuf.append(firstAscii)
                    }
                }
            }
        }

        let cleanPrimary = primaryBuf.isEmpty ? rawLower : primaryBuf
        if let leadAscii = cleanPrimary.utf8.first, leadAscii >= 97 && leadAscii <= 122 {
            let rank = UInt8(leadAscii - 97)
            let letter = Self.allBuckets[Int(rank)]
            return SortCollationKey(
                bucket: letter,
                bucketRank: rank,
                isLatinLead: isLatinLead,
                primaryKey: cleanPrimary,
                acronym: acronymBuf,
                rawTieBreaker: rawLower
            )
        } else {
            return SortCollationKey(
                bucket: "#",
                bucketRank: 26,
                isLatinLead: false,
                primaryKey: cleanPrimary,
                acronym: acronymBuf,
                rawTieBreaker: rawLower
            )
        }
    }

    private func transliterateScalar(_ scalar: UnicodeScalar) -> String {
        let code = scalar.value
        lock.lock()
        if let hit = scalarPinyinCache[code] {
            lock.unlock()
            return hit
        }
        lock.unlock()

        let mutable = NSMutableString(string: String(scalar))
        CFStringTransform(mutable, nil, kCFStringTransformToLatin, false)
        CFStringTransform(mutable, nil, kCFStringTransformStripCombiningMarks, false)
        let lower = (mutable as String).lowercased()

        // Keep only lowercase ASCII letters & digits
        var cleaned = ""
        cleaned.reserveCapacity(lower.count)
        for u in lower.unicodeScalars {
            let v = u.value
            if (v >= 97 && v <= 122) || (v >= 48 && v <= 57) {
                cleaned.unicodeScalars.append(u)
            }
        }

        lock.lock()
        if scalarPinyinCache.count >= maxScalarCacheCount {
            scalarPinyinCache.removeAll(keepingCapacity: true)
        }
        scalarPinyinCache[code] = cleaned
        lock.unlock()

        return cleaned
    }

    private func stripLeadingNoise(_ text: String) -> String {
        var idx = text.unicodeScalars.startIndex
        let end = text.unicodeScalars.endIndex
        while idx < end {
            let s = text.unicodeScalars[idx]
            if CharacterSet.whitespacesAndNewlines.contains(s) || Self.isNoisePunctuation(s) {
                idx = text.unicodeScalars.index(after: idx)
            } else {
                break
            }
        }
        return String(text.unicodeScalars[idx..<end])
    }

    private func extractAsciiAcronym(from lowerAscii: String) -> String {
        var out = ""
        var inWord = false
        for b in lowerAscii.utf8 {
            if (b >= 97 && b <= 122) || (b >= 48 && b <= 57) {
                if !inWord {
                    out.append(Character(UnicodeScalar(b)))
                    inWord = true
                }
            } else {
                inWord = false
            }
        }
        return out
    }

    private static func isLatinScalar(_ scalar: UnicodeScalar) -> Bool {
        let v = scalar.value
        // Basic Latin letters + Latin-1 Supplement letters + Latin Extended-A/B
        if (v >= 0x0041 && v <= 0x005A) || (v >= 0x0061 && v <= 0x007A) { return true }
        if (v >= 0x00C0 && v <= 0x00D6) || (v >= 0x00D8 && v <= 0x00F6) || (v >= 0x00F8 && v <= 0x024F) { return true }
        return false
    }

    private static func isNoisePunctuation(_ scalar: UnicodeScalar) -> Bool {
        if CharacterSet.punctuationCharacters.contains(scalar) || CharacterSet.symbols.contains(scalar) {
            return true
        }
        return false
    }
}

// ============================================================================
// High-Performance Schwartzian Sorter & Alphabet Section Builder
// ============================================================================

public enum LibrarySorter {
    /// Compares two collation keys in ascending (`A..Z #`) or descending (`Z..A #`) order,
    /// always keeping non-alphabetic `#` items cleanly at the bottom (Apple Music / Finder standard).
    private static func compareCollation(_ a: SortCollationKey, _ b: SortCollationKey, ascending: Bool) -> Bool {
        if ascending {
            return a < b
        }
        let aIsOther = (a.bucketRank >= 26)
        let bIsOther = (b.bucketRank >= 26)
        if aIsOther != bIsOther {
            return !aIsOther
        }
        return a > b
    }

    /// Compares release years while ALWAYS sinking missing years (`<= 0`) to the bottom in both asc & desc modes.
    private static func compareYear(_ a: Int, _ b: Int, ascending: Bool) -> Bool? {
        if a == b { return nil }
        let aMissing = (a <= 0)
        let bMissing = (b <= 0)
        if aMissing != bMissing {
            return !aMissing
        }
        return ascending ? (a < b) : (a > b)
    }

    private struct AudioSpecRank: Comparable {
        let isDSD: Int
        let bitDepth: Int
        let sampleRate: Int
        let bitrate: Int64

        static func < (lhs: AudioSpecRank, rhs: AudioSpecRank) -> Bool {
            if lhs.isDSD != rhs.isDSD { return lhs.isDSD < rhs.isDSD }
            if lhs.bitDepth != rhs.bitDepth { return lhs.bitDepth < rhs.bitDepth }
            if lhs.sampleRate != rhs.sampleRate { return lhs.sampleRate < rhs.sampleRate }
            return lhs.bitrate < rhs.bitrate
        }
    }

    private static func audioSpecRank(format: String, bitDepth: Int, sampleRate: Int, bitrate: Int64) -> AudioSpecRank {
        let upper = format.uppercased()
        let isDSD = (upper == "DSF" || upper == "DFF") ? 1 : 0
        return AudioSpecRank(isDSD: isDSD, bitDepth: bitDepth, sampleRate: sampleRate, bitrate: bitrate)
    }

    /// Legacy 4-way sort helper (retained for backward compatibility).
    public static func sortTracks(_ input: [TrackRecord], by order: LibrarySortOrder) -> [TrackRecord] {
        sortTracks(input, by: order.toSortSpec(for: .tracks))
    }

    /// High-performance Schwartzian track sorter supporting all 11 local Hi-Fi fields × Asc/Desc.
    public static func sortTracks(_ input: [TrackRecord], by spec: LibrarySortSpec) -> [TrackRecord] {
        guard input.count > 1 else { return input }
        let indexer = ChinesePinyinIndexer.shared
        let asc = (spec.direction == .ascending)

        switch spec.field {
        case .addedAt:
            let keyed = input.map { t in
                (track: t, albumKey: indexer.sortKey(for: t.album), titleKey: indexer.sortKey(for: t.title))
            }
            return keyed.sorted { a, b in
                if a.track.addedAt != b.track.addedAt {
                    return asc ? (a.track.addedAt < b.track.addedAt) : (a.track.addedAt > b.track.addedAt)
                }
                if a.albumKey != b.albumKey { return a.albumKey < b.albumKey }
                if a.track.discNumber != b.track.discNumber { return a.track.discNumber < b.track.discNumber }
                if a.track.trackNumber != b.track.trackNumber { return a.track.trackNumber < b.track.trackNumber }
                return a.titleKey < b.titleKey
            }.map(\.track)

        case .modifiedAt:
            let keyed = input.map { t in
                (track: t, titleKey: indexer.sortKey(for: t.title))
            }
            return keyed.sorted { a, b in
                let aMod = a.track.modifiedAt > 0 ? a.track.modifiedAt : a.track.addedAt
                let bMod = b.track.modifiedAt > 0 ? b.track.modifiedAt : b.track.addedAt
                if aMod != bMod {
                    return asc ? (aMod < bMod) : (aMod > bMod)
                }
                return a.titleKey < b.titleKey
            }.map(\.track)

        case .title, .trackCount, .albumCount:
            let keyed = input.map { t in
                (track: t, titleKey: indexer.sortKey(for: t.title), artistKey: indexer.sortKey(for: t.artist))
            }
            return keyed.sorted { a, b in
                if a.titleKey != b.titleKey { return compareCollation(a.titleKey, b.titleKey, ascending: asc) }
                if a.artistKey != b.artistKey { return a.artistKey < b.artistKey }
                return a.track.id < b.track.id
            }.map(\.track)

        case .artist:
            let keyed = input.map { t in
                (
                    track: t,
                    artistKey: indexer.sortKey(for: t.artist),
                    albumKey: indexer.sortKey(for: t.album),
                    titleKey: indexer.sortKey(for: t.title)
                )
            }
            return keyed.sorted { a, b in
                if a.artistKey != b.artistKey { return compareCollation(a.artistKey, b.artistKey, ascending: asc) }
                if a.albumKey != b.albumKey { return a.albumKey < b.albumKey }
                if a.track.discNumber != b.track.discNumber { return a.track.discNumber < b.track.discNumber }
                if a.track.trackNumber != b.track.trackNumber { return a.track.trackNumber < b.track.trackNumber }
                return a.titleKey < b.titleKey
            }.map(\.track)

        case .album:
            let keyed = input.map { t in
                (
                    track: t,
                    albumKey: indexer.sortKey(for: t.album),
                    artistKey: indexer.sortKey(for: t.effectiveAlbumArtist),
                    titleKey: indexer.sortKey(for: t.title)
                )
            }
            return keyed.sorted { a, b in
                if a.albumKey != b.albumKey { return compareCollation(a.albumKey, b.albumKey, ascending: asc) }
                if a.artistKey != b.artistKey { return a.artistKey < b.artistKey }
                if a.track.discNumber != b.track.discNumber { return a.track.discNumber < b.track.discNumber }
                if a.track.trackNumber != b.track.trackNumber { return a.track.trackNumber < b.track.trackNumber }
                return a.titleKey < b.titleKey
            }.map(\.track)

        case .fileName:
            let keyed = input.map { t in
                let name = (t.filePath as NSString).lastPathComponent
                return (track: t, fileKey: indexer.sortKey(for: name))
            }
            return keyed.sorted { a, b in
                if a.fileKey != b.fileKey { return compareCollation(a.fileKey, b.fileKey, ascending: asc) }
                return a.track.filePath < b.track.filePath
            }.map(\.track)

        case .year:
            let keyed = input.map { t in
                (track: t, albumKey: indexer.sortKey(for: t.album), titleKey: indexer.sortKey(for: t.title))
            }
            return keyed.sorted { a, b in
                if let cmp = compareYear(a.track.year, b.track.year, ascending: asc) {
                    return cmp
                }
                if a.albumKey != b.albumKey { return a.albumKey < b.albumKey }
                if a.track.discNumber != b.track.discNumber { return a.track.discNumber < b.track.discNumber }
                if a.track.trackNumber != b.track.trackNumber { return a.track.trackNumber < b.track.trackNumber }
                return a.titleKey < b.titleKey
            }.map(\.track)

        case .duration:
            let keyed = input.map { t in (track: t, titleKey: indexer.sortKey(for: t.title)) }
            return keyed.sorted { a, b in
                if abs(a.track.duration - b.track.duration) > 0.01 {
                    return asc ? (a.track.duration < b.track.duration) : (a.track.duration > b.track.duration)
                }
                return a.titleKey < b.titleKey
            }.map(\.track)

        case .audioSpec:
            let keyed = input.map { t in
                (
                    track: t,
                    rank: audioSpecRank(format: t.format, bitDepth: t.bitDepth, sampleRate: t.sampleRate, bitrate: t.bitrate),
                    titleKey: indexer.sortKey(for: t.title)
                )
            }
            return keyed.sorted { a, b in
                if a.rank != b.rank {
                    return asc ? (a.rank < b.rank) : (a.rank > b.rank)
                }
                return a.titleKey < b.titleKey
            }.map(\.track)

        case .fileSize:
            let keyed = input.map { t in (track: t, titleKey: indexer.sortKey(for: t.title)) }
            return keyed.sorted { a, b in
                if a.track.fileSize != b.track.fileSize {
                    return asc ? (a.track.fileSize < b.track.fileSize) : (a.track.fileSize > b.track.fileSize)
                }
                return a.titleKey < b.titleKey
            }.map(\.track)

        case .playCount:
            let keyed = input.map { t in (track: t, titleKey: indexer.sortKey(for: t.title)) }
            return keyed.sorted { a, b in
                if a.track.playCount != b.track.playCount {
                    return asc ? (a.track.playCount < b.track.playCount) : (a.track.playCount > b.track.playCount)
                }
                if a.track.lastPlayedAt != b.track.lastPlayedAt {
                    return a.track.lastPlayedAt > b.track.lastPlayedAt
                }
                return a.titleKey < b.titleKey
            }.map(\.track)
        }
    }

    /// Legacy 4-way album sort helper (retained for backward compatibility).
    public static func sortAlbums(_ input: [AlbumSummary], by order: LibrarySortOrder) -> [AlbumSummary] {
        sortAlbums(input, by: order.toSortSpec(for: .albums))
    }

    /// High-performance album sorter supporting all 7 album dimensions × Asc/Desc.
    public static func sortAlbums(_ input: [AlbumSummary], by spec: LibrarySortSpec) -> [AlbumSummary] {
        guard input.count > 1 else { return input }
        let indexer = ChinesePinyinIndexer.shared
        let asc = (spec.direction == .ascending)

        switch spec.field {
        case .addedAt, .modifiedAt:
            let keyed = input.map { a in
                (album: a, albumKey: indexer.sortKey(for: a.album), artistKey: indexer.sortKey(for: a.albumArtist))
            }
            return keyed.sorted { a, b in
                if a.album.latestAddedAt != b.album.latestAddedAt {
                    return asc ? (a.album.latestAddedAt < b.album.latestAddedAt) : (a.album.latestAddedAt > b.album.latestAddedAt)
                }
                if a.albumKey != b.albumKey { return a.albumKey < b.albumKey }
                return a.artistKey < b.artistKey
            }.map(\.album)

        case .title, .album, .fileName, .fileSize, .playCount, .albumCount:
            let keyed = input.map { a in
                (album: a, albumKey: indexer.sortKey(for: a.album), artistKey: indexer.sortKey(for: a.albumArtist))
            }
            return keyed.sorted { a, b in
                if a.albumKey != b.albumKey { return compareCollation(a.albumKey, b.albumKey, ascending: asc) }
                if a.artistKey != b.artistKey { return a.artistKey < b.artistKey }
                return a.album.year > b.album.year
            }.map(\.album)

        case .artist:
            let keyed = input.map { a in
                (album: a, artistKey: indexer.sortKey(for: a.albumArtist), albumKey: indexer.sortKey(for: a.album))
            }
            return keyed.sorted { a, b in
                if a.artistKey != b.artistKey { return compareCollation(a.artistKey, b.artistKey, ascending: asc) }
                if let cmp = compareYear(a.album.year, b.album.year, ascending: false) { return cmp }
                return a.albumKey < b.albumKey
            }.map(\.album)

        case .year:
            let keyed = input.map { a in (album: a, albumKey: indexer.sortKey(for: a.album)) }
            return keyed.sorted { a, b in
                if let cmp = compareYear(a.album.year, b.album.year, ascending: asc) {
                    return cmp
                }
                return a.albumKey < b.albumKey
            }.map(\.album)

        case .audioSpec:
            let keyed = input.map { a in
                (
                    album: a,
                    rank: audioSpecRank(format: a.primaryFormat, bitDepth: a.maxBitDepth, sampleRate: a.maxSampleRate, bitrate: 0),
                    albumKey: indexer.sortKey(for: a.album)
                )
            }
            return keyed.sorted { a, b in
                if a.rank != b.rank {
                    return asc ? (a.rank < b.rank) : (a.rank > b.rank)
                }
                return a.albumKey < b.albumKey
            }.map(\.album)

        case .trackCount:
            let keyed = input.map { a in (album: a, albumKey: indexer.sortKey(for: a.album)) }
            return keyed.sorted { a, b in
                if a.album.trackCount != b.album.trackCount {
                    return asc ? (a.album.trackCount < b.album.trackCount) : (a.album.trackCount > b.album.trackCount)
                }
                return a.albumKey < b.albumKey
            }.map(\.album)

        case .duration:
            let keyed = input.map { a in (album: a, albumKey: indexer.sortKey(for: a.album)) }
            return keyed.sorted { a, b in
                if abs(a.album.totalDuration - b.album.totalDuration) > 0.1 {
                    return asc ? (a.album.totalDuration < b.album.totalDuration) : (a.album.totalDuration > b.album.totalDuration)
                }
                return a.albumKey < b.albumKey
            }.map(\.album)
        }
    }

    /// Legacy 4-way artist sort helper (retained for backward compatibility).
    public static func sortArtists(_ input: [ArtistSummary], by order: LibrarySortOrder) -> [ArtistSummary] {
        sortArtists(input, by: order.toSortSpec(for: .artists))
    }

    /// High-performance artist sorter supporting all 5 artist dimensions × Asc/Desc.
    public static func sortArtists(_ input: [ArtistSummary], by spec: LibrarySortSpec) -> [ArtistSummary] {
        guard input.count > 1 else { return input }
        let indexer = ChinesePinyinIndexer.shared
        let asc = (spec.direction == .ascending)
        let keyed = input.map { a in (artist: a, nameKey: indexer.sortKey(for: a.name)) }

        switch spec.field {
        case .title, .artist, .album, .fileName, .duration, .audioSpec, .fileSize, .playCount:
            return keyed.sorted { a, b in
                if a.nameKey != b.nameKey { return compareCollation(a.nameKey, b.nameKey, ascending: asc) }
                return a.artist.trackCount > b.artist.trackCount
            }.map(\.artist)

        case .trackCount:
            return keyed.sorted { a, b in
                if a.artist.trackCount != b.artist.trackCount {
                    return asc ? (a.artist.trackCount < b.artist.trackCount) : (a.artist.trackCount > b.artist.trackCount)
                }
                if a.artist.albumCount != b.artist.albumCount { return a.artist.albumCount > b.artist.albumCount }
                return a.nameKey < b.nameKey
            }.map(\.artist)

        case .albumCount:
            return keyed.sorted { a, b in
                if a.artist.albumCount != b.artist.albumCount {
                    return asc ? (a.artist.albumCount < b.artist.albumCount) : (a.artist.albumCount > b.artist.albumCount)
                }
                if a.artist.trackCount != b.artist.trackCount { return a.artist.trackCount > b.artist.trackCount }
                return a.nameKey < b.nameKey
            }.map(\.artist)

        case .addedAt, .modifiedAt:
            return keyed.sorted { a, b in
                if a.artist.latestAddedAt != b.artist.latestAddedAt {
                    return asc ? (a.artist.latestAddedAt < b.artist.latestAddedAt) : (a.artist.latestAddedAt > b.artist.latestAddedAt)
                }
                return a.nameKey < b.nameKey
            }.map(\.artist)

        case .year:
            return keyed.sorted { a, b in
                if let cmp = compareYear(a.artist.latestYear, b.artist.latestYear, ascending: asc) {
                    return cmp
                }
                if a.artist.trackCount != b.artist.trackCount { return a.artist.trackCount > b.artist.trackCount }
                return a.nameKey < b.nameKey
            }.map(\.artist)
        }
    }

    /// Groups an already-alphabetically-sorted collection into contiguous `A–Z #` (or `Z–A #` when descending)
    /// sections with precomputed cumulative offsets.
    public static func buildAlphabetIndex<Item: Identifiable>(
        from sortedItems: [Item],
        descending: Bool = false,
        label: (Item) -> String
    ) -> LibraryAlphabetIndex<Item> {
        guard !sortedItems.isEmpty else { return .empty }
        let indexer = ChinesePinyinIndexer.shared

        var grouped: [String: [Item]] = [:]
        for item in sortedItems {
            let b = indexer.bucket(for: label(item))
            grouped[b, default: []].append(item)
        }

        // Preserve canonical A–Z # or Z–A # ordering (always keeping # cleanly at the end!)
        let bucketOrder: [String]
        if descending {
            bucketOrder = Array(ChinesePinyinIndexer.allBuckets.dropLast().reversed()) + ["#"]
        } else {
            bucketOrder = ChinesePinyinIndexer.allBuckets
        }
        let canonical = bucketOrder.filter { grouped[$0] != nil }
        var sections: [AlphabetSection<Item>] = []
        sections.reserveCapacity(canonical.count)
        var counts: [String: Int] = [:]
        var offset = 0

        for letter in canonical {
            let items = grouped[letter] ?? []
            sections.append(AlphabetSection(letter: letter, startIndex: offset, items: items))
            counts[letter] = items.count
            offset += items.count
        }

        return LibraryAlphabetIndex(
            sections: sections,
            availableLetters: Set(canonical),
            countsByLetter: counts,
            totalCount: offset
        )
    }
}

/// Deterministic O(visible-rows) fixed-height virtualization model for large track tables.
/// Eliminates macOS SwiftUI `LazyVStack` O(N) synchronous materialization beachballs when dragging
/// the scrollbar thumb rapidly from top to bottom across 4,000–50,000+ tracks:
/// - Total scrollable height is exact from Frame 0 (`topSpacer + rendered + bottomSpacer == totalContentHeight`)
/// - Only the visible viewport + overscan window (~32–42 rows) is ever instantiated in SwiftUI
/// - A–Z section jumps resolve in O(27) exact Y coordinates without `ScrollViewProxy` lazy scanning
public struct VirtualTrackWindowLayout: Equatable, Sendable {
    public static let rowHeight: CGFloat = 50
    public static let rowSpacing: CGFloat = 2
    public static let rowPitch: CGFloat = rowHeight + rowSpacing

    public struct SectionSpan: Equatable, Sendable {
        public let letter: String
        public let count: Int
        public let startIndex: Int
        public let startY: CGFloat
        public let rowsStartY: CGFloat
        public let endY: CGFloat
    }

    public enum Entry: Equatable, Identifiable, Sendable {
        case header(letter: String, count: Int, y: CGFloat)
        case track(globalIndex: Int, y: CGFloat)

        public var id: String {
            switch self {
            case .header(let letter, _, _): return "hdr-\(letter)"
            case .track(let globalIndex, _): return "trk-\(globalIndex)"
            }
        }
    }

    public struct VisibleSlice: Equatable, Sendable {
        public let topSpacerHeight: CGFloat
        public let bottomSpacerHeight: CGFloat
        public let entries: [Entry]
        public let renderedMinY: CGFloat
        public let renderedMaxY: CGFloat
        public let contentHeight: CGFloat
    }

    public let trackCount: Int
    public let headerHeight: CGFloat
    public let headerPitch: CGFloat
    public let sections: [SectionSpan]
    public let totalContentHeight: CGFloat

    public init(
        trackCount: Int,
        alphabetSections: [(letter: String, startIndex: Int, count: Int)] = [],
        compact: Bool = false
    ) {
        self.trackCount = max(0, trackCount)
        let hHeight: CGFloat = compact ? 30 : 34
        self.headerHeight = hHeight
        self.headerPitch = hHeight + Self.rowSpacing

        if alphabetSections.isEmpty {
            self.sections = []
            self.totalContentHeight = CGFloat(self.trackCount) * Self.rowPitch
        } else {
            var spans: [SectionSpan] = []
            spans.reserveCapacity(alphabetSections.count)
            var cursorY: CGFloat = 0
            for sec in alphabetSections where sec.count > 0 {
                let startY = cursorY
                let rowsStartY = startY + self.headerPitch
                let endY = rowsStartY + CGFloat(sec.count) * Self.rowPitch
                spans.append(SectionSpan(
                    letter: sec.letter,
                    count: sec.count,
                    startIndex: sec.startIndex,
                    startY: startY,
                    rowsStartY: rowsStartY,
                    endY: endY
                ))
                cursorY = endY
            }
            self.sections = spans
            self.totalContentHeight = cursorY
        }
    }

    public init<Item: Identifiable>(
        trackCount: Int,
        alphabetIndex: LibraryAlphabetIndex<Item>?,
        compact: Bool = false
    ) {
        if let alpha = alphabetIndex, !alpha.sections.isEmpty {
            self.init(
                trackCount: trackCount,
                alphabetSections: alpha.sections.map { ($0.letter, $0.startIndex, $0.items.count) },
                compact: compact
            )
        } else {
            self.init(trackCount: trackCount, alphabetSections: [], compact: compact)
        }
    }

    public func yOffset(forLetter letter: String) -> CGFloat? {
        sections.first(where: { $0.letter == letter })?.startY
    }

    public func slice(
        visibleMinY: CGFloat,
        visibleMaxY: CGFloat,
        overscanRows: Int = 12
    ) -> VisibleSlice {
        guard trackCount > 0, totalContentHeight > 0 else {
            return VisibleSlice(
                topSpacerHeight: 0,
                bottomSpacerHeight: 0,
                entries: [],
                renderedMinY: 0,
                renderedMaxY: 0,
                contentHeight: 0
            )
        }

        let viewportSpan = max(Self.rowPitch, visibleMaxY - visibleMinY)
        let effectiveMinY = max(0, min(visibleMinY, max(0, totalContentHeight - viewportSpan)))
        let effectiveMaxY = min(totalContentHeight, effectiveMinY + viewportSpan)
        let overscanPx = CGFloat(max(0, overscanRows)) * Self.rowPitch
        let winMinY = max(0, effectiveMinY - overscanPx)
        let winMaxY = min(totalContentHeight, effectiveMaxY + overscanPx)

        if sections.isEmpty {
            let firstIdx = max(0, min(trackCount, Int(floor(winMinY / Self.rowPitch))))
            let lastExclusive = max(firstIdx, min(trackCount, Int(ceil(winMaxY / Self.rowPitch))))
            var entries: [Entry] = []
            entries.reserveCapacity(max(0, lastExclusive - firstIdx))
            for idx in firstIdx..<lastExclusive {
                entries.append(.track(globalIndex: idx, y: CGFloat(idx) * Self.rowPitch))
            }
            let topH = CGFloat(firstIdx) * Self.rowPitch
            let endY = CGFloat(lastExclusive) * Self.rowPitch
            let botH = max(0, totalContentHeight - endY)
            return VisibleSlice(
                topSpacerHeight: topH,
                bottomSpacerHeight: botH,
                entries: entries,
                renderedMinY: topH,
                renderedMaxY: endY,
                contentHeight: totalContentHeight
            )
        }

        var entries: [Entry] = []
        entries.reserveCapacity(48)
        var firstY: CGFloat? = nil
        var lastEndY: CGFloat = 0

        for sec in sections {
            if sec.endY <= winMinY { continue }
            if sec.startY >= winMaxY { break }

            if sec.rowsStartY > winMinY && sec.startY < winMaxY {
                if firstY == nil { firstY = sec.startY }
                entries.append(.header(letter: sec.letter, count: sec.count, y: sec.startY))
                lastEndY = sec.rowsStartY
            }

            if sec.endY > winMinY && sec.rowsStartY < winMaxY {
                let localStart = max(0, Int(floor((winMinY - sec.rowsStartY) / Self.rowPitch)))
                let localEnd = min(sec.count, Int(ceil((winMaxY - sec.rowsStartY) / Self.rowPitch)))
                if localStart < localEnd {
                    for localIdx in localStart..<localEnd {
                        let globalIdx = sec.startIndex + localIdx
                        guard globalIdx < trackCount else { break }
                        let rowY = sec.rowsStartY + CGFloat(localIdx) * Self.rowPitch
                        if firstY == nil { firstY = rowY }
                        entries.append(.track(globalIndex: globalIdx, y: rowY))
                        lastEndY = rowY + Self.rowPitch
                    }
                }
            }
        }

        let topH = max(0, firstY ?? 0)
        let botH = firstY == nil ? totalContentHeight : max(0, totalContentHeight - lastEndY)
        return VisibleSlice(
            topSpacerHeight: topH,
            bottomSpacerHeight: botH,
            entries: entries,
            renderedMinY: topH,
            renderedMaxY: firstY == nil ? 0 : lastEndY,
            contentHeight: totalContentHeight
        )
    }

    public func needsRefresh(
        currentSlice: VisibleSlice,
        visibleMinY: CGFloat,
        visibleMaxY: CGFloat,
        marginRows: Int = 4
    ) -> Bool {
        guard trackCount > 0 else { return !currentSlice.entries.isEmpty }
        let clampedMin = max(0, min(visibleMinY, totalContentHeight))
        let clampedMax = min(totalContentHeight, max(clampedMin, visibleMaxY))
        let margin = CGFloat(max(1, marginRows)) * Self.rowPitch
        let jumpedOutside = (clampedMin < currentSlice.renderedMinY) || (clampedMax > currentSlice.renderedMaxY)
        let nearTopEdge = (clampedMin > 0.5) && (currentSlice.renderedMinY > 0.5) && (clampedMin < currentSlice.renderedMinY + margin)
        let nearBottomEdge = (clampedMax < totalContentHeight - 0.5) && (currentSlice.renderedMaxY < totalContentHeight - 0.5) && (clampedMax > currentSlice.renderedMaxY - margin)
        return jumpedOutside || nearTopEdge || nearBottomEdge
    }
}
