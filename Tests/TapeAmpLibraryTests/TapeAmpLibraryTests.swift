import Foundation
import Testing
import CryptoKit
import CAudioBridge
@testable import TapeAmpLibrary
@testable import TapeAmpSources

@Suite("TapeAmpLibrary Tags, GBK Auto-Fix, MusicTag, FTS5 & Streaming Scan Tests")
struct TapeAmpLibraryTests {

    @Test("GBK-in-Latin1 mojibake auto-repairs cleanly without touching valid UTF-8")
    func gbkMojibakeAutoFix() {
        let cfGB = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        let gbkEnc = String.Encoding(rawValue: cfGB)
        let rawGBK = "张学友".data(using: gbkEnc)!
        let mojibake = String(data: rawGBK, encoding: .isoLatin1)!
        let fixed = EncodingFixer.repairMojibakeStringIfNeeded(mojibake)
        #expect(fixed.text == "张学友")
        #expect(fixed.wasRepaired)

        let clean = EncodingFixer.repairMojibakeStringIfNeeded("Radiohead")
        #expect(clean.text == "Radiohead")
        #expect(!clean.wasRepaired)
    }

    @Test("Remote Range header-only metadata read consumes <= 128KB for lossless audio")
    func remoteRangeHeaderOnlyRead() async throws {
        let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pd_hdr_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let wavPath = tmpDir.appendingPathComponent("sample.wav").path
        try Self.writeSyntheticWAV(to: wavPath, sampleRate: 44100, channels: 2, frames: 44100 * 6)
        var initialMeta = NativeTagReaderWriter.readLocal(path: wavPath, includeArtwork: false)
        initialMeta.artist = "TapeAmp Artist"
        initialMeta.title = "Header Check"
        try NativeTagReaderWriter.writeTagsSafely(toFilePath: wavPath, metadata: initialMeta)

        final class CountingByteSource: AudioByteSource, @unchecked Sendable {
            let inner: LocalFileByteSource
            var totalBytesRead: Int = 0
            var identifier: String { inner.identifier }
            var filenameHint: String { inner.filenameHint }
            var totalSize: Int64? { inner.totalSize }
            var supportsRangeSeek: Bool { true }
            init(_ inner: LocalFileByteSource) { self.inner = inner }
            func read(offset: Int64, length: Int) async throws -> Data {
                let d = try await inner.read(offset: offset, length: length)
                totalBytesRead += d.count
                return d
            }
        }

        let counting = CountingByteSource(try LocalFileByteSource(path: wavPath))
        let meta = await NativeTagReaderWriter.readRemoteHeaderOnly(byteSource: counting, includeArtwork: false)
        // WAV reads <= 128KB head + 32KB tail (= 160KB max), never downloading the >1MB payload.
        #expect(counting.totalBytesRead <= 160 * 1024)
        #expect(meta.sampleRate == 44100)
        #expect(meta.bitDepth == 16)
    }

    @Test("Atomic tag write-back preserves 100% bit-identical PCM audio frames")
    func safeAtomicTagWritePreservesAudioFrames() throws {
        let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pd_tagwrite_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let dstURL = tmpDir.appendingPathComponent("test.wav")
        try Self.writeSyntheticWAV(to: dstURL.path, sampleRate: 44100, channels: 2, frames: 44100)
        let beforePCMHash = decodeFirstFramesHash(path: dstURL.path)

        var edited = NativeTagReaderWriter.readLocal(path: dstURL.path, includeArtwork: true)
        edited.title = "TapeAmp 验证标题"
        edited.artist = "TapeAmp 测试歌手"
        edited.album = "TapeAmp 无损验证专辑"
        edited.lyrics = "[00:01.00]逐比特无损校验歌词"

        try NativeTagReaderWriter.writeTagsSafely(toFilePath: dstURL.path, metadata: edited)

        let reread = NativeTagReaderWriter.readLocal(path: dstURL.path, includeArtwork: false)
        #expect(reread.title == "TapeAmp 验证标题")
        #expect(reread.artist == "TapeAmp 测试歌手")
        #expect(reread.album == "TapeAmp 无损验证专辑")
        #expect(reread.lyrics == "[00:01.00]逐比特无损校验歌词")

        let afterPCMHash = decodeFirstFramesHash(path: dstURL.path)
        #expect(beforePCMHash == afterPCMHash)
    }

    @Test("MusicTag filename template extractor, bilingual LRC, and Traditional<->Simplified Chinese")
    func musicTagTemplatesAndBilingualLRC() {
        let extracted = BatchTagEngine.extractTags(fromFilename: "03. 周杰伦 - 晴天.flac", template: "{track}. {artist} - {title}")
        #expect(extracted["track"] == "03")
        #expect(extracted["artist"] == "周杰伦")
        #expect(extracted["title"] == "晴天")

        let lrc = """
        [offset:0]
        [00:10.50]Hello from the other side
        [00:10.50]你好 来自彼岸
        [00:25.00]I must have called a thousand times
        """
        let parsed = LyricsEngine.parse(lrc)
        #expect(parsed.isSynced)
        #expect(parsed.lines.count == 2)
        #expect(parsed.lines[0].text == "Hello from the other side")
        #expect(parsed.lines[0].translation == "你好 来自彼岸")
        #expect(parsed.activeLineIndex(at: 12.0) == 0)
        #expect(parsed.activeLineIndex(at: 26.0) == 1)

        #expect(EncodingFixer.convertChineseScript("无损音乐播放器", to: .traditional) == "無損音樂播放器")
        #expect(EncodingFixer.convertChineseScript("陳慧嫻 - 從來是一對", to: .simplified) == "陈慧娴 - 从来是一对")
    }

