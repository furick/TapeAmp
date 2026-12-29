import Foundation
import CryptoKit

/// Optional future cryptographic signature verifier hook (e.g. Ed25519 via `CryptoKit.Curve25519.Signing`).
public protocol UpdateSignatureVerifier: Sendable {
    func verify(archiveURL: URL, signatureData: Data?) throws
}

public struct NoOpSignatureVerifier: UpdateSignatureVerifier {
    public init() {}
    public func verify(archiveURL: URL, signatureData: Data?) throws {}
}

public enum ChecksumParser {
    /// Extracts the expected lowercase 64-char SHA-256 hex digest for `matchingFilename`
    /// from standard `shasum -a 256` / `sha256sum` output or a bare single-hash `.sha256` file.
    public static func extractSHA256(from text: String, matchingFilename filename: String) -> String? {
        let targetBase = URL(fileURLWithPath: filename).lastPathComponent.lowercased()
        let lines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }

        var bareHashCandidate: String?

        for line in lines {
            // Split first token (hash) and optional filename remainder.
            let parts = line.split(maxSplits: 1, omittingEmptySubsequences: true, whereSeparator: { $0 == " " || $0 == "\t" })
            guard let first = parts.first else { continue }
            let hash = String(first).lowercased()
            guard isValidSHA256Hex(hash) else { continue }

            if parts.count == 1 {
                if lines.count == 1 {
                    bareHashCandidate = hash
                }
                continue
            }

            var fileToken = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
            if fileToken.hasPrefix("*") {
                fileToken.removeFirst()
            }
            if fileToken.hasPrefix("./") {
                fileToken.removeFirst(2)
            }
            let candidateBase = URL(fileURLWithPath: fileToken).lastPathComponent.lowercased()
            if candidateBase == targetBase {
                return hash
            }
        }

        return bareHashCandidate
    }

    public static func isValidSHA256Hex(_ value: String) -> Bool {
        guard value.count == 64 else { return false }
        return value.unicodeScalars.allSatisfy { s in
            (s.value >= 48 && s.value <= 57) || (s.value >= 97 && s.value <= 102)
        }
    }
}

public enum StreamingHasher {
    /// Computes SHA-256 hex digest in O(1) RAM using 256 KB streaming chunks.
    public static func sha256Hex(ofFileAt url: URL, chunkSize: Int = 256 * 1024) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: chunkSize)
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

public enum MachOInspector {
    private static let mhMagic64: UInt32 = 0xFEEDFACF
    private static let fatMagic: UInt32 = 0xCAFEBABE
    private static let fatMagic64: UInt32 = 0xCAFEBABF
    private static let cpuTypeARM64: UInt32 = 0x0100000C

    /// Reads Mach-O header bytes directly (zero subprocesses) to verify `arm64` slice presence.
    public static func executableSupportsArm64(at url: URL) throws -> Bool {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        guard let header = try handle.read(upToCount: 4096), header.count >= 8 else {
            return false
        }

        let leMagic = readUInt32LE(header, offset: 0)
        if leMagic == mhMagic64 {
            let cpuType = readUInt32LE(header, offset: 4)
            return cpuType == cpuTypeARM64
        }

        let beMagic = readUInt32BE(header, offset: 0)
        if beMagic == fatMagic || beMagic == fatMagic64 {
            let nArch = Int(readUInt32BE(header, offset: 4))
            guard nArch > 0 && nArch <= 32 else { return false }
            let entrySize = (beMagic == fatMagic) ? 20 : 32
            for idx in 0..<nArch {
                let offset = 8 + idx * entrySize
                guard offset + 4 <= header.count else { break }
                let cpuType = readUInt32BE(header, offset: offset)
                if cpuType == cpuTypeARM64 {
                    return true
                }
            }
            return false
        }

        return false
    }

    private static func readUInt32LE(_ data: Data, offset: Int) -> UInt32 {
        UInt32(data[offset])
        | (UInt32(data[offset + 1]) << 8)
        | (UInt32(data[offset + 2]) << 16)
        | (UInt32(data[offset + 3]) << 24)
    }

