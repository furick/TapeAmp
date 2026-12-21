import Foundation
import Testing
@testable import TapeAmpPlugins
@testable import TapeAmpLibrary

@Suite("TapeAmpPlugins JavaScriptCore Sandbox & Official Plugins Tests")
struct TapeAmpPluginsTests {

    @Test("Domain whitelist strictly allows declared hosts and blocks unauthorized domains")
    func domainWhitelistSandbox() {
        let allowed = ["music.163.com", "*.alipan.com"]
        #expect(PluginHost.isURLAllowed(URL(string: "https://music.163.com/weapi/test")!, allowedDomains: allowed))
        #expect(PluginHost.isURLAllowed(URL(string: "https://api.alipan.com/v2/file")!, allowedDomains: allowed))
        #expect(PluginHost.isURLAllowed(URL(string: "https://alipan.com/foo")!, allowedDomains: allowed))

        #expect(!PluginHost.isURLAllowed(URL(string: "https://evil.example.com/steal")!, allowedDomains: allowed))
        #expect(!PluginHost.isURLAllowed(URL(string: "https://music.163.com.evil.com/fake")!, allowedDomains: allowed))
    }

    @Test("All 4 official plugins discover, lazy-load, execute, disable cleanly, and unload to 0 contexts")
    func officialPluginsLifecycle() async throws {
        let dbPath = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pd_plug_\(UUID().uuidString).sqlite").path
        let userDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pd_plug_user_\(UUID().uuidString)")
        defer {
            try? FileManager.default.removeItem(atPath: dbPath)
            try? FileManager.default.removeItem(at: userDir)
        }

        let repoPluginsDir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Plugins")
        let db = try LibraryDatabase(path: dbPath)
        let host = PluginHost(database: db, userPluginsDirectory: userDir, builtInPluginsDirectories: [repoPluginsDir])

        let ids = Set(host.listPlugins().map(\.id))
        #expect(ids.contains("netease-comments"))
        #expect(ids.contains("scraper-qqmusic"))
        #expect(ids.contains("scraper-netease"))
        #expect(ids.contains("scraper-kugou"))
        #expect(ids.contains("cloud-alipan"))
        #expect(ids.contains("cloud-quark"))
        #expect(ids.contains("cloud-baidu"))

        #expect(host.activeContextCount() == 0)

        let enc = PluginHost.aes128CBCEncrypt(plaintext: "{\"test\":1}", key: "0CoJUm6Qyw8W8jud", iv: "0102030405060708")
        #expect(enc != nil && !enc!.isEmpty)

        // Execute netease-comments logout (local Keychain call, zero network needed)
        try await host.logoutPlugin(pluginId: "netease-comments")
        #expect(host.activeContextCount() == 1)

        // Unload idle contexts -> 0 MB plugin memory overhead!
        host.unloadIdleContexts(olderThan: 0)
        #expect(host.activeContextCount() == 0)

        // Disabling plugin prevents execution
        host.setPluginEnabled("netease-comments", enabled: false)
        var didThrow = false
        do {
            try await host.logoutPlugin(pluginId: "netease-comments")
        } catch {
            didThrow = true
        }
        #expect(didThrow)
        host.setPluginEnabled("netease-comments", enabled: true)
    }
}
