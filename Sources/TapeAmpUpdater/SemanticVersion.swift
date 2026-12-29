import Foundation

/// Semantic Versioning 2.0.0 representation supporting release, pre-release precedence,
/// optional build metadata, and leading `v`/`V` tag prefixes.
public struct SemanticVersion: Equatable, Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let prerelease: [String]
    public let buildMetadata: String?

    public init(
        major: Int,
        minor: Int,
        patch: Int,
        prerelease: [String] = [],
        buildMetadata: String? = nil
    ) {
        self.major = max(0, major)
        self.minor = max(0, minor)
        self.patch = max(0, patch)
        self.prerelease = prerelease
        self.buildMetadata = buildMetadata
    }

    public init?(_ raw: String) {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            trimmed.removeFirst()
        }
        guard !trimmed.isEmpty else { return nil }

        let buildParts = trimmed.split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false)
        if buildParts.count == 2 && buildParts[1].isEmpty {
            return nil
        }
        let buildMeta = buildParts.count == 2 ? String(buildParts[1]) : nil
        if let meta = buildMeta, !Self.isValidIdentifierList(meta) {
            return nil
        }

        let mainAndPre = String(buildParts[0])
        let dashParts = mainAndPre.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let coreStr = String(dashParts[0])
        let preList: [String]
        if dashParts.count == 2 {
            let preRaw = String(dashParts[1])
            guard !preRaw.isEmpty, Self.isValidIdentifierList(preRaw) else { return nil }
            preList = preRaw.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            if preList.contains(where: { $0.isEmpty }) { return nil }
        } else {
            preList = []
        }

        let coreParts = coreStr.split(separator: ".", omittingEmptySubsequences: false)
        guard coreParts.count == 2 || coreParts.count == 3 else { return nil }
        guard let maj = Self.parseNonNegativeInt(coreParts[0]),
              let min = Self.parseNonNegativeInt(coreParts[1]) else {
            return nil
        }
        let pat: Int
        if coreParts.count == 3 {
            guard let p = Self.parseNonNegativeInt(coreParts[2]) else { return nil }
            pat = p
        } else {
            pat = 0
        }

        self.major = maj
        self.minor = min
        self.patch = pat
        self.prerelease = preList
        self.buildMetadata = buildMeta
    }

    public var isPrerelease: Bool {
        !prerelease.isEmpty
    }

    /// Canonical SemVer string without build metadata (used for version identity and skip matching).
    public var normalizedString: String {
        let base = "\(major).\(minor).\(patch)"
        if prerelease.isEmpty { return base }
        return "\(base)-\(prerelease.joined(separator: "."))"
    }

    public var description: String {
        if let buildMetadata, !buildMetadata.isEmpty {
            return "\(normalizedString)+\(buildMetadata)"
        }
        return normalizedString
    }

    public static func == (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        // Per SemVer 2.0.0 section 10, build metadata does not affect version precedence/equality.
        lhs.major == rhs.major &&
        lhs.minor == rhs.minor &&
        lhs.patch == rhs.patch &&
        lhs.prerelease == rhs.prerelease
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(major)
        hasher.combine(minor)
        hasher.combine(patch)
        hasher.combine(prerelease)
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }

        switch (lhs.prerelease.isEmpty, rhs.prerelease.isEmpty) {
        case (true, true):
            return false
        case (false, true):
            // Pre-release always has lower precedence than normal release.
            return true
        case (true, false):
            return false
        case (false, false):
            let count = min(lhs.prerelease.count, rhs.prerelease.count)
            for i in 0..<count {
                let a = lhs.prerelease[i]
                let b = rhs.prerelease[i]
                if a == b { continue }

                let aNum = UInt64(a)
                let bNum = UInt64(b)
                switch (aNum, bNum) {
                case let (x?, y?):
                    if x != y { return x < y }
                case (_?, nil):
                    // Numeric identifiers always have lower precedence than non-numeric identifiers.
                    return true
                case (nil, _?):
                    return false
                case (nil, nil):
                    return a < b
                }
            }
            return lhs.prerelease.count < rhs.prerelease.count
        }
    }

    private static func parseNonNegativeInt(_ sub: Substring) -> Int? {
        guard !sub.isEmpty, sub.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(sub)
    }

    private static func isValidIdentifierList(_ raw: String) -> Bool {
        let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty else { return false }
        for part in parts {
            guard !part.isEmpty else { return false }
            for scalar in part.unicodeScalars {
                let ok = (scalar.value >= 48 && scalar.value <= 57)  // 0-9
                      || (scalar.value >= 65 && scalar.value <= 90)  // A-Z
                      || (scalar.value >= 97 && scalar.value <= 122) // a-z
                      || scalar.value == 45                          // -
                if !ok { return false }
            }
        }
        return true
    }
}