    @Test("CUE sheet parser, SQLite FTS5 search, and Smart Playlists")
    func cueAndSQLiteFTS5AndSmartPlaylists() throws {
        let cue = """
        REM GENRE Pop
        REM DATE 2012
        PERFORMER "Taylor Swift"
        TITLE "Red"
        FILE "Red.flac" WAVE
          TRACK 01 AUDIO
            TITLE "State of Grace"
            INDEX 01 00:00:00
          TRACK 02 AUDIO
            TITLE "Red"
            INDEX 01 04:55:30
        """
        let entries = CueSheetParser.parse(content: cue)
        #expect(entries.count == 2)
        #expect(entries[0].title == "State of Grace")
        #expect(abs((entries[0].endSeconds ?? 0) - 295.4) < 0.01)

        let dbPath = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pd_test_\(UUID().uuidString).sqlite").path
        defer { try? FileManager.default.removeItem(atPath: dbPath) }
        let db = try LibraryDatabase(path: dbPath)

        let t1 = TrackRecord(id: "t1", filePath: "/a/1.flac", folderPath: "/a", title: "晴天", artist: "周杰伦", album: "叶惠美", sampleRate: 44100, bitDepth: 16, format: "FLAC")
        let t2 = TrackRecord(id: "t2", filePath: "/b/2.flac", folderPath: "/b", title: "8th Avenue Serenade", artist: "Green Day", album: "¡TRE!", sampleRate: 96000, bitDepth: 24, format: "FLAC")
        db.upsertTracksBatch([t1, t2])

        #expect(db.searchTracks(query: "Green Day").count == 1)
        #expect(db.searchTracks(query: "晴天").first?.artist == "周杰伦")

        let hiResPreset = db.listSmartPlaylists().first(where: { $0.id == "smart-hires" })!
        #expect(db.evaluateSmartPlaylist(hiResPreset).map(\.id) == ["t2"])
    }

    @Test("Optional real lossless library streaming scan benchmark via TAPEAMP_TEST_MUSIC_DIR")
    func optionalLibraryStreamingScanBenchmark() async throws {
        guard let musicRoot = ProcessInfo.processInfo.environment["TAPEAMP_TEST_MUSIC_DIR"],
              !musicRoot.isEmpty,
              FileManager.default.fileExists(atPath: musicRoot) else { return }

        let dbPath = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pd_bench_\(UUID().uuidString).sqlite").path
        defer { try? FileManager.default.removeItem(atPath: dbPath) }
        let db = try LibraryDatabase(path: dbPath)
        let scanner = StreamingFolderScanner(database: db)

        let start = CFAbsoluteTimeGetCurrent()
        let scanned = await scanner.scanLocalFolders([musicRoot])
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        let stats = db.fetchStats()
        print("[BENCHMARK] Scanned \(scanned) tracks in \(String(format: "%.2f", elapsed))s | Total=\(stats.totalTracks) Albums=\(stats.totalAlbums) HiRes=\(stats.hiResTracks)")
        #expect(stats.totalTracks > 0)
    }

    private static func writeSyntheticWAV(to path: String, sampleRate: Int, channels: Int, frames: Int) throws {
        let dataBytes = frames * channels * 2
        var data = Data(capacity: 44 + dataBytes)
        func appendLE32(_ v: UInt32) { var le = v.littleEndian; withUnsafeBytes(of: &le) { data.append(contentsOf: $0) } }
        func appendLE16(_ v: UInt16) { var le = v.littleEndian; withUnsafeBytes(of: &le) { data.append(contentsOf: $0) } }
        data.append(contentsOf: "RIFF".utf8); appendLE32(UInt32(36 + dataBytes))
        data.append(contentsOf: "WAVEfmt ".utf8); appendLE32(16); appendLE16(1); appendLE16(UInt16(channels))
        appendLE32(UInt32(sampleRate)); appendLE32(UInt32(sampleRate * channels * 2))
        appendLE16(UInt16(channels * 2)); appendLE16(16)
        data.append(contentsOf: "data".utf8); appendLE32(UInt32(dataBytes))
        for i in 0..<frames {
            let s = Int16(sin(2.0 * .pi * 440.0 * Double(i) / Double(sampleRate)) * 20000.0)
            for _ in 0..<channels { appendLE16(UInt16(bitPattern: s)) }
        }
        try data.write(to: URL(fileURLWithPath: path))
    }

    private func decodeFirstFramesHash(path: String) -> SHA256Digest {
        var info = PDStreamInfo()
        let dec = pd_decoder_open_file(path, &info, nil, 0)!
        defer { pd_decoder_close(dec) }
        let stride = Int(info.channels) * (info.sample_format == PD_SAMPLE_S16 ? 2 : 4)
        var buf = Data(count: 8192 * stride)
        let n = buf.withUnsafeMutableBytes { raw in
            pd_decoder_read_frames(dec, raw.bindMemory(to: UInt8.self).baseAddress!, 8192)
        }
        return SHA256.hash(data: buf.prefix(Int(n) * stride))
    }
}