    private static func readUInt32BE(_ data: Data, offset: Int) -> UInt32 {
        (UInt32(data[offset]) << 24)
        | (UInt32(data[offset + 1]) << 16)
        | (UInt32(data[offset + 2]) << 8)
        | UInt32(data[offset + 3])
    }
}

public struct StagedUpdateBundle: Equatable, Sendable {
    public let appURL: URL
    public let stagingRootURL: URL
    public let sha256Hex: String

    public init(appURL: URL, stagingRootURL: URL, sha256Hex: String) {
        self.appURL = appURL
        self.stagingRootURL = stagingRootURL
        self.sha256Hex = sha256Hex
    }
}

public struct UpdateStagingService: Sendable {
    public let baseStagingDirectory: URL
    private let signatureVerifier: UpdateSignatureVerifier

    public init(
        baseStagingDirectory: URL? = nil,
        signatureVerifier: UpdateSignatureVerifier = NoOpSignatureVerifier()
    ) {
        if let baseStagingDirectory {
            self.baseStagingDirectory = baseStagingDirectory
        } else {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.baseStagingDirectory = caches
                .appendingPathComponent("com.tapeamp.app", isDirectory: true)
                .appendingPathComponent("Updates", isDirectory: true)
        }
        self.signatureVerifier = signatureVerifier
    }

    public func makeDownloadDestination(version: SemanticVersion, filename: String) throws -> (rootDir: URL, archiveURL: URL) {
        let fm = FileManager.default
        let safeFile = URL(fileURLWithPath: filename).lastPathComponent
        let rootDir = baseStagingDirectory
            .appendingPathComponent("\(version.normalizedString)-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try fm.createDirectory(at: rootDir, withIntermediateDirectories: true)
        return (rootDir, rootDir.appendingPathComponent(safeFile))
    }

    /// Verifies archive SHA-256 against `SHA256SUMS.txt` content and optional signature verifier.
    public func verifyArchive(
        archiveURL: URL,
        checksumManifestText: String?,
        archiveFilename: String,
        requireChecksum: Bool = true,
        signatureData: Data? = nil
    ) throws -> String {
        let actualHash = try StreamingHasher.sha256Hex(ofFileAt: archiveURL)

        if let manifest = checksumManifestText {
            guard let expected = ChecksumParser.extractSHA256(from: manifest, matchingFilename: archiveFilename) else {
                throw UpdateError.checksumNotFoundInManifest(archiveName: archiveFilename)
            }
            guard actualHash == expected else {
                throw UpdateError.checksumMismatch(expected: expected, actual: actualHash)
            }
        } else if requireChecksum {
            throw UpdateError.missingChecksumAsset(archiveName: archiveFilename)
        }

        try signatureVerifier.verify(archiveURL: archiveURL, signatureData: signatureData)
        return actualHash
    }

    /// Extracts `.zip` via macOS `ditto -xk` and verifies Bundle ID, SemVer, arm64 Mach-O, and codesign.
    public func extractAndValidateBundle(
        archiveURL: URL,
        stagingRootURL: URL,
        expectedVersion: SemanticVersion,
        expectedBundleIdentifier: String,
        sha256Hex: String,
        verifyCodeSignature: Bool = true
    ) throws -> StagedUpdateBundle {
        let fm = FileManager.default
        let extractDir = stagingRootURL.appendingPathComponent("extracted", isDirectory: true)
        try? fm.removeItem(at: extractDir)
        try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)

        do {
            try runProcess("/usr/bin/ditto", arguments: ["-xk", archiveURL.path, extractDir.path])
        } catch {
            throw UpdateError.extractionFailed(error.localizedDescription)
        }

        guard let appURL = findAppBundle(in: extractDir) else {
            throw UpdateError.invalidAppBundle("压缩包中未找到 .app 应用目录")
        }

        try validateAppBundle(
            at: appURL,
            expectedVersion: expectedVersion,
            expectedBundleIdentifier: expectedBundleIdentifier,
            verifyCodeSignature: verifyCodeSignature
        )

        return StagedUpdateBundle(appURL: appURL, stagingRootURL: stagingRootURL, sha256Hex: sha256Hex)
    }

