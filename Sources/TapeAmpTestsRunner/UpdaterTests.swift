import Foundation
import CryptoKit
import TapeAmpUpdater

private final class MockUpdateHTTPClient: UpdateHTTPClient, @unchecked Sendable {
    private let lock = NSLock()
    private var handler: (URL, [String: String]) throws -> UpdateHTTPResponse
    public private(set) var recordedRequests: [(url: URL, headers: [String: String])] = []

    init(handler: @escaping (URL, [String: String]) throws -> UpdateHTTPResponse) {
        self.handler = handler
    }

    func setHandler(_ newHandler: @escaping (URL, [String: String]) throws -> UpdateHTTPResponse) {
        lock.lock()
        self.handler = newHandler
        lock.unlock()
    }

    func get(url: URL, headers: [String: String]) async throws -> UpdateHTTPResponse {
        lock.lock()
        recordedRequests.append((url, headers))
        let h = handler
        lock.unlock()
        return try h(url, headers)
    }
}

func runUpdaterTests() async {
    print("\n[6] TapeAmpUpdater — SemVer, GitHub Releases, SHA-256, Bundle Validation & Atomic Swap")

    await runTest("SemVer 2.0.0 Parsing, Precedence & Edge Cases") {
        let orderedRaw = [
            "0.8.9",
            "v0.9.0",
            "0.9.1-1",
            "0.9.1-alpha",
            "0.9.1-alpha.1",
            "0.9.1-beta.2",
            "0.9.1-beta.10",
            "0.9.1-rc.1",
            "V0.9.1",
            "0.9.2",
            "1.0.0"
        ]
        let parsed = try orderedRaw.map { raw -> SemanticVersion in
            guard let v = SemanticVersion(raw) else {
                throw TestFailure(message: "Failed to parse valid SemVer: \(raw)")
            }
            return v
        }
        for i in 0..<(parsed.count - 1) {
            try assertTrue(parsed[i] < parsed[i + 1], "Expected \(parsed[i]) < \(parsed[i + 1])")
        }

        let b1 = SemanticVersion("0.9.1+27")!
        let b2 = SemanticVersion("v0.9.1+99")!
        try assertEqual(b1, b2, "Build metadata must not affect SemVer equality")
        try assertEqual(b1.normalizedString, "0.9.1")
        try assertTrue(SemanticVersion("0.9.1-beta.1")!.isPrerelease, "Expected prerelease flag")
        try assertTrue(!SemanticVersion("0.9.1")!.isPrerelease, "Expected non-prerelease flag")

        for bad in ["", "   ", "abc", "1", "1.2.3-", "1.2.3+", "1.2.3-beta..1", "1.-2.3"] {
            try assertTrue(SemanticVersion(bad) == nil, "Invalid SemVer should return nil: \(bad)")
        }
    }

    await runTest("GitHubReleaseClient Channels, ETag 304, Rate Limit & Host Allowlist") {
        let cacheSuite = "com.tapeamp.updater.test.client.\(UUID().uuidString)"
        defer { UserDefaults(suiteName: cacheSuite)?.removePersistentDomain(forName: cacheSuite) }

        let stableJSON = """
        {
          "tag_name": "v0.9.1",
          "name": "TapeAmp v0.9.1",
          "body": "Bug fixes and updater support",
          "draft": false,
          "prerelease": false,
          "published_at": "2026-12-30T00:00:00Z",
          "html_url": "https://github.com/furick/TapeAmp/releases/tag/v0.9.1",
          "assets": [
            {
              "name": "TapeAmp-0.9.1-x86_64.zip",
              "browser_download_url": "https://github.com/furick/TapeAmp/releases/download/v0.9.1/TapeAmp-0.9.1-x86_64.zip",
              "size": 1000
            },
            {
              "name": "TapeAmp-0.9.1-arm64.zip",
              "browser_download_url": "https://github.com/furick/TapeAmp/releases/download/v0.9.1/TapeAmp-0.9.1-arm64.zip",
              "size": 42000000
            },
            {
              "name": "SHA256SUMS.txt",
              "browser_download_url": "https://github.com/furick/TapeAmp/releases/download/v0.9.1/SHA256SUMS.txt",
              "size": 128
            }
          ]
        }
        """

        let mock = MockUpdateHTTPClient { url, headers in
            if headers["If-None-Match"] == "\"etag-v091\"" {
                return UpdateHTTPResponse(statusCode: 304, headers: ["ETag": "\"etag-v091\""], body: Data())
            }
            return UpdateHTTPResponse(
                statusCode: 200,
                headers: ["ETag": "\"etag-v091\""],
                body: Data(stableJSON.utf8)
            )
        }

        let client = GitHubReleaseClient(
            repository: "furick/TapeAmp",
            userAgent: "TapeAmpTest/0.9.0",
            httpClient: mock,
            cacheSuiteName: cacheSuite
        )

        // 1. First fetch parses arm64 zip & SHA256SUMS.txt
        let rel1 = try await client.fetchLatestRelease(channel: .stable)
        try assertTrue(rel1 != nil, "Expected stable release")
        try assertEqual(rel1!.version.normalizedString, "0.9.1")
        try assertEqual(rel1!.archiveAsset.name, "TapeAmp-0.9.1-arm64.zip")
        try assertEqual(rel1!.checksumAsset?.name, "SHA256SUMS.txt")

        // 2. Second fetch sends If-None-Match and reuses cached 304 response
        let rel2 = try await client.fetchLatestRelease(channel: .stable)
        try assertEqual(rel2?.version.normalizedString, "0.9.1")
        try assertEqual(mock.recordedRequests.last?.headers["If-None-Match"], "\"etag-v091\"")

        // 3. Pre-release channel skips drafts and selects highest SemVer
        let listJSON = """
        [
          {
            "tag_name": "v0.9.3-alpha.1",
            "name": "Draft Release",
            "body": "",
            "draft": true,
            "prerelease": true,
            "html_url": "https://github.com/furick/TapeAmp/releases/tag/v0.9.3-alpha.1",
            "assets": [
              { "name": "TapeAmp-0.9.3-alpha.1-arm64.zip", "browser_download_url": "https://github.com/furick/TapeAmp/releases/download/v0.9.3-alpha.1/TapeAmp-0.9.3-alpha.1-arm64.zip", "size": 100 }
            ]
          },
          {
            "tag_name": "v0.9.2-beta.1",
            "name": "Beta 1",
            "body": "Pre-release notes",
            "draft": false,
            "prerelease": true,
            "html_url": "https://github.com/furick/TapeAmp/releases/tag/v0.9.2-beta.1",
            "assets": [
              { "name": "TapeAmp-0.9.2-beta.1-arm64.zip", "browser_download_url": "https://github.com/furick/TapeAmp/releases/download/v0.9.2-beta.1/TapeAmp-0.9.2-beta.1-arm64.zip", "size": 100 }
            ]
          },
          \(stableJSON)
        ]
        """
        mock.setHandler { _, _ in
            UpdateHTTPResponse(statusCode: 200, body: Data(listJSON.utf8))
        }
        let pre = try await client.fetchLatestRelease(channel: .prerelease)
        try assertEqual(pre?.version.normalizedString, "0.9.2-beta.1")
        try assertTrue(pre?.isPrerelease == true, "Expected pre-release flag")

        // 4. 404 returns nil cleanly (empty repository)
        mock.setHandler { _, _ in UpdateHTTPResponse(statusCode: 404) }
        let empty = try await client.fetchLatestRelease(channel: .stable)
        try assertTrue(empty == nil, "404 should return nil")

        // 5. 403 rate limit throws UpdateError.rateLimited
        mock.setHandler { _, _ in
            UpdateHTTPResponse(
                statusCode: 403,
                headers: ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": "1800000000"]
            )
        }
        var gotRateLimit = false
        do {
            _ = try await client.fetchLatestRelease(channel: .stable)
        } catch UpdateError.rateLimited {
            gotRateLimit = true
        }
        try assertTrue(gotRateLimit, "Expected UpdateError.rateLimited")

        // 6. Untrusted host allowlist enforcement
        try assertTrue(TrustedUpdateHosts.isTrustedDownloadURL(URL(string: "https://github.com/furick/TapeAmp/releases/download/v0.9.1/a.zip")!), "github.com must be trusted")
        try assertTrue(TrustedUpdateHosts.isTrustedDownloadURL(URL(string: "https://objects.githubusercontent.com/some/blob")!), "objects.githubusercontent.com must be trusted")
        try assertTrue(!TrustedUpdateHosts.isTrustedDownloadURL(URL(string: "http://github.com/furick/TapeAmp/a.zip")!), "HTTP must be rejected")
        try assertTrue(!TrustedUpdateHosts.isTrustedDownloadURL(URL(string: "https://evil.example.com/TapeAmp.zip")!), "Untrusted host must be rejected")
        try assertTrue(!TrustedUpdateHosts.isTrustedDownloadURL(URL(string: "https://fakegithub.com/TapeAmp.zip")!), "Lookalike host must be rejected")
    }

    await runTest("Streaming SHA-256 Verification & SHA256SUMS.txt Formats") {
        let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("tapeamp_sha_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        // 640 KB payload spanning multiple 256 KB streaming chunks
        var payload = Data(count: 640 * 1024)
        for i in 0..<payload.count { payload[i] = UInt8((i * 37 + 13) & 0xFF) }
        let fileURL = tmpDir.appendingPathComponent("TapeAmp-0.9.1-arm64.zip")
        try payload.write(to: fileURL)

        let expectedHash = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        let streamedHash = try StreamingHasher.sha256Hex(ofFileAt: fileURL)
        try assertEqual(streamedHash, expectedHash, "Streaming hash must match CryptoKit SHA256")

        let manifests = [
            "# Generated checksums\n\(expectedHash)  TapeAmp-0.9.1-arm64.zip\n",
            "\(expectedHash.uppercased()) *dist/TapeAmp-0.9.1-arm64.zip\n",
            "\(expectedHash)\n"
        ]
        let staging = UpdateStagingService(baseStagingDirectory: tmpDir)
        for m in manifests {
            let verified = try staging.verifyArchive(
                archiveURL: fileURL,
                checksumManifestText: m,
                archiveFilename: "TapeAmp-0.9.1-arm64.zip",
                requireChecksum: true
            )
            try assertEqual(verified, expectedHash)
        }

        // Tampered hash must fail
        var gotMismatch = false
        let badManifest = String(repeating: "0", count: 64) + "  TapeAmp-0.9.1-arm64.zip\n"
        do {
            _ = try staging.verifyArchive(
                archiveURL: fileURL,
                checksumManifestText: badManifest,
                archiveFilename: "TapeAmp-0.9.1-arm64.zip",
                requireChecksum: true
            )
        } catch UpdateError.checksumMismatch {
            gotMismatch = true
        }
        try assertTrue(gotMismatch, "Mismatched SHA-256 must throw checksumMismatch")

        // Missing checksum manifest must fail when requireChecksum == true
        var gotMissing = false
        do {
            _ = try staging.verifyArchive(
                archiveURL: fileURL,
                checksumManifestText: nil,
                archiveFilename: "TapeAmp-0.9.1-arm64.zip",
                requireChecksum: true
            )
        } catch UpdateError.missingChecksumAsset {
            gotMissing = true
        }
        try assertTrue(gotMissing, "Missing checksum must throw missingChecksumAsset")
    }

    await runTest("Bundle Extraction, Mach-O arm64 Check & CodeSign Verification") {
        let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("tapeamp_bundle_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        func makeSyntheticApp(name: String, bundleID: String, version: String, x86Only: Bool = false, sign: Bool = true) throws -> URL {
            let appURL = tmpDir.appendingPathComponent(name, isDirectory: true)
            let macOSDir = appURL.appendingPathComponent("Contents/MacOS", isDirectory: true)
            try FileManager.default.createDirectory(at: macOSDir, withIntermediateDirectories: true)

            let plist = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0">
            <dict>
                <key>CFBundleIdentifier</key><string>\(bundleID)</string>
                <key>CFBundleName</key><string>TapeAmp</string>
                <key>CFBundleExecutable</key><string>TapeAmp</string>
                <key>CFBundleShortVersionString</key><string>\(version)</string>
                <key>CFBundleVersion</key><string>42</string>
                <key>CFBundlePackageType</key><string>APPL</string>
            </dict>
            </plist>
            """
            try Data(plist.utf8).write(to: appURL.appendingPathComponent("Contents/Info.plist"))

            let execURL = macOSDir.appendingPathComponent("TapeAmp")
            if x86Only {
                // Minimal MH_MAGIC_64 (0xFEEDFACF LE) + CPU_TYPE_X86_64 (0x01000007 LE)
                let bytes: [UInt8] = [0xCF, 0xFA, 0xED, 0xFE, 0x07, 0x00, 0x00, 0x01, 0, 0, 0, 0]
                try Data(bytes).write(to: execURL)
            } else {
                try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: execURL)
            }
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: execURL.path)

            if sign {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
                p.arguments = ["--force", "--deep", "--sign", "-", appURL.path]
                p.standardOutput = Pipe()
                p.standardError = Pipe()
                try p.run()
                p.waitUntilExit()
                try assertEqual(p.terminationStatus, 0, "codesign on synthetic app must succeed")
            }
            return appURL
        }

        // 1. Valid arm64 signed bundle zipped via ditto -> extract & validate passes
        let validApp = try makeSyntheticApp(name: "TapeAmp.app", bundleID: "com.tapeamp.app", version: "0.9.1")
        let zipURL = tmpDir.appendingPathComponent("TapeAmp-0.9.1-arm64.zip")
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", validApp.path, zipURL.path]
        try ditto.run()
        ditto.waitUntilExit()
        try assertEqual(ditto.terminationStatus, 0, "ditto zip creation must succeed")

        let stagingRoot = tmpDir.appendingPathComponent("stage", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        let staging = UpdateStagingService(baseStagingDirectory: tmpDir)
        let sha = try StreamingHasher.sha256Hex(ofFileAt: zipURL)
        let staged = try staging.extractAndValidateBundle(
            archiveURL: zipURL,
            stagingRootURL: stagingRoot,
            expectedVersion: SemanticVersion("0.9.1")!,
            expectedBundleIdentifier: "com.tapeamp.app",
            sha256Hex: sha,
            verifyCodeSignature: true
        )
        try assertTrue(FileManager.default.fileExists(atPath: staged.appURL.path), "Staged app must exist")

        // 2. Wrong bundle ID rejected
        let badIDApp = try makeSyntheticApp(name: "BadID.app", bundleID: "com.other.app", version: "0.9.1", sign: false)
        var gotBadID = false
        do {
            try staging.validateAppBundle(at: badIDApp, expectedVersion: SemanticVersion("0.9.1")!, expectedBundleIdentifier: "com.tapeamp.app", verifyCodeSignature: false)
        } catch UpdateError.bundleIdentifierMismatch {
            gotBadID = true
        }
        try assertTrue(gotBadID, "Wrong bundle ID must be rejected")

        // 3. Version mismatch rejected
        let badVerApp = try makeSyntheticApp(name: "BadVer.app", bundleID: "com.tapeamp.app", version: "0.8.0", sign: false)
        var gotBadVer = false
        do {
            try staging.validateAppBundle(at: badVerApp, expectedVersion: SemanticVersion("0.9.1")!, expectedBundleIdentifier: "com.tapeamp.app", verifyCodeSignature: false)
        } catch UpdateError.versionMismatch {
            gotBadVer = true
        }
        try assertTrue(gotBadVer, "Mismatched version must be rejected")

        // 4. x86_64-only executable rejected
        let x86App = try makeSyntheticApp(name: "IntelOnly.app", bundleID: "com.tapeamp.app", version: "0.9.1", x86Only: true, sign: false)
        var gotUnsupportedArch = false
        do {
            try staging.validateAppBundle(at: x86App, expectedVersion: SemanticVersion("0.9.1")!, expectedBundleIdentifier: "com.tapeamp.app", verifyCodeSignature: false)
        } catch UpdateError.unsupportedArchitecture {
            gotUnsupportedArch = true
        }
        try assertTrue(gotUnsupportedArch, "Non-arm64 executable must be rejected")
    }

    await runTest("Install Capability Detection (Direct Swap / Translocation / Unbundled)") {
        let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("tapeamp_cap_\(UUID().uuidString)")
        let writableApp = tmpDir.appendingPathComponent("TapeAmp.app", isDirectory: true)
        try FileManager.default.createDirectory(at: writableApp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let capDirect = AppBundleInstaller.inspectInstallCapability(bundleURL: writableApp)
        try assertEqual(capDirect, .directSwap(appURL: writableApp.standardizedFileURL))

        let translocatedURL = URL(fileURLWithPath: "/private/var/folders/aa/bb/T/AppTranslocation/12345/d/TapeAmp.app")
        let capTranslocated = AppBundleInstaller.inspectInstallCapability(bundleURL: translocatedURL)
        try assertEqual(capTranslocated, .translocated(appURL: translocatedURL.standardizedFileURL))

        let unbundledURL = tmpDir.appendingPathComponent("TapeAmp")
        let capUnbundled = AppBundleInstaller.inspectInstallCapability(bundleURL: unbundledURL)
        try assertEqual(capUnbundled, .unbundledExecutable(executableURL: unbundledURL.standardizedFileURL))
    }

    await runTest("End-to-End Atomic Swap & Failure Preservation Dry-Run") {
        let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("tapeamp_swap_\(UUID().uuidString)")
        let installDir = tmpDir.appendingPathComponent("Apps", isDirectory: true)
        let stagingRoot = tmpDir.appendingPathComponent("Updates/0.9.1-abcd", isDirectory: true)
        let targetApp = installDir.appendingPathComponent("TapeAmp.app", isDirectory: true)
        let stagedApp = stagingRoot.appendingPathComponent("extracted/TapeAmp.app", isDirectory: true)

        try FileManager.default.createDirectory(at: targetApp.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: stagedApp.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        try Data("0.9.0".utf8).write(to: targetApp.appendingPathComponent("Contents/version.txt"))
        try Data("0.9.1".utf8).write(to: stagedApp.appendingPathComponent("Contents/version.txt"))

        // Launch a short-lived dummy process so the swap script exercises real PID waiting
        let sleeper = Process()
        sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sleeper.arguments = ["0.25"]
        try sleeper.run()

        let installer = AppBundleInstaller()
        let outcome = try installer.scheduleSwapAndRelaunch(
            stagedAppURL: stagedApp,
            stagingRootURL: stagingRoot,
            capability: .directSwap(appURL: targetApp),
            currentPID: sleeper.processIdentifier,
            skipRelaunch: true
        )
        try assertEqual(outcome, .launched)

        // Wait up to 5s for detached swap script to complete after sleeper exits
        var swappedContent = ""
        for _ in 0..<50 {
            if let data = try? Data(contentsOf: targetApp.appendingPathComponent("Contents/version.txt")),
               let str = String(data: data, encoding: .utf8),
               str == "0.9.1" {
                swappedContent = str
                break
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        try assertEqual(swappedContent, "0.9.1", "Target app must be atomically upgraded to 0.9.1")

        // Give cleanup 200ms to remove staging root & backup
        try? await Task.sleep(nanoseconds: 200_000_000)
        try assertTrue(!FileManager.default.fileExists(atPath: stagingRoot.path), "Staging root must be cleaned up")
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: installDir.path)) ?? []
        try assertTrue(!leftovers.contains(where: { $0.contains("tapeamp-backup") || $0.contains("tapeamp-new") }), "No temp/backup dirs should remain")

        // Verify missing staged source leaves existing target app intact
        let missingStaged = tmpDir.appendingPathComponent("Updates/missing/TapeAmp.app")
        _ = try installer.scheduleSwapAndRelaunch(
            stagedAppURL: missingStaged,
            stagingRootURL: tmpDir.appendingPathComponent("Updates/missing"),
            capability: .directSwap(appURL: targetApp),
            currentPID: 999_999,
            skipRelaunch: true
        )
        try? await Task.sleep(nanoseconds: 250_000_000)
        let preserved = try String(contentsOf: targetApp.appendingPathComponent("Contents/version.txt"), encoding: .utf8)
        try assertEqual(preserved, "0.9.1", "Failed swap must never destroy existing app")
    }

    await runTest("UpdateCoordinator State Machine, Preferences & Skip-Version Policy") {
        let prefSuite = "com.tapeamp.updater.test.prefs.\(UUID().uuidString)"
        let cacheSuite = "com.tapeamp.updater.test.coordcache.\(UUID().uuidString)"
        defer {
            UserDefaults(suiteName: prefSuite)?.removePersistentDomain(forName: prefSuite)
            UserDefaults(suiteName: cacheSuite)?.removePersistentDomain(forName: cacheSuite)
        }

        let releaseJSON = """
        {
          "tag_name": "v0.9.1",
          "name": "TapeAmp v0.9.1",
          "body": "Release notes",
          "draft": false,
          "prerelease": false,
          "published_at": "2026-12-30T00:00:00Z",
          "html_url": "https://github.com/furick/TapeAmp/releases/tag/v0.9.1",
          "assets": [
            {
              "name": "TapeAmp-0.9.1-arm64.zip",
              "browser_download_url": "https://github.com/furick/TapeAmp/releases/download/v0.9.1/TapeAmp-0.9.1-arm64.zip",
              "size": 1024
            },
            {
              "name": "SHA256SUMS.txt",
              "browser_download_url": "https://github.com/furick/TapeAmp/releases/download/v0.9.1/SHA256SUMS.txt",
              "size": 80
            }
          ]
        }
        """

        let mock = MockUpdateHTTPClient { _, _ in
            UpdateHTTPResponse(statusCode: 200, body: Data(releaseJSON.utf8))
        }
        let client = GitHubReleaseClient(
            repository: "furick/TapeAmp",
            userAgent: "TapeAmpTest/0.9.0",
            httpClient: mock,
            cacheSuiteName: cacheSuite
        )
        let info = AppVersionInfo(
            version: SemanticVersion("0.9.0")!,
            buildNumber: "27",
            bundleIdentifier: "com.tapeamp.app",
            githubRepository: "furick/TapeAmp"
        )
        let prefStore = UpdatePreferencesStore(suiteName: prefSuite)

        var backgroundPromptCount = 0
        let coord = await MainActor.run { () -> UpdateCoordinator in
            let c = UpdateCoordinator(
                currentVersionInfo: info,
                preferencesStore: prefStore,
                releaseClient: client
            )
            c.onBackgroundUpdateDiscovered = { _ in backgroundPromptCount += 1 }
            return c
        }

        // 1. Background check discovers 0.9.1 and notifies once
        await coord.checkForUpdatesAndWait(userInitiated: false)
        let found1 = await MainActor.run { coord.availableRelease?.version.normalizedString }
        try assertEqual(found1, "0.9.1")
        try assertEqual(backgroundPromptCount, 1, "Background callback must fire once per version")

        // Second background check does not double-prompt
        await coord.checkForUpdatesAndWait(userInitiated: false)
        try assertEqual(backgroundPromptCount, 1, "Must not re-prompt same version in one session")

        // 2. Skip version suppresses automatic checks, but manual check still shows update
        await MainActor.run { coord.skipVersion(SemanticVersion("0.9.1")!) }
        await coord.checkForUpdatesAndWait(userInitiated: false)
        let afterSkipAuto = await MainActor.run { coord.availableRelease }
        try assertTrue(afterSkipAuto == nil, "Skipped version must be suppressed in automatic checks")

        await coord.checkForUpdatesAndWait(userInitiated: true)
        let afterSkipManual = await MainActor.run { coord.availableRelease?.version.normalizedString }
        try assertEqual(afterSkipManual, "0.9.1", "Manual check must still reveal skipped version")

        // 3. Preference persistence & 24h cadence
        await MainActor.run {
            coord.setChannel(.prerelease)
            coord.setAutomaticChecks(false)
        }
        let reloaded = prefStore.load()
        try assertEqual(reloaded.channel, .prerelease)
        try assertEqual(reloaded.automaticallyChecksForUpdates, false)
        try assertTrue(!reloaded.isCheckDue(), "Disabled auto-check must never report due")
    }
}