    public func validateAppBundle(
        at appURL: URL,
        expectedVersion: SemanticVersion,
        expectedBundleIdentifier: String,
        verifyCodeSignature: Bool = true
    ) throws {
        let fm = FileManager.default
        let infoPlistURL = appURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("Info.plist")

        guard fm.fileExists(atPath: infoPlistURL.path),
              let plistData = try? Data(contentsOf: infoPlistURL),
              let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any] else {
            throw UpdateError.invalidAppBundle("缺少或无法解析 Contents/Info.plist")
        }

        let actualBundleID = (plist["CFBundleIdentifier"] as? String) ?? ""
        guard actualBundleID == expectedBundleIdentifier else {
            throw UpdateError.bundleIdentifierMismatch(expected: expectedBundleIdentifier, actual: actualBundleID)
        }

        let rawVersion = (plist["CFBundleShortVersionString"] as? String) ?? ""
        guard let actualVersion = SemanticVersion(rawVersion),
              actualVersion.normalizedString == expectedVersion.normalizedString else {
            throw UpdateError.versionMismatch(expected: expectedVersion.normalizedString, actual: rawVersion)
        }

        guard let execName = plist["CFBundleExecutable"] as? String, !execName.isEmpty else {
            throw UpdateError.invalidAppBundle("Info.plist 缺少 CFBundleExecutable")
        }
        let execURL = appURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("MacOS", isDirectory: true)
            .appendingPathComponent(execName)

        guard fm.isExecutableFile(atPath: execURL.path) else {
            throw UpdateError.invalidAppBundle("可执行文件缺失或无执行权限：\(execName)")
        }

        let isArm64 = (try? MachOInspector.executableSupportsArm64(at: execURL)) ?? false
        guard isArm64 else {
            throw UpdateError.unsupportedArchitecture(execName)
        }

        if verifyCodeSignature {
            do {
                try runProcess("/usr/bin/codesign", arguments: ["--verify", "--deep", "--strict", appURL.path])
            } catch {
                throw UpdateError.codeSignatureInvalid(error.localizedDescription)
            }
        }
    }

    public func cleanupStaleDirectories(olderThan maxAge: TimeInterval = 24 * 60 * 60, excluding keepURL: URL? = nil) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: baseStagingDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        let now = Date()
        let keepPath = keepURL?.standardizedFileURL.path
        for item in items {
            if let keepPath, item.standardizedFileURL.path == keepPath {
                continue
            }
            let values = try? item.resourceValues(forKeys: [.contentModificationDateKey])
            let modified = values?.contentModificationDate ?? .distantPast
            if now.timeIntervalSince(modified) >= maxAge {
                try? fm.removeItem(at: item)
            }
        }
    }

    private func findAppBundle(in directory: URL) -> URL? {
        let fm = FileManager.default
        guard let level1 = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        if let direct = level1.first(where: { $0.lastPathComponent == "TapeAmp.app" }) {
            return direct
        }
        if let anyApp = level1.first(where: { $0.pathExtension.lowercased() == "app" }) {
            return anyApp
        }

        for sub in level1 {
            let isDir = (try? sub.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir else { continue }
            if let level2 = try? fm.contentsOfDirectory(
                at: sub,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) {
                if let nested = level2.first(where: { $0.lastPathComponent == "TapeAmp.app" })
                    ?? level2.first(where: { $0.pathExtension.lowercased() == "app" }) {
                    return nested
                }
            }
        }
        return nil
    }

    private func runProcess(_ executablePath: String, arguments: [String]) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executablePath)
        proc.arguments = arguments
        let errPipe = Pipe()
        proc.standardError = errPipe
        proc.standardOutput = Pipe()
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            let errMsg = String(data: errData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? "退出码 \(proc.terminationStatus)"
            throw NSError(
                domain: "TapeAmpUpdater.Process",
                code: Int(proc.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: errMsg.isEmpty ? "退出码 \(proc.terminationStatus)" : errMsg]
            )
        }
    }
}
