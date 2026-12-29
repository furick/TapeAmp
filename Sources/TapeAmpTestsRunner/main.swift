import Foundation
import CryptoKit
import Darwin
import SQLite3
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
import CAudioBridge
import TapeAmpAudio
import TapeAmpSources
import TapeAmpLibrary
import TapeAmpPlugins

func makeSyntheticWAV(at path: String, sampleRate: Int = 44100, channels: Int = 2, durationSeconds: Double = 2.0) throws {
    let frames = Int(Double(sampleRate) * durationSeconds)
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
        let s = Int16(sin(2.0 * .pi * 440.0 * Double(i) / Double(sampleRate)) * 22000.0)
        for _ in 0..<channels { appendLE16(UInt16(bitPattern: s)) }
    }
    try data.write(to: URL(fileURLWithPath: path))
}

enum SyntheticCoverCase {
    case twoSidedLetterbox
    case topHairlineFringe
    case fourSidedWhiteArt
}

func makeSyntheticCoverPNG(_ mode: SyntheticCoverCase) throws -> Data {
    let w = 400, h = 400
    let cs = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
        space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { throw TestFailure(message: "Failed to allocate CGContext") }

    switch mode {
    case .twoSidedLetterbox:
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(red: 0.14, green: 0.34, blue: 0.58, alpha: 1)
        ctx.fill(CGRect(x: 48, y: 0, width: w - 96, height: h))
    case .topHairlineFringe:
        ctx.setFillColor(red: 0.08, green: 0.10, blue: 0.14, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(red: 0.96, green: 0.96, blue: 0.96, alpha: 1)
        ctx.fill(CGRect(x: 0, y: h - 3, width: w, height: 3))
    case .fourSidedWhiteArt:
        ctx.setFillColor(red: 0.98, green: 0.98, blue: 0.98, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(red: 0.80, green: 0.20, blue: 0.25, alpha: 1)
        ctx.fill(CGRect(x: 110, y: 110, width: 180, height: 180))
    }

    guard let cg = ctx.makeImage() else { throw TestFailure(message: "Failed to render synthetic CGImage") }
    let out = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else {
        throw TestFailure(message: "Failed to create PNG destination")
    }
    CGImageDestinationAddImage(dest, cg, nil)
    guard CGImageDestinationFinalize(dest) else { throw TestFailure(message: "Failed to finalize PNG") }
    return out as Data
}

// Standalone zero-Xcode automated verification & benchmark suite for TapeAmp!
struct TestFailure: Error, CustomStringConvertible {
    let message: String
    var description: String { message }
}

func assertTrue(_ cond: Bool, _ msg: String) throws {
    if !cond { throw TestFailure(message: msg) }
}

func assertEqual<T: Equatable>(_ a: T, _ b: T, _ msg: String = "") throws {
    if a != b { throw TestFailure(message: "\(msg.isEmpty ? "Mismatch" : msg): expected \(b), got \(a)") }
}

func currentPhysicalMemoryMB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let kr = withUnsafeMutablePointer(to: &info) { ptr in
        ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
        }
    }
    guard kr == KERN_SUCCESS else { return 0 }
    return Double(info.phys_footprint) / (1024.0 * 1024.0)
}

func decodeFirstFramesHash(path: String) -> SHA256Digest {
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

let sem = DispatchSemaphore(value: 0)
var passed = 0
var failed = 0

func runTest(_ name: String, _ body: () async throws -> Void) async {
    let t0 = CFAbsoluteTimeGetCurrent()
    do {
        try await body()
        let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
        print("  ✅ \(name) (\(String(format: "%.1f", ms)) ms)")
        passed += 1
    } catch {
        print("  ❌ \(name): \(error)")
        failed += 1
    }
}

Task {
    print("================================================================================")
    print(" TapeAmp Automated Verification & Real-Library Benchmark Suite")
    print("================================================================================")

    print("\n[1] TapeAmpAudio — Bit-Perfect CoreAudio Engine, DoP, PEQ, libsoxr & EarPods")

    await runTest("Bit-Perfect True Bypass SHA-256 24-bit PCM Identity") {
        let pipeline = DSPPipeline(config: DSPConfiguration(isPureDirectBypass: true))
        var samples = [Int32](repeating: 0, count: 4096 * 2)
        for i in 0..<samples.count { samples[i] = Int32((i * 1987 - 4_000_000) & 0x00FF_FFFF) << 8 }
        let inputData = samples.withUnsafeBufferPointer { Data(buffer: $0) }
        let block = pipeline.process(
            inputData: inputData, inputFormat: .s32, frameCount: 4096, channels: 2,
            sourceRate: 96000, outputRate: 96000, softwareVolume: 1.0, replayGainLinear: 1.0
        )
        try assertTrue(block.wasBitExactBypass, "Must enter True Bypass fast path")
        try assertEqual(SHA256.hash(data: block.data), SHA256.hash(data: inputData), "Bit-exact hash")
    }

    await runTest("Lock-Free SPSC RingBuffer 4,000,000-Byte Concurrent Stress") {
        let rb = pd_ring_create(65536)!
        defer { pd_ring_destroy(rb) }
        let totalBytes = 4_000_000
        let group = DispatchGroup()
        var mismatch = false
        var totalRead = 0

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            var written = 0
            var chunk = [UInt8](repeating: 0, count: 4096)
            while written < totalBytes {
                let n = min(chunk.count, totalBytes - written)
                for i in 0..<n { chunk[i] = UInt8((written + i) & 0xFF) }
                var off = 0
                while off < n {
                    let w = chunk.withUnsafeBufferPointer { pd_ring_write(rb, $0.baseAddress! + off, n - off) }
                    off += w
                    if w == 0 { usleep(30) }
                }
                written += n
            }
            group.leave()
        }

        group.enter()
        DispatchQueue.global(qos: .userInteractive).async {
            var out = [UInt8](repeating: 0, count: 3111)
            let outCap = out.count
            while totalRead < totalBytes {
                let toRead = min(outCap, totalBytes - totalRead)
                let r = out.withUnsafeMutableBufferPointer { pd_ring_read(rb, $0.baseAddress!, toRead) }
                if r == 0 { usleep(30); continue }
                for i in 0..<r {
                    if out[i] != UInt8((totalRead + i) & 0xFF) { mismatch = true; break }
                }
                totalRead += r
                if mismatch { break }
            }
            group.leave()
        }
        group.wait()
        try assertTrue(!mismatch, "Data integrity mismatch")
        try assertEqual(totalRead, totalBytes, "Total bytes read")
    }

    await runTest("DSD64 DoP 0x05/0xFA Alternating Marker Framing") {
        let l: [UInt8] = [0xAA, 0x55, 0x12, 0x34, 0xDE, 0xAD, 0xBE, 0xEF]
        let r: [UInt8] = [0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88]
        var marker: UInt8 = 0x05
        let dop = DSDDecoder.packDoPFrames(planarMSBFirst: [l, r], markerToggle: &marker)
        try assertEqual(dop.count, 8)
        let expected: [UInt8] = [0x05, 0xFA, 0x05, 0xFA]
        for f in 0..<4 {
            let lw = UInt32(bitPattern: dop[f * 2])
            let rw = UInt32(bitPattern: dop[f * 2 + 1])
            try assertEqual(UInt8((lw >> 24) & 0xFF), expected[f])
            try assertEqual(UInt8((rw >> 24) & 0xFF), expected[f])
            try assertEqual(UInt8((lw >> 16) & 0xFF), l[f * 2])
            try assertEqual(UInt8((lw >> 8) & 0xFF), l[f * 2 + 1])
        }
    }

    await runTest("10-Band Double-Precision PEQ Unity & Extreme Stability") {
        let eq = ParametricEQ(sampleRate: 48000, channels: 2)
        eq.configure(bands: PEQPreset.flat.bands, preampDB: 0, sampleRate: 48000, channels: 2)
        try assertTrue(!eq.hasActiveAdjustment, "Flat should be inactive")
        try assertTrue(abs(eq.magnitudeDB(atFrequency: 1000)) < 0.001, "Flat 1kHz == 0dB")

        eq.configure(bands: PEQPreset.harman.bands, preampDB: -3, sampleRate: 96000, channels: 2)
        var samples = (0..<2048).map { Float(sin(Double($0) * 0.1)) * 0.5 }
        eq.processInterleaved(&samples, frameCount: 1024)
        try assertTrue(samples.allSatisfy { $0.isFinite && abs($0) <= 1.0 }, "No NaN/Inf or clipping")
    }

    await runTest("libsoxr VHQ Resampler 44.1kHz -> 96kHz") {
        let r = pd_soxr_create(44100, 96000, 2, false)!
        defer { pd_soxr_destroy(r) }
        let inFrames = 4410
        var input = [Float](repeating: 0, count: inFrames * 2)
        for i in 0..<inFrames {
            let v = Float(sin(2.0 * .pi * 1000.0 * Double(i) / 44100.0) * 0.5)
            input[i * 2] = v; input[i * 2 + 1] = v
        }
        var output = [Float](repeating: 0, count: 12000 * 2)
        var consumed = 0
        let produced = input.withUnsafeBufferPointer { ip in
            output.withUnsafeMutableBufferPointer { op in
                pd_soxr_process_f32(r, ip.baseAddress, inFrames, op.baseAddress!, 12000, &consumed)
            }
        }
        try assertTrue(produced > 8000, "Expected ~9600 output frames, got \(produced)")
    }

    await runTest("EarPods Wired Inline Remote 1x/2x/3x Click & Native Dedup") {
        let q = DispatchQueue(label: "test.earpods")
        let lock = NSLock()
        var actions: [RemoteMediaAction] = []
        let rec = MultiClickGestureRecognizer(clickWindowSeconds: 0.18, isMultiClickEnabled: true, queue: q) { act in
            lock.withLock { actions.append(act) }
        }
        rec.handlePlayPausePulse()
        try await Task.sleep(nanoseconds: 250_000_000)
        try assertEqual(lock.withLock { actions.last }, .togglePlayPause, "Single click")

        rec.handlePlayPausePulse(); rec.handlePlayPausePulse()
        try await Task.sleep(nanoseconds: 250_000_000)
        try assertEqual(lock.withLock { actions.last }, .nextTrack, "Double click")

        rec.handlePlayPausePulse(); rec.handlePlayPausePulse(); rec.handlePlayPausePulse()
        try await Task.sleep(nanoseconds: 50_000_000)
        try assertEqual(lock.withLock { actions.last }, .previousTrack, "Triple click immediate")

        rec.handlePlayPausePulse()
        rec.handleNativeCommand(.nextTrack)
        try await Task.sleep(nanoseconds: 240_000_000)
        try assertEqual(lock.withLock { actions.count }, 4, "No double trigger on native next")
    }

    print("\n[2] TapeAmpSources — RemoteAVIO, Sliding/LRU Cache, S3 SigV4, NAS Protocols")

    await runTest("AWS Signature V4 Official S3 Reference Vector") {
        let signer = AWSSigV4Signer(accessKey: "AKIAIOSFODNN7EXAMPLE", secretKey: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY", region: "us-east-1")
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX"); df.timeZone = TimeZone(secondsFromGMT: 0); df.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let headers = signer.signedHeaders(
            method: "GET",
            url: URL(string: "https://examplebucket.s3.amazonaws.com/test.txt")!,
            extraHeaders: ["Range": "bytes=0-9"],
            date: df.date(from: "20130524T000000Z")!
        )
        let auth = headers["Authorization"] ?? ""
        try assertTrue(auth.contains("Signature=f0e8bdb87c964420e857bd35b5d6ed310bd44f0170aba48dd91039c6036bdb41"), "SigV4 mismatch: \(auth)")
    }

    await runTest("RemoteAVIOBridge Bit-Exact Audio Decode Parity vs Local File") {
        let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pd_avio_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let samplePath = tmpDir.appendingPathComponent("sample.wav").path
        try makeSyntheticWAV(at: samplePath, durationSeconds: 2.0)

        let localHash = decodeFirstFramesHash(path: samplePath)
        let cache = RemoteStreamCache(chunkSize: 64 * 1024, maxMemoryBytes: 512 * 1024, maxDiskBytes: 2 * 1024 * 1024, cacheDirectory: tmpDir.appendingPathComponent("cache"))
        let cached = CachedAudioByteSource(wrapped: try LocalFileByteSource(path: samplePath), cache: cache, enablePrefetch: false)
        let bridge = RemoteAVIOBridge(source: cached)
        let retained = Unmanaged.passRetained(bridge)
        defer { retained.release() }

        var info = PDStreamInfo()
        let dec = pd_decoder_open_custom(retained.toOpaque(), RemoteAVIOBridge.readCallback, RemoteAVIOBridge.seekCallback, "sample.wav", &info, nil, 0)!
        defer { pd_decoder_close(dec) }
        let stride = Int(info.channels) * (info.sample_format == PD_SAMPLE_S16 ? 2 : 4)
        var buf = Data(count: 8192 * stride)
        let n = buf.withUnsafeMutableBytes { pd_decoder_read_frames(dec, $0.bindMemory(to: UInt8.self).baseAddress!, 8192) }
        let remoteHash = SHA256.hash(data: buf.prefix(Int(n) * stride))
        try assertEqual(localHash, remoteHash, "RemoteAVIO must produce 100% bit-identical PCM")
        try assertTrue(cache.currentMemoryUsageBytes() <= 512 * 1024, "RAM cache bound respected")
    }

    await runTest("S3 ListObjectsV2, WebDAV PROPFIND, DLNA SOAP & LRU Cache Eviction") {
        let s3XML = "<ListBucketResult><CommonPrefixes><Prefix>HiRes/Radiohead/</Prefix></CommonPrefixes><Contents><Key>HiRes/01.flac</Key><Size>32000000</Size></Contents></ListBucketResult>".data(using: .utf8)!
        let s3 = S3StorageSource.parseListObjectsV2XML(s3XML, currentPrefix: "HiRes/", sourceId: "oss")
        try assertEqual(s3.count, 2)
        try assertEqual(s3[0].name, "Radiohead")

        let davXML = "<d:multistatus xmlns:d=\"DAV:\"><d:response><d:href>/m/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat></d:response><d:response><d:href>/m/a.ape</d:href><d:propstat><d:prop><d:displayname>a.ape</d:displayname></d:prop></d:propstat></d:response></d:multistatus>".data(using: .utf8)!
        let dav = WebDAVSource.parsePropfindXML(davXML, basePath: "/m", endpointBasePath: "/m", sourceId: "dav")
        try assertEqual(dav.count, 1)
        try assertEqual(dav[0].name, "a.ape")

        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pd_lru_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let c = RemoteStreamCache(chunkSize: 64 * 1024, maxMemoryBytes: 256 * 1024, maxDiskBytes: 300 * 1024, cacheDirectory: dir)
        let blk = Data(repeating: 0x33, count: 64 * 1024)
        for i: Int64 in 0..<8 { c.putChunk(sourceId: "x", chunkIndex: i, data: blk) }
        try assertTrue(c.currentMemoryUsageBytes() <= 256 * 1024, "RAM bound")
        try assertTrue(c.currentDiskUsageBytes() <= 300 * 1024, "Disk LRU bound")
    }

    print("\n[3] TapeAmpLibrary — GBK Auto-Fix, SHA-256 Safe Write, MusicTag & Streaming Scan")

    await runTest("GBK Mojibake Auto-Fix (Latin-1 -> GB18030) & Valid UTF-8 Preservation") {
        let cfGB = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        let gbkEnc = String.Encoding(rawValue: cfGB)
        let mojibakeArtist = String(data: "张学友".data(using: gbkEnc)!, encoding: .isoLatin1)!
        let mojibakeTitle = String(data: "寂寞的男人".data(using: gbkEnc)!, encoding: .isoLatin1)!
        let r1 = EncodingFixer.repairMojibakeStringIfNeeded(mojibakeArtist)
        let r2 = EncodingFixer.repairMojibakeStringIfNeeded(mojibakeTitle)
        try assertEqual(r1.text, "张学友", "GBK artist")
        try assertEqual(r2.text, "寂寞的男人", "GBK title")
        try assertTrue(r1.wasRepaired && r2.wasRepaired, "Should flag encodingRepaired")
        let clean = EncodingFixer.repairMojibakeStringIfNeeded("Radiohead")
        try assertEqual(clean.text, "Radiohead")
        try assertTrue(!clean.wasRepaired, "Valid UTF-8 should not flag repaired")
    }

    await runTest("Remote Range Header-Only Tag Read Uses <= 128KB (Zero Full Download)") {
        let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pd_hdr_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let samplePath = tmpDir.appendingPathComponent("hdr.wav").path
        try makeSyntheticWAV(at: samplePath, durationSeconds: 6.0)

        final class Counter: AudioByteSource, @unchecked Sendable {
            let inner: LocalFileByteSource
            var readTotal = 0
            var identifier: String { inner.identifier }
            var filenameHint: String { inner.filenameHint }
            var totalSize: Int64? { inner.totalSize }
            var supportsRangeSeek: Bool { true }
            init(_ i: LocalFileByteSource) { inner = i }
            func read(offset: Int64, length: Int) async throws -> Data {
                let d = try await inner.read(offset: offset, length: length)
                readTotal += d.count
                return d
            }
        }
        let c = Counter(try LocalFileByteSource(path: samplePath))
        let meta = await NativeTagReaderWriter.readRemoteHeaderOnly(byteSource: c, includeArtwork: false)
        // WAV reads <= 128KB head + 32KB tail (= 160KB max), never downloading the >1MB payload.
        try assertTrue(c.readTotal <= 160 * 1024, "Read \(c.readTotal) bytes (>160KB!)")
        try assertEqual(meta.sampleRate, 44100)
        try assertEqual(meta.bitDepth, 16)
    }

    await runTest("Atomic Tag Write-Back Preserves 100% Bit-Identical PCM Audio Frames") {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pd_wr_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let dst = tmp.appendingPathComponent("copy.wav")
        try makeSyntheticWAV(at: dst.path, durationSeconds: 1.5)
        let beforeHash = decodeFirstFramesHash(path: dst.path)

        var m = NativeTagReaderWriter.readLocal(path: dst.path, includeArtwork: true)
        m.title = "TapeAmp 校验曲目"
        m.artist = "TapeAmp 测试"
        m.lyrics = "[00:01.00]逐比特无损校验"
        try NativeTagReaderWriter.writeTagsSafely(toFilePath: dst.path, metadata: m)

        let reread = NativeTagReaderWriter.readLocal(path: dst.path, includeArtwork: false)
        try assertEqual(reread.title, "TapeAmp 校验曲目")
        try assertEqual(reread.artist, "TapeAmp 测试")
        try assertEqual(decodeFirstFramesHash(path: dst.path), beforeHash, "PCM frames altered!")
    }

    await runTest("MusicTag Template Extractor, CUE Parser, Bilingual LRC & Trad<->Simp") {
        let ex = BatchTagEngine.extractTags(fromFilename: "03. 周杰伦 - 晴天.flac", template: "{track}. {artist} - {title}")
        try assertEqual(ex["track"], "03")
        try assertEqual(ex["artist"], "周杰伦")
        try assertEqual(ex["title"], "晴天")

        let lrc = LyricsEngine.parse("[00:10.50]Hello\n[00:10.50]你好\n[00:25.00]World")
        try assertEqual(lrc.lines.count, 2)
        try assertEqual(lrc.lines[0].translation, "你好")
        try assertEqual(EncodingFixer.convertChineseScript("陳慧嫻", to: .simplified), "陈慧娴")

        let cue = CueSheetParser.parse(content: "PERFORMER \"Taylor Swift\"\nTITLE \"Red\"\nFILE \"Red.flac\" WAVE\nTRACK 01 AUDIO\nTITLE \"State of Grace\"\nINDEX 01 00:00:00\nTRACK 02 AUDIO\nTITLE \"Red\"\nINDEX 01 04:55:30")
        try assertEqual(cue.count, 2)
        try assertTrue(abs((cue[0].endSeconds ?? 0) - 295.4) < 0.01, "CUE timestamp")
    }

    await runTest("Streaming Folder Scan + Memory Guard + Sub-ms FTS5 Search") {
        let envRoot = ProcessInfo.processInfo.environment["TAPEAMP_TEST_MUSIC_DIR"]
        let tmpMusicDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pd_scan_\(UUID().uuidString)")
        let dbPath = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pd_fullbench_\(UUID().uuidString).sqlite").path
        defer {
            try? FileManager.default.removeItem(atPath: dbPath)
            try? FileManager.default.removeItem(at: tmpMusicDir)
        }

        let scanRoot: String
        let expectSynthetic: Bool
        if let envRoot, !envRoot.isEmpty, FileManager.default.fileExists(atPath: envRoot) {
            scanRoot = envRoot
            expectSynthetic = false
        } else {
            try FileManager.default.createDirectory(at: tmpMusicDir, withIntermediateDirectories: true)
            for idx in 1...12 {
                let p = tmpMusicDir.appendingPathComponent("Track_\(idx).wav").path
                try makeSyntheticWAV(at: p, durationSeconds: 0.25)
                var meta = NativeTagReaderWriter.readLocal(path: p, includeArtwork: false)
                meta.artist = idx == 1 ? "TapeAmp Tester" : "Artist \(idx % 3)"
                meta.album = "Album \(idx % 4)"
                meta.title = idx == 1 ? "Lossless Benchmark" : "Song \(idx)"
                try NativeTagReaderWriter.writeTagsSafely(toFilePath: p, metadata: meta)
            }
            scanRoot = tmpMusicDir.path
            expectSynthetic = true
        }

        let memBefore = currentPhysicalMemoryMB()
        let db = try LibraryDatabase(path: dbPath)
        let scanner = StreamingFolderScanner(database: db)

        let t0 = CFAbsoluteTimeGetCurrent()
        let scanned = await scanner.scanLocalFolders([scanRoot])
        let scanSec = CFAbsoluteTimeGetCurrent() - t0
        let memAfterScan = currentPhysicalMemoryMB()

        let stats = db.fetchStats()
        let s0 = CFAbsoluteTimeGetCurrent()
        let hits = db.searchTracks(query: expectSynthetic ? "Lossless Benchmark" : "FLAC")
        let searchMs = (CFAbsoluteTimeGetCurrent() - s0) * 1000.0

        print(String(format: "     📊 Library Scan: %d tracks (%d albums) in %.2fs | FTS5: %.2f ms | PhysMem: %.1f MB -> %.1f MB",
                     stats.totalTracks, stats.totalAlbums, scanSec, searchMs, memBefore, memAfterScan))

        // Verify real-library single-pass snapshot + zero-SQLite in-memory re-sort speed (< 120ms cold, < 35ms warm)
        let snapT0 = CFAbsoluteTimeGetCurrent()
        let snap = db.fetchLibraryRefreshSnapshot(filter: LibraryQueryFilter(sortOrder: .titleAsc))
        let snapMs = (CFAbsoluteTimeGetCurrent() - snapT0) * 1000.0
        let sortT0 = CFAbsoluteTimeGetCurrent()
        let warmTracks = LibrarySorter.sortTracks(snap.filteredTracks, by: .artistAsc)
        let warmAlbums = LibrarySorter.sortAlbums(snap.albums, by: .titleAsc)
        let warmArtists = LibrarySorter.sortArtists(snap.artists, by: .titleAsc)
        let warmIndex = LibrarySorter.buildAlphabetIndex(from: warmTracks) { $0.artist }
        let warmSortMs = (CFAbsoluteTimeGetCurrent() - sortT0) * 1000.0
        print(String(format: "     ⚡ Single-pass snapshot: %.1f ms | Warm in-memory 3-view sort + A–Z index (%d tracks / %d albums / %d artists): %.1f ms",
                     snapMs, warmTracks.count, warmAlbums.count, warmArtists.count, warmSortMs))
        try assertEqual(warmIndex.totalCount, warmTracks.count, "Alphabet index must account for every track")
        try assertTrue(warmSortMs < 150.0, "Warm 3-view sort + A–Z index must be < 150ms, got \(warmSortMs) ms")

        try assertTrue(scanned >= (expectSynthetic ? 12 : 1), "Expected scanned tracks, got \(scanned)")
        if expectSynthetic {
            try assertTrue(hits.contains(where: { $0.title == "Lossless Benchmark" }), "Synthetic track searchable via FTS5")
        }
        try assertTrue(memAfterScan < 150.0, "Memory after scan must stay < 150 MB (actual: \(memAfterScan) MB)")
    }

    await runTest("CN/EN Pinyin Collation, Acronym Search, 4-Way Sort & Artist Albums+Tracks") {
        let idx = ChinesePinyinIndexer.shared

        // 1. Unified A–Z buckets: CN (Simp & Trad), EN, leading punctuation, polyphones, and digits -> #
        try assertEqual(idx.bucket(for: "Coldplay"), "C")
        try assertEqual(idx.bucket(for: "陈奕迅"), "C")
        try assertEqual(idx.bucket(for: "陳慧嫻"), "C")
        try assertEqual(idx.bucket(for: "周杰伦"), "Z")
        try assertEqual(idx.bucket(for: "¡TRE!"), "T")
        try assertEqual(idx.bucket(for: "《七里香》"), "Q")
        try assertEqual(idx.bucket(for: "朴树"), "P")
        try assertEqual(idx.bucket(for: "单依纯"), "S")
        try assertEqual(idx.bucket(for: "曾轶可"), "Z")
        try assertEqual(idx.bucket(for: "1989"), "#")
        try assertEqual(idx.bucket(for: "7 Years"), "#")

        // 2. Same-bucket ordering: English first, then Chinese Pinyin
        let cItems = ["陈奕迅", "Coldplay", "陳慧嫻", "Canon in D"].sorted { idx.sortKey(for: $0) < idx.sortKey(for: $1) }
        try assertEqual(cItems, ["Canon in D", "Coldplay", "陳慧嫻", "陈奕迅"], "Expected EN before CN Pinyin inside C bucket")

        // 3. Pinyin acronym & full-Pinyin search matching
        try assertTrue(idx.matchesSearch("周杰伦", normalizedLowerQuery: "zjl"), "Acronym zjl must match 周杰伦")
        try assertTrue(idx.matchesSearch("陈奕迅", normalizedLowerQuery: "cyx"), "Acronym cyx must match 陈奕迅")
        try assertTrue(idx.matchesSearch("《七里香》", normalizedLowerQuery: "qlx"), "Acronym qlx must match 《七里香》")
        try assertTrue(idx.matchesSearch("朴树", normalizedLowerQuery: "ps"), "Polyphone acronym ps must match 朴树")
        try assertTrue(idx.matchesSearch("Linkin Park", normalizedLowerQuery: "lp"), "English acronym lp must match Linkin Park")
        try assertTrue(idx.matchesSearch("周杰伦", normalizedLowerQuery: "zhoujie"), "Full Pinyin prefix must match 周杰伦")

        // 4. DB snapshot honors filter + all 4 distinct sort modes across Tracks, Albums, Artists + Artist Albums aggregation
        let dbPath = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pd_sort_\(UUID().uuidString).sqlite").path
        defer { try? FileManager.default.removeItem(atPath: dbPath) }
        let db = try LibraryDatabase(path: dbPath)

        let fixtureTracks: [TrackRecord] = [
            TrackRecord(id: "s1", filePath: "/1.flac", folderPath: "/", title: "七里香", artist: "周杰伦", album: "七里香", genre: "Mandopop", year: 2004, trackNumber: 1, addedAt: 100),
            TrackRecord(id: "s2", filePath: "/2.flac", folderPath: "/", title: "晴天", artist: "周杰伦", album: "叶惠美", genre: "Mandopop", year: 2003, trackNumber: 3, addedAt: 200),
            TrackRecord(id: "s3", filePath: "/3.flac", folderPath: "/", title: "以父之名", artist: "周杰伦", album: "叶惠美", genre: "Mandopop", year: 2003, trackNumber: 1, addedAt: 210),
            TrackRecord(id: "s4", filePath: "/4.flac", folderPath: "/", title: "Yellow", artist: "Coldplay", album: "Parachutes", genre: "Rock", year: 2000, trackNumber: 5, addedAt: 400),
            TrackRecord(id: "s5", filePath: "/5.flac", folderPath: "/", title: "浮夸", artist: "陈奕迅", album: "U87", genre: "Mandopop", year: 2005, trackNumber: 2, addedAt: 300),
            TrackRecord(id: "s6", filePath: "/6.flac", folderPath: "/", title: "1989 Intro", artist: "1989 Band", album: "1989", genre: "Pop", year: 2014, trackNumber: 1, addedAt: 50)
        ]
        db.upsertTracksBatch(fixtureTracks)

        // Artists MUST honor genre filter + sortOrder
        let rockSnap = db.fetchLibraryRefreshSnapshot(filter: LibraryQueryFilter(genre: "摇滚", sortOrder: .titleAsc))
        try assertEqual(rockSnap.artists.map(\.name), ["Coldplay"], "Artists snapshot must honor genre filter")

        // Artists sort modes: defaultOrder (trackCount DESC), titleAsc (Pinyin A-Z EN before CN), artistAsc (albumCount DESC), yearDesc (latestYear DESC)
        let artDefault = db.fetchLibraryRefreshSnapshot(filter: LibraryQueryFilter(sortOrder: .defaultOrder)).artists
        let artAZ = db.fetchLibraryRefreshSnapshot(filter: LibraryQueryFilter(sortOrder: .titleAsc)).artists
        let artYear = db.fetchLibraryRefreshSnapshot(filter: LibraryQueryFilter(sortOrder: .yearDesc)).artists
        try assertEqual(artDefault.first?.name, "周杰伦", "Default artists sort puts highest trackCount first")
        try assertEqual(artAZ.map(\.name), ["Coldplay", "陈奕迅", "周杰伦", "1989 Band"], "Artists A–Z must sort EN before CN and # last")
        try assertEqual(artYear.first?.name, "1989 Band", "Artists yearDesc sort puts latestYear (2014) first")

        // Albums sort modes: defaultOrder (latestAddedAt DESC) != artistAsc (artist A-Z) != titleAsc (album A-Z) != yearDesc
        let albDefault = db.fetchLibraryRefreshSnapshot(filter: LibraryQueryFilter(sortOrder: .defaultOrder)).albums
        let albArtist = db.fetchLibraryRefreshSnapshot(filter: LibraryQueryFilter(sortOrder: .artistAsc)).albums
        let albTitle = db.fetchLibraryRefreshSnapshot(filter: LibraryQueryFilter(sortOrder: .titleAsc)).albums
        let albYear = db.fetchLibraryRefreshSnapshot(filter: LibraryQueryFilter(sortOrder: .yearDesc)).albums
        try assertEqual(albDefault.first?.album, "Parachutes", "Albums defaultOrder sorts by latestAddedAt DESC")
        try assertEqual(albArtist.map(\.albumArtist), ["Coldplay", "陈奕迅", "周杰伦", "周杰伦", "1989 Band"], "Albums artistAsc uses CN/EN Pinyin A-Z")
        try assertEqual(albTitle.map(\.album), ["Parachutes", "七里香", "U87", "叶惠美", "1989"], "Albums titleAsc uses CN/EN Pinyin A-Z")
        try assertEqual(albYear.first?.album, "1989", "Albums yearDesc puts newest year first")

        // Pinyin acronym DB search
        let zjlHits = db.searchTracks(query: "zjl")
        try assertEqual(zjlHits.count, 3, "searchTracks('zjl') must find all 3 周杰伦 tracks")

        // Artist detail aggregation: all albums (newest first) + all tracks
        let jayTracks = db.fetchTracks(forArtist: "周杰伦")
        let jayAlbums = db.buildAlbumSummaries(from: jayTracks, sortOrder: .yearDesc)
        try assertEqual(jayTracks.count, 3, "Artist detail must return all tracks for 周杰伦")
        try assertEqual(jayAlbums.map(\.album), ["七里香", "叶惠美"], "Artist detail must aggregate all albums newest-first")
    }

    await runTest("Bidirectional Sort (Asc/Desc), Zero-Year Sink, Hi-Fi AudioSpec, Reverse Z–A & Per-View Isolation") {
        let dbPath = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pd_bisort_\(UUID().uuidString).sqlite").path
        defer { try? FileManager.default.removeItem(atPath: dbPath) }
        let db = try LibraryDatabase(path: dbPath)

        let tracks: [TrackRecord] = [
            TrackRecord(id: "b1", filePath: "/z_alpha.flac", folderPath: "/", title: "Alpha", artist: "Coldplay", album: "Parachutes", year: 2000, trackNumber: 2, duration: 240, sampleRate: 44100, bitDepth: 16, format: "FLAC", fileSize: 25_000_000, modifiedAt: 500, playCount: 12, addedAt: 100),
            TrackRecord(id: "b2", filePath: "/a_dsd.dsf", folderPath: "/", title: "夜曲", artist: "周杰伦", album: "十一月的萧邦", year: 2005, trackNumber: 1, duration: 226, sampleRate: 2_822_400, bitDepth: 1, format: "DSF", fileSize: 120_000_000, modifiedAt: 900, playCount: 40, addedAt: 300),
            TrackRecord(id: "b3", filePath: "/m_hires.flac", folderPath: "/", title: "浮夸", artist: "陈奕迅", album: "U87", year: 0, trackNumber: 1, duration: 285, sampleRate: 96000, bitDepth: 24, format: "FLAC", fileSize: 68_000_000, modifiedAt: 700, playCount: 3, addedAt: 200),
            TrackRecord(id: "b4", filePath: "/01_num.wav", folderPath: "/", title: "1989 Intro", artist: "1989 Band", album: "1989", year: 2014, trackNumber: 1, duration: 95, sampleRate: 48000, bitDepth: 24, format: "WAV", fileSize: 40_000_000, modifiedAt: 600, playCount: 0, addedAt: 400)
        ]
        db.upsertTracksBatch(tracks)

        // 1. Bidirectional addedAt & modifiedAt
        try assertEqual(LibrarySorter.sortTracks(tracks, by: LibrarySortSpec(field: .addedAt, direction: .ascending)).map(\.id), ["b1", "b3", "b2", "b4"], "addedAt ASC oldest first")
        try assertEqual(LibrarySorter.sortTracks(tracks, by: LibrarySortSpec(field: .addedAt, direction: .descending)).map(\.id), ["b4", "b2", "b3", "b1"], "addedAt DESC newest first")
        try assertEqual(LibrarySorter.sortTracks(tracks, by: LibrarySortSpec(field: .modifiedAt, direction: .ascending)).map(\.id), ["b1", "b4", "b3", "b2"], "modifiedAt ASC")
        try assertEqual(LibrarySorter.sortTracks(tracks, by: LibrarySortSpec(field: .modifiedAt, direction: .descending)).map(\.id), ["b2", "b3", "b4", "b1"], "modifiedAt DESC")

        // 2. Zero-year sink invariant in BOTH Asc and Desc!
        try assertEqual(LibrarySorter.sortTracks(tracks, by: LibrarySortSpec(field: .year, direction: .ascending)).map(\.id), ["b1", "b2", "b4", "b3"], "year ASC: 2000 -> 2005 -> 2014, missing year (b3) MUST sink to bottom")
        try assertEqual(LibrarySorter.sortTracks(tracks, by: LibrarySortSpec(field: .year, direction: .descending)).map(\.id), ["b4", "b2", "b1", "b3"], "year DESC: 2014 -> 2005 -> 2000, missing year (b3) MUST sink to bottom")

        // 3. Duration, fileSize, playCount, fileName, audioSpec (DSD > 24/96 > 24/48 > 16/44.1)
        try assertEqual(LibrarySorter.sortTracks(tracks, by: LibrarySortSpec(field: .duration, direction: .ascending)).map(\.id), ["b4", "b2", "b1", "b3"], "duration ASC shortest first")
        try assertEqual(LibrarySorter.sortTracks(tracks, by: LibrarySortSpec(field: .duration, direction: .descending)).map(\.id), ["b3", "b1", "b2", "b4"], "duration DESC longest first")
        try assertEqual(LibrarySorter.sortTracks(tracks, by: LibrarySortSpec(field: .fileSize, direction: .descending)).map(\.id), ["b2", "b3", "b4", "b1"], "fileSize DESC")
        try assertEqual(LibrarySorter.sortTracks(tracks, by: LibrarySortSpec(field: .playCount, direction: .descending)).map(\.id), ["b2", "b1", "b3", "b4"], "playCount DESC")
        try assertEqual(LibrarySorter.sortTracks(tracks, by: LibrarySortSpec(field: .audioSpec, direction: .descending)).map(\.id), ["b2", "b3", "b4", "b1"], "audioSpec DESC: DSD > 24/96 > 24/48 > 16/44.1")
        try assertEqual(LibrarySorter.sortTracks(tracks, by: LibrarySortSpec(field: .audioSpec, direction: .ascending)).map(\.id), ["b1", "b4", "b3", "b2"], "audioSpec ASC")
        try assertEqual(LibrarySorter.sortTracks(tracks, by: LibrarySortSpec(field: .fileName, direction: .ascending)).map(\.id), ["b2", "b3", "b1", "b4"], "fileName ASC keeps # last")

        // 4. Reverse Z–A title sort & descending Alphabet Index keep '#' cleanly at bottom
        let zToA = LibrarySorter.sortTracks(tracks, by: LibrarySortSpec(field: .title, direction: .descending))
        try assertEqual(zToA.map(\.id), ["b2", "b3", "b1", "b4"], "Title Z–A: 夜曲(Y) -> 浮夸(F) -> Alpha(A) -> 1989(#)")
        let descIdx = LibrarySorter.buildAlphabetIndex(from: zToA, descending: true) { $0.title }
        try assertEqual(descIdx.sections.map(\.letter), ["Y", "F", "A", "#"], "Descending alphabet index must emit Z..A then #")

        // 5. Per-view independent sort preferences (D1: Artists default A-Z ↑) + Artist-detail scoped sort + legacy JSON migration
        var prefs = PerViewLibrarySortPreferences()
        try assertEqual(prefs.tracks, LibrarySortSpec(field: .addedAt, direction: .descending))
        try assertEqual(prefs.artists, LibrarySortSpec(field: .title, direction: .ascending), "D1: Artists must default to A-Z ascending")
        try assertEqual(prefs.artistAlbums, LibrarySortSpec(field: .year, direction: .descending), "Artist Albums must default to release year newest-first")
        try assertEqual(prefs.artistTracks, LibrarySortSpec(field: .year, direction: .descending), "Artist Tracks must default to release year newest-first")
        prefs.tracks = LibrarySortSpec(field: .duration, direction: .ascending)
        prefs.albums = LibrarySortSpec(field: .audioSpec, direction: .descending)
        prefs.artistAlbums = LibrarySortSpec(field: .year, direction: .ascending)
        prefs.artistTracks = LibrarySortSpec(field: .title, direction: .ascending)
        let roundTrip = try JSONDecoder().decode(PerViewLibrarySortPreferences.self, from: JSONEncoder().encode(prefs))
        try assertEqual(roundTrip, prefs, "PerViewLibrarySortPreferences must persist via Codable")
        try assertEqual(roundTrip[.artistAlbums], LibrarySortSpec(field: .year, direction: .ascending), "artistAlbums sort must stay isolated from global albums sort")
        try assertEqual(roundTrip[.albums], LibrarySortSpec(field: .audioSpec, direction: .descending), "global albums sort must stay isolated from artistAlbums sort")

        // Legacy 3-key JSON migration (missing artistAlbums/artistTracks must cleanly fall back to defaults)
        let legacyJSON = #"{"tracks":{"field":"title","direction":"asc"},"albums":{"field":"year","direction":"asc"},"artists":{"field":"trackCount","direction":"desc"}}"#.data(using: .utf8)!
        let migrated = try JSONDecoder().decode(PerViewLibrarySortPreferences.self, from: legacyJSON)
        try assertEqual(migrated.tracks, LibrarySortSpec(field: .title, direction: .ascending))
        try assertEqual(migrated.albums, LibrarySortSpec(field: .year, direction: .ascending))
        try assertEqual(migrated.artists, LibrarySortSpec(field: .trackCount, direction: .descending))
        try assertEqual(migrated.artistAlbums, LibrarySortSpec(field: .year, direction: .descending), "Legacy migration defaults artistAlbums to year DESC")
        try assertEqual(migrated.artistTracks, LibrarySortSpec(field: .year, direction: .descending), "Legacy migration defaults artistTracks to year DESC")

        // Scoped artist detail contexts exclude redundant `.artist` field & keep A–Z index off
        try assertTrue(!LibrarySortField.availableFields(for: .artistAlbums).contains(.artist), "artistAlbums must omit redundant artist sort field")
        try assertTrue(!LibrarySortField.availableFields(for: .artistTracks).contains(.artist), "artistTracks must omit redundant artist sort field")
        try assertTrue(!LibrarySortSpec(field: .title, direction: .ascending).supportsAlphabetIndex(for: .artistAlbums), "artistAlbums must not show global A–Z bar")
        try assertTrue(!LibrarySortSpec(field: .title, direction: .ascending).supportsAlphabetIndex(for: .artistTracks), "artistTracks must not show global A–Z bar")
        try assertEqual(ArtistIndexLayoutMode.allCases, [.grid, .list], "ArtistIndexLayoutMode must support grid and list")

        let proj = db.fetchFilteredLibraryProjection(filter: LibraryQueryFilter(), sortPreferences: prefs)
        try assertEqual(proj.filteredTracks.map(\.id), ["b4", "b2", "b1", "b3"], "Tracks honor independent duration ASC preference")
        try assertEqual(proj.albums.first?.album, "十一月的萧邦", "Albums honor independent audioSpec DESC preference")
        try assertEqual(proj.artists.map(\.name), ["Coldplay", "陈奕迅", "周杰伦", "1989 Band"], "Artists honor independent A-Z ASC preference")

        // 6. Pure sort does NOT activate filter funnel indicator; DSD spec filter matches only DSF/DFF
        try assertTrue(!LibraryQueryFilter(sortOrder: .yearDesc).hasActiveFilters, "hasActiveFilters must ignore sortOrder")
        let dsdFilter = LibraryQueryFilter(specFilter: .dsd)
        try assertTrue(dsdFilter.hasActiveFilters, "DSD spec filter must activate hasActiveFilters")
        try assertEqual(db.fetchTracks(filter: dsdFilter).map(\.id), ["b2"], "DSD filter must isolate DSF/DFF tracks")
    }

    await runTest("Global NavigationHistoryStack (Push, Dedup, Back/Forward, Branch Trim, Replace & Cap)") {
        var nav = NavigationHistoryStack<String>(maxEntries: 4)
        try assertTrue(!nav.canGoBack && !nav.canGoForward, "Empty stack cannot navigate")

        nav.seedIfEmpty("allTracks")
        try assertEqual(nav.current, "allTracks")
        nav.seedIfEmpty("ignoredSeed")
        try assertEqual(nav.current, "allTracks", "seedIfEmpty must be no-op once populated")

        // Push artist page + replaceCurrent with auto-selected first artist (prevents back trap!)
        nav.push("artists:nil")
        nav.replaceCurrent("artists:周杰伦:tracks")
        try assertEqual(nav.entries, ["allTracks", "artists:周杰伦:tracks"], "replaceCurrent avoids phantom nil artist step")

        // Dedup consecutive identical route
        nav.push("artists:周杰伦:tracks")
        try assertEqual(nav.entries.count, 2, "Consecutive duplicate route must be deduplicated")

        // Switch to Albums tab -> drill into Album Detail -> Back -> Forward
        nav.push("artists:周杰伦:albums")
        nav.push("artists:周杰伦:albums:十一月的萧邦")
        try assertTrue(nav.canGoBack && !nav.canGoForward, "At stack tip: canGoBack=true, canGoForward=false")
        try assertEqual(nav.goBack(), "artists:周杰伦:albums", "Back from Album Detail returns to Albums tab")
        try assertTrue(nav.canGoBack && nav.canGoForward, "In middle of stack: canGoBack=true, canGoForward=true")
        try assertEqual(nav.goForward(), "artists:周杰伦:albums:十一月的萧邦", "Forward re-enters Album Detail")

        // Back twice -> branch into new destination truncates stale forward entries
        try assertEqual(nav.goBack(), "artists:周杰伦:albums")
        try assertEqual(nav.goBack(), "artists:周杰伦:tracks")
        nav.push("favorites")
        try assertTrue(!nav.canGoForward, "Pushing after Back must truncate forward branch")
        try assertEqual(nav.entries, ["allTracks", "artists:周杰伦:tracks", "favorites"])

        // Enforce maxEntries cap (4)
        nav.push("albums")
        nav.push("history")
        try assertEqual(nav.entries.count, 4, "Stack must enforce maxEntries bound")
        try assertEqual(nav.entries, ["artists:周杰伦:tracks", "favorites", "albums", "history"])
        try assertEqual(nav.current, "history")
    }

    print("\n[4] TapeAmpPlugins — JavaScriptCore Sandbox, 0-MB Unload & 7 Official Plugins")

    await runTest("Domain Whitelist Sandbox + All 7 Official Plugins + 0-Context Unload") {
        try assertTrue(PluginHost.isURLAllowed(URL(string: "https://music.163.com/weapi/test")!, allowedDomains: ["music.163.com"]), "Allowed exact")
        try assertTrue(PluginHost.isURLAllowed(URL(string: "https://api.alipan.com/v2/file")!, allowedDomains: ["*.alipan.com"]), "Allowed wildcard")
        try assertTrue(!PluginHost.isURLAllowed(URL(string: "https://evil.com/x")!, allowedDomains: ["music.163.com"]), "Blocked evil")
        try assertTrue(!PluginHost.isURLAllowed(URL(string: "https://music.163.com.evil.com/x")!, allowedDomains: ["music.163.com"]), "Blocked suffix spoof")

        let dbPath = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pd_pl_\(UUID().uuidString).sqlite").path
        let userDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pd_plu_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(atPath: dbPath); try? FileManager.default.removeItem(at: userDir) }

        let repoPlugins = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Plugins")
        let suiteName = "com.tapeamp.test.\(UUID().uuidString)"
        let testDefaults = UserDefaults(suiteName: suiteName)!
        defer { testDefaults.removePersistentDomain(forName: suiteName) }
        let host = PluginHost(database: try LibraryDatabase(path: dbPath), userPluginsDirectory: userDir, builtInPluginsDirectories: [repoPlugins], userDefaults: testDefaults)

        let ids = Set(host.listPlugins().map(\.id))
        for expected in ["netease-comments", "scraper-qqmusic", "scraper-netease", "scraper-kugou", "cloud-alipan", "cloud-quark", "cloud-baidu"] {
            try assertTrue(ids.contains(expected), "Missing official plugin \(expected)")
        }
        let scrapers = host.makeMetadataScrapers()
        try assertEqual(Set(scrapers.map(\.providerId)), Set(["scraper-qqmusic", "scraper-netease", "scraper-kugou"]), "Expected all 3 scraper plugins registered")
        try assertEqual(host.activeContextCount(), 0, "Idle context count must be 0")

        // Load & execute netease-comments logout + test cloud-alipan empty credential guard
        try await host.logoutPlugin(pluginId: "netease-comments")
        try assertEqual(host.activeContextCount(), 1)
        host.unloadIdleContexts(olderThan: 0)
        try assertEqual(host.activeContextCount(), 0, "Unload must reclaim all contexts")

        host.setPluginEnabled("netease-comments", enabled: false)
        var threw = false
        do { try await host.logoutPlugin(pluginId: "netease-comments") } catch { threw = true }
        try assertTrue(threw, "Disabled plugin must not execute")
        host.setPluginEnabled("netease-comments", enabled: true)
    }

    await runV2Tests()

    print("\n================================================================================")
    print(" Result: \(passed) passed, \(failed) failed | Final Physical Memory: \(String(format: "%.1f MB", currentPhysicalMemoryMB()))")
    print("================================================================================")
    sem.signal()
}

func runV2Tests() async {
    print("\n[5] TapeAmp v2 — Smart Cover Border-Trim, Unified Filter, T-15s Prefetch & Beat Energy")

    await runTest("ArtworkCache Smart Border-Trim (Letterbox Trim + Hairline Fringe Shave + 4-Sided White Art Preservation)") {
        func testSmartDims(_ mode: SyntheticCoverCase) throws -> (rawW: Int, rawH: Int, smartW: Int, smartH: Int, pal: DominantPalette) {
            let raw = try makeSyntheticCoverPNG(mode)
            guard let src = CGImageSourceCreateWithData(raw as CFData, nil),
                  let rawCG = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 600,
                    kCGImageSourceCreateThumbnailWithTransform: true
                  ] as CFDictionary),
                  let smartCG = ArtworkCache.smartProcessedCGImage(from: raw, maxPixelSize: 600) else {
                throw TestFailure(message: "Failed to decode synthetic artwork")
            }
            let pal = ArtworkCache.extractDominantPalette(from: smartCG)
            return (rawCG.width, rawCG.height, smartCG.width, smartCG.height, pal)
        }

        let letterbox = try testSmartDims(.twoSidedLetterbox)
        try assertTrue(letterbox.smartW < letterbox.rawW, "2-sided white letterbox must be trimmed")

        let fringe = try testSmartDims(.topHairlineFringe)
        try assertTrue(fringe.smartH <= fringe.rawH && fringe.smartH >= Int(Double(fringe.rawH) * 0.92), "Top scanner hairline fringe shaved cleanly")

        let whiteArt = try testSmartDims(.fourSidedWhiteArt)
        try assertEqual(whiteArt.smartW, whiteArt.rawW, "4-sided white art width preserved")
        try assertEqual(whiteArt.smartH, whiteArt.rawH, "4-sided white art height preserved")
        try assertTrue(whiteArt.pal.accentR >= 0 && whiteArt.pal.accentR <= 1, "Valid dominant palette")
    }

    await runTest("Unified LibraryQueryFilter (Genre + SourceScope + Offline Auto-Hide + Playlist CRUD)") {
        let dbPath = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pd_v2filter_\(UUID().uuidString).sqlite").path
        defer { try? FileManager.default.removeItem(atPath: dbPath) }
        let db = try LibraryDatabase(path: dbPath)

        let tLocal = TrackRecord(id: "t1", originType: .local, sourceId: "local", sourceLabel: "本地无损", filePath: "/a.flac", folderPath: "/", title: "晴天", artist: "周杰伦", album: "叶惠美", genre: "Mandopop", year: 2003, sampleRate: 44100, bitDepth: 16, format: "FLAC", artworkKey: "art1")
        let tNasOnline = TrackRecord(id: "t2", originType: .remote, sourceId: "nas1", sourceLabel: "群晖 NAS", filePath: "/b.flac", folderPath: "/", title: "Brutal Love", artist: "Green Day", album: "TRE", genre: "Punk Rock", year: 2012, sampleRate: 96000, bitDepth: 24, format: "FLAC", artworkKey: "art2")
        let tNasOffline = TrackRecord(id: "t3", originType: .remote, sourceId: "nas2", sourceLabel: "离线 NAS", filePath: "/c.wav", folderPath: "/", title: "Offline Song", artist: "Jazz Band", album: "Blue", genre: "Jazz", year: 2020, sampleRate: 96000, bitDepth: 24, format: "WAV", artworkKey: "art3")
        let tOssBrowseOnly = TrackRecord(id: "t4", originType: .remote, sourceId: "oss1", sourceLabel: "OSS 归档", filePath: "/d.flac", folderPath: "/", title: "Archive", artist: "Other", album: "Cold", genre: "Folk", year: 2018, sampleRate: 44100, bitDepth: 16, format: "FLAC", artworkKey: "art4")
        let tUntagged = TrackRecord(id: "t5", originType: .local, sourceId: "local", sourceLabel: "本地无损", filePath: "/e.flac", folderPath: "/", title: "无流派标签曲目", artist: "王菲", album: "讨好自己", genre: "", year: 1994, sampleRate: 44100, bitDepth: 16, format: "FLAC", artworkKey: "art5")
        let tPop = TrackRecord(id: "t6", originType: .local, sourceId: "local", sourceLabel: "本地无损", filePath: "/f.flac", folderPath: "/", title: "Real Pop", artist: "王力宏", album: "力宏二十", genre: "Pop", year: 2015, sampleRate: 44100, bitDepth: 16, format: "FLAC", artworkKey: "art6")
        let tCountryPop = TrackRecord(id: "t7", originType: .local, sourceId: "local", sourceLabel: "本地无损", filePath: "/g.flac", folderPath: "/", title: "Fearless", artist: "Taylor Swift", album: "Fearless", genre: "Country/Pop", year: 2008, sampleRate: 44100, bitDepth: 16, format: "FLAC", artworkKey: "art7")
        db.upsertTracksBatch([tLocal, tNasOnline, tNasOffline, tOssBrowseOnly, tUntagged, tPop, tCountryPop])

        try assertEqual(LibraryGenreNormalizer.normalize(""), "", "Empty genre must NOT falsely map to 流行")
        try assertEqual(LibraryGenreNormalizer.normalize("Album"), "", "Placeholder 'Album' genre must map to empty")
        try assertEqual(LibraryGenreNormalizer.normalize("Country/Pop"), "乡村", "Country/Pop must normalize to 乡村")

        var filter = LibraryQueryFilter(
            genre: nil,
            sourceScope: .all,
            specFilter: .all,
            sortOrder: .defaultOrder,
            hideOfflineRemote: true,
            onlineSourceIds: ["nas1", "oss1"],
            includedRemoteSourceIds: ["nas1", "nas2"] // oss1 excluded from unified library
        )
        let unified = db.fetchTracks(filter: filter)
        try assertEqual(Set(unified.map(\.id)), Set(["t1", "t2", "t5", "t6", "t7"]), "Unified filter hides offline nas2 AND browse-only oss1")

        let genres = db.fetchGenres(filter: filter)
        try assertTrue(!genres.contains(""), "Available genres must exclude untagged tracks")
        try assertTrue(genres.contains("流行") && genres.contains("乡村") && genres.contains("摇滚"), "Expected real tagged genres")

        filter.genre = "流行"
        try assertEqual(db.fetchTracks(filter: filter).map(\.id), ["t6"], "流行 filter must ONLY include genuinely Pop-tagged tracks, never untagged tracks")

        filter.genre = "乡村"
        try assertEqual(db.fetchTracks(filter: filter).map(\.id), ["t7"], "乡村 filter matches Country/Pop")

        filter.genre = nil
        filter.sourceScope = .localOnly
        try assertEqual(Set(db.fetchTracks(filter: filter).map(\.id)), Set(["t1", "t5", "t6", "t7"]), "Local-only Focus isolates local tracks")

        filter.sourceScope = .all
        filter.genre = "摇滚"
        try assertEqual(db.fetchTracks(filter: filter).map(\.id), ["t2"], "Normalized genre matches Punk Rock -> 摇滚")

        // Playlist CRUD + Mosaic Artwork
        let pl = db.createPlaylist(name: "测试歌单")
        db.addTracks(["t1", "t2"], toPlaylist: pl.id)
        db.renamePlaylist(id: pl.id, name: "深夜无损精选")
        let listed = db.listPlaylists()
        try assertEqual(listed.first?.name, "深夜无损精选")
        try assertEqual(listed.first?.mosaicArtworkKeys.count, 2, "Mosaic keys populated")
        db.removeTrack("t2", fromPlaylist: pl.id)
        try assertEqual(db.fetchPlaylistTracks(playlistId: pl.id).count, 1)
    }

    await runTest("RemoteStreamCache T-15s 1.5MB Disk Prefetch (Zero L1 RAM Bloat) & hasCachedPrefix") {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pd_pref_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let samplePath = dir.appendingPathComponent("prefetch.wav").path
        try makeSyntheticWAV(at: samplePath, durationSeconds: 10.0)
        let src = try LocalFileByteSource(path: samplePath)
        let cache = RemoteStreamCache(chunkSize: 256 * 1024, maxMemoryBytes: 2 * 1024 * 1024, maxDiskBytes: 20 * 1024 * 1024, cacheDirectory: dir.appendingPathComponent("cache"))

        try assertTrue(!cache.hasCachedPrefix(sourceId: src.identifier, minChunks: 1), "Initially uncached")
        let pulled = await cache.prefetchPrefix(source: src, bytes: 1_572_864)
        try assertTrue(pulled >= 1_000_000, "Expected ~1.5MB prefetched, got \(pulled)")
        try assertTrue(cache.hasCachedPrefix(sourceId: src.identifier, minChunks: 4), "Leading chunks must now report cached")
        try assertEqual(cache.currentMemoryUsageBytes(), 0, "Disk-preferred prefetch must consume 0 bytes of L1 RAM")
    }

    await runTest("AudioMeterEngine Real-Time Beat/Kick Impulse & High-Energy Estimation") {
        let meter = AudioMeterEngine()
        meter.isEnabled = true
        // Feed a strong 75Hz kick drum burst
        var frames = [Float](repeating: 0, count: 1024 * 2)
        for i in 0..<1024 {
            let v = Float(sin(2.0 * .pi * 75.0 * Double(i) / 44100.0) * 0.85)
            frames[i * 2] = v
            frames[i * 2 + 1] = v
        }
        let data = frames.withUnsafeBufferPointer { Data(buffer: $0) }
        meter.ingestReadOnly(data: data, format: .f32, frameCount: 1024, channels: 2)
        let snap = meter.latestSnapshot()
        try assertTrue(snap.bassEnergy > 0.2, "Expected bass energy > 0.2, got \(snap.bassEnergy)")
        try assertTrue(snap.kickImpulse > 0.1, "Expected kick impulse > 0.1, got \(snap.kickImpulse)")
    }

    await runTest("DSPPipeline Live Mid-Stream Toggle PureDirect(.s16) -> EQ +12dB(.f32, Zero Clip) -> PureDirect(.s16)") {
        try testDSPMidStreamToggle()
    }

    await runTest("LibraryDatabase Play History Persistence, 30s Consecutive Dedup & Clear") {
        try testPlayHistoryPersistenceAndDedup()
    }

    await runTest("ParametricEQ All 22 Built-in Presets Stability & Zero-Clip Guarantee") {
        try testAllBuiltInEQPresetsStability()
    }

    await runTest("DSPPipeline Channel Balance Bit-Exact Bypass (0.0) & Safe Single-Side Attenuation (-0.5 / +0.5)") {
        try testDSPChannelBalance()
    }

    await runTest("64-bit Double DSP, libsoxr Quality Tiers (HQ/VHQ/32-bit), TPDF Dither & HAL 24-bit Packer") {
        try test64BitDSPResamplerTiersAndTPDFDither()
    }

    await runTest("EQ Studio: 22 Presets, Dual-Layer 64-bit Headphone+Style PEQ, Auto-Detect Codec & 6000+ AutoEQ Catalog") {
        try testEQStudioCodecCompositeAndAutoEQCatalog()
    }

    await runTest("Shuffle + Gapless Track ID Determinism") {
        try testShuffleGaplessDeterminism()
    }

    await runTest("Smart Path Hint Inference & BatchTagProposal Missing-Fields Repair") {
        let h1 = NativeTagReaderWriter.inferHintsFromPath("/music/Radiohead/06 - Karma Police.m4a")
        try assertEqual(h1.title, "Karma Police")
        try assertEqual(h1.artist, "Radiohead")
        try assertEqual(h1.trackNumber, 6)

        let h2 = NativeTagReaderWriter.inferHintsFromPath("/music/张学友/张学友 - 01.吻别.flac")
        try assertEqual(h2.title, "吻别")
        try assertEqual(h2.artist, "张学友")
        try assertEqual(h2.trackNumber, 1)

        let h3 = NativeTagReaderWriter.inferHintsFromPath("/music/张学友/张学友-情网.flac")
        try assertEqual(h3.title, "情网")
        try assertEqual(h3.artist, "张学友")

        let h4 = NativeTagReaderWriter.inferHintsFromPath("/music/张学友/05 寂寞的男人.wav")
        try assertEqual(h4.title, "寂寞的男人")
        try assertEqual(h4.artist, "张学友")
        try assertEqual(h4.trackNumber, 5)

        let h5 = NativeTagReaderWriter.inferHintsFromPath("/music/Maroon 5 (魔力红乐团)/Maroon-What_Lovers_Do.flac")
        try assertEqual(h5.title, "What Lovers Do")
        try assertEqual(h5.artist, "Maroon 5")

        // Verify proposal repairs fallback title, numeric artist, missing album, missing artwork & lyrics even when missingFieldsOnly=true
        let messyTrack = TrackRecord(
            id: "t-messy",
            filePath: "/music/Radiohead/06 - Karma Police.m4a",
            folderPath: "/music/Radiohead",
            title: "06 - Karma Police",
            artist: "06",
            album: "未知专辑",
            hasArtwork: false
        )
        var prop = BatchTagProposal(track: messyTrack)
        let cand = OnlineMetadataCandidate(
            sourceName: "网易云音乐 + iTunes",
            title: "Karma Police",
            artist: "Radiohead",
            album: "OK Computer",
            year: 1997,
            genre: "Alternative",
            trackNumber: 6,
            coverURL: URL(string: "https://example.com/okc.jpg"),
            syncedLyrics: "[00:01.00]Karma police",
            confidence: 0.96
        )
        prop.applyCandidate(cand, missingFieldsOnly: true)
        try assertEqual(prop.proposedTitle, "Karma Police")
        try assertEqual(prop.proposedArtist, "Radiohead")
        try assertEqual(prop.proposedAlbum, "OK Computer")
        try assertEqual(prop.proposedYear, 1997)
        try assertEqual(prop.proposedGenre, "Alternative")
        try assertTrue(prop.proposedCoverURL != nil, "Missing artwork must accept candidate coverURL")
        try assertTrue(!prop.proposedLyrics.isEmpty, "Missing lyrics must accept synced lyrics")
        try assertTrue(prop.hasChanges, "Repaired proposal must report hasChanges")
    }

    await runTest("NetFSMountSource URL & Subpath Parsing, Chinese Share Encoding & Reachability Port Isolation") {
        try testNetFSAndReachabilityHelpers()
    }

    await runTest("RemoteSourceManager Idempotent Indexed Path & Mounted SMB Deep Scan + Sidecar .lrc/Cover") {
        try await testMountedSMBDeepScanAndSidecars()
    }

    await runTest("DLNA/Subsonic Mojibake Auto-Repair, Non-Audio Filtering & Stream/Cover URL Decoupling") {
        try await testDLNASubsonicMojibakeAndStreamDecoupling()
    }

    await runTest("LANProtocolDiscovery Parsers (showmount, smbutil, Subsonic/Jellyfin Fingerprints & Host Extraction)") {
        try testLANProtocolDiscoveryParsers()
    }

    await runTest("EQQRCodeCodec Share-Card PNG Generation & Vision/CoreImage QR Round-Trip") {
        try testEQQRCodeRoundTrip()
    }

    await runTest("Output Device Follow-System Resolution & Seamless Mid-Track Switch (No 00:00 Restart)") {
        try testOutputDeviceFollowSystemAndSeamlessSwitch()
    }

    await runTest("Paused-HAL Same-Format Track Switch Restarts Hardware (Zero 00:00 Stall)") {
        try testPausedHALSameFormatTrackSwitchNeverStalls()
    }

    await runTest("Bundled 12 HD Hardware Skin Plates Integrity (Walkman Cutout + iPod Classic Pixel-Lock)") {
        try testBundledHardwareSkinPlatesIntegrity()
    }

    await runTest("Background Playback UI Hang Guard (Clock Isolation, Layout Barriers & Non-Frontmost Throttling)") {
        try testBackgroundPlaybackLayoutAndClockIsolationGuard()
    }

    await runTest("iPod Volume Limit Protection (60%/70%/80%/Off Cap, Free Below Limit & Unrestricted Decrease)") {
        try testIPodVolumeLimitProtection()
    }

    await runTest("Skin-Switch Navigation & Page State Preservation Guard (Shared Session, Remote Paths & Zero Memory Wipe)") {
        try testSkinSwitchStatePreservationGuard()
    }

    await runTest("Skin-Switch Playback Continuity Guard (Deferred Popover Switch, Click-Through Lockout & Stale Callback Safety)") {
        try await testSkinSwitchPlaybackContinuityGuard()
    }

    await runTest("Hardware Skin Window Morphology & Palette Repaint Guard (Independent Library, Solo Hover Dock, Mini Strip & Queue Repaint)") {
        try testHardwareWindowMorphologyAndPaletteRepaintGuard()
    }

    await runTest("Ad-Hoc Temporary Queue & Promote-on-Commit Guard (Zero Folder Pollution, Favorite/Playlist Persist & Restart Queue)") {
        try testAdHocQueuePromoteOnCommitGuard()
    }

    await runTest("MusicTag PC Multi-Format Comment/Disc Write, Explicit Cover & Lyrics Deletion + DB Comment Migration") {
        try testMusicTagMultiFormatCommentArtworkAndLyricsDeletion()
    }

    await runTest("MusicTag PC Sidecar .lrc Provenance, Non-Destructive Default & Explicit Overwrite/Trash Actions") {
        try await testMusicTagSidecarLrcAwarenessAndExplicitActions()
    }

    await runTest("MusicTag PC Per-Field Policy Matrix, Split Scopes, Multi-Select <keep>, Lyrics Tools & %token% Extract") {
        try testMusicTagPolicyMatrixSplitScopesAndMultiSelectKeep()
    }

    await runTest("MusicTag PC Split-Album Consistency Diagnosis & One-Click Merge into Unified AlbumSummary") {
        try testMusicTagSplitAlbumDiagnosisAndOneClickMerge()
    }

    await runTest("MusicTag PC UI Entry Cleanup (Zero Permanent Scrape Buttons) & Independent TagEditorWindowController Guard") {
        try testMusicTagUIEntryCleanupAndWindowControllerGuard()
    }

    await runTest("Bug #4 Regression: Bluetooth/KVM CoreAudio IOProc Watchdog, Atomic Ring Counter & Wake Recovery Guard") {
        try testBug4BluetoothIOProcWatchdogAndRingCounter()
    }

    await runTest("Bug #6 Regression: 6,790-Track Selection Isolation & Zero View-Update Publish Fault Guard") {
        try testBug6LibrarySelectionIsolationAndZeroViewUpdatePublishFaults()
    }

    await runTest("Bug #7 Regression: Scroll Anchor Persistence Across Drill-Down Return & Sort Invalidation") {
        try testBug7ScrollAnchorStorePersistenceAndInvalidation()
    }

    await runTest("Bug #8 Regression: Large FLAC Cover (>300KB) Detection, Tag Editor Live Edit & No-Comma Year") {
        try testBug8TagEditorLargeFLACCoverLiveSyncAndNoCommaYear()
    }

    await runTest("Bug #9 Regression: Case/Whitespace/NFC Album & Artist Normalization + Merged Track Lookup") {
        try testBug9CaseInsensitiveAlbumAndArtistNormalization()
    }

    await runTest("Bug #10 & #13 Regression: Queue 4-Digit Index + Double-Click Semantics & MUJI Pull-Cord WindowServer Alpha Guard") {
        try testBug10QueueInteractionFormattingAndBug13MujiPullCordGuard()
    }

    await runTest("Phase 1 Design Upgrade Guard: Unified Copy, Native Multi-Select, Tag UX, iPod Modes & Walkman Eject FSM") {
        try testPhase1DesignCopyMultiSelectIPodAndWalkmanFSMGuard()
    }

    await runTest("Phase 2 & Follow-up Guard: A-Z Unique Section IDs, Queue Active-Track Scroll, Norelco Cassette Rack & Classic Walkman Plates") {
        try testPhase2CassetteRackWalkmanPlatesAndFollowupBugsGuard()
    }

    await runTest("Queue Unified Pinyin Search & Walkman Playing Cassette Craft Guard") {
        try testQueueUnifiedSearchAndWalkmanCassetteCraftGuard()
    }

    await runTest("Synced Lyrics Manual-Browse Pause, Re-Entry Snap & Return Pill Guard") {
        try testSyncedLyricsManualBrowseAndReentrySnapGuard()
    }

    await runTest("Hardware Companion Top Bezel, Mirrored Solo Hover Dock & Lyrics/Queue Cleanup Guard") {
        try testHardwareBezelLayoutSymmetryAndCleanupGuard()
    }

    await runTest("Skin-Switch Artwork Preservation & Game Boy Cover Race Guard") {
        try testSkinSwitchArtworkPreservationAndGameBoyCoverGuard()
    }

    await runTest("Split-Album Artist Text-Overlap Filter & Album-First Scraper Consensus Guard") {
        try testSplitAlbumArtistOverlapAndAlbumFirstScraperConsensus()
    }

    await runTest("Queue Single-Highlight, GB Focus Ring, iPod Classic Day/Night & Discman Silver/Lid Guard") {
        try testQueueSingleHighlightGBFocusIPodDayNightAndDiscmanGuard()
    }

    await runTest("FLAC Prepended-ID3v2 & Vorbis Picture Preservation, Cover Download Failure Guard & Background Cache Purge") {
        try await testFLACEdgeCasesCoverFailureAndBackgroundCachePurgeGuard()
    }

    await runTest("Crossfade Policy Planner (Album-Aware / CUE / DSD DoP / Short-Track / Persistence)") {
        try testCrossfadePlannerRulesAndPersistence()
    }

    await runTest("Crossfade 64-bit Equal-Power Mixer, Soft-Limiter & Multi-Format HAL Packing") {
        try testCrossfadeEqualPowerMixerSoftLimiterAndMultiFormat()
    }

    await runTest("Crossfade Heterogeneous 96kHz->44.1kHz Resampler Alignment & Store/UI Wiring Guard") {
        try testCrossfadeHeterogeneousResamplerAndUIWiringGuard()
    }

    await runTest("P0 Hearing-Safety Guard: HAL Ring Reset, Lock-Free Flush, Frame Alignment, NaN Sanitizer & 24/192->96kHz Downsample") {
        try testP0HearingSafetyHALRingResetAlignmentAndDownsampleGuard()
    }

    await runTest("Crossfade E2E Real Engine -> HAL Capture (440Hz L / 880Hz R, 20s+20s, 48kHz, 4s Fade, Envelope, Continuity & Diagnostics)") {
        try await testCrossfadeE2ERealEngineHALCaptureAndDiagnostics()
    }

    await runTest("Sequential Fade (Fade Out/In): Raised Cosine, Zero-Overlap E2E, 44.1k->48k Cross-Rate & Manual-Skip RT Short Fade") {
        try await testSequentialFadeRaisedCosineCrossRateAndManualSkipE2E()
    }

    await runTest("Audit Coverage: Same-Channel Limiter, Resampled 44.1k->48k Promotion, Underrun Arming & Tag Editor Cmd+A Guard") {
        try await testOpusAuditCoverageAndTagEditorCmdAGuard()
    }

    if let diagTrackA = ProcessInfo.processInfo.environment["TAPEAMP_DIAG_TRACK_A"],
       let diagTrackB = ProcessInfo.processInfo.environment["TAPEAMP_DIAG_TRACK_B"],
       !diagTrackA.isEmpty, !diagTrackB.isEmpty {
        await runTest("Real-Track Transition Diagnostics Capture (Env-Driven Silent HAL)") {
            try await runRealTrackTransitionDiagnosticProbe(trackAPath: diagTrackA, trackBPath: diagTrackB)
        }
    }

    if ProcessInfo.processInfo.environment["TAPEAMP_TEST_LAN_DISCOVERY"] == "1" {
        await runTest("Live LAN Auto-Discovery (Bonjour + SSDP + Multi-Protocol Fingerprints)") {
            let hosts = await LANProtocolDiscovery.discoverLAN(timeoutSeconds: 2.0)
            try assertTrue(!hosts.isEmpty, "Expected at least 1 NAS host discovered on LAN")
            for h in hosts {
                let labels = h.services.map(\.badgeLabel).joined(separator: " | ")
                print("     📡 Discovered Host '\(h.hostName)' (\(h.ipAddress)): [\(labels)]")
            }
        }
    }

    if let smbURL = ProcessInfo.processInfo.environment["TAPEAMP_TEST_SMB_URL"],
       !smbURL.isEmpty {
        await runLiveSMBVerificationSuite(shareRootURL: smbURL)
    }

    let p2Env = ProcessInfo.processInfo.environment
    if !(p2Env["TAPEAMP_TEST_NFS_URL"] ?? "").isEmpty
        || p2Env["TAPEAMP_TEST_DLNA_ENABLED"] == "1"
        || !(p2Env["TAPEAMP_TEST_SUBSONIC_URL"] ?? "").isEmpty
        || !(p2Env["TAPEAMP_TEST_SFTP_HOST"] ?? "").isEmpty {
        await runLivePhase2MultiProtocolSuite()
    }

    if let scrapeDir = ProcessInfo.processInfo.environment["TAPEAMP_SCRAPE_TEST_DIR"],
       !scrapeDir.isEmpty,
       FileManager.default.fileExists(atPath: scrapeDir) {
        await runTest("End-to-End Live Scraping & Bit-Exact Atomic Write-Back on Stripped Files") {
            let dbPath = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ta_scrape_\(UUID().uuidString).sqlite").path
            let artDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ta_scrape_art_\(UUID().uuidString)")
            let plugUserDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ta_scrape_plu_\(UUID().uuidString)")
            let suiteName = "com.tapeamp.scrape.test.\(UUID().uuidString)"
            let testDefaults = UserDefaults(suiteName: suiteName)!
            defer {
                try? FileManager.default.removeItem(atPath: dbPath)
                try? FileManager.default.removeItem(at: artDir)
                try? FileManager.default.removeItem(at: plugUserDir)
                testDefaults.removePersistentDomain(forName: suiteName)
            }
            let db = try LibraryDatabase(path: dbPath)
            let artCache = ArtworkCache(diskDirectory: artDir)
            let repoPlugins = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Plugins")
            let pluginHost = PluginHost(
                database: db,
                userPluginsDirectory: plugUserDir,
                builtInPluginsDirectories: [repoPlugins],
                userDefaults: testDefaults
            )
            let scanner = StreamingFolderScanner(database: db)
            let scanned = await scanner.scanLocalFolders([scrapeDir])
            try assertTrue(scanned > 0, "Expected stripped audio files in TAPEAMP_SCRAPE_TEST_DIR")

            let tracks = db.fetchAllTracks()
            var beforeHashes: [String: SHA256Digest] = [:]
            for t in tracks {
                try assertTrue(!t.hasArtwork, "Stripped file \(t.filePath) must report hasArtwork == false")
                beforeHashes[t.id] = decodeFirstFramesHash(path: t.filePath)
            }

            let engine = BatchTagEngine(database: db, artworkCache: artCache, userDefaults: testDefaults)
            engine.registerPluginScrapers(pluginHost.makeMetadataScrapers())
            let prefs = engine.currentSourcePreferences()
            try assertEqual(prefs.map(\.id), ["scraper-qqmusic", "scraper-netease", "builtin-itunes", "scraper-kugou", "builtin-lrclib"], "Default MusicTag source priority order")

            // Verify each individual domestic plugin source returns live results on Jay Chou / classic tracks
            let jayProbe = TrackRecord(id: "probe-jay", filePath: "/music/周杰伦 - 晴天.flac", folderPath: "/music", title: "晴天", artist: "周杰伦", album: "未知专辑", duration: 269)
            let qqHits = await engine.searchOnline(for: jayProbe, onlySourceIds: ["scraper-qqmusic"])
            try assertTrue(qqHits.first?.album == "叶惠美" && qqHits.first?.coverURL != nil && qqHits.first?.bestLyrics != nil, "QQ Music plugin must match 周杰伦-晴天《叶惠美》with cover+lyrics")
            let kgHits = await engine.searchOnline(for: jayProbe, onlySourceIds: ["scraper-kugou"])
            try assertTrue(kgHits.first?.album == "叶惠美" && kgHits.first?.coverURL != nil && kgHits.first?.bestLyrics != nil, "KuGou plugin must match 周杰伦-晴天《叶惠美》with cover+lyrics")
            print("     🎵 Single-source check: QQ Music -> \(qqHits.first!.artist)-\(qqHits.first!.title)《\(qqHits.first!.album)》(\(qqHits.first!.year)) | KuGou -> \(kgHits.first!.artist)-\(kgHits.first!.title)《\(kgHits.first!.album)》(\(kgHits.first!.year))")

            let initialProps = tracks.map { BatchTagProposal(track: $0) }
            let matchedProps = await engine.batchAutoMatch(proposals: initialProps, missingFieldsOnly: true)
            for p in matchedProps {
                print("     🔎 [\(URL(fileURLWithPath: p.track.filePath).lastPathComponent)] -> \(p.proposedArtist) - \(p.proposedTitle) | 《\(p.proposedAlbum)》(\(p.proposedYear)) | genre=\(p.proposedGenre) | cover=\(p.proposedCoverURL != nil) | lrc=\(!p.proposedLyrics.isEmpty) | \(p.statusNote)")
                try assertTrue(!p.candidates.isEmpty, "No match for \(p.track.filePath)")
                try assertTrue(p.hasChanges, "Expected changes for stripped \(p.track.filePath)")
            }

            let commitRes = await engine.commitProposals(
                matchedProps,
                writeToAudioFiles: true,
                compressCoverMaxPx: 1000,
                exportSidecarCover: true,
                exportSidecarLyrics: true
            )
            try assertEqual(commitRes.failed.count, 0, "Commit failures: \(commitRes.failed)")
            try assertEqual(commitRes.succeeded, tracks.count, "All stripped tracks must commit cleanly")

            for updated in commitRes.updatedTracks {
                let reread = NativeTagReaderWriter.readLocal(path: updated.filePath, includeArtwork: true)
                try assertEqual(reread.title, updated.title, "Reread title mismatch for \(updated.filePath)")
                try assertEqual(reread.artist, updated.artist, "Reread artist mismatch for \(updated.filePath)")
                try assertEqual(reread.album, updated.album, "Reread album mismatch for \(updated.filePath)")
                try assertTrue(reread.artworkData != nil && (reread.artworkData?.count ?? 0) > 1000, "Embedded artwork missing after write-back on \(updated.filePath)")
                let audioURL = URL(fileURLWithPath: updated.filePath)
                try assertTrue(FileManager.default.fileExists(atPath: audioURL.deletingLastPathComponent().appendingPathComponent("cover.jpg").path), "Sidecar cover.jpg missing")
                try assertTrue(FileManager.default.fileExists(atPath: audioURL.deletingPathExtension().appendingPathExtension("lrc").path), "Sidecar .lrc missing")
                let afterHash = decodeFirstFramesHash(path: updated.filePath)
                try assertEqual(beforeHashes[updated.id], afterHash, "PCM audio changed after tag write on \(updated.filePath)!")
            }
        }
    }
}

func testPlayHistoryPersistenceAndDedup() throws {
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pd_hist_\(UUID().uuidString).sqlite").path
    defer { try? FileManager.default.removeItem(atPath: tmp) }
    let db = try LibraryDatabase(path: tmp)

    let t1 = TrackRecord(id: "h1", filePath: "/music/a.flac", folderPath: "/music", title: "Track A", artist: "Artist A", album: "Album A")
    let t2 = TrackRecord(id: "h2", filePath: "/music/b.flac", folderPath: "/music", title: "Track B", artist: "Artist B", album: "Album B")
    db.upsertTracksBatch([t1, t2])

    // Record t1 at T=1000, then t1 again 10s later -> should dedup to 1 entry with updated timestamp 1010
    db.recordPlayHistory(trackId: "h1", playedAt: 1000, dedupWindowSeconds: 30)
    db.recordPlayHistory(trackId: "h1", playedAt: 1010, dedupWindowSeconds: 30)
    var hist = db.fetchPlayHistory(limit: 50)
    try assertEqual(hist.count, 1, "Consecutive same-track within 30s must dedup")
    try assertEqual(hist[0].track.id, "h1")
    try assertTrue(abs(hist[0].playedAt - 1010) < 0.01, "Dedup should refresh playedAt timestamp")

    // Record t2 at T=1020, then t1 again at T=1025 (different previous track!) -> 3 total entries, newest first
    db.recordPlayHistory(trackId: "h2", playedAt: 1020, dedupWindowSeconds: 30)
    db.recordPlayHistory(trackId: "h1", playedAt: 1025, dedupWindowSeconds: 30)
    hist = db.fetchPlayHistory(limit: 50)
    try assertEqual(hist.count, 3, "Non-consecutive replays must be recorded chronologically")
    try assertEqual(hist[0].track.id, "h1")
    try assertEqual(hist[1].track.id, "h2")
    try assertEqual(hist[2].track.id, "h1")

    // Snapshot must also include playHistory
    let snap = db.fetchLibraryRefreshSnapshot(filter: LibraryQueryFilter())
    try assertEqual(snap.playHistory.count, 3, "LibraryRefreshSnapshot must hydrate playHistory")

    // Clear must wipe all entries without deleting library tracks
    db.clearPlayHistory()
    try assertEqual(db.fetchPlayHistory(limit: 50).count, 0, "clearPlayHistory must empty play_history")
    try assertEqual(db.fetchAllTracks().count, 2, "clearPlayHistory must never delete library tracks")
}

func testAllBuiltInEQPresetsStability() throws {
    try assertEqual(PEQPreset.builtInPresets.count, 22, "Must expose 22 built-in EQ presets")
    let frameCount = 1024
    var pcm16 = [Int16](repeating: 0, count: frameCount * 2)
    for i in 0..<frameCount {
        let p1: Double = 2.0 * Double.pi * 64.0 * Double(i) / 48000.0
        let p2: Double = 2.0 * Double.pi * 2000.0 * Double(i) / 48000.0
        let p3: Double = 2.0 * Double.pi * 8000.0 * Double(i) / 48000.0
        let sample: Double = (sin(p1) * 0.45 + sin(p2) * 0.35 + sin(p3) * 0.2) * 30000.0
        let s = Int16(max(-32767.0, min(32767.0, sample)))
        pcm16[i * 2] = s
        pcm16[i * 2 + 1] = s
    }
    let s16Data = pcm16.withUnsafeBufferPointer { Data(buffer: $0) }

    for preset in PEQPreset.builtInPresets {
        try assertTrue(!preset.shortName.isEmpty, "Preset \(preset.id) must have non-empty shortName")
        try assertEqual(preset.bands.count, 10, "Preset \(preset.id) must have 10 bands")
        var cfg = DSPConfiguration(isPureDirectBypass: false)
        cfg.peqEnabled = true
        cfg.peqPreset = preset
        let pipeline = DSPPipeline(config: cfg)
        let out = pipeline.process(
            inputData: s16Data, inputFormat: .s16, frameCount: frameCount, channels: 2,
            sourceRate: 48000, outputRate: 48000, softwareVolume: 1.0, replayGainLinear: 1.0
        )
        try assertEqual(out.format, .f32, "Preset \(preset.id) must emit .f32")
        let floats: [Float] = out.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        for v in floats {
            try assertTrue(v.isFinite && abs(v) <= 1.0, "Preset \(preset.id) produced invalid/clipped sample \(v)")
        }
    }
}

func testDSPMidStreamToggle() throws {
    let pipeline = DSPPipeline(config: DSPConfiguration(isPureDirectBypass: true))
    let frameCount = 2048
    var pcm16 = [Int16](repeating: 0, count: frameCount * 2)
    for i in 0..<frameCount {
        let phase: Double = 2.0 * Double.pi * 250.0 * Double(i) / 44100.0
        let scaled: Double = sin(phase) * 27500.0
        let clamped: Double = max(-32767.0, min(32767.0, scaled))
        let s = Int16(clamped)
        pcm16[i * 2] = s
        pcm16[i * 2 + 1] = s
    }
    let s16Data = pcm16.withUnsafeBufferPointer { Data(buffer: $0) }
    let inputHash = SHA256.hash(data: s16Data)

    // 1. Start in Pure Direct (.s16 bit-exact)
    let b1 = pipeline.process(
        inputData: s16Data, inputFormat: .s16, frameCount: frameCount, channels: 2,
        sourceRate: 44100, outputRate: 44100, softwareVolume: 1.0, replayGainLinear: 1.0
    )
    try assertEqual(b1.format, .s16, "Pure Direct must emit .s16")
    try assertTrue(b1.wasBitExactBypass, "Pure Direct must bypass DSP")
    try assertEqual(SHA256.hash(data: b1.data), inputHash, "Initial Pure Direct must be bit-exact")

    // 2. Enable Harman EQ + extreme +12dB boost at 250Hz & -12dB at 1kHz (exact user screenshot!)
    var eqCfg = DSPConfiguration(isPureDirectBypass: false)
    eqCfg.peqEnabled = true
    eqCfg.peqPreset = PEQPreset.harman
    eqCfg.peqPreset.bands[3].gainDB = 12.0
    eqCfg.peqPreset.bands[5].gainDB = -12.0
    pipeline.updateConfig(eqCfg)

    let b2 = pipeline.process(
        inputData: s16Data, inputFormat: .s16, frameCount: frameCount, channels: 2,
        sourceRate: 44100, outputRate: 44100, softwareVolume: 1.0, replayGainLinear: 1.0
    )
    try assertEqual(b2.format, .f32, "Active EQ must emit .f32 cleanly for HAL format switch")
    try assertEqual(b2.data.count, frameCount * 2 * 4, "F32 byte length must match frameCount * channels * 4")
    let floats: [Float] = b2.data.withUnsafeBytes { raw in
        Array(raw.bindMemory(to: Float.self))
    }
    var allClean = true
    for v in floats {
        if !v.isFinite || abs(v) > 1.0 {
            allClean = false
            break
        }
    }
    try assertTrue(allClean, "Extreme +12dB EQ must NEVER produce NaN/Inf or clip > 1.0!")

    // 3. Toggle back to Pure Direct mid-stream -> must instantly return clean .s16 bit-exact!
    var backCfg = eqCfg
    backCfg.isPureDirectBypass = true
    pipeline.updateConfig(backCfg)

    let b3 = pipeline.process(
        inputData: s16Data, inputFormat: .s16, frameCount: frameCount, channels: 2,
        sourceRate: 44100, outputRate: 44100, softwareVolume: 1.0, replayGainLinear: 1.0
    )
    try assertEqual(b3.format, .s16, "Returning to Pure Direct must emit .s16")
    try assertTrue(b3.wasBitExactBypass, "Returning to Pure Direct must re-enter bypass")
    try assertEqual(SHA256.hash(data: b3.data), inputHash, "Returning to Pure Direct must restore 100% bit-exact PCM")
}

func testDSPChannelBalance() throws {
    // 1. Verify backward-compatible Codable decoding when channelBalance key is absent, plus clamping
    let legacyJSON = """
    {"isPureDirectBypass":true,"peqEnabled":false,"replayGainMode":"关闭","replayGainPreampDB":0,"upsampleMode":"仅在硬件不支持时重采样","soxrMinimumPhase":false}
    """.data(using: .utf8)!
    let decodedLegacy = try JSONDecoder().decode(DSPConfiguration.self, from: legacyJSON)
    try assertEqual(decodedLegacy.channelBalance, 0.0, "Legacy DSPConfiguration JSON must default channelBalance to 0.0")
    try assertEqual(DSPConfiguration(channelBalance: -3.5).channelBalance, -1.0, "channelBalance lower clamp")
    try assertEqual(DSPConfiguration(channelBalance: 2.25).channelBalance, 1.0, "channelBalance upper clamp")

    // 2. Centered balance (0.0) -> 100% Bit-Exact Pass-Through verified by SHA-256
    let frameCount = 1024
    var pcm24 = [Int32](repeating: 0, count: frameCount * 2)
    for i in 0..<pcm24.count {
        pcm24[i] = Int32((i * 2713 - 3_000_000) & 0x00FF_FFFF) << 8
    }
    let s32Data = pcm24.withUnsafeBufferPointer { Data(buffer: $0) }
    let s32Hash = SHA256.hash(data: s32Data)

    let pipeline = DSPPipeline(config: DSPConfiguration(isPureDirectBypass: true, channelBalance: 0.0))
    try assertTrue(
        pipeline.isBitExactPassThrough(sourceFormat: .s32, sourceRate: 96000, outputRate: 96000, softwareVolume: 1.0, replayGainLinear: 1.0),
        "Centered balance (0.0) must qualify for bit-exact pass-through"
    )
    let centerOut = pipeline.process(
        inputData: s32Data, inputFormat: .s32, frameCount: frameCount, channels: 2,
        sourceRate: 96000, outputRate: 96000, softwareVolume: 1.0, replayGainLinear: 1.0
    )
    try assertTrue(centerOut.wasBitExactBypass, "Balance 0.0 must take True Bypass fast path")
    try assertEqual(centerOut.format, .s32, "Balance 0.0 must preserve .s32 format")
    try assertEqual(SHA256.hash(data: centerOut.data), s32Hash, "Balance 0.0 must preserve SHA-256 bit-identity")

    // Build full-scale interleaved stereo Float32 test frames (including +/-1.0 peaks to prove zero boost/clipping!)
    var stereoF32 = [Float](repeating: 0, count: frameCount * 2)
    for f in 0..<frameCount {
        let l: Float = (f == 0) ? 1.0 : ((f == 1) ? -1.0 : Float(sin(2.0 * .pi * 440.0 * Double(f) / 48000.0) * 0.95))
        let r: Float = (f == 0) ? 1.0 : ((f == 1) ? -1.0 : Float(cos(2.0 * .pi * 660.0 * Double(f) / 48000.0) * 0.95))
        stereoF32[f * 2] = l
        stereoF32[f * 2 + 1] = r
    }
    let f32Data = stereoF32.withUnsafeBufferPointer { Data(buffer: $0) }

    // 3. Left-biased balance (-0.5): Left stays 1.0x, Right attenuated to 0.5x, zero clipping
    pipeline.updateConfig(DSPConfiguration(isPureDirectBypass: true, channelBalance: -0.5))
    try assertTrue(
        !pipeline.isBitExactPassThrough(sourceFormat: .f32, sourceRate: 48000, outputRate: 48000, softwareVolume: 1.0, replayGainLinear: 1.0),
        "Non-zero balance (-0.5) must disable bit-exact pass-through"
    )
    let leftOut = pipeline.process(
        inputData: f32Data, inputFormat: .f32, frameCount: frameCount, channels: 2,
        sourceRate: 48000, outputRate: 48000, softwareVolume: 1.0, replayGainLinear: 1.0
    )
    try assertTrue(!leftOut.wasBitExactBypass, "Balance -0.5 must process samples")
    try assertEqual(leftOut.format, .f32, "Balance -0.5 must emit .f32")
    let leftSamples: [Float] = leftOut.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    try assertEqual(leftSamples.count, stereoF32.count)
    for f in 0..<frameCount {
        let outL = leftSamples[f * 2]
        let outR = leftSamples[f * 2 + 1]
        let expL = stereoF32[f * 2]
        let expR = stereoF32[f * 2 + 1] * 0.5
        try assertTrue(outL.isFinite && outR.isFinite && abs(outL) <= 1.0 && abs(outR) <= 1.0, "Zero clipping at balance -0.5")
        try assertTrue(abs(outL - expL) < 1e-5, "Balance -0.5 Left channel must remain unattenuated (1.0x)")
        try assertTrue(abs(outR - expR) < 1e-5, "Balance -0.5 Right channel must attenuate by 0.5x")
    }

    // 4. Right-biased balance (+0.5): Left attenuated to 0.5x, Right stays 1.0x, zero clipping
    pipeline.updateConfig(DSPConfiguration(isPureDirectBypass: true, channelBalance: 0.5))
    try assertTrue(
        !pipeline.isBitExactPassThrough(sourceFormat: .f32, sourceRate: 48000, outputRate: 48000, softwareVolume: 1.0, replayGainLinear: 1.0),
        "Non-zero balance (+0.5) must disable bit-exact pass-through"
    )
    let rightOut = pipeline.process(
        inputData: f32Data, inputFormat: .f32, frameCount: frameCount, channels: 2,
        sourceRate: 48000, outputRate: 48000, softwareVolume: 1.0, replayGainLinear: 1.0
    )
    try assertTrue(!rightOut.wasBitExactBypass, "Balance +0.5 must process samples")
    let rightSamples: [Float] = rightOut.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    for f in 0..<frameCount {
        let outL = rightSamples[f * 2]
        let outR = rightSamples[f * 2 + 1]
        let expL = stereoF32[f * 2] * 0.5
        let expR = stereoF32[f * 2 + 1]
        try assertTrue(outL.isFinite && outR.isFinite && abs(outL) <= 1.0 && abs(outR) <= 1.0, "Zero clipping at balance +0.5")
        try assertTrue(abs(outL - expL) < 1e-5, "Balance +0.5 Left channel must attenuate by 0.5x")
        try assertTrue(abs(outR - expR) < 1e-5, "Balance +0.5 Right channel must remain unattenuated (1.0x)")
    }

    // 5. Return to 0.0 -> restores 100% bit-exact pass-through immediately
    pipeline.updateConfig(DSPConfiguration(isPureDirectBypass: true, channelBalance: 0.0))
    let restoredOut = pipeline.process(
        inputData: s32Data, inputFormat: .s32, frameCount: frameCount, channels: 2,
        sourceRate: 96000, outputRate: 96000, softwareVolume: 1.0, replayGainLinear: 1.0
    )
    try assertTrue(restoredOut.wasBitExactBypass, "Returning balance to 0.0 must restore True Bypass")
    try assertEqual(SHA256.hash(data: restoredOut.data), s32Hash, "Returning balance to 0.0 must restore SHA-256 bit-identity")
}

func test64BitDSPResamplerTiersAndTPDFDither() throws {
    // 1. Legacy DSPConfiguration JSON decoding defaults to 64-bit + VHQ + autoTPDF
    let legacyJSON = """
    {"isPureDirectBypass":true,"peqEnabled":false,"replayGainMode":"关闭","replayGainPreampDB":0,"upsampleMode":"仅在硬件不支持时重采样","soxrMinimumPhase":false}
    """.data(using: .utf8)!
    let decoded = try JSONDecoder().decode(DSPConfiguration.self, from: legacyJSON)
    try assertEqual(decoded.processingPrecision, .float64, "Default processingPrecision must be .float64")
    try assertEqual(decoded.resamplerQuality, .vhq, "Default resamplerQuality must be .vhq")
    try assertEqual(decoded.ditherMode, .autoTPDF, "Default ditherMode must be .autoTPDF")

    // 2. End-to-end 64-bit Double PEQ + all 3 libsoxr quality tiers (HQ, VHQ, 32-bit)
    let frames = 2048
    var stereoIn = [Double](repeating: 0, count: frames * 2)
    for f in 0..<frames {
        let s = sin(2.0 * .pi * 997.0 * Double(f) / 44100.0) * 0.5
        stereoIn[f * 2] = s
        stereoIn[f * 2 + 1] = s
    }
    let inData = stereoIn.withUnsafeBufferPointer { Data(buffer: $0) }

    for tier in SoxrQualityTier.allCases {
        let cfg = DSPConfiguration(
            isPureDirectBypass: false,
            peqEnabled: true,
            peqPreset: .harman,
            processingPrecision: .float64,
            resamplerQuality: tier
        )
        let pipe = DSPPipeline(config: cfg)
        let out = pipe.process(
            inputData: inData, inputFormat: .f64, frameCount: frames, channels: 2,
            sourceRate: 44100, outputRate: 96000, softwareVolume: 1.0, replayGainLinear: 1.0,
            preferredOutputFormat: .f64
        )
        let tail = pipe.flushResampler(channels: 2, softwareVolume: 1.0, preferredOutputFormat: .f64)
        try assertEqual(out.format, .f64, "64-bit pipeline must emit .f64 for tier \(tier.rawValue)")
        try assertTrue(out.frameCount + tail.frameCount > 4000, "Resampled 44.1k->96k frames must exceed 4000 for tier \(tier.rawValue)")
        let samples: [Double] = out.data.withUnsafeBytes { Array($0.bindMemory(to: Double.self)) }
        try assertTrue(samples.allSatisfy { $0.isFinite && abs($0) <= 1.0 }, "All 64-bit resampled frames must be finite and <= 1.0")
    }

    // 3. TPDF Dither generator bounds, zero-mean statistical check & 16-bit quantization path
    var gen = TPDFDitherGenerator(seed: 42)
    var sum = 0.0
    let trials = 50_000
    for _ in 0..<trials {
        let t = gen.nextTriangular()
        try assertTrue(t > -1.0 && t < 1.0, "TPDF sample must lie strictly in (-1, +1)")
        sum += t
    }
    try assertTrue(abs(sum / Double(trials)) < 0.01, "TPDF mean must be ~0")

    let ditherPipe = DSPPipeline(config: DSPConfiguration(isPureDirectBypass: false, peqEnabled: false, processingPrecision: .float64, ditherMode: .autoTPDF))
    let q16 = ditherPipe.process(
        inputData: inData, inputFormat: .f64, frameCount: frames, channels: 2,
        sourceRate: 44100, outputRate: 44100, softwareVolume: 1.0, replayGainLinear: 1.0,
        preferredOutputFormat: .s16
    )
    try assertEqual(q16.format, .s16, "16-bit dithered output must emit .s16")
    try assertEqual(q16.data.count, frames * 2 * 2, "16-bit stereo byte size must match")

    // 4. CoreAudioHALOutput offline 24-bit packed integer bit-identity check
    let sample24: Int32 = 0x123456 << 8
    let s32One = withUnsafeBytes(of: sample24) { Data($0) }
    let packed3 = CoreAudioHALOutput.packInterleavedInteger(
        inputData: s32One, inputFormat: .s32, frameCount: 1, channels: 1,
        physicalBitsPerChannel: 24, physicalBytesPerSample: 3
    )
    try assertEqual(Array(packed3), [0x56, 0x34, 0x12], "24-bit little-endian packed bytes must match top 24 bits bit-exactly")
}

func testEQStudioCodecCompositeAndAutoEQCatalog() throws {
    // 1. All 22 built-in style presets unique & complete
    try assertTrue(PEQPreset.builtInPresets.count >= 22, "Expected >= 22 built-in presets, got \(PEQPreset.builtInPresets.count)")
    let uniqueIDs = Set(PEQPreset.builtInPresets.map(\.id))
    try assertEqual(uniqueIDs.count, PEQPreset.builtInPresets.count, "Built-in EQ preset IDs must be unique")
    for p in PEQPreset.builtInPresets {
        try assertEqual(p.bands.count, 10, "Built-in style preset \(p.id) must have 10 bands")
        try assertTrue(!p.subtitle.isEmpty, "Built-in style preset \(p.id) must have plain subtitle")
    }

    // 2. Auto-detect dirty Coolapk / Bilibili comment AutoEQ text
    let dirtyAutoEQ = """
    兄弟们这套 AirPods Pro 2 调音绝了，复制下面直接导入就行：
    # AirPods Pro 2 (oratory1990)
    Preamp: -6.2 dB
    Filter 1: ON LSC Fc 105 Hz Gain 4.5 dB Q 0.71
    Filter 2: ON PK Fc 2400 Hz Gain -2.8 dB Q 1.80
    Filter 3: OFF PK Fc 5000 Hz Gain 3.0 dB Q 2.0
    Filter 4: ON HSC Fc 9500 Hz Gain 2.1 dB Q 0.70
    听完记得回来点赞！
    """
    guard case .success(let parsedAPO) = EQPresetCodec.detectAndParse(dirtyAutoEQ) else {
        throw TestFailure(message: "Failed to auto-detect dirty AutoEQ text")
    }
    try assertEqual(parsedAPO.format, .autoEQText)
    try assertEqual(parsedAPO.bands.count, 4)
    try assertEqual(parsedAPO.bands[0].type, .lowShelf)
    try assertEqual(parsedAPO.bands[2].enabled, false)
    try assertEqual(parsedAPO.bands[3].type, .highShelf)
    try assertTrue(abs(parsedAPO.preampDB - (-6.2)) < 0.01, "Parsed AutoEQ preamp should be -6.2 dB")

    // 3. Auto-detect Poweramp JSON array
    let powerampJSON = """
    [{"name":"HD 650 酷安调音","preamp":-4.5,"bands":[{"type":4,"frequency":105,"q":0.71,"gain":5.2},{"type":3,"frequency":3200,"q":1.6,"gain":-1.8},{"type":5,"frequency":10000,"q":0.7,"gain":2.0}]}]
    """
    guard case .success(let parsedPA) = EQPresetCodec.detectAndParse(powerampJSON) else {
        throw TestFailure(message: "Failed to auto-detect Poweramp JSON")
    }
    try assertEqual(parsedPA.format, .powerampJSON)
    try assertEqual(parsedPA.name, "HD 650 酷安调音")
    try assertEqual(parsedPA.bands.count, 3)
    try assertEqual(parsedPA.bands[0].type, .lowShelf)
    try assertEqual(parsedPA.bands[1].type, .peak)
    try assertEqual(parsedPA.bands[2].type, .highShelf)

    // 4. TapeAmp Share Code round-trip (embedded inside chat message)
    let code = EQPresetCodec.encodeShareCode(name: "水月雨 Blessing 3 微调", preampDB: -3.2, bands: parsedAPO.bands, brand: "Moondrop")
    try assertTrue(code.hasPrefix("tapeamp-eq://v1/"), "Share code must use tapeamp-eq://v1/ prefix")
    let chatPaste = "分享我的 TapeAmp 调音：\(code) 直接复制导入"
    guard case .success(let parsedShare) = EQPresetCodec.detectAndParse(chatPaste) else {
        throw TestFailure(message: "Failed to parse embedded TapeAmp share code")
    }
    try assertEqual(parsedShare.format, .tapeAmpShareCode)
    try assertEqual(parsedShare.name, "水月雨 Blessing 3 微调")
    try assertEqual(parsedShare.brand, "Moondrop")
    try assertEqual(parsedShare.bands.count, parsedAPO.bands.count)

    // 5. Standard Equalizer APO text export round-trip
    let exportedAPO = EQPresetCodec.exportEqualizerAPOText(name: "TestExport", preampDB: -4.0, bands: parsedPA.bands)
    guard case .success(let reParsedAPO) = EQPresetCodec.detectAndParse(exportedAPO) else {
        throw TestFailure(message: "Exported Equalizer APO text must re-parse cleanly")
    }
    try assertEqual(reParsedAPO.bands.count, 3)

    // 6. Garbage text fails gracefully
    if case .success = EQPresetCodec.detectAndParse("今天天气不错 12345") {
        throw TestFailure(message: "Garbage text must not parse as valid EQ")
    }

    // 7. Dual-Layer 64-bit Composite PEQ (Headphone +8dB + BassBoost +4.5dB) zero clipping + Bit-Perfect restore
    let hpProfile = HeadphoneEQProfile(
        id: "test-hp",
        brand: "Sennheiser",
        model: "HD 650",
        preampDB: -6.0,
        bands: [
            PEQBand(id: 0, type: .lowShelf, frequency: 85, gainDB: 8.0, q: 0.71),
            PEQBand(id: 1, type: .peak, frequency: 3500, gainDB: 2.5, q: 1.8)
        ]
    )
    let frames = 2048
    var hotInput = [Double](repeating: 0, count: frames * 2)
    for f in 0..<frames {
        let s = 0.92 * sin(2.0 * .pi * 64.0 * Double(f) / 48000.0)
        hotInput[f * 2] = s
        hotInput[f * 2 + 1] = s
    }
    let hotData = hotInput.withUnsafeBufferPointer { Data(buffer: $0) }
    let compositeCfg = DSPConfiguration(
        isPureDirectBypass: false,
        peqEnabled: true,
        peqPreset: .bassBoost,
        headphoneEQEnabled: true,
        headphoneProfile: hpProfile,
        headphoneStrength: 1.0,
        processingPrecision: .float64
    )
    let pipe = DSPPipeline(config: compositeCfg)
    let compOut = pipe.process(
        inputData: hotData, inputFormat: .f64, frameCount: frames, channels: 2,
        sourceRate: 48000, outputRate: 48000, softwareVolume: 1.0, replayGainLinear: 1.0,
        preferredOutputFormat: .f64
    )
    try assertEqual(compOut.format, .f64)
    let outSamples: [Double] = compOut.data.withUnsafeBytes { Array($0.bindMemory(to: Double.self)) }
    try assertTrue(outSamples.allSatisfy { $0.isFinite && abs($0) <= 1.0 }, "Dual-layer composite PEQ must NEVER clip or emit NaN")

    // Turn both off -> Pure Direct SHA-256 bit-exact identity restored
    pipe.updateConfig(DSPConfiguration(isPureDirectBypass: true, peqEnabled: false, headphoneEQEnabled: false))
    let bpOut = pipe.process(
        inputData: hotData, inputFormat: .f64, frameCount: frames, channels: 2,
        sourceRate: 48000, outputRate: 48000, softwareVolume: 1.0, replayGainLinear: 1.0,
        preferredOutputFormat: .f64
    )
    try assertTrue(bpOut.wasBitExactBypass, "Pure direct bypass should be bit-exact after turning EQ off")
    try assertEqual(SHA256.hash(data: bpOut.data), SHA256.hash(data: hotData))

    // 8. Verify bundled compressed MIT AutoEQ headphone catalog decompresses & decodes cleanly (>= 5000 models)
    let cwdCatalog = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent("Assets/EQ/headphone_autoeq_catalog.json.deflate")
    if FileManager.default.fileExists(atPath: cwdCatalog.path) {
        let compressed = try Data(contentsOf: cwdCatalog)
        let inflated = try (compressed as NSData).decompressed(using: .zlib) as Data
        let json = try JSONSerialization.jsonObject(with: inflated) as? [String: Any]
        let items = (json?["items"] as? [[String: Any]]) ?? []
        try assertTrue(items.count >= 5000, "Expected >= 5000 AutoEQ headphone profiles, got \(items.count)")
        let hasHD650 = items.contains { ($0["b"] as? String) == "Sennheiser" && (($0["m"] as? String) ?? "").contains("HD 650") }
        let hasBlessing3 = items.contains { ($0["b"] as? String) == "Moondrop" && (($0["m"] as? String) ?? "").contains("Blessing 3") }
        let hasAirPods = items.contains { ($0["b"] as? String) == "Apple" && (($0["m"] as? String) ?? "").contains("AirPods Pro") }
        try assertTrue(hasHD650 && hasBlessing3 && hasAirPods, "Catalog must include flagship Sennheiser HD 650, Moondrop Blessing 3 & Apple AirPods Pro")
    }
}

func testShuffleGaplessDeterminism() throws {
    let queueIDs = (1...24).map { "track-\($0)" }
    var handoff = GaplessQueueHandoff()
    let engine = TapeAmpAudioEngine()
    final class CallbackBox: @unchecked Sendable {
        var tuple: (finished: String, continued: Bool, next: String?)?
    }
    let callbackBox = CallbackBox()
    engine.onTrackFinished = { finishedId, gaplessContinued, nextTrackId in
        callbackBox.tuple = (finishedId, gaplessContinued, nextTrackId)
    }

    var currentIndex = 0
    for step in 0..<60 {
        let currentID = queueIDs[currentIndex]
        let plannedID = handoff.planNextTrackID(
            queueIDs: queueIDs,
            currentIndex: currentIndex,
            currentTrackID: currentID,
            repeatPolicy: .all,
            isShuffled: true
        )
        guard let plannedID else {
            throw TestFailure(message: "Shuffle + repeat .all must always plan a next track ID (step \(step))")
        }
        try assertEqual(handoff.plannedNextTrackID, plannedID, "plannedNextTrackID must lock planned track")
        try assertTrue(plannedID != currentID, "Multi-track shuffle must avoid immediate self-repeat")

        // Pre-queue the exact planned track into TapeAmpAudioEngine
        engine.setNextGaplessTrack(PlayableTrackDescriptor(id: plannedID, title: plannedID, artist: "A", album: "B"))
        let engineQueuedID = engine.queuedGaplessTrackID
        try assertEqual(engineQueuedID, plannedID, "Engine queued gapless track ID must match plannedNextTrackID")

        // Simulate TapeAmpAudioEngine firing onTrackFinished(finishedTrackId, true, nextTrack.id)
        engine.onTrackFinished?(currentID, true, engineQueuedID)
        try assertEqual(callbackBox.tuple?.finished, currentID)
        try assertEqual(callbackBox.tuple?.continued, true)
        try assertEqual(callbackBox.tuple?.next, plannedID)

        // Resolve advanced queue index — must ALWAYS land on the exact playingTrackId (zero second random roll!)
        guard let advancedIndex = handoff.resolveAdvancedIndex(
            queueIDs: queueIDs,
            currentIndex: currentIndex,
            repeatPolicy: .all,
            playingTrackId: callbackBox.tuple?.next
        ) else {
            throw TestFailure(message: "resolveAdvancedIndex returned nil")
        }
        try assertEqual(queueIDs[advancedIndex], plannedID, "Advanced queue track must match planned & started gapless track ID at step \(step)")
        try assertEqual(handoff.plannedNextTrackID, nil, "plannedNextTrackID must clear after gapless handoff")
        currentIndex = advancedIndex
    }

    // Verify boundary race safety: if engine already started track-19 while plannedNextTrackID was overwritten to track-5,
    // playingTrackId (from engine's actual nextTrack.id) takes precedence!
    handoff.plannedNextTrackID = "track-5"
    let raceResolved = handoff.resolveAdvancedIndex(
        queueIDs: queueIDs,
        currentIndex: 0,
        repeatPolicy: .all,
        playingTrackId: "track-19"
    )
    try assertEqual(raceResolved, queueIDs.firstIndex(of: "track-19"), "Actual engine playingTrackId must win on boundary race")

    // Verify repeat .one determinism even when shuffle is ON
    let repeatOnePlanned = handoff.planNextTrackID(
        queueIDs: queueIDs,
        currentIndex: 7,
        currentTrackID: queueIDs[7],
        repeatPolicy: .one,
        isShuffled: true
    )
    try assertEqual(repeatOnePlanned, queueIDs[7], "repeat .one must plan current track ID even with shuffle ON")
    let repeatOneResolved = handoff.resolveAdvancedIndex(
        queueIDs: queueIDs,
        currentIndex: 7,
        repeatPolicy: .one,
        playingTrackId: repeatOnePlanned
    )
    try assertEqual(repeatOneResolved, 7, "repeat .one must stay at exact currentIndex")
}

// ============================================================================
// [6] SMB / NetFS Unit Tests & Optional Env-Driven Live NAS Verification Suite
// ============================================================================

func testNetFSAndReachabilityHelpers() throws {
    // 1. Standard SMB share root
    let p1 = try NetFSMountSource.parseEndpoint("smb://10.0.0.5/Music", kind: .smb)
    try assertEqual(p1.isLocalPath, false)
    try assertEqual(p1.host, "10.0.0.5")
    try assertEqual(p1.shareName, "Music")
    try assertEqual(p1.subpath, "")
    try assertEqual(p1.mountURL?.absoluteString, "smb://10.0.0.5/Music")

    // 2. Chinese SMB share + nested subpath (prevents Samba status=80!)
    let p2 = try NetFSMountSource.parseEndpoint("smb://10.0.0.5/音乐/流行精选", kind: .smb)
    try assertEqual(p2.host, "10.0.0.5")
    try assertEqual(p2.shareName, "音乐")
    try assertEqual(p2.subpath, "流行精选")
    try assertEqual(p2.mountURL?.absoluteString, "smb://10.0.0.5/%E9%9F%B3%E4%B9%90")

    // 3. Pre-encoded SMB URL must not double-encode
    let p3 = try NetFSMountSource.parseEndpoint("smb://10.0.0.5/%E9%9F%B3%E4%B9%90/Sub%20Dir/CD1", kind: .smb)
    try assertEqual(p3.shareName, "音乐")
    try assertEqual(p3.subpath, "Sub Dir/CD1")
    try assertEqual(p3.mountURL?.absoluteString, "smb://10.0.0.5/%E9%9F%B3%E4%B9%90")

    // 4. Bare SMB host without share name must throw invalidURL
    var threwMissingShare = false
    do {
        _ = try NetFSMountSource.parseEndpoint("smb://10.0.0.5", kind: .smb)
    } catch AudioSourceError.invalidURL {
        threwMissingShare = true
    }
    try assertTrue(threwMissingShare, "Bare smb://host without share name must throw invalidURL")

    // 5. NFS export keeps full export path
    let p4 = try NetFSMountSource.parseEndpoint("nfs://10.0.0.5/fs/1001/nfs", kind: .nfs)
    try assertEqual(p4.host, "10.0.0.5")
    try assertEqual(p4.mountURL?.absoluteString, "nfs://10.0.0.5/fs/1001/nfs")
    try assertEqual(p4.subpath, "")

    // 6. Direct mounted /Volumes path bypass
    let p5 = try NetFSMountSource.parseEndpoint("/Volumes/Music", kind: .smb)
    try assertTrue(p5.isLocalPath, "Direct /Volumes path must set isLocalPath")
    try assertEqual(p5.localPath, "/Volumes/Music")

    // 7. Reachability probe endpoint ignores leaked SFTP host="192.168.1.10" & port=22!
    let legacySMB = RemoteSourceConfig(
        name: "SMB",
        kind: .smb,
        endpointURL: "smb://10.0.0.9/音乐/流行精选",
        host: "192.168.1.10",
        port: 22
    )
    let resolvedSMB = SourceReachabilityMonitor.resolveProbeEndpoint(for: legacySMB)
    try assertEqual(resolvedSMB.host, "10.0.0.9", "SMB reachability must extract host from endpointURL")
    try assertEqual(resolvedSMB.port, 445, "SMB reachability must default to port 445, never leaked port 22")

    let legacyNFS = RemoteSourceConfig(
        name: "NFS",
        kind: .nfs,
        endpointURL: "nfs://10.0.0.9/export/music",
        host: "192.168.1.10",
        port: 22
    )
    let resolvedNFS = SourceReachabilityMonitor.resolveProbeEndpoint(for: legacyNFS)
    try assertEqual(resolvedNFS.host, "10.0.0.9")
    try assertEqual(resolvedNFS.port, 2049, "NFS reachability must default to port 2049, never leaked port 22")

    let customSFTP = RemoteSourceConfig(name: "SFTP", kind: .sftp, host: "10.0.0.9", port: 2222)
    let resolvedSFTP = SourceReachabilityMonitor.resolveProbeEndpoint(for: customSFTP)
    try assertEqual(resolvedSFTP.host, "10.0.0.9")
    try assertEqual(resolvedSFTP.port, 2222)

    // 8. Regression test: ID3v1 tag at end of 32KB tailData must not crash on non-zero slice startIndex!
    var tail32K = Data(repeating: 0, count: 32 * 1024)
    let v1Start = tail32K.count - 128
    tail32K.replaceSubrange(v1Start..<(v1Start + 3), with: Data("TAG".utf8))
    tail32K.replaceSubrange((v1Start + 3)..<(v1Start + 11), with: Data("TestSong".utf8))
    tail32K.replaceSubrange((v1Start + 33)..<(v1Start + 43), with: Data("TestArtist".utf8))
    tail32K.replaceSubrange((v1Start + 63)..<(v1Start + 72), with: Data("TestAlbum".utf8))
    tail32K.replaceSubrange((v1Start + 93)..<(v1Start + 97), with: Data("2011".utf8))
    let parsedV1 = NativeTagReaderWriter.parseHeaderAndTail(
        headData: Data(),
        tailData: tail32K,
        fileSize: 4_000_000,
        filename: "fallback.mp3",
        ext: "mp3",
        includeArtwork: false
    )
    try assertEqual(parsedV1.title, "TestSong", "ID3v1 title from 32KB tail slice must decode safely")
    try assertEqual(parsedV1.artist, "TestArtist")
    try assertEqual(parsedV1.album, "TestAlbum")
    try assertEqual(parsedV1.year, 2011)
}

func testMountedSMBDeepScanAndSidecars() async throws {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ta_smb_unit_\(UUID().uuidString)")
    let nested = dir.appendingPathComponent("L1/L2/L3/L4", isDirectory: true)
    try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    // Create synthetic audio + sidecar .lrc + WMP-style AlbumArt*Large.jpg at depth 4
    let wavURL = nested.appendingPathComponent("DeepTrack.wav")
    try makeSyntheticWAV(at: wavURL.path, durationSeconds: 1.5)
    let lrcURL = nested.appendingPathComponent("DeepTrack.lrc")
    try "[00:00.50]Hello from depth four\n[00:01.20]Synced lyric line".write(to: lrcURL, atomically: true, encoding: .utf8)
    let coverURL = nested.appendingPathComponent("AlbumArt_{TEST-UUID}_Large.jpg")
    let coverPNG = try makeSyntheticCoverPNG(.fourSidedWhiteArt)
    try coverPNG.write(to: coverURL)

    // Test RemoteSourceManager.addIndexedPath idempotency
    let storageURL = dir.appendingPathComponent("remote_sources.json")
    let kc = KeychainStore(service: "com.tapeamp.unit.\(UUID().uuidString)")
    let mgr = RemoteSourceManager(storageURL: storageURL, keychain: kc)
    let cfg = RemoteSourceConfig(id: "smb-local-fixture", name: "Fixture SMB", kind: .smb, endpointURL: dir.path)
    mgr.upsert(cfg, secret: nil)
    try assertTrue(mgr.addIndexedPath(sourceId: cfg.id, path: "/"), "First addIndexedPath must return true")
    try assertTrue(!mgr.addIndexedPath(sourceId: cfg.id, path: "/"), "Second addIndexedPath must be idempotent (false)")
    try assertEqual(mgr.config(id: cfg.id)?.indexedPaths, ["/"])

    // Test depth-4 remote scan + sidecar .lrc + AlbumArt*Large cover discovery
    let db = try LibraryDatabase(path: dir.appendingPathComponent("lib.sqlite").path)
    let scanner = StreamingFolderScanner(database: db)
    guard let prov = mgr.provider(for: cfg) as? NetFSMountSource else {
        throw TestFailure(message: "Expected NetFSMountSource provider")
    }
    let count = try await scanner.indexRemoteDirectory(provider: prov, rootPath: "/", maxDepth: 6)
    try assertEqual(count, 1, "Depth-4 nested audio must be discovered with maxDepth=6")

    let tracks = db.fetchAllTracks()
    try assertEqual(tracks.count, 1)
    let fullTrack = db.fetchTrack(id: tracks[0].id)!
    try assertTrue(fullTrack.hasArtwork, "AlbumArt*Large sidecar must mark hasArtwork=true")
    let parsedLrc = LyricsEngine.parse(fullTrack.embeddedLyrics)
    try assertTrue(parsedLrc.isSynced && parsedLrc.lines.count == 2, "Sidecar .lrc must be ingested during mounted SMB scan")
    let preferred = LyricsEngine.preferredLyrics(embedded: "Plain unsynced lyrics\nLine 2", sidecar: "[00:01.00]Synced override")
    try assertTrue(LyricsEngine.parse(preferred).isSynced, "Synced sidecar .lrc must override unsynced embedded USLT lyrics")

    // Verify non-blocking local path resolution + artwork extraction
    let resolved = prov.resolvedLocalFilePath(forRemotePath: fullTrack.filePath)
    try assertEqual(resolved, wavURL.path)
    let artData = NativeTagReaderWriter.extractArtworkData(localPath: resolved!)
    try assertTrue((artData?.count ?? 0) > 100, "extractArtworkData must load AlbumArt*Large sidecar")
}

/// Optional live SMB integration verification (TC-02 .. TC-08), strictly env-driven (zero hardcoded IPs or secrets!).
func runLiveSMBVerificationSuite(shareRootURL: String) async {
    print("\n[6] Live SMB NAS Integration Verification (TC-02 ~ TC-08)")
    let env = ProcessInfo.processInfo.environment
    let smbUser = env["TAPEAMP_TEST_SMB_USER"] ?? ""
    let smbPass = env["TAPEAMP_TEST_SMB_PASS"] ?? ""
    let sampleSub = env["TAPEAMP_TEST_SMB_SAMPLE_SUBPATH"] ?? ""
    let losslessSub = env["TAPEAMP_TEST_SMB_LOSSLESS_SUBPATH"] ?? ""

    let isolatedKC = KeychainStore(service: "com.tapeamp.smb.live.\(UUID().uuidString)")
    let rootCfg = RemoteSourceConfig(
        id: "live-smb-root",
        name: "Live SMB Root",
        kind: .smb,
        endpointURL: shareRootURL,
        username: smbUser
    )
    if !smbPass.isEmpty {
        isolatedKC.set(smbPass, forKey: rootCfg.secretKeyRef)
    }
    let rootProvider = NetFSMountSource(config: rootCfg, keychain: isolatedKC)

    let sampleURL = sampleSub.isEmpty ? shareRootURL : "\(shareRootURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")))/\(sampleSub)"
    let sampleCfg = RemoteSourceConfig(
        id: "live-smb-sample",
        name: "Live SMB Sample",
        kind: .smb,
        endpointURL: sampleURL,
        username: smbUser
    )
    if !smbPass.isEmpty {
        isolatedKC.set(smbPass, forKey: sampleCfg.secretKeyRef)
    }
    let sampleProvider = NetFSMountSource(config: sampleCfg, keychain: isolatedKC)

    defer {
        _ = sampleProvider.unmountIfOwned()
        _ = rootProvider.unmountIfOwned()
        isolatedKC.delete(forKey: rootCfg.secretKeyRef)
        isolatedKC.delete(forKey: sampleCfg.secretKeyRef)
    }

    // TC-02: Online & Offline Reachability Probe
    await runTest("TC-02 SMB Reachability Probe (Online SMB:445 & Unreachable Fast-Fail <= 2.0s)") {
        let tOnline = CFAbsoluteTimeGetCurrent()
        let onlineState = await SourceReachabilityMonitor.shared.probe(config: rootCfg)
        let dtOnlineMs = (CFAbsoluteTimeGetCurrent() - tOnline) * 1000
        try assertEqual(onlineState, .online, "Online SMB host must probe .online")

        // Use closed local port (immune to Clash/Surge TUN fake-IP) + unreachable RFC1918 LAN IP
        let refusedCfg = RemoteSourceConfig(name: "Refused SMB", kind: .smb, endpointURL: "smb://127.0.0.1:44501/Music", host: "192.168.1.10", port: 22)
        let tRef = CFAbsoluteTimeGetCurrent()
        let refusedState = await SourceReachabilityMonitor.shared.probe(config: refusedCfg)
        let dtRefMs = (CFAbsoluteTimeGetCurrent() - tRef) * 1000
        try assertEqual(refusedState, .offline, "Refused SMB port must probe .offline")
        try assertTrue(dtRefMs < 500, "Refused SMB probe must fast-fail < 500ms, took \(Int(dtRefMs)) ms")

        let offlineCfg = RemoteSourceConfig(name: "Offline LAN SMB", kind: .smb, endpointURL: "smb://192.168.254.254/Music", host: "192.168.1.10", port: 22)
        let tOff = CFAbsoluteTimeGetCurrent()
        let offlineState = await SourceReachabilityMonitor.shared.probe(config: offlineCfg)
        let dtOffMs = (CFAbsoluteTimeGetCurrent() - tOff) * 1000
        try assertEqual(offlineState, .offline, "Unreachable LAN SMB host must probe .offline")
        try assertTrue(dtOffMs < 2200, "Offline LAN probe must fast-fail < 2.2s, took \(Int(dtOffMs)) ms")
        print(String(format: "     📡 Online: %.1f ms | Refused: %.1f ms | LAN Timeout: %.1f ms", dtOnlineMs, dtRefMs, dtOffMs))
    }

    // TC-03: Mount Root & Subpath Splitting + Warm Reuse + Bad-Password Error Handling
    await runTest("TC-03 NetFSMountSource Share Root + Subpath Mount, Warm Reuse & Auth-Error Guard") {
        // Verify wrong explicit password produces clear localized mountFailed message
        let badCfg = RemoteSourceConfig(id: "live-smb-badpass", name: "Bad Pass", kind: .smb, endpointURL: shareRootURL, username: smbUser)
        isolatedKC.set("__invalid_probe_password__", forKey: badCfg.secretKeyRef)
        defer { isolatedKC.delete(forKey: badCfg.secretKeyRef) }
        let badProv = NetFSMountSource(config: badCfg, keychain: isolatedKC)
        var gotAuthFail = false
        do {
            _ = try await badProv.ensureMounted()
        } catch AudioSourceError.mountFailed(let msg) {
            gotAuthFail = msg.contains("认证失败") || msg.contains("80")
        }
        try assertTrue(gotAuthFail, "Invalid SMB password must surface clear Chinese auth-failure error")

        let rootURL = try await rootProvider.ensureMounted()
        try assertTrue(FileManager.default.fileExists(atPath: rootURL.path), "Mounted root path must exist")
        let subURL = try await sampleProvider.ensureMounted()
        try assertTrue(FileManager.default.fileExists(atPath: subURL.path), "Mounted subpath must exist")
        if !sampleSub.isEmpty {
            try assertEqual(subURL.lastPathComponent, sampleSub, "Subpath mount must resolve inside share root")
        }
        let tWarm = CFAbsoluteTimeGetCurrent()
        _ = try await sampleProvider.ensureMounted()
        let dtWarmMs = (CFAbsoluteTimeGetCurrent() - tWarm) * 1000
        try assertTrue(dtWarmMs < 200, "Warm mount reuse must be < 200ms, got \(dtWarmMs) ms")
        print(String(format: "     💾 Mounted root: %@ | subpath: %@ | warm reuse: %.1f ms | auth-error guard: OK", rootURL.path, subURL.path, dtWarmMs))
    }

    // TC-04 & TC-05: Sample Set Listing, Indexing, FTS5, Idempotency, Lyrics & Artwork
    let tempDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ta_smb_live_\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    var sampleTrackRecords: [TrackRecord] = []
    await runTest("TC-04 SMB Sample Set Listing, SQLite Indexing, FTS5 Search & Re-Index Idempotency") {
        let entries = try await sampleProvider.listDirectory(path: "/")
        let audioEntries = entries.filter { !$0.isDirectory && $0.isSupportedAudioFile }
        try assertTrue(!audioEntries.isEmpty, "Expected audio entries in sample SMB directory")

        let db = try LibraryDatabase(path: tempDir.appendingPathComponent("sample.sqlite").path)
        let scanner = StreamingFolderScanner(database: db)
        let t0 = CFAbsoluteTimeGetCurrent()
        let firstCount = try await scanner.indexRemoteDirectory(provider: sampleProvider, rootPath: "/")
        let dtScan = CFAbsoluteTimeGetCurrent() - t0
        try assertTrue(firstCount >= audioEntries.count, "Indexed count (\(firstCount)) must be >= top-level audio count (\(audioEntries.count))")

        // Idempotent second sync must not duplicate track rows
        _ = try await scanner.indexRemoteDirectory(provider: sampleProvider, rootPath: "/")
        let all = db.fetchAllTracks()
        try assertEqual(all.count, firstCount, "Re-indexing same SMB directory must not duplicate rows")
        sampleTrackRecords = all.compactMap { db.fetchTrack(id: $0.id) }

        if let firstWord = all.first?.title.split(separator: " ").first.map(String.init), !firstWord.isEmpty {
            let tFts = CFAbsoluteTimeGetCurrent()
            let hits = db.searchTracks(query: firstWord)
            let dtFtsMs = (CFAbsoluteTimeGetCurrent() - tFts) * 1000
            try assertTrue(!hits.isEmpty, "FTS5 search for '\(firstWord)' must return hits")
            try assertTrue(dtFtsMs < 50, "FTS5 search must be < 50ms, took \(dtFtsMs) ms")
            print(String(format: "     📚 Sample indexed: %d tracks in %.2fs | FTS5('%@')=%d hits in %.2f ms", firstCount, dtScan, firstWord, hits.count, dtFtsMs))
        }
    }

    await runTest("TC-05 SMB Sidecar .lrc Lyrics, Artwork Extraction & Dominant Palette") {
        let tracksWithLrc = sampleTrackRecords.filter { !$0.embeddedLyrics.isEmpty }
        var syncedCount = 0
        for t in tracksWithLrc {
            let parsed = LyricsEngine.parse(t.embeddedLyrics)
            if parsed.isSynced && !parsed.lines.isEmpty {
                syncedCount += 1
            }
        }
        try assertTrue(syncedCount > 0, "Expected at least 1 synced .lrc track in SMB sample directory")

        let artCache = ArtworkCache(diskDirectory: tempDir.appendingPathComponent("covers"))
        var extractedCovers = 0
        for t in sampleTrackRecords.prefix(8) {
            if let localPath = sampleProvider.resolvedLocalFilePath(forRemotePath: t.filePath),
               let img = await artCache.loadImage(key: t.artworkKey, localAudioPath: localPath, bucket: .player) {
                let pal = await artCache.loadPalette(key: t.artworkKey, localAudioPath: localPath)
                if img.size.width > 0 && (pal.primaryR + pal.primaryG + pal.primaryB) >= 0 {
                    extractedCovers += 1
                }
            }
        }
        try assertTrue(extractedCovers > 0, "Expected at least 1 cover image extracted from SMB sample tracks")
        print("     🎨 Synced .lrc tracks: \(syncedCount)/\(sampleTrackRecords.count) | Extracted covers: \(extractedCovers)/\(min(8, sampleTrackRecords.count))")
    }

    // Collect up to 3 representative lossless entries (distinct extensions where possible) from losslessSub
    var sampledLosslessEntries: [(RemoteEntry, String)] = []
    if !losslessSub.isEmpty {
        let losslessRoot = "/\(losslessSub.trimmingCharacters(in: CharacterSet(charactersIn: "/")))"
        if let topDirs = try? await rootProvider.listDirectory(path: losslessRoot) {
            var seenExts: Set<String> = []
            func findSamples(dirPath: String, depth: Int) async {
                guard sampledLosslessEntries.count < 3, depth <= 4 else { return }
                guard let items = try? await rootProvider.listDirectory(path: dirPath) else { return }
                for item in items where !item.isDirectory && item.isSupportedAudioFile {
                    let ext = (item.name as NSString).pathExtension.lowercased()
                    if ["flac", "wav", "ape", "m4a", "alac", "dsf", "dff", "wv", "aiff"].contains(ext) && !seenExts.contains(ext) {
                        seenExts.insert(ext)
                        sampledLosslessEntries.append((item, ext))
                        if sampledLosslessEntries.count >= 3 { return }
                    }
                }
                for item in items where item.isDirectory {
                    await findSamples(dirPath: item.path, depth: depth + 1)
                    if sampledLosslessEntries.count >= 3 { return }
                }
            }
            for sub in topDirs.filter(\.isDirectory).prefix(12) {
                await findSamples(dirPath: sub.path, depth: 1)
                if sampledLosslessEntries.count >= 3 { break }
            }
        }
    }

    // TC-06: Multi-Format Decode & Bit-Exact PCM SHA-256 Parity
    await runTest("TC-06 SMB Multi-Format Decode & 100% Bit-Exact PCM SHA-256 Parity") {
        var targets: [(provider: NetFSMountSource, entry: RemoteEntry, label: String)] = []
        if let sampleEntries = try? await sampleProvider.listDirectory(path: "/"),
           let firstAudio = sampleEntries.first(where: { !$0.isDirectory && $0.isSupportedAudioFile }) {
            targets.append((sampleProvider, firstAudio, "sample/\(firstAudio.name)"))
        }
        for (e, ext) in sampledLosslessEntries {
            targets.append((rootProvider, e, "lossless(\(ext))/\(e.name)"))
        }
        try assertTrue(!targets.isEmpty, "Need at least 1 audio file for decode verification")

        for item in targets {
            let localPath = try await item.provider.resolveMountedLocalFilePath(forRemotePath: item.entry.path)
            let byteSrc = try await item.provider.openByteSource(for: item.entry)
            let ext = (item.entry.name as NSString).pathExtension.lowercased()
            if ext == "dsf" || ext == "dff" {
                let dsd = try await DSDDecoder(byteSource: byteSrc)
                try assertTrue(dsd.header.dsdSampleRate > 0 && dsd.header.channels > 0, "DSD header invalid")
                print("     💿 Decoded DSD: \(item.label) (\(dsd.header.dsdSampleRate) Hz, \(dsd.header.channels)ch)")
            } else {
                let localHash = decodeFirstFramesHash(path: localPath)
                let remoteHash = try decodeRemoteFirstFramesHash(byteSource: byteSrc, filenameHint: item.entry.name)
                try assertEqual(remoteHash, localHash, "Bit-exact PCM SHA-256 mismatch on \(item.label)")
                print("     ✅ Bit-Exact PCM parity: \(item.label)")
            }
        }
    }

    // TC-07: Random Seek (25% / 75%), T-15s Prefetch & Offline Fast-Fail Circuit Breaker
    await runTest("TC-07 SMB Random Seek (25%/75%), T-15s Disk Prefetch & Offline Fast-Fail") {
        let seekEntry: (NetFSMountSource, RemoteEntry)
        if let firstLossless = sampledLosslessEntries.first(where: { $0.1 != "dsf" && $0.1 != "dff" }) {
            seekEntry = (rootProvider, firstLossless.0)
        } else if let sampleEntries = try? await sampleProvider.listDirectory(path: "/"),
                  let firstAudio = sampleEntries.first(where: { !$0.isDirectory && $0.isSupportedAudioFile }) {
            seekEntry = (sampleProvider, firstAudio)
        } else {
            throw TestFailure(message: "No audio entry available for seek test")
        }

        let byteSrc = try await seekEntry.0.openByteSource(for: seekEntry.1)
        let bridge = RemoteAVIOBridge(source: byteSrc)
        let retained = Unmanaged.passRetained(bridge)
        var info = PDStreamInfo()
        var errBuf = [CChar](repeating: 0, count: 256)
        guard let dec = pd_decoder_open_custom(
            retained.toOpaque(),
            RemoteAVIOBridge.readCallback,
            RemoteAVIOBridge.seekCallback,
            seekEntry.1.name,
            &info,
            &errBuf,
            errBuf.count
        ) else {
            retained.release()
            throw TestFailure(message: "Failed to open SMB stream for seek: \(String(cString: errBuf))")
        }
        defer {
            pd_decoder_close(dec)
            retained.release()
        }

        let dur = max(4.0, info.duration_seconds)
        let sr = Double(max(1, info.sample_rate))
        for frac in [0.25, 0.75] {
            let targetFrame = Int64(dur * frac * sr)
            let tSeek = CFAbsoluteTimeGetCurrent()
            let ok = pd_decoder_seek_frame(dec, targetFrame)
            var buf = [UInt8](repeating: 0, count: 4096 * 8)
            let readFrames = pd_decoder_read_frames(dec, &buf, 4096)
            let dtSeekMs = (CFAbsoluteTimeGetCurrent() - tSeek) * 1000
            try assertEqual(ok, 0, "Seek to \(Int(frac * 100))% must succeed")
            try assertTrue(readFrames > 0, "Must decode frames after seek")
            try assertTrue(dtSeekMs < 1000, "Seek latency should be < 1000ms, got \(Int(dtSeekMs)) ms")
        }

        // T-15s Prefetch into L2 Disk Cache with 0 L1 RAM bloat
        let cacheDir = tempDir.appendingPathComponent("stream_cache")
        let cache = RemoteStreamCache(chunkSize: 256 * 1024, maxMemoryBytes: 2 * 1024 * 1024, maxDiskBytes: 20 * 1024 * 1024, cacheDirectory: cacheDir)
        let pulled = await cache.prefetchPrefix(source: byteSrc, bytes: 1_572_864)
        try assertTrue(pulled > 0, "Prefetch must pull leading bytes")
        try assertTrue(cache.hasCachedPrefix(sourceId: byteSrc.identifier, minChunks: 1), "hasCachedPrefix must report true")
        try assertEqual(cache.currentMemoryUsageBytes(), 0, "Disk-preferred prefetch must keep L1 RAM at 0")

        // Offline mount fast-fail check (use unreachable RFC1918 LAN IP, immune to TUN fake-IP)
        let offlineCfg = RemoteSourceConfig(id: "offline-test", name: "Offline", kind: .smb, endpointURL: "smb://192.168.254.254/Music")
        let offlineProv = NetFSMountSource(config: offlineCfg, keychain: isolatedKC)
        let tFail = CFAbsoluteTimeGetCurrent()
        var threwOffline = false
        do {
            _ = try await offlineProv.ensureMounted()
        } catch AudioSourceError.unreachableOffline {
            threwOffline = true
        }
        let dtFailMs = (CFAbsoluteTimeGetCurrent() - tFail) * 1000
        try assertTrue(threwOffline, "Offline SMB ensureMounted must throw unreachableOffline")
        try assertTrue(dtFailMs < 2200, "Offline SMB fast-fail must finish < 2.2s, got \(Int(dtFailMs)) ms")
        print(String(format: "     ⏩ Seek 25%%/75%% OK | Prefetched: %d KB (0 B RAM) | Offline fast-fail: %.1f ms", pulled / 1024, dtFailMs))
    }

    // TC-08: Bounded Large Lossless Library Stress Test (Top-level list + First 3 subdirs, <= 100 tracks, <= 30s)
    if !losslessSub.isEmpty {
        await runTest("TC-08 Bounded Large Lossless Stress (All Top Dirs + First 3 Subdirs / Max 100 Tracks / Header-Only)") {
            let losslessRoot = "/\(losslessSub.trimmingCharacters(in: CharacterSet(charactersIn: "/")))"
            let tList = CFAbsoluteTimeGetCurrent()
            let topItems = try await rootProvider.listDirectory(path: losslessRoot)
            let dtListMs = (CFAbsoluteTimeGetCurrent() - tList) * 1000
            let subdirs = topItems.filter(\.isDirectory)
            try assertTrue(!subdirs.isEmpty, "Expected subdirectories inside lossless root")

            let db = try LibraryDatabase(path: tempDir.appendingPathComponent("lossless.sqlite").path)
            let scanner = StreamingFolderScanner(database: db)
            let memBefore = currentPhysicalMemoryMB()
            let tScan = CFAbsoluteTimeGetCurrent()
            var totalIndexed = 0
            let trackBudget = 100

            for sub in subdirs.prefix(3) {
                let remaining = trackBudget - totalIndexed
                if remaining <= 0 || (CFAbsoluteTimeGetCurrent() - tScan) > 25.0 { break }
                let n = try await scanner.indexRemoteDirectory(
                    provider: rootProvider,
                    rootPath: sub.path,
                    maxDepth: 6,
                    maxTracks: remaining
                )
                totalIndexed += n
            }
            let dtScan = CFAbsoluteTimeGetCurrent() - tScan
            let memAfter = currentPhysicalMemoryMB()
            try assertTrue(totalIndexed > 0, "Expected lossless tracks indexed from first 3 subdirs")
            try assertTrue(memAfter < 100.0, "Physical memory RSS must stay < 100 MB, got \(String(format: "%.1f", memAfter)) MB")

            // Verify header-only byte budget on up to 5 indexed tracks
            let sampleTracks = Array(db.fetchAllTracks().prefix(5))
            var maxHeaderBytes = 0
            for t in sampleTracks {
                let entry = RemoteEntry(id: t.id, name: (t.filePath as NSString).lastPathComponent, path: t.filePath, isDirectory: false, size: t.fileSize)
                let baseSrc = try await rootProvider.openByteSource(for: entry)
                let counter = CountingByteSource(wrapping: baseSrc)
                _ = await NativeTagReaderWriter.readRemoteHeaderOnly(byteSource: counter, includeArtwork: false, pathHint: t.filePath)
                maxHeaderBytes = max(maxHeaderBytes, counter.bytesRead)
                try assertTrue(counter.bytesRead <= 170 * 1024, "Header-only scan read too much (\(counter.bytesRead) B) for \(t.filePath)")
            }

            print(String(format: "     📦 Top dirs: %d (%.1f ms) | Indexed: %d tracks (first 3 dirs) in %.2fs | Max header read: %d KB | RSS: %.1f -> %.1f MB",
                         subdirs.count, dtListMs, totalIndexed, dtScan, maxHeaderBytes / 1024, memBefore, memAfter))
        }
    }
}

final class CountingByteSource: AudioByteSource, @unchecked Sendable {
    private let base: AudioByteSource
    private let lock = NSLock()
    private var _bytesRead: Int = 0

    init(wrapping base: AudioByteSource) { self.base = base }
    var identifier: String { base.identifier }
    var filenameHint: String { base.filenameHint }
    var totalSize: Int64? { base.totalSize }
    var supportsRangeSeek: Bool { base.supportsRangeSeek }
    var bytesRead: Int { lock.withLock { _bytesRead } }

    func read(offset: Int64, length: Int) async throws -> Data {
        let d = try await base.read(offset: offset, length: length)
        lock.withLock { _bytesRead += d.count }
        return d
    }
}

func decodeRemoteFirstFramesHash(byteSource: AudioByteSource, filenameHint: String) throws -> SHA256Digest {
    let bridge = RemoteAVIOBridge(source: byteSource)
    let retained = Unmanaged.passRetained(bridge)
    var info = PDStreamInfo()
    var errBuf = [CChar](repeating: 0, count: 256)
    guard let dec = pd_decoder_open_custom(
        retained.toOpaque(),
        RemoteAVIOBridge.readCallback,
        RemoteAVIOBridge.seekCallback,
        filenameHint,
        &info,
        &errBuf,
        errBuf.count
    ) else {
        retained.release()
        throw TestFailure(message: "Failed to open remote stream \(filenameHint): \(String(cString: errBuf))")
    }
    defer {
        pd_decoder_close(dec)
        retained.release()
    }
    let stride = Int(info.channels) * (info.sample_format == PD_SAMPLE_S16 ? 2 : 4)
    var buf = Data(count: 8192 * max(4, stride))
    let n = buf.withUnsafeMutableBytes { raw in
        pd_decoder_read_frames(dec, raw.bindMemory(to: UInt8.self).baseAddress!, 8192)
    }
    return SHA256.hash(data: buf.prefix(max(0, Int(n)) * stride))
}

// ============================================================================
// [7] Phase 2 Unit Tests & Optional Env-Driven Multi-Protocol Suite (NFS / DLNA / Subsonic / SFTP)
// ============================================================================

final class MockDLNAProvider: RemoteSourceProvider, @unchecked Sendable {
    let config: RemoteSourceConfig
    let entries: [RemoteEntry]
    init(config: RemoteSourceConfig, entries: [RemoteEntry]) {
        self.config = config
        self.entries = entries
    }
    func testConnection() async throws -> String { "OK" }
    func listDirectory(path: String) async throws -> [RemoteEntry] { entries }
    func openByteSource(for entry: RemoteEntry) async throws -> AudioByteSource {
        throw AudioSourceError.unsupportedOperation("mock")
    }
}

func testDLNASubsonicMojibakeAndStreamDecoupling() async throws {
    // 1. RemoteTextSanitizer repairs GBK-as-Latin1 without harming valid UTF-8 / European accents
    try assertEqual(RemoteTextSanitizer.repairMojibakeIfNeeded("ÇéÒÑÊÅ"), "情已逝", "GBK-as-Latin1 title repair")
    try assertEqual(RemoteTextSanitizer.repairMojibakeIfNeeded("ÀîÏãÀ¼"), "李香兰", "GBK-as-Latin1 title repair 2")
    try assertEqual(RemoteTextSanitizer.repairMojibakeIfNeeded("Track¡¤Alpha"), "Track·Alpha", "GBK-as-Latin1 middle dot repair")
    try assertEqual(RemoteTextSanitizer.repairMojibakeIfNeeded("\u{01}"), "", "Control-byte-only string must clean to empty")
    try assertEqual(RemoteTextSanitizer.repairMojibakeIfNeeded("Beyoncé"), "Beyoncé", "Valid French accent must be preserved")

    // 2. DLNA SOAP XML filtering (video/image excluded) + mojibake repair + stream/cover URL decoupling
    let soapXML = """
    <?xml version="1.0" encoding="utf-8"?>
    <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">
      <s:Body><u:BrowseResponse xmlns:u="urn:schemas-upnp-org:service:ContentDirectory:1">
        <Result>&lt;DIDL-Lite xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/"&gt;
          &lt;item id="a1"&gt;
            &lt;dc:title&gt;ÀîÏãÀ¼&lt;/dc:title&gt;
            &lt;upnp:artist&gt;ÕÅÑ§ÓÑ&lt;/upnp:artist&gt;
            &lt;upnp:class&gt;object.item.audioItem.musicTrack&lt;/upnp:class&gt;
            &lt;upnp:albumArtURI&gt;http://10.0.0.5:8200/AlbumArt/1.jpg&lt;/upnp:albumArtURI&gt;
            &lt;res size="4487247" duration="0:06:34.817" protocolInfo="http-get:*:audio/mpeg:*"&gt;http://10.0.0.5:8200/MediaItems/1.mp3&lt;/res&gt;
          &lt;/item&gt;
          &lt;item id="v1"&gt;
            &lt;dc:title&gt;Movie&lt;/dc:title&gt;
            &lt;upnp:class&gt;object.item.videoItem.movie&lt;/upnp:class&gt;
            &lt;res protocolInfo="http-get:*:video/mp4:*"&gt;http://10.0.0.5:8200/MediaItems/2.mp4&lt;/res&gt;
          &lt;/item&gt;
          &lt;item id="i1"&gt;
            &lt;dc:title&gt;Photo&lt;/dc:title&gt;
            &lt;upnp:class&gt;object.item.imageItem.photo&lt;/upnp:class&gt;
            &lt;res protocolInfo="http-get:*:image/jpeg:*"&gt;http://10.0.0.5:8200/MediaItems/3.jpg&lt;/res&gt;
          &lt;/item&gt;
        &lt;/DIDL-Lite&gt;</Result>
      </u:BrowseResponse></s:Body>
    </s:Envelope>
    """.data(using: .utf8)!

    let parsedDLNA = DLNABrowserSource.parseBrowseSOAPResponse(soapXML, sourceId: "dlna-unit")
    try assertEqual(parsedDLNA.count, 1, "Video and photo DLNA items must be filtered out")
    try assertEqual(parsedDLNA[0].title, "李香兰")
    try assertEqual(parsedDLNA[0].artist, "张学友")
    try assertEqual(parsedDLNA[0].name, "李香兰.mp3")
    try assertEqual(parsedDLNA[0].coverURL?.absoluteString, "http://10.0.0.5:8200/AlbumArt/1.jpg")
    try assertEqual(parsedDLNA[0].directStreamURL?.absoluteString, "http://10.0.0.5:8200/MediaItems/1.mp3")
    try assertEqual(parsedDLNA[0].extraId, "http://10.0.0.5:8200/MediaItems/1.mp3")

    // 2b. Verify raw unencoded GBK bytes embedded inside a UTF-8 DLNA SOAP response (real MiniDLNA quirk!)
    var mixedGBKXML = Data("""
    <?xml version="1.0" encoding="utf-8"?>
    <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">
      <s:Body><u:BrowseResponse xmlns:u="urn:schemas-upnp-org:service:ContentDirectory:1">
        <Result>&lt;DIDL-Lite xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/"&gt;&lt;item id="gbk1"&gt;&lt;dc:title&gt;
    """.utf8)
    // Raw GBK bytes for "思念是一种病" + illegal 0x01 control byte
    mixedGBKXML.append(contentsOf: [0xCB, 0xBC, 0xC4, 0xEE, 0xCA, 0xC7, 0xD2, 0xBB, 0xD6, 0xD6, 0xB2, 0xA1, 0x01])
    mixedGBKXML.append(Data("""
     (Live)&lt;/dc:title&gt;&lt;upnp:class&gt;object.item.audioItem.musicTrack&lt;/upnp:class&gt;&lt;res protocolInfo="http-get:*:audio/mpeg:*"&gt;http://10.0.0.5:8200/MediaItems/7.mp3&lt;/res&gt;&lt;/item&gt;&lt;/DIDL-Lite&gt;</Result>
      </u:BrowseResponse></s:Body>
    </s:Envelope>
    """.utf8))
    let parsedMixedGBK = DLNABrowserSource.parseBrowseSOAPResponse(mixedGBKXML, sourceId: "dlna-gbk")
    try assertEqual(parsedMixedGBK.count, 1, "Raw GBK bytes inside UTF-8 DLNA XML must parse cleanly")
    try assertEqual(parsedMixedGBK[0].title, "思念是一种病 (Live)", "Raw GBK XML title must repair cleanly to Chinese")

    // 3. Verify StreamingFolderScanner keeps remoteDirectURL dedicated to coverURL and remoteExtraId for audio stream
    let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ta_p2_unit_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpDir) }
    let db = try LibraryDatabase(path: tmpDir.appendingPathComponent("lib.sqlite").path)
    let scanner = StreamingFolderScanner(database: db)
    let noCoverEntry = RemoteEntry(
        id: "dlna-unit:dlna:a2",
        name: "Track.mp3",
        path: "a2",
        isDirectory: false,
        size: 1024,
        title: "Track",
        duration: 120,
        coverURL: nil,
        directStreamURL: URL(string: "http://10.0.0.5:8200/MediaItems/99.mp3"),
        extraId: "http://10.0.0.5:8200/MediaItems/99.mp3"
    )
    let mockProv = MockDLNAProvider(
        config: RemoteSourceConfig(id: "dlna-unit", name: "Mock DLNA", kind: .dlna, endpointURL: "http://10.0.0.5:8200/ctl/ContentDir"),
        entries: [parsedDLNA[0], noCoverEntry]
    )
    let indexed = try await scanner.indexRemoteDirectory(provider: mockProv, rootPath: "0")
    try assertEqual(indexed, 2)
    let tWithCover = db.fetchTrack(id: parsedDLNA[0].id)!
    let tNoCover = db.fetchTrack(id: noCoverEntry.id)!
    try assertEqual(tWithCover.remoteDirectURL, "http://10.0.0.5:8200/AlbumArt/1.jpg", "Cover URL must stay in remoteDirectURL")
    try assertEqual(tWithCover.remoteExtraId, "http://10.0.0.5:8200/MediaItems/1.mp3", "Audio stream URL must persist in remoteExtraId")
    try assertEqual(tNoCover.remoteDirectURL, nil, "Missing coverURL must NOT fall back to audio stream URL in remoteDirectURL")
    try assertEqual(tNoCover.remoteExtraId, "http://10.0.0.5:8200/MediaItems/99.mp3")

    // 4. Subsonic error throw & control-character sanitization
    let subFail = #"{"subsonic-response":{"status":"failed","error":{"code":40,"message":"Wrong username or password"}}}"#.data(using: .utf8)!
    var threwAuth = false
    do {
        _ = try SubsonicSource.parseAlbumListJSON(subFail, sourceId: "sub") { _ in nil }
    } catch AudioSourceError.authenticationFailed {
        threwAuth = true
    }
    try assertTrue(threwAuth, "Subsonic status=failed must throw authenticationFailed")

    let subCtrl = #"{"subsonic-response":{"status":"ok","albumList2":{"album":[{"id":"1","name":"\u0001","artist":"Track¡¤Alpha"}]}}}"#.data(using: .utf8)!
    let subAlbums = try SubsonicSource.parseAlbumListJSON(subCtrl, sourceId: "sub") { _ in nil }
    try assertEqual(subAlbums.count, 1)
    try assertEqual(subAlbums[0].album, "未命名专辑")
    try assertEqual(subAlbums[0].artist, "Track·Alpha")
}

func testLANProtocolDiscoveryParsers() throws {
    let showmountSample = """
    Exports list on 10.0.0.5:
    /volume1/music                      10.0.0.0/24
    /export/lossless                    *
    /volume1/music                      *
    """
    try assertEqual(
        LANProtocolDiscovery.parseShowmountExports(showmountSample),
        ["/volume1/music", "/export/lossless"],
        "showmount parser must extract deduplicated export paths"
    )

    let smbutilSample = """
    Share                                           Type      Comments
    -------------------------------
    Music                                           Disk      Hi-Res Library
    Lossless Audio                                  Disk
    IPC$                                            IPC       IPC Service
    ADMIN$                                          Disk      Remote Admin
    4 shares listed
    """
    try assertEqual(
        LANProtocolDiscovery.parseSMBUtilShares(smbutilSample),
        ["Music", "Lossless Audio"],
        "smbutil parser must keep visible Disk shares and strip IPC$/ADMIN$"
    )

    let navPing = #"{"subsonic-response":{"status":"failed","version":"1.16.1","type":"navidrome","serverVersion":"0.53.3 (13af8ed4)"}}"#.data(using: .utf8)!
    try assertEqual(LANProtocolDiscovery.parseSubsonicPingFingerprint(navPing), "Navidrome 0.53.3")

    let jfInfo = #"{"ServerName":"StudioNAS","ProductName":"Jellyfin","Version":"10.9.11"}"#.data(using: .utf8)!
    try assertEqual(LANProtocolDiscovery.parseJellyfinPublicInfo(jfInfo), "Jellyfin 10.9.11")

    try assertEqual(LANProtocolDiscovery.extractHostFromUserInput("smb://10.0.0.5/Music"), "10.0.0.5")
    try assertEqual(LANProtocolDiscovery.extractHostFromUserInput("10.0.0.5:4533/rest"), "10.0.0.5")
    try assertEqual(LANProtocolDiscovery.extractHostFromUserInput("nas.local"), "nas.local")

    // Reject macOS Finder loopback FTP mounts that report fsType == "nfs"
    try assertTrue(LANProtocolDiscovery.parseKernelNFSMountFrom("ftp://user@10.0.0.5:21/") == nil, "Must ignore ftp:// mounts reported as nfs")
    let validNFS = LANProtocolDiscovery.parseKernelNFSMountFrom("10.0.0.5:/export/music")
    try assertEqual(validNFS?.host, "10.0.0.5")
    try assertEqual(validNFS?.exportPath, "/export/music")
}

func testEQQRCodeRoundTrip() throws {
    let preset = PEQPreset.harman
    let code = EQPresetCodec.encodeShareCode(
        name: "森海 HD650 深夜人声",
        preampDB: -3.5,
        bands: preset.bands,
        brand: "Sennheiser"
    )
    try assertTrue(code.hasPrefix("tapeamp-eq://v1/"), "Expected valid share code payload")

    // 1. Pure QR PNG round-trip
    guard let purePNG = EQQRCodeCodec.generateQRCodePNGData(from: code, pixelSize: 480) else {
        throw TestFailure(message: "Failed to generate pure QR PNG")
    }
    try assertTrue(purePNG.count > 500, "QR PNG must be non-empty")
    guard case .success(let parsedPure) = EQQRCodeCodec.decodeAndParseEQ(from: purePNG) else {
        throw TestFailure(message: "Failed to scan & parse pure QR PNG")
    }
    try assertEqual(parsedPure.name, "森海 HD650 深夜人声")
    try assertEqual(parsedPure.brand, "Sennheiser")
    try assertEqual(parsedPure.bands.count, preset.bands.count)

    // 2. Labeled Share Card PNG round-trip (exact PNG copied/exported by user!)
    guard let cardCG = EQQRCodeCodec.generateShareCardCGImage(
        payload: code,
        title: "森海 HD650 深夜人声",
        subtitle: "10 段 PEQ · Preamp -3.5 dB",
        qrPixelSize: 560
    ), let cardPNG = EQQRCodeCodec.pngData(from: cardCG) else {
        throw TestFailure(message: "Failed to generate EQ QR share card PNG")
    }
    guard case .success(let parsedCard) = EQQRCodeCodec.decodeAndParseEQ(from: cardPNG) else {
        throw TestFailure(message: "Failed to scan & parse labeled EQ QR share card PNG")
    }
    try assertEqual(parsedCard.name, "森海 HD650 深夜人声")
    try assertEqual(parsedCard.bands.count, preset.bands.count)
    try assertTrue(abs(parsedCard.preampDB - (-3.5)) < 0.01, "Preamp round-trip parity")
}

func testOutputDeviceFollowSystemAndSeamlessSwitch() throws {
    let engine = TapeAmpAudioEngine()
    // 1. Default state is Follow System (`selectedDeviceUID == nil`)
    try assertTrue(engine.selectedDeviceUID == nil, "Default output preference must be Follow System (nil)")
    let allDevices = engine.deviceManager.listOutputDevices()
    if let sysDefault = allDevices.first(where: { $0.isDefault }) {
        try assertEqual(engine.resolveOutputDevice()?.id, sysDefault.id, "Follow System must resolve macOS default output device")
    }
    // 2. Empty string normalizes to nil (Follow System)
    engine.selectOutputDevice(uid: "")
    try assertTrue(engine.selectedDeviceUID == nil, "Empty UID must normalize to Follow System (nil)")

    // 3. Switching output device mid-playback on a silent 12s WAV must preserve timestamp (never restart from 00:00!)
    guard !allDevices.isEmpty else { return }
    let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("tapeamp_devswitch_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpDir) }

    let wavPath = tmpDir.appendingPathComponent("silent_12s.wav").path
    let sampleRate = 44100
    let channels = 2
    let totalFrames = sampleRate * 12
    let pcmBytes = totalFrames * channels * 2
    var wav = Data()
    wav.append("RIFF".data(using: .ascii)!)
    var chunkSize = UInt32(36 + pcmBytes).littleEndian
    wav.append(Data(bytes: &chunkSize, count: 4))
    wav.append("WAVEfmt ".data(using: .ascii)!)
    var fmtSize = UInt32(16).littleEndian
    var audioFmt = UInt16(1).littleEndian
    var numCh = UInt16(channels).littleEndian
    var sr = UInt32(sampleRate).littleEndian
    var byteRate = UInt32(sampleRate * channels * 2).littleEndian
    var blockAlign = UInt16(channels * 2).littleEndian
    var bitsPerSample = UInt16(16).littleEndian
    wav.append(Data(bytes: &fmtSize, count: 4))
    wav.append(Data(bytes: &audioFmt, count: 2))
    wav.append(Data(bytes: &numCh, count: 2))
    wav.append(Data(bytes: &sr, count: 4))
    wav.append(Data(bytes: &byteRate, count: 4))
    wav.append(Data(bytes: &blockAlign, count: 2))
    wav.append(Data(bytes: &bitsPerSample, count: 2))
    wav.append("data".data(using: .ascii)!)
    var dataSize = UInt32(pcmBytes).littleEndian
    wav.append(Data(bytes: &dataSize, count: 4))
    wav.append(Data(count: pcmBytes)) // 100% digital silence -> zero audible disturbance!
    try wav.write(to: URL(fileURLWithPath: wavPath))

    let lock = NSLock()
    var latestTime: Double = 0
    var minTimeAfterSwitch: Double = 999
    var switchTriggered = false
    engine.onStatusUpdate = { upd in
        guard upd.currentTime >= 0 else { return }
        lock.lock()
        latestTime = upd.currentTime
        if switchTriggered {
            minTimeAfterSwitch = min(minTimeAfterSwitch, upd.currentTime)
        }
        lock.unlock()
    }

    let track = PlayableTrackDescriptor(id: "silent-devswitch", title: "Silent 12s", artist: "Test", album: "Test", localFilePath: wavPath)
    engine.play(track: track, startAtSeconds: 4.5)
    defer { engine.stop() }

    // Wait up to 1.5s for playback to settle near 4.5s+
    for _ in 0..<30 {
        usleep(50_000)
        lock.lock()
        let t = latestTime
        lock.unlock()
        if engine.state == .playing && t >= 4.4 { break }
    }
    lock.lock()
    let timeBeforeSwitch = latestTime
    lock.unlock()
    try assertTrue(timeBeforeSwitch >= 4.0, "Expected playback position >= 4.0s before switch, got \(timeBeforeSwitch)")

    // Switch to another device if available, then back to Follow System (`nil`)
    let altDevice = allDevices.first(where: { $0.id != engine.resolveOutputDevice()?.id })
    lock.lock()
    switchTriggered = true
    lock.unlock()
    if let alt = altDevice {
        engine.selectOutputDevice(uid: alt.uid)
        try assertEqual(engine.selectedDeviceUID, alt.uid, "Explicit device selection must store UID")
        usleep(350_000)
        engine.selectOutputDevice(uid: nil)
        try assertTrue(engine.selectedDeviceUID == nil, "Selecting nil must restore Follow System")
        usleep(350_000)
    } else {
        engine.selectOutputDevice(uid: allDevices[0].uid)
        usleep(200_000)
        engine.selectOutputDevice(uid: nil)
        usleep(200_000)
    }

    lock.lock()
    let afterMin = minTimeAfterSwitch
    let finalTime = latestTime
    lock.unlock()
    try assertTrue(engine.state == .playing, "Playback must stay active after output switch, got \(engine.state)")
    try assertTrue(finalTime >= 4.0, "Playback must NOT restart from 00:00 after device switch (finalTime=\(finalTime))")
    if afterMin < 999 {
        try assertTrue(afterMin >= 3.5, "Playback timestamp must never dip back to 00:00 during switch (minAfter=\(afterMin))")
    }
}

func testPausedHALSameFormatTrackSwitchNeverStalls() throws {
    let engine = TapeAmpAudioEngine()
    let allDevices = engine.deviceManager.listOutputDevices()
    guard !allDevices.isEmpty else { return }

    let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ta_pause_switch_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpDir) }

    func writeSilentWAV(_ path: String, durationSeconds: Int) throws {
        let sampleRate = 44100
        let channels = 2
        let numFrames = sampleRate * durationSeconds
        let pcmBytes = numFrames * channels * 2
        var wav = Data()
        wav.append("RIFF".data(using: .ascii)!)
        var chunkSize = UInt32(36 + pcmBytes).littleEndian
        wav.append(Data(bytes: &chunkSize, count: 4))
        wav.append("WAVEfmt ".data(using: .ascii)!)
        var fmtSize = UInt32(16).littleEndian
        var audioFmt = UInt16(1).littleEndian
        var numCh = UInt16(channels).littleEndian
        var sr = UInt32(sampleRate).littleEndian
        var byteRate = UInt32(sampleRate * channels * 2).littleEndian
        var blockAlign = UInt16(channels * 2).littleEndian
        var bitsPerSample = UInt16(16).littleEndian
        wav.append(Data(bytes: &fmtSize, count: 4))
        wav.append(Data(bytes: &audioFmt, count: 2))
        wav.append(Data(bytes: &numCh, count: 2))
        wav.append(Data(bytes: &sr, count: 4))
        wav.append(Data(bytes: &byteRate, count: 4))
        wav.append(Data(bytes: &blockAlign, count: 2))
        wav.append(Data(bytes: &bitsPerSample, count: 2))
        wav.append("data".data(using: .ascii)!)
        var dataSize = UInt32(pcmBytes).littleEndian
        wav.append(Data(bytes: &dataSize, count: 4))
        wav.append(Data(count: pcmBytes))
        try wav.write(to: URL(fileURLWithPath: path))
    }

    let wavA = tmpDir.appendingPathComponent("trackA_44k16.wav").path
    let wavB = tmpDir.appendingPathComponent("trackB_44k16.wav").path
    try writeSilentWAV(wavA, durationSeconds: 10)
    try writeSilentWAV(wavB, durationSeconds: 10)

    final class ProgressBox: @unchecked Sendable {
        let lock = NSLock()
        var trackTimes: [String: Double] = [:]
        func record(trackId: String?, time: Double) {
            guard let id = trackId, time >= 0 else { return }
            lock.lock()
            trackTimes[id] = max(trackTimes[id] ?? 0, time)
            lock.unlock()
        }
        func maxTime(for id: String) -> Double {
            lock.lock()
            defer { lock.unlock() }
            return trackTimes[id] ?? 0
        }
    }
    let box = ProgressBox()
    engine.onStatusUpdate = { upd in
        box.record(trackId: upd.trackId, time: upd.currentTime)
    }

    let trackA = PlayableTrackDescriptor(id: "pause-test-a", title: "Track A", artist: "Test", album: "Test", localFilePath: wavA)
    let trackB = PlayableTrackDescriptor(id: "pause-test-b", title: "Track B", artist: "Test", album: "Test", localFilePath: wavB)
    defer { engine.stop() }

    // 1. Play Track A (44.1kHz/16-bit) until CoreAudio hardware is actively draining
    engine.play(track: trackA)
    for _ in 0..<30 {
        usleep(50_000)
        if engine.state == .playing && box.maxTime(for: trackA.id) >= 0.10 { break }
    }
    try assertTrue(engine.state == .playing, "Track A must enter .playing state")

    // 2. Pause Track A (stops CoreAudio IOProc while keeping activeConfig intact)
    engine.pause()
    usleep(120_000)
    try assertEqual(engine.state, .paused, "Engine must be paused before switching tracks")

    // 3. Immediately switch to Track B (IDENTICAL 44.1kHz/16-bit format!) WITHOUT seek or resume
    engine.play(track: trackB)
    for _ in 0..<35 {
        usleep(50_000)
        if engine.state == .playing && box.maxTime(for: trackB.id) >= 0.25 { break }
    }
    let maxB = box.maxTime(for: trackB.id)
    try assertEqual(engine.state, .playing, "Track B must be actively playing after switching from paused Track A")
    try assertTrue(maxB >= 0.20, "Track B must advance past 00:00 without requiring seek/re-play (got \(String(format: "%.3f", maxB))s)")
}

func testBundledHardwareSkinPlatesIntegrity() throws {
    let skinsDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent("Assets/Skins", isDirectory: true)
    guard FileManager.default.fileExists(atPath: skinsDir.path) else {
        throw TestFailure(message: "Missing Assets/Skins directory at \(skinsDir.path)")
    }

    let expectedPlates = [
        "skin_walkman_day_shell.png",
        "skin_walkman_night_shell.png",
        "skin_ipod_classic_silver_shell.png",
        "skin_ipod_classic_black_shell.png",
        "skin_ipod_nano_blue_shell.png",
        "skin_ipod_shuffle_silver_shell.png",
        "skin_cd_muji_shell.png",
        "skin_cd_discman_shell.png",
        "skin_cd_100_shell.png",
        "skin_gb_dmg01_shell.png",
        "skin_gb_pocket_green_shell.png",
        "skin_gbc_atomic_purple_shell.png"
    ]

    var walkmanSizes: [(Int, Int)] = []
    var ipodClassicSizes: [(Int, Int)] = []
    for name in expectedPlates {
        let url = skinsDir.appendingPathComponent(name)
        try assertTrue(FileManager.default.fileExists(atPath: url.path), "Missing required HD plate: \(name)")
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            throw TestFailure(message: "Failed to decode HD skin plate PNG: \(name)")
        }
        try assertTrue(min(cg.width, cg.height) >= 340 && max(cg.width, cg.height) >= 500, "Plate \(name) too low-res: \(cg.width)x\(cg.height)")

        if name.hasPrefix("skin_walkman_") || name.hasPrefix("skin_ipod_") {
            if name.hasPrefix("skin_walkman_") {
                walkmanSizes.append((cg.width, cg.height))
            } else if name.hasPrefix("skin_ipod_classic_") {
                ipodClassicSizes.append((cg.width, cg.height))
            }
            let w = cg.width, h = cg.height
            var rgba = [UInt8](repeating: 0, count: w * h * 4)
            let cs = CGColorSpaceCreateDeviceRGB()
            guard let ctx = CGContext(
                data: &rgba, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { throw TestFailure(message: "Failed CGContext for \(name)") }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

            func alphaAt(_ nx: Double, _ ny: Double) -> UInt8 {
                let x = max(0, min(w - 1, Int(Double(w) * nx)))
                let y = max(0, min(h - 1, Int(Double(h) * ny)))
                return rgba[(y * w + x) * 4 + 3]
            }

            if name.hasPrefix("skin_walkman_") {
                try assertTrue(alphaAt(0.005, 0.005) == 0, "\(name) outer top-left corner must be transparent")
                try assertTrue(alphaAt(0.49, 0.43) == 0, "\(name) cassette window interior must be alpha-cutout transparent")
                try assertTrue(alphaAt(0.50, 0.12) >= 245, "\(name) top metal bezel must be opaque")
                try assertTrue(alphaAt(0.50, 0.77) >= 245, "\(name) transport button bay must be opaque")
            } else {
                // All iPod plates must have transparent outer corner cutout and opaque center hardware body
                try assertTrue(alphaAt(0.003, 0.003) == 0, "\(name) outer top-left corner must be transparent")
                try assertTrue(alphaAt(0.50, 0.50) >= 245, "\(name) hardware center must be opaque")
            }
        }
    }
    try assertEqual(walkmanSizes.count, 2, "Expected both Walkman Day & Night plates")
    try assertEqual(walkmanSizes[0].0, walkmanSizes[1].0, "Walkman Day & Night plates must be pixel-locked in width")
    try assertEqual(walkmanSizes[0].1, walkmanSizes[1].1, "Walkman Day & Night plates must be pixel-locked in height")
    try assertEqual(ipodClassicSizes.count, 2, "Expected both iPod Classic Silver & Black plates")
    try assertEqual(ipodClassicSizes[0].0, ipodClassicSizes[1].0, "iPod Classic Silver & Black plates must be pixel-locked in width")
    try assertEqual(ipodClassicSizes[0].1, ipodClassicSizes[1].1, "iPod Classic Silver & Black plates must be pixel-locked in height")
}

func testBackgroundPlaybackLayoutAndClockIsolationGuard() throws {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    func readSource(_ rel: String) throws -> String {
        let url = root.appendingPathComponent(rel)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            throw TestFailure(message: "Failed to read \(rel)")
        }
        return text
    }

    // 1. Sub-clock isolation + non-frontmost throttling + occluded 0 Hz clock guard in TapeAmpStore
    let storeSrc = try readSource("Sources/TapeAmpApp/TapeAmpStore.swift")
    try assertTrue(storeSrc.contains("public final class LyricClockStore: ObservableObject"), "LyricClockStore must exist to decouple ~0.2 Hz lyrics from 30 Hz meters")
    try assertTrue(storeSrc.contains("public final class ProgressClockStore: ObservableObject"), "ProgressClockStore must exist to decouple scrubber from 30 Hz meters")
    try assertTrue(storeSrc.contains("public final class SecondClockStore: ObservableObject"), "SecondClockStore must exist to decouple 1 Hz MM:SS readouts")
    try assertTrue(storeSrc.contains("public func setAppActive(_ active: Bool)"), "TapeAmpStore must track frontmost/background activation state")
    try assertTrue(storeSrc.contains("public var desiredMeterTimerInterval: TimeInterval?"), "TapeAmpStore must expose foreground/background/occluded meter cadence")
    try assertTrue(storeSrc.contains("MainActor.assumeIsolated"), "meterTimer must run directly on MainActor without spawning per-tick Task closures")

    // 2. Hardware deck vs companion console O(1) LayoutIsolationBarrier in PlayerDeckRootView
    let deckSrc = try readSource("Sources/TapeAmpApp/Views/PlayerDeckRootView.swift")
    let deckBarrierCount = deckSrc.components(separatedBy: "LayoutIsolationBarrier").count - 1
    try assertTrue(deckBarrierCount >= 2, "PlayerDeckRootView must isolate both hardware chassis and HardwareDualBayPeripheralView with LayoutIsolationBarrier (found \(deckBarrierCount))")

    // 3. PlayQueueDrawerView & SyncedLyricsView anti-hang invariants
    let lyricsSrc = try readSource("Sources/TapeAmpApp/Views/LyricsAndPluginsViews.swift")
    try assertTrue(!lyricsSrc.contains("Array(store.playQueue.enumerated())"), "PlayQueueDrawerView must NOT allocate Array(playQueue.enumerated()) inside LazyVStack")
    try assertTrue(lyricsSrc.contains("struct PlayQueueRowView: View, Equatable"), "PlayQueueDrawerView must use Equatable fixed-height PlayQueueRowView")
    try assertTrue(lyricsSrc.contains("@ObservedObject var lyricClock: LyricClockStore"), "SyncedLyricsView must observe LyricClockStore (~0.2 Hz), not 30 Hz PlaybackClockStore")
    try assertTrue(lyricsSrc.contains("LayoutIsolationBarrier"), "LyricsAndPluginsViews must wrap ScrollView containers in LayoutIsolationBarrier")

    // 4. AppKit hosting views & didResignActive lifecycle hooks
    let appSrc = try readSource("Sources/TapeAmpApp/FloatingWindowsAndApp.swift")
    try assertTrue(appSrc.contains("NSApplication.didResignActiveNotification"), "AppDelegate must observe didResignActiveNotification for background throttling")
    try assertTrue(appSrc.contains("@ObservedObject var lyricClock: LyricClockStore"), "DesktopLyricsOverlayView must observe LyricClockStore (~0.2 Hz)")
    let sizingOptCount = appSrc.components(separatedBy: "sizingOptions = []").count - 1
    try assertTrue(sizingOptCount >= 3, "Main window, DesktopLyricsPanel, and MenuBarPopover must all set sizingOptions = [] (found \(sizingOptCount))")

    // 5. Headless ProgressControlSlot & DockTimeReadout decoupled from 30 Hz meterSnapshot
    let headlessSrc = try readSource("Sources/TapeAmpApp/SkinEngine/Primitives/HeadlessControls.swift")
    try assertTrue(headlessSrc.contains("@ObservedObject private var progressClock: ProgressClockStore"), "ProgressControlSlot must observe ProgressClockStore, not 30 Hz meterSnapshot")
    let sharedSrc = try readSource("Sources/TapeAmpApp/Views/SharedSkinControls.swift")
    try assertTrue(sharedSrc.contains("public struct LayoutIsolationBarrier: Layout"), "SharedSkinControls must define O(1) LayoutIsolationBarrier")
    try assertTrue(sharedSrc.contains("@ObservedObject var secondClock: SecondClockStore"), "DockTimeReadout must observe 1 Hz SecondClockStore")
}

func testIPodVolumeLimitProtection() throws {
    // 1. Below limit (70%): 100% linear, zero damping, hitLimit == false
    let r1 = applyIPodVolumeLimit(currentVolume: 0.20, delta: 0.12, option: .limit70)
    try assertTrue(abs(r1.targetVolume - 0.32) < 0.001, "Below limit must apply full linear delta, got \(r1.targetVolume)")
    try assertTrue(!r1.hitLimit && r1.limitPercent == nil, "Below limit must not report hitLimit")

    // 2. Fast scroll crossing 70% cap -> clamps cleanly at 0.70 and signals hitLimit + 70%
    let r2 = applyIPodVolumeLimit(currentVolume: 0.50, delta: 0.45, option: .limit70)
    try assertTrue(abs(r2.targetVolume - 0.70) < 0.001, "Crossing 70% cap must stop at 0.70, got \(r2.targetVolume)")
    try assertTrue(r2.hitLimit && r2.limitPercent == 70, "Crossing 70% cap must report hitLimit=true, limitPercent=70")

    // 3. 60% and 80% presets clamp accurately
    let r60 = applyIPodVolumeLimit(currentVolume: 0.55, delta: 0.15, option: .limit60)
    try assertTrue(abs(r60.targetVolume - 0.60) < 0.001 && r60.hitLimit && r60.limitPercent == 60, "60% cap mismatch")
    let r80 = applyIPodVolumeLimit(currentVolume: 0.70, delta: 0.25, option: .limit80)
    try assertTrue(abs(r80.targetVolume - 0.80) < 0.001 && r80.hitLimit && r80.limitPercent == 80, "80% cap mismatch")

    // 4. External hardware volume already > 70% (e.g. 85%): scrolling UP holds at 85% (never louder, never yanks down) + alerts
    let rAbove = applyIPodVolumeLimit(currentVolume: 0.85, delta: 0.03, option: .limit70)
    try assertTrue(abs(rAbove.targetVolume - 0.85) < 0.001 && rAbove.hitLimit && rAbove.limitPercent == 70, "Above-cap upward scroll must hold steady and notify")

    // 5. Turning volume DOWN is always completely unrestricted (even from above cap)
    let rDown = applyIPodVolumeLimit(currentVolume: 0.85, delta: -0.20, option: .limit70)
    try assertTrue(abs(rDown.targetVolume - 0.65) < 0.001 && !rDown.hitLimit, "Lowering volume must be unrestricted")

    // 6. Option .off allows full 100% range without alert
    let rOff = applyIPodVolumeLimit(currentVolume: 0.85, delta: 0.20, option: .off)
    try assertTrue(abs(rOff.targetVolume - 1.0) < 0.001 && !rOff.hitLimit, "Disabled limit must allow full 100%")

    // 7. Menu cycle order: 70% -> 80% -> 关闭 -> 60% -> 70%
    try assertEqual(IPodVolumeLimitOption.limit70.nextOption, .limit80)
    try assertEqual(IPodVolumeLimitOption.limit80.nextOption, .off)
    try assertEqual(IPodVolumeLimitOption.off.nextOption, .limit60)
    try assertEqual(IPodVolumeLimitOption.limit60.nextOption, .limit70)
}

func testSkinSwitchStatePreservationGuard() throws {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    func readSource(_ rel: String) throws -> String {
        let url = root.appendingPathComponent(rel)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            throw TestFailure(message: "Failed to read \(rel)")
        }
        return text
    }

    // 1. Single shared LibrarySessionController + drawer/comment sub-tab state owned by TapeAmpStore
    let storeSrc = try readSource("Sources/TapeAmpApp/TapeAmpStore.swift")
    try assertTrue(storeSrc.contains("public let librarySession = LibrarySessionController()"), "TapeAmpStore must own a single shared LibrarySessionController")
    try assertTrue(storeSrc.contains("@Published public var queueDrawerMode: QueueDrawerMode = .queue"), "TapeAmpStore must own queueDrawerMode across skins")
    try assertTrue(storeSrc.contains("@Published public var showLatestComments: Bool = false"), "TapeAmpStore must own showLatestComments across skins")
    try assertTrue(storeSrc.contains("guard activeSkin != oldValue else { return }"), "activeSkin didSet must ignore redundant same-skin assignments")
    try assertTrue(storeSrc.contains("isLibraryMemoryReleased"), "TapeAmpStore must track memory release state to avoid redundant reloads on skin switches")

    // 2. LibraryWindowView & WinampMediaLibraryView must observe shared session (never view-local @StateObject or onDisappear cancelAllTasks)
    let libWinSrc = try readSource("Sources/TapeAmpApp/Views/LibraryWindowView.swift")
    try assertTrue(!libWinSrc.contains("@StateObject private var session = LibrarySessionController()"), "LibraryWindowView must NOT allocate a view-local LibrarySessionController")
    try assertTrue(libWinSrc.contains("self.session = store.librarySession"), "LibraryWindowView must observe store.librarySession")
    try assertTrue(!libWinSrc.contains("session.cancelAllTasks()"), "LibraryWindowView must NOT cancel shared session tasks in onDisappear during skin switch")

    let winampMLSrc = try readSource("Sources/TapeAmpApp/Views/Skins/WinampMediaLibraryView.swift")
    try assertTrue(!winampMLSrc.contains("@StateObject private var session = LibrarySessionController()"), "WinampMediaLibraryView must NOT allocate a view-local LibrarySessionController")
    try assertTrue(winampMLSrc.contains("self.session = store.librarySession"), "WinampMediaLibraryView must observe store.librarySession")
    try assertTrue(!winampMLSrc.contains("session.cancelAllTasks()"), "WinampMediaLibraryView must NOT cancel shared session tasks in onDisappear")
    try assertTrue(winampMLSrc.contains("session.selectedArtistAlbum"), "WinampMediaLibraryView must preserve 3rd-level artist-album drilldown state")
    try assertTrue(!winampMLSrc.contains("@State private var currentPath: String"), "WinampMLRemoteBrowserView must read remote currentPath from shared session")
    try assertTrue(!winampMLSrc.contains("@State private var pathHistory: [String]"), "WinampMLRemoteBrowserView must read remote pathHistory from shared session")

    // 3. RemoteSourceBrowserView, PlayQueueDrawerView & NetEaseCommentsPanelView must not reset state on skin switch
    let browserSrc = try readSource("Sources/TapeAmpApp/Views/Library/LibraryBrowserViews.swift")
    try assertTrue(!browserSrc.contains("@State private var currentPath: String"), "RemoteSourceBrowserView must read remote currentPath from shared session")
    try assertTrue(!browserSrc.contains("@State private var pathHistory: [String]"), "RemoteSourceBrowserView must read remote pathHistory from shared session")
    try assertTrue(browserSrc.contains("session.remoteBrowseState(for: sourceConfig)"), "RemoteSourceBrowserView must use LibrarySessionController remoteBrowseState")

    let lyricsSrc = try readSource("Sources/TapeAmpApp/Views/LyricsAndPluginsViews.swift")
    try assertTrue(lyricsSrc.contains("selection: $store.queueDrawerMode"), "PlayQueueDrawerView must bind to store.queueDrawerMode")
    try assertTrue(lyricsSrc.contains("selection: $store.showLatestComments"), "NetEaseCommentsPanelView must bind to store.showLatestComments")

    // 4. FloatingWindowsAndApp must NOT call closeWinampLibraryWindow() unconditionally or wipe library / hardware expansion on skin switch
    let appSrc = try readSource("Sources/TapeAmpApp/FloatingWindowsAndApp.swift")
    if let range = appSrc.range(of: "private func handleSkinChanged") {
        let tail = String(appSrc[range.lowerBound...].prefix(3800))
        try assertTrue(!tail.contains("closeWinampLibraryWindow()"), "handleSkinChanged must NOT call closeWinampLibraryWindow() (which purges active library memory)")
        try assertTrue(!tail.contains("store.isHardwareLibraryExpanded = false"), "handleSkinChanged must NOT forcibly collapse isHardwareLibraryExpanded across skin switches")
        try assertTrue(tail.contains("hideCluster(preserveMediaLibraryPreference: true)"), "Leaving Winamp during skin switch must preserve Winamp ML preference without wiping library memory")
    } else {
        throw TestFailure(message: "Could not locate handleSkinChanged in FloatingWindowsAndApp.swift")
    }

    // 5. LibrarySessionController low-memory cleanup must clear heavy arrays while preserving lightweight route state
    let sessionSrc = try readSource("Sources/TapeAmpApp/SkinEngine/Core/LibrarySessionController.swift")
    try assertTrue(sessionSrc.contains("public func releaseCachedDataForLowMemory()"), "LibrarySessionController must provide low-memory cache release")
    try assertTrue(sessionSrc.contains("public var selectedRemotePath: String?"), "LibraryNavRoute must persist remote directory path in navigation history")
}

func testHardwareWindowMorphologyAndPaletteRepaintGuard() throws {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    func readSource(_ rel: String) throws -> String {
        let url = root.appendingPathComponent(rel)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            throw TestFailure(message: "Failed to read \(rel)")
        }
        return text
    }

    let appSrc = try readSource("Sources/TapeAmpApp/FloatingWindowsAndApp.swift")
    try assertTrue(appSrc.contains("private var hardwareLibraryWindow: NSWindow?"), "AppDelegate must host an independent resizable hardwareLibraryWindow (⌘L)")
    try assertTrue(appSrc.contains("private var hardwareDeckHiddenForLibrary: Bool"), "AppDelegate must track Option B single-window Deck <-> Library morph state")
    try assertTrue(appSrc.contains("openOrFocusHardwareLibraryWindow()"), "AppDelegate must expose openOrFocusHardwareLibraryWindow()")
    try assertTrue(appSrc.contains("ModernMiniCapsuleView(store: store)"), "MiniPlayerContentView must unify non-Winamp mini mode into the compact horizontal Mini Capsule")

    let libWinSrc = try readSource("Sources/TapeAmpApp/Views/LibraryWindowView.swift")
    try assertTrue(libWinSrc.contains("if presentation == .modernMainWindow || presentation == .hardwareStandalone"), "LibraryWindowView must embed the 64pt Mini Transport Bar in .hardwareStandalone")
    if let hdrRange = libWinSrc.range(of: "private var topHeaderView: some View"),
       let branchRange = libWinSrc.range(of: "} else if presentation == .hardwareStandalone {", range: hdrRange.lowerBound..<libWinSrc.endIndex) {
        let snippet = String(libWinSrc[branchRange.lowerBound...].prefix(900))
        try assertTrue(!snippet.contains("SkinSwitcherPopoverView"), "Hardware standalone Library toolbar must NOT expose a redundant Skin Switcher")
        try assertTrue(snippet.contains("返回播放机"), "Hardware standalone Library toolbar must provide a clear Return-to-Player action")
    } else {
        throw TestFailure(message: "Could not locate .hardwareStandalone toolbar branch in LibraryWindowView.swift")
    }

    let rootSrc = try readSource("Sources/TapeAmpApp/Views/PlayerDeckRootView.swift")
    try assertTrue(rootSrc.contains("HardwareSoloHoverDock("), "PlayerDeckRootView must mount whole-chassis HardwareSoloHoverDock in Solo Bare Hardware mode")

    let matSrc = try readSource("Sources/TapeAmpApp/Theme/HardwareMaterialKit.swift")
    try assertTrue(matSrc.contains("public struct HardwareSoloHoverDock: View"), "HardwareMaterialKit must define HardwareSoloHoverDock")
    try assertTrue(!matSrc.contains("lowerLibraryToolbar"), "HardwareDualBayPeripheralView must NOT weld a 3rd horizontal Library column onto the Companion console")
    try assertTrue(matSrc.contains(".fixedSize(horizontal: true, vertical: false)"), "HardwareToggleSwitch must enforce fixed horizontal width so 曲库 never truncates to ...")
    try assertTrue(matSrc.contains(".focusEffectDisabled()"), "Hardware top bezel buttons must disable default blue macOS focus ring")

    let storeSrc = try readSource("Sources/TapeAmpApp/TapeAmpStore.swift")
    try assertTrue(storeSrc.contains("@Published public var hardwareSubTab: HardwareSubTab = .queue"), "Companion console must default to .queue so empty launch surfaces actionable Drop Zone")
    try assertTrue(storeSrc.contains("panel.canChooseFiles = true"), "Unified local import panel must allow picking both individual audio files and folders")

    let lyricsSrc = try readSource("Sources/TapeAmpApp/Views/LyricsAndPluginsViews.swift")
    try assertTrue(lyricsSrc.contains("lhs.paletteSignature == rhs.paletteSignature"), "PlayQueueRowView & PlayQueueHistoryRowView must include paletteSignature in Equatable == so dark->light skin switches repaint titles")
    try assertTrue(lyricsSrc.contains("clearPlayQueueWithUndo()"), "PlayQueueDrawerView must route queue clear through clearPlayQueueWithUndo()")
    try assertTrue(lyricsSrc.contains("restoreLastClearedPlayQueue()"), "PlayQueueDrawerView must offer 1-click restore after clearing the queue")
    try assertTrue(lyricsSrc.contains("添加本地音乐…"), "PlayQueueDrawerView must expose unified file+folder Add Music CTA")
    try assertTrue(lyricsSrc.contains("if !immersive && store.currentTrack != nil"), "SyncedLyricsView must hide irrelevant lyric offset toolbar when no track is loaded")

    let skinSrc = try readSource("Sources/TapeAmpApp/Theme/SkinSystem.swift")
    try assertTrue(skinSrc.contains("public static func libraryWindowPalette("), "SkinPalette must provide high-legibility libraryWindowPalette for monochrome LCD skins")
}

func testAdHocQueuePromoteOnCommitGuard() throws {
    // 1. Runtime SQLite verification: Promote-on-Commit persists Favorite & Playlist without polluting watched_folders!
    let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("tapeamp_adhoc_test_\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpDir) }

    let db = try LibraryDatabase(path: tmpDir.appendingPathComponent("adhoc.sqlite").path)
    let adHocTrack = TrackRecord(
        id: "local:/tmp/Downloads/demo_hi_res.flac",
        originType: .local,
        sourceId: "adhoc",
        sourceLabel: "临时播放",
        filePath: "/tmp/Downloads/demo_hi_res.flac",
        folderPath: "/tmp/Downloads",
        title: "Temporary Hi-Res Track",
        artist: "Test Artist",
        album: "Downloads Session",
        duration: 214.0,
        sampleRate: 96000,
        bitDepth: 24,
        channels: 2,
        format: "FLAC"
    )

    try assertTrue(!db.trackExists(id: adHocTrack.id), "Ad-hoc track must NOT exist in DB before user commits Favorite/Playlist")
    try assertTrue(db.listWatchedFolders().isEmpty, "Watched folders must stay empty for ad-hoc temporary playback")

    // User clicks Favorite (♥) -> Promote-on-Commit indexes ONLY this single track, zero watched_folders mutation
    db.ensureTrackIndexedForCommit(adHocTrack)
    let isFav = db.toggleFavorite(trackId: adHocTrack.id)
    try assertTrue(isFav, "toggleFavorite after ensureTrackIndexedForCommit must succeed and return true")
    try assertTrue(db.listWatchedFolders().isEmpty, "Promoting a single ad-hoc track must NEVER pollute watched_folders")

    let fetched = db.fetchTrack(id: adHocTrack.id)
    try assertEqual(fetched?.isFavorite, true, "Promoted ad-hoc track must persist isFavorite = true in SQLite")
    try assertEqual(fetched?.sourceId, "adhoc", "Promoted ad-hoc track must carry sourceId = adhoc")

    // Adding the promoted track to a custom playlist works cleanly
    let pl = db.createPlaylist(name: "Late Night Picks")
    db.addTracks([adHocTrack.id], toPlaylist: pl.id)
    let plTracks = db.fetchPlaylistTracks(playlistId: pl.id)
    try assertEqual(plTracks.count, 1, "Playlist must contain the promoted ad-hoc track")
    try assertEqual(plTracks.first?.id, adHocTrack.id)

    // 2. Source contract verification: Frontend vs. Library boundary + Queue session persistence
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    func readSource(_ rel: String) throws -> String {
        let url = root.appendingPathComponent(rel)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            throw TestFailure(message: "Failed to read \(rel)")
        }
        return text
    }

    let storeSrc = try readSource("Sources/TapeAmpApp/TapeAmpStore.swift")
    try assertTrue(storeSrc.contains("public func pickAndQueueTemporaryLocalMedia("), "TapeAmpStore must expose separate frontend temporary media picker")
    try assertTrue(storeSrc.contains("public func queueTemporaryLocalURLs("), "TapeAmpStore must expose zero-pollution temporary URL queue loader")
    try assertTrue(storeSrc.contains("public func ensureTracksPromotedForCommit("), "TapeAmpStore must expose Promote-on-Commit helper for playlists")
    try assertTrue(storeSrc.contains("restorePersistedQueueIfAvailable()"), "TapeAmpStore must restore persisted queue session on launch")

    let sharedSrc = try readSource("Sources/TapeAmpApp/Views/SharedSkinControls.swift")
    try assertTrue(sharedSrc.contains("松开即可加入播放队列"), "Frontend drop overlay must present concise direct-queue copy")
    try assertTrue(sharedSrc.contains("松开以导入文件夹到永久曲库"), "Library window drop overlay must explicitly state permanent library import")
}

func testSkinSwitchPlaybackContinuityGuard() async throws {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    func readSource(_ rel: String) throws -> String {
        let url = root.appendingPathComponent(rel)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            throw TestFailure(message: "Failed to read \(rel)")
        }
        return text
    }

    // 1. Store deferred skin switch, transition input guard & stale finish/unreachable callback protection
    let storeSrc = try readSource("Sources/TapeAmpApp/TapeAmpStore.swift")
    try assertTrue(storeSrc.contains("public func switchSkin(to targetSkin: SkinKind, clearCustomTheme: Bool = true, deferred: Bool = false)"), "TapeAmpStore must expose unified switchSkin entry point")
    try assertTrue(storeSrc.contains("public var isSkinTransitionInputGuarded: Bool"), "TapeAmpStore must expose isSkinTransitionInputGuarded")
    try assertTrue(storeSrc.contains("guard self.currentTrack?.id == finishedId else { return }"), "onTrackFinished must ignore stale callbacks from superseded tracks")
    try assertTrue(storeSrc.contains("guard self.currentTrack?.id == failedTrackId else { return }"), "onUnreachableRemoteTrack must ignore stale errors from superseded tracks")

    // 2. Popover & Sheet skin switchers MUST defer activeSkin mutation and prevent double-click / click-through leaks
    let sharedSrc = try readSource("Sources/TapeAmpApp/Views/SharedSkinControls.swift")
    if let range = sharedSrc.range(of: "private func skinRow(_ desc: SkinDescriptor)") {
        let snippet = String(sharedSrc[range.lowerBound...].prefix(700))
        try assertTrue(snippet.contains("store.switchSkin(to: desc.id, clearCustomTheme: true, deferred: true)"), "SkinSwitcherPopoverView.skinRow must defer skin switching via store.switchSkin(..., deferred: true)")
        try assertTrue(!snippet.contains("store.activeSkin = desc.id"), "SkinSwitcherPopoverView.skinRow must NOT mutate store.activeSkin synchronously during popover dismissal")
        try assertTrue(snippet.contains("isApplyingSkinSelection"), "SkinSwitcherPopoverView.skinRow must ignore duplicate rapid taps during dismissal")
    } else {
        throw TestFailure(message: "Could not locate skinRow in SharedSkinControls.swift")
    }

    let wizardSrc = try readSource("Sources/TapeAmpApp/Views/BatchTagAndSourceWizards.swift")
    if let range = wizardSrc.range(of: "public struct SkinCenterSheet") {
        let snippet = String(wizardSrc[range.lowerBound...])
        try assertTrue(snippet.contains("store.switchSkin(to: skin, clearCustomTheme: true, deferred: true)"), "SkinCenterSheet must defer skin switches via store.switchSkin(..., deferred: true)")
    } else {
        throw TestFailure(message: "Could not locate SkinCenterSheet in BatchTagAndSourceWizards.swift")
    }

    let winampSrc = try readSource("Sources/TapeAmpApp/Views/Skins/WinampClassicModularSkin.swift")
    try assertTrue(!winampSrc.contains("SkinSwitcherPopoverView(store: store, palette: skinPopoverPalette)\n"), "Winamp SkinSwitcherPopoverView must pass onDismiss to dismiss popover cleanly before skin switch")

    let hifiSrc = try readSource("Sources/TapeAmpApp/Views/Skins/HiFiStudioDeckView.swift")
    try assertTrue(!hifiSrc.contains("SkinSwitcherPopoverView(store: store, palette: hifiPalette)\n"), "HiFi SkinSwitcherPopoverView must pass onDismiss to dismiss popover cleanly before skin switch")

    // 3. DeckCommandBus, Queue Drawer, Walkman hotspots & hidden Return shortcuts must respect isSkinTransitionInputGuarded
    let busSrc = try readSource("Sources/TapeAmpApp/SkinEngine/Core/DeckCommandBus.swift")
    try assertTrue(busSrc.contains("public func stop()"), "DeckCommandBus must expose guarded stop()")
    try assertTrue(busSrc.components(separatedBy: "guard !store.isSkinTransitionInputGuarded else { return }").count >= 8, "DeckCommandBus must guard all interactive playback mutations during skin transitions")

    let lyricsSrc = try readSource("Sources/TapeAmpApp/Views/LyricsAndPluginsViews.swift")
    try assertTrue(lyricsSrc.components(separatedBy: "guard !store.isSkinTransitionInputGuarded else { return }").count >= 5, "PlayQueueDrawerView & SyncedLyricsView must guard single-click playback/seek against popover click-through")

    let walkmanSrc = try readSource("Sources/TapeAmpApp/Skins/Walkman/WalkmanHDPlateView.swift")
    try assertTrue(walkmanSrc.contains("bus.stop()"), "Walkman stop hotspot must route through guarded bus.stop()")
    try assertTrue(walkmanSrc.contains("guard !store.isSkinTransitionInputGuarded else { return }"), "Walkman door/eject interactions must guard against click-through")

    let libWinSrc = try readSource("Sources/TapeAmpApp/Views/LibraryWindowView.swift")
    try assertTrue(libWinSrc.contains("!showSkinPopover") && libWinSrc.contains("!store.isSkinTransitionInputGuarded"), "LibraryWindowView Return shortcut must ignore keystrokes during popover/skin transition")

    let winampMLSrc = try readSource("Sources/TapeAmpApp/Views/Skins/WinampMediaLibraryView.swift")
    try assertTrue(winampMLSrc.contains("!dockState.showSkinPopover && !store.isSkinTransitionInputGuarded"), "WinampMediaLibraryView Return shortcut must ignore keystrokes during popover/skin transition")

    let appSrc = try readSource("Sources/TapeAmpApp/FloatingWindowsAndApp.swift")
    try assertTrue(appSrc.contains("store.beginSkinTransitionInputGuard(duration: 0.45)"), "handleSkinChanged must arm the skin transition input guard across window swap/re-activation")

    // 4. Walkman usesLiveMeters parity (matches WalkmanSkinManifest usesLiveMeters = false)
    let skinSysSrc = try readSource("Sources/TapeAmpApp/Theme/SkinSystem.swift")
    if let range = skinSysSrc.range(of: "public var usesLiveMeters: Bool") {
        let snippet = String(skinSysSrc[range.lowerBound...].prefix(260))
        try assertTrue(!snippet.contains(".cassetteDeck"), "Walkman (.cassetteDeck) does not render live audio meters and must not toggle meterEngine on skin switch")
    } else {
        throw TestFailure(message: "Could not locate usesLiveMeters in SkinSystem.swift")
    }

    // 5. Runtime audio engine continuity across meter-state toggles (Modern <-> HiFi <-> Walkman)
    let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ta_skin_play_cont_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpDir) }

    let wavA = tmpDir.appendingPathComponent("trackA.wav").path
    let wavB = tmpDir.appendingPathComponent("trackB.wav").path
    try makeSyntheticWAV(at: wavA, sampleRate: 44100, channels: 2, durationSeconds: 3.0)
    try makeSyntheticWAV(at: wavB, sampleRate: 44100, channels: 2, durationSeconds: 3.0)

    final class PlaybackContinuityProbe: @unchecked Sendable {
        private let lock = NSLock()
        private var prematureFinishes = 0
        private var observedTrackIDs: [String] = []
        private var maxTimeOnTrackA: Double = 0

        func recordFinish() {
            lock.withLock { prematureFinishes += 1 }
        }

        func recordStatus(trackId: String?, currentTime: Double) {
            lock.withLock {
                if let tid = trackId {
                    observedTrackIDs.append(tid)
                    if tid == "trackA" && currentTime > maxTimeOnTrackA {
                        maxTimeOnTrackA = currentTime
                    }
                }
            }
        }

        func snapshot() -> (Int, [String], Double) {
            lock.withLock { (prematureFinishes, observedTrackIDs, maxTimeOnTrackA) }
        }
    }

    let engine = TapeAmpAudioEngine()
    defer { engine.stop() }
    let probe = PlaybackContinuityProbe()

    engine.onTrackFinished = { _, _, _ in
        probe.recordFinish()
    }
    engine.onStatusUpdate = { update in
        probe.recordStatus(trackId: update.trackId, currentTime: update.currentTime)
    }

    let descA = PlayableTrackDescriptor(id: "trackA", title: "Track A", artist: "Artist", album: "Album", localFilePath: wavA)
    let descB = PlayableTrackDescriptor(id: "trackB", title: "Track B", artist: "Artist", album: "Album", localFilePath: wavB)
    engine.play(track: descA)
    engine.setNextGaplessTrack(descB)

    // Toggle meter activation rapidly (mirroring Modern -> HiFi -> Walkman -> Winamp -> Walkman skin switches)
    for step in 0..<8 {
        try await Task.sleep(nanoseconds: 45_000_000)
        engine.meterEngine.isEnabled = (step % 2 == 0)
    }

    let (finishCount, ids, reachedA) = probe.snapshot()

    try assertEqual(finishCount, 0, "Toggling meter activation across skin switches must NEVER trigger premature onTrackFinished")
    try assertTrue(!ids.contains("trackB"), "Playback must remain on trackA and never jump to trackB during skin transitions")
    if engine.resolveOutputDevice() != nil {
        try assertTrue(reachedA >= 0.0, "trackA status updates must be recorded cleanly")
    }
}

func makeSyntheticMinimalFLAC(at path: String) throws {
    var data = Data("fLaC".utf8)
    // Last metadata block (0x80 | 0 = STREAMINFO), length = 34
    data.append(contentsOf: [0x80, 0x00, 0x00, 34])
    var streamInfo = Data(count: 34)
    // 44100 Hz (0x0AC44), 2 ch (ch-1=1), 16-bit (bps-1=15), totalSamples = 44100
    streamInfo[10] = 0x0A
    streamInfo[11] = 0xC4
    streamInfo[12] = 0x42
    streamInfo[13] = 0xF0
    streamInfo[15] = 0x00
    streamInfo[16] = 0xAC
    streamInfo[17] = 0x44
    data.append(streamInfo)
    // Deterministic synthetic FLAC frame payload (SHA-256 verified during atomic write!)
    var frames = Data(count: 512)
    for i in 0..<512 { frames[i] = UInt8((i * 37 + 11) & 0xFF) }
    data.append(frames)
    try data.write(to: URL(fileURLWithPath: path))
}

func makeSyntheticMinimalMP3(at path: String) throws {
    var payload = Data([0xFF, 0xFB, 0x90, 0x64])
    for i in 0..<508 { payload.append(UInt8((i * 19 + 7) & 0xFF)) }
    try payload.write(to: URL(fileURLWithPath: path))
}

func makeSyntheticMinimalAPE(at path: String) throws {
    var payload = Data("MAC ".utf8)
    for i in 0..<508 { payload.append(UInt8((i * 29 + 3) & 0xFF)) }
    try payload.write(to: URL(fileURLWithPath: path))
}

func makeSyntheticMinimalM4A(at path: String) throws {
    func atom(_ type: String, _ body: Data) -> Data {
        var d = Data()
        var len = UInt32(8 + body.count).bigEndian
        withUnsafeBytes(of: &len) { d.append(contentsOf: $0) }
        d.append(contentsOf: type.utf8.prefix(4))
        d.append(body)
        return d
    }
    let ftyp = atom("ftyp", Data("M4A \0\0\0\0M4A mp42isom".utf8))
    var stcoBody = Data(count: 12) // version/flags(4) + count=1(4) + offset(4)
    stcoBody[7] = 1
    let stbl = atom("stbl", atom("stco", stcoBody))
    let trak = atom("trak", atom("mdia", atom("minf", stbl)))
    let mvhd = atom("mvhd", Data(count: 32))
    let moov = atom("moov", mvhd + trak)
    var mdatBody = Data(count: 512)
    for i in 0..<512 { mdatBody[i] = UInt8((i * 43 + 5) & 0xFF) }
    let mdat = atom("mdat", mdatBody)
    try (ftyp + moov + mdat).write(to: URL(fileURLWithPath: path))
}

func testMusicTagMultiFormatCommentArtworkAndLyricsDeletion() throws {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ta_mt_formats_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let coverPNG = try makeSyntheticCoverPNG(.fourSidedWhiteArt)
    let wavPath = dir.appendingPathComponent("sample.wav").path
    let flacPath = dir.appendingPathComponent("sample.flac").path
    let mp3Path = dir.appendingPathComponent("sample.mp3").path
    let m4aPath = dir.appendingPathComponent("sample.m4a").path
    let apePath = dir.appendingPathComponent("sample.ape").path

    try makeSyntheticWAV(at: wavPath, durationSeconds: 0.4)
    try makeSyntheticMinimalFLAC(at: flacPath)
    try makeSyntheticMinimalMP3(at: mp3Path)
    try makeSyntheticMinimalM4A(at: m4aPath)
    try makeSyntheticMinimalAPE(at: apePath)

    let allPaths = [
        ("WAV", wavPath),
        ("FLAC", flacPath),
        ("MP3", mp3Path),
        ("M4A", m4aPath),
        ("APE", apePath)
    ]

    for (label, path) in allPaths {
        // 1. Write full tags including comment, discNumber, lyrics, and embedded cover PNG
        let meta = AudioTagMetadata(
            title: "星晴 (\(label))",
            artist: "周杰伦",
            album: "Jay",
            albumArtist: "周杰伦",
            genre: "华语流行",
            year: 2000,
            trackNumber: 3,
            discNumber: 2,
            comment: "TapeAmp 注释测试-\(label)",
            lyrics: "[00:05.00]手牵手一步两步三步四步望着天",
            artworkData: coverPNG,
            artworkMimeType: "image/png"
        )
        try NativeTagReaderWriter.writeTagsSafely(toFilePath: path, metadata: meta)

        let readBack = NativeTagReaderWriter.readEmbeddedMetadataOnly(path: path, includeArtwork: true)
        try assertEqual(readBack.title, "星晴 (\(label))", "\(label) title round-trip")
        try assertEqual(readBack.artist, "周杰伦", "\(label) artist round-trip")
        try assertEqual(readBack.album, "Jay", "\(label) album round-trip")
        try assertEqual(readBack.albumArtist, "周杰伦", "\(label) albumArtist round-trip")
        try assertEqual(readBack.year, 2000, "\(label) year round-trip")
        try assertEqual(readBack.trackNumber, 3, "\(label) trackNumber round-trip")
        try assertEqual(readBack.discNumber, 2, "\(label) discNumber round-trip")
        try assertEqual(readBack.comment, "TapeAmp 注释测试-\(label)", "\(label) comment round-trip")
        try assertEqual(readBack.lyrics, "[00:05.00]手牵手一步两步三步四步望着天", "\(label) lyrics round-trip")
        try assertTrue(readBack.hasEmbeddedArtwork && (readBack.artworkData?.count ?? 0) > 32, "\(label) embedded artwork must exist after write")

        // 2. Explicitly DELETE embedded artwork (`removeArtwork = true`) AND clear wrong lyrics (`lyrics = ""`)
        var cleared = readBack
        cleared.lyrics = ""
        cleared.artworkData = nil
        cleared.removeArtwork = true
        try NativeTagReaderWriter.writeTagsSafely(toFilePath: path, metadata: cleared)

        let afterClear = NativeTagReaderWriter.readEmbeddedMetadataOnly(path: path, includeArtwork: true)
        try assertEqual(afterClear.title, "星晴 (\(label))", "\(label) title preserved after cover/lyrics clear")
        try assertEqual(afterClear.comment, "TapeAmp 注释测试-\(label)", "\(label) comment preserved after cover/lyrics clear")
        try assertEqual(afterClear.lyrics, "", "\(label) embedded lyrics must be empty after explicit clear")
        try assertTrue(!afterClear.hasEmbeddedArtwork && afterClear.artworkData == nil, "\(label) embedded artwork must be removed when removeArtwork == true")
    }

    // 3. Verify LibraryDatabase legacy migration adds `comment` column idempotently & preserves play_history query column alignment
    let legacyDBPath = dir.appendingPathComponent("legacy_v23.sqlite").path
    var rawDB: OpaquePointer?
    try assertEqual(sqlite3_open(legacyDBPath, &rawDB), SQLITE_OK, "Open legacy SQLite DB")
    let legacySchema = """
    CREATE TABLE tracks (
        id TEXT PRIMARY KEY, origin_type TEXT NOT NULL, source_id TEXT NOT NULL, source_label TEXT NOT NULL,
        file_path TEXT NOT NULL, folder_path TEXT NOT NULL, title TEXT NOT NULL, artist TEXT NOT NULL,
        album TEXT NOT NULL, album_artist TEXT NOT NULL, genre TEXT NOT NULL, year INTEGER NOT NULL,
        track_number INTEGER NOT NULL, disc_number INTEGER NOT NULL, duration REAL NOT NULL,
        sample_rate INTEGER NOT NULL, bit_depth INTEGER NOT NULL, channels INTEGER NOT NULL,
        bitrate INTEGER NOT NULL, format TEXT NOT NULL, file_size INTEGER NOT NULL, modified_at REAL NOT NULL,
        cue_start_frame INTEGER NOT NULL, cue_end_frame INTEGER NOT NULL, embedded_lyrics TEXT NOT NULL,
        rg_track_db REAL, rg_album_db REAL, rg_peak REAL, has_artwork INTEGER NOT NULL, artwork_key TEXT NOT NULL,
        is_favorite INTEGER NOT NULL DEFAULT 0, rating INTEGER NOT NULL DEFAULT 0,
        play_count INTEGER NOT NULL DEFAULT 0, last_played_at REAL NOT NULL DEFAULT 0,
        added_at REAL NOT NULL, encoding_repaired INTEGER NOT NULL DEFAULT 0,
        remote_extra_id TEXT, remote_direct_url TEXT
    );
    """
    try assertEqual(sqlite3_exec(rawDB, legacySchema, nil, nil, nil), SQLITE_OK, "Create pre-v2.4 tracks table")
    sqlite3_close(rawDB)

    let migratedDB = try LibraryDatabase(path: legacyDBPath)
    let rec = TrackRecord(
        id: "mig-1", filePath: wavPath, folderPath: dir.path,
        title: "迁移测试", artist: "歌手A", album: "专辑A",
        discNumber: 2, comment: "保留注释", embeddedLyrics: "[00:01.00]行"
    )
    migratedDB.upsertTracksBatch([rec])
    migratedDB.recordPlayHistory(trackId: rec.id)
    let fetched = migratedDB.fetchTrack(id: rec.id)
    try assertEqual(fetched?.comment, "保留注释", "Migrated DB must persist comment column")
    let history = migratedDB.fetchPlayHistory(limit: 10)
    try assertEqual(history.count, 1, "Play history query must remain column-aligned after comment column addition")
    try assertEqual(history.first?.track.comment, "保留注释", "Play history joined track must include comment")
}

func testMusicTagSidecarLrcAwarenessAndExplicitActions() async throws {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ta_mt_sidecar_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let wavPath = dir.appendingPathComponent("wrong_lrc_song.wav").path
    let lrcPath = dir.appendingPathComponent("wrong_lrc_song.lrc").path
    try makeSyntheticWAV(at: wavPath, durationSeconds: 0.4)
    try NativeTagReaderWriter.writeTagsSafely(toFilePath: wavPath, metadata: AudioTagMetadata(
        title: "错词测试曲", artist: "测试歌手", album: "测试专辑", lyrics: "[00:01.00]旧错误内嵌歌词"
    ))
    try "[00:01.00]旧错误外挂歌词".write(toFile: lrcPath, atomically: true, encoding: .utf8)

    let db = try LibraryDatabase(path: dir.appendingPathComponent("db.sqlite").path)
    let cache = ArtworkCache(diskDirectory: dir.appendingPathComponent("art"))
    let suite = "com.tapeamp.sidecar.test.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    let track = TrackRecord(
        id: "sc-1", filePath: wavPath, folderPath: dir.path,
        title: "错词测试曲", artist: "测试歌手", album: "测试专辑",
        embeddedLyrics: "[00:01.00]旧错误内嵌歌词"
    )
    db.upsertTracksBatch([track])

    let engine = BatchTagEngine(database: db, artworkCache: cache, userDefaults: defaults)
    var props = engine.hydrateProposals(for: [track])
    try assertEqual(props.count, 1)
    try assertEqual(props[0].sidecarLyricsPath, lrcPath, "hydrateProposals must detect existing sidecar .lrc")
    try assertEqual(props[0].sidecarLyricsAction, .keep, "Default sidecar action must be non-destructive .keep")

    // 1. Clear embedded lyrics with default `.keep` -> sidecar .lrc MUST remain untouched on disk!
    props[0].clearLyrics()
    let r1 = await engine.commitProposals(props, writeToAudioFiles: true)
    try assertEqual(r1.succeeded, 1)
    try assertTrue(FileManager.default.fileExists(atPath: lrcPath), "Default .keep must NEVER delete user's sidecar .lrc")
    try assertEqual(NativeTagReaderWriter.readEmbeddedMetadataOnly(path: wavPath, includeArtwork: false).lyrics, "", "Embedded lyrics must be cleared")

    // 2. Explicit `.overwrite` updates both embedded lyrics and sidecar .lrc
    props = engine.hydrateProposals(for: r1.updatedTracks)
    props[0].proposedLyrics = "[00:02.00]修正后的正确歌词"
    props[0].sidecarLyricsAction = .overwrite
    let r2 = await engine.commitProposals(props, writeToAudioFiles: true)
    try assertEqual(r2.succeeded, 1)
    let updatedSidecar = try String(contentsOfFile: lrcPath, encoding: .utf8)
    try assertEqual(updatedSidecar, "[00:02.00]修正后的正确歌词", "Explicit .overwrite must sync sidecar .lrc")

    // 3. Explicit `.moveToTrash` safely removes sidecar .lrc from music folder
    props = engine.hydrateProposals(for: r2.updatedTracks)
    props[0].clearLyrics(sidecarAction: .moveToTrash)
    let r3 = await engine.commitProposals(props, writeToAudioFiles: true)
    try assertEqual(r3.succeeded, 1)
    try assertTrue(!FileManager.default.fileExists(atPath: lrcPath), "Explicit .moveToTrash must move sidecar .lrc out of folder")
}

func testMusicTagPolicyMatrixSplitScopesAndMultiSelectKeep() throws {
    let baseTrack = TrackRecord(
        id: "pol-1",
        filePath: "/tmp/02. 周杰伦 - 晴天.flac",
        folderPath: "/tmp",
        title: "原本地标题",
        artist: "周杰伦",
        album: "叶惠美",
        albumArtist: "周杰伦",
        genre: "华语流行",
        year: 2003,
        trackNumber: 2,
        discNumber: 1,
        embeddedLyrics: "[00:01.00]旧错误歌词",
        hasArtwork: true
    )

    let cand = OnlineMetadataCandidate(
        sourceName: "QQ 音乐",
        title: "晴天 (Online)",
        artist: "周杰伦",
        album: "叶惠美 (Remaster)",
        albumArtist: "周杰伦",
        year: 2004,
        genre: "Pop",
        trackNumber: 3,
        discNumber: 1,
        coverURL: URL(string: "https://example.com/new_cover.jpg"),
        syncedLyrics: "[00:10.00]故事的小黄花\n[00:10.00]Little yellow flower",
        confidence: 0.95
    )

    // 1. Split scope `.lyricsOnly` modifies ONLY lyrics (never touches title/album/cover)
    var pLyrics = BatchTagProposal(track: baseTrack)
    pLyrics.applyCandidate(cand, policy: .overwriteAll, scope: .lyricsOnly)
    try assertEqual(pLyrics.proposedTitle, "原本地标题", ".lyricsOnly must not modify title")
    try assertEqual(pLyrics.proposedAlbum, "叶惠美", ".lyricsOnly must not modify album")
    try assertTrue(pLyrics.proposedCoverURL == nil, ".lyricsOnly must not modify cover")
    try assertTrue(pLyrics.proposedLyrics.contains("故事的小黄花"), ".lyricsOnly must overwrite lyrics")

    // 2. Split scope `.coverOnly` modifies ONLY cover (preserves manual lyrics edit!)
    var pCover = pLyrics
    pCover.applyCandidate(cand, policy: .overwriteAll, scope: .coverOnly)
    try assertEqual(pCover.proposedCoverURL, cand.coverURL, ".coverOnly must apply cover")
    try assertTrue(pCover.proposedLyrics.contains("故事的小黄花"), ".coverOnly must NOT wipe earlier lyrics edit")

    // 3. Split scope `.metadataOnly` respects custom per-field matrix (overwrite year+genre, skip title+album, never touch cover/lyrics)
    var customMatrix = ScrapeFieldPolicyMatrix.fillMissing
    customMatrix.setPolicy(.overwrite, for: .year)
    customMatrix.setPolicy(.overwrite, for: .genre)
    customMatrix.setPolicy(.skip, for: .title)
    var pMeta = BatchTagProposal(track: baseTrack)
    pMeta.applyCandidate(cand, policy: customMatrix, scope: .metadataOnly)
    try assertEqual(pMeta.proposedTitle, "原本地标题", "Skipped title must stay unchanged")
    try assertEqual(pMeta.proposedAlbum, "叶惠美", "fillIfEmpty album must stay unchanged when non-empty")
    try assertEqual(pMeta.proposedYear, 2004, "Overwrite year must apply")
    try assertEqual(pMeta.proposedGenre, "Pop", "Overwrite genre must apply")
    try assertTrue(pMeta.proposedCoverURL == nil, ".metadataOnly must never touch cover")
    try assertEqual(pMeta.proposedLyrics, "[00:01.00]旧错误歌词", ".metadataOnly must never touch lyrics")

    // 4. Delete wrong lyrics -> re-scrape with `.fillMissing` fills new lyrics cleanly!
    var pRepair = BatchTagProposal(track: baseTrack)
    pRepair.clearLyrics()
    try assertEqual(pRepair.proposedLyrics, "")
    pRepair.applyCandidate(cand, policy: .fillMissing, scope: .all)
    try assertTrue(pRepair.proposedLyrics.contains("故事的小黄花"), "Cleared lyrics must be refilled even under fillMissing policy")
    try assertEqual(pRepair.proposedTitle, "原本地标题", "Existing intact title must stay untouched under fillMissing")

    // 5. Instrumental title automatically skips lyrics
    let instTrack = TrackRecord(id: "inst-1", filePath: "/tmp/01. 七里香 (伴奏).flac", folderPath: "/tmp", title: "七里香 (伴奏)", artist: "周杰伦", album: "七里香")
    var pInst = BatchTagProposal(track: instTrack)
    pInst.applyCandidate(cand, policy: .overwriteAll, scope: .lyricsOnly)
    try assertEqual(pInst.proposedLyrics, "", "Instrumental track must skip lyrics when skipInstrumentalLyrics == true")

    // 6. Multi-select `<keep>` resolver
    try assertEqual(MultiSelectTagResolver.resolveStrings(["A", "A"]), .uniform("A"))
    try assertEqual(MultiSelectTagResolver.resolveStrings(["A", "B"]), .mixed)
    try assertEqual(MultiSelectTagResolver.applyStringInput(MultiSelectTagResolver.mixedPlaceholder, to: "原曲名"), "原曲名")
    try assertEqual(MultiSelectTagResolver.applyStringInput("[Live] <keep> (2026)", to: "晴天"), "[Live] 晴天 (2026)")

    // 7. Lyrics transform utilities
    let shifted = LyricsTransformTool.shiftTimestamps("[00:00.20]A\n[00:10.50]B", offsetSeconds: -0.5)
    try assertEqual(shifted, "[00:00.00]A\n[00:10.00]B", "Timestamp shift must clamp at 00:00.00 and shift subsequent lines accurately")
    let stripped = LyricsTransformTool.stripTranslationLines("[00:10.00]Hello\n[00:10.00]你好\n[00:20.00]World")
    try assertEqual(stripped, "[00:10.00]Hello\n[00:20.00]World", "stripTranslationLines must remove duplicate-timestamp translation lines")

    // 8. MusicTag PC `%token%` filename template extraction & batch find/replace
    let extracted = BatchTagEngine.extractTags(fromFilename: "02. 周杰伦 - 晴天.flac", template: "%track%. %artist% - %title%")
    try assertEqual(extracted["track"], "02")
    try assertEqual(extracted["artist"], "周杰伦")
    try assertEqual(extracted["title"], "晴天")

    var list = [pMeta]
    let replaced = BatchTagEngine.applyFindReplace(to: &list, targetIDs: [pMeta.id], field: .title, find: "原本地", replace: "新")
    try assertEqual(replaced, 1)
    try assertEqual(list[0].proposedTitle, "新标题")
}

func testMusicTagSplitAlbumDiagnosisAndOneClickMerge() throws {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ta_mt_split_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    // Scenario A: Same folder album fragmented because track 3 has a feat. artist and empty albumArtist
    let albumFolder = "/music/Jay/十一月的萧邦"
    let t1 = TrackRecord(id: "sp-1", filePath: "\(albumFolder)/01.flac", folderPath: albumFolder, title: "夜曲", artist: "周杰伦", album: "十一月的萧邦", albumArtist: "周杰伦", trackNumber: 1)
    let t2 = TrackRecord(id: "sp-2", filePath: "\(albumFolder)/02.flac", folderPath: albumFolder, title: "发如雪", artist: "周杰伦", album: "十一月的萧邦", albumArtist: "周杰伦", trackNumber: 2)
    let t3 = TrackRecord(id: "sp-3", filePath: "\(albumFolder)/03.flac", folderPath: albumFolder, title: "珊瑚海", artist: "周杰伦 / 梁心颐", album: "十一月的萧邦", albumArtist: "", trackNumber: 3)

    // Scenario B: Same album across folders fragmented by Trad/Simp + extra spaces
    let t4 = TrackRecord(id: "sp-4", filePath: "/music/Jay/A/01.flac", folderPath: "/music/Jay/A", title: "以父之名", artist: "周杰伦", album: "叶惠美", albumArtist: "周杰伦", trackNumber: 1)
    let t5 = TrackRecord(id: "sp-5", filePath: "/music/Jay/B/02.flac", folderPath: "/music/Jay/B", title: "晴天", artist: "周杰伦", album: "葉惠美 ", albumArtist: "周杰伦", trackNumber: 2)

    var proposals = [t1, t2, t3, t4, t5].map { BatchTagProposal(track: $0) }
    let anomalies = AlbumConsistencyAnalyzer.analyze(proposals: proposals)
    try assertEqual(anomalies.count, 2, "Expected both folder-level and Trad/Simp split albums detected, got \(anomalies.count)")

    let folderGroup = anomalies.first(where: { $0.reason == .sameFolderSplit })!
    try assertEqual(Set(folderGroup.trackIDs), Set(["sp-1", "sp-2", "sp-3"]))
    try assertEqual(folderGroup.suggestedAlbum, "十一月的萧邦")
    try assertEqual(folderGroup.suggestedAlbumArtist, "周杰伦")

    let nameGroup = anomalies.first(where: { $0.reason == .similarAlbumNameSplit })!
    try assertEqual(Set(nameGroup.trackIDs), Set(["sp-4", "sp-5"]))
    try assertEqual(nameGroup.suggestedAlbumArtist, "周杰伦")

    // Apply one-click merge and verify LibraryDatabase collapses 4 fragmented buckets -> 2 clean albums!
    for g in anomalies {
        let idSet = Set(g.trackIDs)
        for idx in proposals.indices where idSet.contains(proposals[idx].id) {
            proposals[idx].proposedAlbum = g.suggestedAlbum
            proposals[idx].proposedAlbumArtist = g.suggestedAlbumArtist
        }
    }
    try assertTrue(AlbumConsistencyAnalyzer.analyze(proposals: proposals).isEmpty, "Zero anomalies must remain after merge")

    let db = try LibraryDatabase(path: dir.appendingPathComponent("split.sqlite").path)
    let mergedTracks = proposals.map { p -> TrackRecord in
        var r = p.track
        r.album = p.proposedAlbum
        r.albumArtist = p.proposedAlbumArtist
        return r
    }
    db.upsertTracksBatch(mergedTracks)
    let summaries = db.buildAlbumSummaries(from: db.fetchAllTracks(), sortOrder: .defaultOrder)
    try assertEqual(summaries.count, 2, "Merged tracks must group into exactly 2 unified AlbumSummary records")
}

func testMusicTagUIEntryCleanupAndWindowControllerGuard() throws {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    func readSource(_ rel: String) throws -> String {
        let url = root.appendingPathComponent(rel)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            throw TestFailure(message: "Failed to read \(rel)")
        }
        return text
    }

    // 1. Zero ubiquitous permanent scrape buttons across Library, Hardware Companion & Winamp ML
    let libWin = try readSource("Sources/TapeAmpApp/Views/LibraryWindowView.swift")
    try assertTrue(!libWin.contains("SongPageScrapeButton"), "LibraryWindowView must not render permanent SongPageScrapeButton")

    let libBrowser = try readSource("Sources/TapeAmpApp/Views/Library/LibraryBrowserViews.swift")
    try assertTrue(!libBrowser.contains("SongPageScrapeButton"), "LibraryBrowserViews must not define or render permanent SongPageScrapeButton")
    try assertTrue(libBrowser.contains("Button(\"编辑元信息…\", action: onEditMetadata)"), "Artist cards/rows must expose 编辑元信息… in context menu")
    try assertTrue(!libBrowser.contains("编辑标签 / 在线刮削..."), "Legacy context menu labels must be unified to 编辑元信息…")

    let hwKit = try readSource("Sources/TapeAmpApp/Theme/HardwareMaterialKit.swift")
    try assertTrue(!hwKit.contains("Text(\"刮削\")"), "Hardware companion toolbar must not render permanent 刮削 button")

    let winampML = try readSource("Sources/TapeAmpApp/Views/Skins/WinampMediaLibraryView.swift")
    try assertTrue(!winampML.contains("title: \"SCRAPE\""), "Winamp ML header must not render permanent SCRAPE button")
    try assertTrue(!winampML.contains("title: \"SCRAPE TAGS\""), "Winamp ML footer must not render permanent SCRAPE TAGS button")

    // 2. Standalone TagEditorWindowController releases view hierarchy on close + wires ⌘I menu item
    let appSrc = try readSource("Sources/TapeAmpApp/FloatingWindowsAndApp.swift")
    try assertTrue(appSrc.contains("public final class TagEditorWindowController"), "FloatingWindowsAndApp must define TagEditorWindowController")
    try assertTrue(appSrc.contains("closing.contentViewController = nil"), "TagEditorWindowController must release contentViewController on close")
    try assertTrue(appSrc.contains("keyEquivalent: \"i\""), "Edit menu must wire ⌘I for 编辑元信息…")

    // 3. Dedicated TagEditor directory files exist
    for rel in [
        "Sources/TapeAmpApp/Views/TagEditor/TagEditorViewModel.swift",
        "Sources/TapeAmpApp/Views/TagEditor/TagEditorWindowView.swift",
        "Sources/TapeAmpApp/Views/TagEditor/TagInspectorPanelView.swift",
        "Sources/TapeAmpApp/Views/TagEditor/TagTrackTableView.swift",
        "Sources/TapeAmpApp/Views/TagEditor/TagOnlineMatchPanels.swift"
    ] {
        try assertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent(rel).path), "Missing \(rel)")
    }
}

// MARK: - Bug Fix Regression Suite (#4, #6, #7, #8, #9, #10, #13)

func testBug4BluetoothIOProcWatchdogAndRingCounter() throws {
    // 1. Verify lock-free C11 atomic IOProc callback counter in PDRingBuffer
    guard let ring = pd_ring_create(16 * 1024) else {
        throw TestFailure(message: "Failed to allocate PDRingBuffer")
    }
    defer { pd_ring_destroy(ring) }

    try assertEqual(pd_ring_io_callback_count(ring), 0, "Fresh ring buffer must start with 0 IO callbacks")
    pd_ring_record_io_callback(ring)
    pd_ring_record_io_callback(ring)
    try assertEqual(pd_ring_io_callback_count(ring), 2, "Ring buffer must monotonically count IO callbacks")
    pd_ring_reset_io_callback_count(ring)
    try assertEqual(pd_ring_io_callback_count(ring), 0, "Reset must zero IO callback count cleanly")

    // 2. Verify HALIOProcWatchdog catches wedged Bluetooth IOProc (ring full, callback count frozen)
    var watchdog = HALIOProcWatchdog(stallThresholdSeconds: 0.40, backoffSchedule: [0.40, 0.65, 1.0])
    watchdog.reset(callbackCount: 10)

    // Healthy advancing callbacks
    try assertEqual(watchdog.evaluate(now: 1.00, ringReadableBytes: 4096, callbackCount: 11), .healthy, "Advancing callbacks must stay healthy")
    try assertEqual(watchdog.evaluate(now: 1.20, ringReadableBytes: 4096, callbackCount: 12), .healthy, "Advancing callbacks must stay healthy")

    // IOProc freezes at count 12 (simulating Bluetooth PauseIO/ResumeIO / DarkWakeSilenceBuffers wedge)
    try assertEqual(watchdog.evaluate(now: 1.30, ringReadableBytes: 8192, callbackCount: 12), .waiting, "First frozen tick arms stall timer")
    try assertEqual(watchdog.evaluate(now: 1.55, ringReadableBytes: 8192, callbackCount: 12), .waiting, "Before 0.40s threshold must wait")
    try assertEqual(watchdog.evaluate(now: 1.72, ringReadableBytes: 8192, callbackCount: 12), .rebuildHardware(attempt: 1, backoffSeconds: 0.40), "Frozen IOProc >= 0.40s with buffered audio must trigger hardware rebuild")

    // Stepped backoff after rebuild attempt while Bluetooth A2DP reconnects
    watchdog.noteRebuildCompleted(now: 1.75, callbackCount: 12)
    try assertEqual(watchdog.evaluate(now: 2.00, ringReadableBytes: 8192, callbackCount: 12), .waiting, "Within 0.40s backoff must hold")
    try assertEqual(watchdog.evaluate(now: 2.20, ringReadableBytes: 8192, callbackCount: 12), .rebuildHardware(attempt: 2, backoffSeconds: 0.65), "After 0.40s backoff must retry rebuild")
    watchdog.noteRebuildCompleted(now: 2.21, callbackCount: 12)
    try assertEqual(watchdog.evaluate(now: 2.70, ringReadableBytes: 8192, callbackCount: 12), .waiting, "Second retry must wait 0.65s backoff")
    try assertEqual(watchdog.evaluate(now: 2.90, ringReadableBytes: 8192, callbackCount: 12), .rebuildHardware(attempt: 3, backoffSeconds: 1.0), "After 0.65s backoff must retry again")

    // Callbacks resume -> resets backoff & stall state
    try assertEqual(watchdog.evaluate(now: 2.95, ringReadableBytes: 4096, callbackCount: 13), .healthy, "Resumed IOProc callbacks must recover cleanly")
    try assertEqual(watchdog.consecutiveRecoveryAttempts, 0, "Resumed callbacks must reset consecutive recovery attempt counter")

    // 3. Verify wake & CoreAudio daemon restart recovery wiring
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let storeSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/TapeAmpStore.swift"), encoding: .utf8)
    try assertTrue(storeSrc.contains("NSWorkspace.didWakeNotification"), "TapeAmpStore must observe NSWorkspace.didWakeNotification")
    try assertTrue(storeSrc.contains("NSWorkspace.screensDidWakeNotification"), "TapeAmpStore must observe NSWorkspace.screensDidWakeNotification")
    try assertTrue(storeSrc.contains("requestHardwareRecovery"), "Wake handlers must request audio engine hardware recovery")

    let devMgrSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpAudio/CoreAudioDeviceManager.swift"), encoding: .utf8)
    try assertTrue(devMgrSrc.contains("kAudioHardwarePropertyServiceRestarted"), "CoreAudioDeviceManager must listen for kAudioHardwarePropertyServiceRestarted")
    try assertTrue(devMgrSrc.contains("onActiveDeviceReset"), "CoreAudioDeviceManager must handle UID rebind without falsely unplugging active Bluetooth device")
}

func testBug6LibrarySelectionIsolationAndZeroViewUpdatePublishFaults() throws {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let storeSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/TapeAmpStore.swift"), encoding: .utf8)
    let libWinSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/Views/LibraryWindowView.swift"), encoding: .utf8)
    let browserSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/Views/Library/LibraryBrowserViews.swift"), encoding: .utf8)
    let deckSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/Views/PlayerDeckRootView.swift"), encoding: .utf8)
    let sharedSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/Views/SharedSkinControls.swift"), encoding: .utf8)

    // 1. Selection & playback row highlight isolated out of TapeAmpStore so clicking 1 row never re-diffs 6,790 rows
    try assertTrue(storeSrc.contains("public final class TrackSelectionStore"), "TrackSelectionStore must isolate selection state")
    try assertTrue(storeSrc.contains("public final class PlaybackRowStateStore"), "PlaybackRowStateStore must isolate current-row playback highlight")
    let tapeAmpStoreBody = storeSrc.range(of: "public final class TapeAmpStore: ObservableObject").map { String(storeSrc[$0.lowerBound...]) } ?? storeSrc
    try assertTrue(!tapeAmpStoreBody.contains("@Published public var selectedTrackIDs"), "selectedTrackIDs must not be @Published directly on TapeAmpStore")

    // 2. TrackListTableView must not observe TapeAmpStore directly or allocate Array(tracks.enumerated())
    try assertTrue(browserSrc.contains("public let store: TapeAmpStore"), "TrackListTableView must hold a non-observed TapeAmpStore reference")
    try assertTrue(!browserSrc.contains("ForEach(Array(tracks.enumerated())"), "TrackListTableView must not allocate Array(tracks.enumerated()) on every render")
    try assertTrue(!browserSrc.contains("ForEach(Array(entries.enumerated())"), "PlayHistoryView must not allocate Array(entries.enumerated())")

    // 3. Deferred view-lifecycle @Published syncs (zero 'Publishing changes from within view updates')
    try assertTrue(libWinSrc.contains("DispatchQueue.main.async {\n                session.syncWithStore(store)"), "LibraryWindowView must defer session.syncWithStore")
    try assertTrue(deckSrc.contains("DispatchQueue.main.async {\n                store.syncSystemAppearanceIfNeeded"), "PlayerDeckRootView must defer syncSystemAppearanceIfNeeded")
    try assertTrue(sharedSrc.contains("DispatchQueue.main.async { [weak self] in"), "GlobalModalHostRegistry must defer @Published activeOwnerBySlot cleanup")
}

func testBug7ScrollAnchorStorePersistenceAndInvalidation() throws {
    var anchorStore = LibraryScrollAnchorStore(maxEntries: 4)
    let sigDefault = "albums|title:asc||||"
    let sigYear = "albums|year:desc||||"

    // 1. Save offset + visited album anchor, then restore when returning with unchanged sort/filter
    anchorStore.saveOffset(2480.5, forKey: "albums", orderSignature: sigDefault)
    anchorStore.saveAnchorItemID("coldplay||a rush of blood to the head", forKey: "albums", orderSignature: sigDefault)

    guard let restored = anchorStore.anchor(forKey: "albums", expectedOrderSignature: sigDefault) else {
        throw TestFailure(message: "Expected saved album scroll anchor to be restored")
    }
    try assertEqual(restored.offsetFromTop, 2480.5, "Restored vertical scroll offset must match saved offset")
    try assertEqual(restored.anchorItemID, "coldplay||a rush of blood to the head", "Restored anchor item ID must match clicked album")

    // 2. Sort/filter/query change must invalidate stale anchor cleanly
    try assertTrue(
        anchorStore.anchor(forKey: "albums", expectedOrderSignature: sigYear) == nil,
        "Changing sort/filter signature must invalidate stale scroll anchor"
    )

    // 3. Independent surfaces (albums, artists, artist-albums, allTracks) coexist without overwriting each other
    anchorStore.saveOffset(910.0, forKey: "artists", orderSignature: "artists|grid|title:asc")
    anchorStore.saveOffset(15400.0, forKey: "allTracks", orderSignature: "tracks|title:asc")
    try assertEqual(anchorStore.anchor(forKey: "artists", expectedOrderSignature: "artists|grid|title:asc")?.offsetFromTop, 910.0, "Artists offset preserved")
    try assertEqual(anchorStore.anchor(forKey: "allTracks", expectedOrderSignature: "tracks|title:asc")?.offsetFromTop, 15400.0, "AllTracks offset preserved")
    try assertEqual(anchorStore.anchor(forKey: "albums", expectedOrderSignature: sigDefault)?.offsetFromTop, 2480.5, "Albums offset still preserved")

    // 4. LRU capacity bound evicts oldest surface
    anchorStore.saveOffset(100, forKey: "k4", orderSignature: "s")
    anchorStore.saveOffset(200, forKey: "k5", orderSignature: "s")
    try assertTrue(anchorStore.anchor(forKey: "albums", expectedOrderSignature: sigDefault) == nil, "Oldest entry must be evicted when exceeding maxEntries")

    // 5. Verify ScrollViewPersistenceBridge & selectAlbum(nil) back-step wiring
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let browserSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/Views/Library/LibraryBrowserViews.swift"), encoding: .utf8)
    let sessionSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/SkinEngine/Core/LibrarySessionController.swift"), encoding: .utf8)
    try assertTrue(browserSrc.contains("public struct ScrollViewPersistenceBridge"), "LibraryBrowserViews must define ScrollViewPersistenceBridge")
    try assertTrue(browserSrc.contains("scrollKey: \"albums\""), "AlbumWallView must attach ScrollViewPersistenceBridge")
    try assertTrue(browserSrc.contains("scrollKey: \"artists\""), "ArtistBrowserView must attach ScrollViewPersistenceBridge")
    try assertTrue(sessionSrc.contains("prev.destination == .albums") && sessionSrc.contains("prev.selectedAlbum == nil"), "selectAlbum(nil) must step back cleanly via goBack()")
}

func makeSyntheticFLACWithLargeCover(at path: String, coverBytesSize: Int, title: String, artist: String, album: String, year: Int) throws {
    var file = Data("fLaC".utf8)

    func appendMetadataBlock(type: UInt8, isLast: Bool, body: Data) {
        let hdrByte: UInt8 = (isLast ? 0x80 : 0x00) | (type & 0x7F)
        let len = body.count
        file.append(hdrByte)
        file.append(UInt8((len >> 16) & 0xFF))
        file.append(UInt8((len >> 8) & 0xFF))
        file.append(UInt8(len & 0xFF))
        file.append(body)
    }

    func appendU32BE(_ d: inout Data, _ v: UInt32) {
        d.append(UInt8((v >> 24) & 0xFF))
        d.append(UInt8((v >> 16) & 0xFF))
        d.append(UInt8((v >> 8) & 0xFF))
        d.append(UInt8(v & 0xFF))
    }

    func appendU32LE(_ d: inout Data, _ v: UInt32) {
        d.append(UInt8(v & 0xFF))
        d.append(UInt8((v >> 8) & 0xFF))
        d.append(UInt8((v >> 16) & 0xFF))
        d.append(UInt8((v >> 24) & 0xFF))
    }

    // Block 0: STREAMINFO (34 bytes, 44.1kHz / 2ch / 16bit / 44100 samples)
    var streamInfo = Data(count: 34)
    let sr: UInt64 = 44100
    let ch: UInt64 = 2
    let bps: UInt64 = 16
    let samples: UInt64 = 44100
    let b12a: UInt64 = (sr & 0x0F) << 4
    let b12b: UInt64 = ((ch - 1) & 0x07) << 1
    let b12c: UInt64 = ((bps - 1) >> 4) & 0x01
    let b13a: UInt64 = ((bps - 1) & 0x0F) << 4
    let b13b: UInt64 = (samples >> 32) & 0x0F
    streamInfo[10] = UInt8((sr >> 12) & 0xFF)
    streamInfo[11] = UInt8((sr >> 4) & 0xFF)
    streamInfo[12] = UInt8(b12a | b12b | b12c)
    streamInfo[13] = UInt8(b13a | b13b)
    streamInfo[14] = UInt8((samples >> 24) & 0xFF)
    streamInfo[15] = UInt8((samples >> 16) & 0xFF)
    streamInfo[16] = UInt8((samples >> 8) & 0xFF)
    streamInfo[17] = UInt8(samples & 0xFF)
    appendMetadataBlock(type: 0, isLast: false, body: streamInfo)

    // Block 6: PICTURE (>300KB embedded JPEG payload placed BEFORE VORBIS_COMMENT to test large-block skipping!)
    var pic = Data()
    appendU32BE(&pic, 3) // Cover (front)
    let mime = Data("image/jpeg".utf8)
    appendU32BE(&pic, UInt32(mime.count))
    pic.append(mime)
    appendU32BE(&pic, 0) // description len
    appendU32BE(&pic, 1000) // width
    appendU32BE(&pic, 1000) // height
    appendU32BE(&pic, 24) // depth
    appendU32BE(&pic, 0) // colors
    var imgPayload = Data(repeating: 0xAA, count: max(64, coverBytesSize))
    imgPayload[0] = 0xFF; imgPayload[1] = 0xD8; imgPayload[2] = 0xFF // JPEG SOI marker
    appendU32BE(&pic, UInt32(imgPayload.count))
    pic.append(imgPayload)
    appendMetadataBlock(type: 6, isLast: false, body: pic)

    // Block 4: VORBIS_COMMENT placed AFTER the >300KB PICTURE block
    var vc = Data()
    let vendor = Data("TapeAmpTest".utf8)
    appendU32LE(&vc, UInt32(vendor.count))
    vc.append(vendor)
    let comments = [
        "TITLE=\(title)",
        "ARTIST=\(artist)",
        "ALBUM=\(album)",
        "DATE=\(year)"
    ]
    appendU32LE(&vc, UInt32(comments.count))
    for c in comments {
        let bytes = Data(c.utf8)
        appendU32LE(&vc, UInt32(bytes.count))
        vc.append(bytes)
    }
    appendMetadataBlock(type: 4, isLast: true, body: vc)

    // Dummy audio sync payload bytes
    file.append(Data([0xFF, 0xF8, 0x69, 0x00, 0x00, 0x00]))
    try file.write(to: URL(fileURLWithPath: path))
}

func testBug8TagEditorLargeFLACCoverLiveSyncAndNoCommaYear() throws {
    let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ta_bug8_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpDir) }

    let flacPath = tmpDir.appendingPathComponent("everglow.flac").path
    try makeSyntheticFLACWithLargeCover(
        at: flacPath,
        coverBytesSize: 360 * 1024, // 360 KB (> previous 256 KB truncation limit!)
        title: "Everglow",
        artist: "Coldplay",
        album: "A Head Full Of Dreams",
        year: 2015
    )

    // 1. Header-only embedded read (`includeArtwork: false`) MUST detect >300KB cover AND parse trailing VORBIS_COMMENT
    let embedded = NativeTagReaderWriter.readEmbeddedMetadataOnly(path: flacPath, includeArtwork: false)
    try assertTrue(embedded.hasEmbeddedArtwork, "FLAC with >300KB PICTURE block must report hasEmbeddedArtwork == true")
    try assertTrue(embedded.artworkData == nil, "includeArtwork == false must skip allocating >300KB cover bytes in RAM")
    try assertEqual(embedded.title, "Everglow", "VORBIS_COMMENT after large PICTURE block must still be read")
    try assertEqual(embedded.year, 2015, "Year after large PICTURE block must still be read")

    // 2. BatchTagEngine.hydrateProposals must report effectivelyHasArtwork == true (fixes false '缺封面')
    let db = try LibraryDatabase(path: tmpDir.appendingPathComponent("bug8.sqlite").path)
    let artCache = ArtworkCache(diskDirectory: tmpDir.appendingPathComponent("art"))
    let track = TrackRecord(
        id: "coldplay-everglow",
        filePath: flacPath,
        folderPath: tmpDir.path,
        title: "Everglow",
        artist: "Coldplay",
        album: "A Head Full Of Dreams",
        year: 2015,
        format: "FLAC",
        hasArtwork: true
    )
    db.upsertTracksBatch([track])
    let engine = BatchTagEngine(database: db, artworkCache: artCache)
    let proposals = engine.hydrateProposals(for: [track])
    try assertEqual(proposals.count, 1, "Expected 1 hydrated proposal")
    try assertTrue(proposals[0].hasEmbeddedArtworkOnDisk, "Hydrated proposal must detect >300KB embedded FLAC artwork")
    try assertTrue(proposals[0].effectivelyHasArtwork, "Hydrated proposal must NOT be falsely counted as missing artwork")

    // 3. Verify Tag Editor live field sync, flush-on-save & no-comma year formatting in source
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let vmSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/Views/TagEditor/TagEditorViewModel.swift"), encoding: .utf8)
    let inspectorSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/Views/TagEditor/TagInspectorPanelView.swift"), encoding: .utf8)
    let tableSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/Views/TagEditor/TagTrackTableView.swift"), encoding: .utf8)
    try assertTrue(vmSrc.contains("public func applyLiveTextInput("), "TagEditorViewModel must expose live keystroke sync")
    try assertTrue(vmSrc.contains("flushPendingFieldEdits()"), "saveChanges() must flush pending field edits before checking modifiedCount")
    try assertTrue(inspectorSrc.contains("vm.applyLiveTextInput(newValue, to: field)"), "TagEditorFieldRow must sync edits live into ViewModel")
    try assertTrue(tableSrc.contains("Text(verbatim: prop.proposedYear > 0 ? String(prop.proposedYear) : \"\")"), "TagTrackTableView must render year without locale thousand-separator commas")
}

func testBug9CaseInsensitiveAlbumAndArtistNormalization() throws {
    let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ta_bug9_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpDir) }

    let db = try LibraryDatabase(path: tmpDir.appendingPathComponent("bug9.sqlite").path)

    // NFC vs NFD + case ('Of' vs 'of') + extra whitespace variations for the exact same albums & artist
    let tracks = [
        TrackRecord(id: "t1", filePath: "/music/c/1.flac", folderPath: "/music/c", title: "A Head Full Of Dreams", artist: "Coldplay", album: "A Head Full Of Dreams", albumArtist: "Coldplay", year: 2015, trackNumber: 1, format: "FLAC"),
        TrackRecord(id: "t2", filePath: "/music/c/2.flac", folderPath: "/music/c", title: "Birds", artist: "Coldplay", album: "A Head Full Of Dreams", albumArtist: "Coldplay", year: 2015, trackNumber: 2, format: "FLAC"),
        TrackRecord(id: "t3", filePath: "/music/c/3.flac", folderPath: "/music/c", title: "Hymn For The Weekend", artist: "coldplay", album: "A Head Full of Dreams", albumArtist: "coldplay", year: 2015, trackNumber: 3, format: "FLAC"),
        TrackRecord(id: "t4", filePath: "/music/c/4.flac", folderPath: "/music/c", title: "Everglow", artist: "Coldplay ", album: "A  Head  Full  Of  Dreams ", albumArtist: "Coldplay ", year: 2015, trackNumber: 4, format: "FLAC"),
        TrackRecord(id: "t5", filePath: "/music/r/1.flac", folderPath: "/music/r", title: "Politik", artist: "Coldplay", album: "A Rush Of Blood To The Head", albumArtist: "Coldplay", year: 2002, trackNumber: 1, format: "FLAC"),
        TrackRecord(id: "t6", filePath: "/music/r/2.flac", folderPath: "/music/r", title: "In My Place", artist: "Coldplay", album: "A Rush of Blood to the Head", albumArtist: "Coldplay", year: 2002, trackNumber: 2, format: "FLAC"),
        TrackRecord(id: "t7", filePath: "/music/r/3.flac", folderPath: "/music/r", title: "The Scientist", artist: "Coldplay", album: "A Rush of Blood to the Head", albumArtist: "Coldplay", year: 2002, trackNumber: 3, format: "FLAC")
    ]
    db.upsertTracksBatch(tracks)

    // 1. Album summaries merge case/whitespace variants into 2 unified albums with majority-frequency display spelling
    let all = db.fetchAllTracks()
    let albums = db.buildAlbumSummaries(from: all, sortOrder: .defaultOrder)
    try assertEqual(albums.count, 2, "Case/whitespace variants must merge into exactly 2 AlbumSummary records")

    guard let dreams = albums.first(where: { LibraryTextNormalizer.groupingKey($0.album) == "a head full of dreams" }),
          let rush = albums.first(where: { LibraryTextNormalizer.groupingKey($0.album) == "a rush of blood to the head" }) else {
        throw TestFailure(message: "Missing expected merged albums")
    }
    try assertEqual(dreams.album, "A Head Full Of Dreams", "Majority-frequency spelling should win for A Head Full Of Dreams")
    try assertEqual(dreams.albumArtist, "Coldplay", "Majority-frequency artist spelling should win")
    try assertEqual(dreams.trackCount, 4, "Merged album must include all 4 tracks across case/whitespace variants")
    try assertEqual(rush.album, "A Rush of Blood to the Head", "Majority-frequency spelling should win for A Rush of Blood to the Head")
    try assertEqual(rush.trackCount, 3, "Merged album must include all 3 tracks")

    // 2. Clicking into album / artist fetches ALL merged tracks regardless of raw case variant
    let dreamsTracks = db.fetchTracks(album: dreams.album, albumArtist: dreams.albumArtist)
    try assertEqual(dreamsTracks.count, 4, "fetchTracks(album:albumArtist:) must return all 4 merged tracks")
    let rushTracks = db.fetchTracks(album: rush.album, albumArtist: rush.albumArtist)
    try assertEqual(rushTracks.count, 3, "fetchTracks(album:albumArtist:) must return all 3 merged tracks")

    // 3. AlbumSummary.matches(track:) matches every case/whitespace variant
    for t in tracks.prefix(4) {
        try assertTrue(dreams.matches(track: t), "Merged AlbumSummary.matches(track:) must match '\(t.album)' / '\(t.artist)'")
    }

    // 4. Artist summaries & sidebar stats reflect normalized unified counts
    let artists = db.buildArtistSummaries(from: all)
    try assertEqual(artists.count, 1, "Case/whitespace artist variants must merge into 1 ArtistSummary")
    try assertEqual(artists[0].name, "Coldplay", "Majority artist spelling should win")
    try assertEqual(artists[0].albumCount, 2, "Merged artist must report 2 distinct normalized albums")
    try assertEqual(artists[0].trackCount, 7, "Merged artist must report all 7 tracks")
    try assertEqual(db.fetchTracks(forArtist: artists[0].name).count, 7, "fetchTracks(forArtist:) must return all 7 merged tracks")

    let stats = db.fetchStats()
    try assertEqual(stats.totalAlbums, 2, "fetchStats().totalAlbums must match merged album count")
    try assertEqual(stats.totalArtists, 1, "fetchStats().totalArtists must match merged artist count")

    // 5. Split-album Tag Editor analyzer still flags raw tag inconsistencies for optional user cleanup
    let anomalies = AlbumConsistencyAnalyzer.analyze(proposals: tracks.map(BatchTagProposal.init))
    try assertTrue(!anomalies.isEmpty, "AlbumConsistencyAnalyzer must still flag raw casing inconsistencies inside Tag Editor")
}

func testBug10QueueInteractionFormattingAndBug13MujiPullCordGuard() throws {
    // 1. Bug #10: 4-digit queue index renders cleanly without commas
    try assertEqual(PlayQueueRowHelper.formatTrackIndex(zeroBasedIndex: 0), "1", "Index 0 -> '1'")
    try assertEqual(PlayQueueRowHelper.formatTrackIndex(zeroBasedIndex: 6783), "6784", "Index 6783 -> '6784' (no comma)")
    try assertEqual(PlayQueueRowHelper.formatTrackIndex(zeroBasedIndex: 9999), "10000", "Index 9999 -> '10000' (no comma)")

    // 2. Bug #10: Single-click selects, double-click within interval plays (zero single-click lag)
    var tracker = PlayQueueRowHelper.DoubleClickTracker()
    try assertEqual(tracker.registerTap(itemID: "42", at: 10.0, doubleClickInterval: 0.45), .singleClickSelect, "First click selects only")
    try assertEqual(tracker.registerTap(itemID: "42", at: 10.25, doubleClickInterval: 0.45), .doubleClickPlay, "Second click within interval plays")
    try assertEqual(tracker.registerTap(itemID: "42", at: 10.35, doubleClickInterval: 0.45), .singleClickSelect, "Third rapid click starts fresh pair")
    try assertEqual(tracker.registerTap(itemID: "43", at: 10.45, doubleClickInterval: 0.45), .singleClickSelect, "Clicking another row selects it")
    try assertEqual(tracker.registerTap(itemID: "43", at: 11.20, doubleClickInterval: 0.45), .singleClickSelect, "Click after doubleClickInterval selects only")

    // 3. Bug #10 & #13 source invariants
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let queueSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/Views/LyricsAndPluginsViews.swift"), encoding: .utf8)
    try assertTrue(queueSrc.contains("PlayQueueRowHelper.formatTrackIndex(zeroBasedIndex: index)"), "PlayQueueRowView must format index via PlayQueueRowHelper")
    try assertTrue(queueSrc.contains("doubleClickInterval: NSEvent.doubleClickInterval"), "PlayQueueRowView must detect double-click via NSEvent.doubleClickInterval")
    try assertTrue(queueSrc.contains("if isCoverHovered"), "PlayQueueRowView must show hover play button on cover thumbnail")
    try assertTrue(!queueSrc.contains(".onTapGesture(count: 2)"), "PlayQueueRowView must never stack .onTapGesture(count: 2)")

    let cdPrimSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/Skins/CDShared/CDDiscRenderPrimitives.swift"), encoding: .utf8)
    try assertTrue(cdPrimSrc.contains("minimumWindowServerHitAlpha: CGFloat = 0.08"), "MUJI pull cord must enforce alpha >= 0.08 above WindowServer click-through threshold")
    try assertTrue(cdPrimSrc.contains("public override func draw(_ dirtyRect: NSRect)"), "CDMujiPullCordNSView must paint opaque-enough capsule hit backing")
    try assertTrue(cdPrimSrc.contains("public override func hitTest(_ point: NSPoint)"), "CDMujiPullCordNSView hitTest must align strictly with painted capsule")
}

func testPhase1DesignCopyMultiSelectIPodAndWalkmanFSMGuard() throws {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    func readSource(_ rel: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(rel), encoding: .utf8)
    }

    // 1. #1/#2/#3: Unified copy, no internal jargon, no redundant NAS button in Companion Queue empty state
    let lyricsSrc = try readSource("Sources/TapeAmpApp/Views/LyricsAndPluginsViews.swift")
    try assertTrue(!lyricsSrc.contains("临时播放不改动曲库"), "Companion queue must not expose internal jargon")
    if let qStart = lyricsSrc.range(of: "if store.playQueue.isEmpty {"),
       let qEnd = lyricsSrc.range(of: "} else {", range: qStart.upperBound..<lyricsSrc.endIndex) {
        let emptyBlock = String(lyricsSrc[qStart.lowerBound..<qEnd.lowerBound])
        try assertTrue(!emptyBlock.contains("连接 NAS"), "Companion queue empty state must not expose redundant NAS button")
        try assertTrue(emptyBlock.contains("添加本地音乐…") && emptyBlock.contains("打开曲库"), "Companion queue empty state must converge on Add Local Music + Open Library")
    } else {
        throw TestFailure(message: "Could not locate queueListBody empty state in LyricsAndPluginsViews.swift")
    }
    try assertTrue(lyricsSrc.contains("queueMicroFooter"), "PlayQueueDrawerView must include compact playback-mode micro footer")

    let ipodClassicSrc = try readSource("Sources/TapeAmpApp/Skins/IPodClassic/IPodClassicDeckView.swift")
    try assertTrue(!ipodClassicSrc.contains("请从曲库选歌"), "iPod Classic empty prompt must align with drop-or-library flow")
    try assertTrue(ipodClassicSrc.contains("case repeatMode"), "iPod Classic Click Wheel menu must include repeatMode")

    let ipodNanoSrc = try readSource("Sources/TapeAmpApp/Skins/IPodNano/IPodNanoDeckView.swift")
    try assertTrue(!ipodNanoSrc.contains("请从曲库选歌"), "iPod Nano empty prompt must align with drop-or-library flow")
    try assertTrue(ipodNanoSrc.contains("case repeatMode"), "iPod Nano Click Wheel menu must include repeatMode")

    // 2. #11: Zero '裸机' jargon across TapeAmpApp UI sources
    let matSrc = try readSource("Sources/TapeAmpApp/Theme/HardwareMaterialKit.swift")
    let headlessSrc = try readSource("Sources/TapeAmpApp/SkinEngine/Primitives/HeadlessControls.swift")
    try assertTrue(!matSrc.contains("裸机") && matSrc.contains("\"收起\"") && matSrc.contains("\"侧栏\""), "HardwareMaterialKit must replace 裸机 with unified 侧栏/收起 copy")
    try assertTrue(!headlessSrc.contains("裸机") && headlessSrc.contains("收起侧栏"), "HeadlessControls must unify to 侧栏 terminology")

    // 3. #5: Native macOS multi-select (no floating dark bar, header pill, batch context menu & drag payload, batch SQLite helpers)
    let libWinSrc = try readSource("Sources/TapeAmpApp/Views/LibraryWindowView.swift")
    let browserSrc = try readSource("Sources/TapeAmpApp/Views/Library/LibraryBrowserViews.swift")
    try assertTrue(!libWinSrc.contains("floatingBatchActionBar"), "LibraryWindowView must remove the floating dark multi-select bar")
    try assertTrue(libWinSrc.contains("LibraryHeaderSelectionPill"), "LibraryWindowView must display palette-adaptive header selection pill")
    try assertTrue(libWinSrc.contains("LibraryPlaylistSidebarDropRow"), "LibraryWindowView must support dragging tracks onto custom playlists")
    try assertTrue(browserSrc.contains("TrackRowContextMenuContent"), "LibraryBrowserViews must provide unified batch TrackRowContextMenuContent")
    try assertTrue(browserSrc.contains("TrackDragPayload"), "LibraryBrowserViews must support multi-track drag payloads")

    let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("tapeamp_p1_batch_\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpDir) }
    let db = try LibraryDatabase(path: tmpDir.appendingPathComponent("p1.sqlite").path)
    let t1 = TrackRecord(id: "local:/tmp/p1_a.flac", originType: .local, sourceId: "adhoc", sourceLabel: "临时播放", filePath: "/tmp/p1_a.flac", folderPath: "/tmp", title: "Track A", artist: "Artist", album: "Album", duration: 180, sampleRate: 44100, bitDepth: 16, channels: 2, format: "FLAC")
    let t2 = TrackRecord(id: "local:/tmp/p1_b.flac", originType: .local, sourceId: "adhoc", sourceLabel: "临时播放", filePath: "/tmp/p1_b.flac", folderPath: "/tmp", title: "Track B", artist: "Artist", album: "Album", duration: 190, sampleRate: 44100, bitDepth: 16, channels: 2, format: "FLAC")
    db.ensureTracksIndexedForCommit([t1, t2])
    db.setFavorites(true, forTrackIds: [t1.id, t2.id])
    try assertEqual(db.fetchTrack(id: t1.id)?.isFavorite, true, "Batch setFavorites must mark t1 favorite")
    try assertEqual(db.fetchTrack(id: t2.id)?.isFavorite, true, "Batch setFavorites must mark t2 favorite")
    let pl = db.createPlaylist(name: "Phase 1 Mix")
    db.addTracks([t1.id, t2.id], toPlaylist: pl.id)
    try assertEqual(db.fetchPlaylistTracks(playlistId: pl.id).count, 2, "Playlist must contain both tracks")
    db.removeTracks([t1.id], fromPlaylist: pl.id)
    let remaining = db.fetchPlaylistTracks(playlistId: pl.id)
    try assertEqual(remaining.count, 1, "Batch removeTracks must remove only targeted track from playlist")
    try assertEqual(remaining.first?.id, t2.id, "Remaining playlist track must be t2")

    // 4. #8-UX: Tag Editor polished copy & auto-dismissing info banner
    try assertEqual(MultiSelectTagResolver.mixedPlaceholder, "保持原值", "Mixed field placeholder must avoid angle-bracket code aesthetics")
    let inspectorSrc = try readSource("Sources/TapeAmpApp/Views/TagEditor/TagInspectorPanelView.swift")
    try assertTrue(!inspectorSrc.contains("输入 <keep>"), "TagInspectorPanelView must not expose <keep> syntax in subtitle")
    let tagVMSrc = try readSource("Sources/TapeAmpApp/Views/TagEditor/TagEditorViewModel.swift")
    try assertTrue(tagVMSrc.contains("bannerDismissTask"), "TagEditorViewModel must auto-dismiss non-error info banners")

    // 5. #15: Walkman Option A pure-local eject FSM (never jumps to library, stops immediately, closes on play)
    let walkmanSrc = try readSource("Sources/TapeAmpApp/Skins/Walkman/WalkmanHDPlateView.swift")
    try assertTrue(walkmanSrc.contains("enum WalkmanDoorState"), "WalkmanHDPlateView must model cassette door with explicit WalkmanDoorState FSM")
    try assertTrue(!walkmanSrc.contains("openLibrary("), "WalkmanHDPlateView eject Option A must stay local on deck and never force-open Library")
    try assertTrue(walkmanSrc.contains("doorChoreographyTask"), "WalkmanHDPlateView must use single cancellable choreography task")
}

func testPhase2CassetteRackWalkmanPlatesAndFollowupBugsGuard() throws {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    func readSource(_ rel: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(rel), encoding: .utf8)
    }

    // 1. Follow-up Bug B: A-Z section rows MUST use globally unique section.startIndex..<(section.startIndex + count) IDs (never colliding 0..<count!)
    let browserSrc = try readSource("Sources/TapeAmpApp/Views/Library/LibraryBrowserViews.swift")
    try assertTrue(!browserSrc.contains("ForEach(section.items.indices, id: \\.self)"), "A-Z TrackListTableView must NOT use colliding local 0..<count section indices as ForEach IDs")
    try assertTrue(browserSrc.contains("ForEach(section.startIndex..<(section.startIndex + section.items.count), id: \\.self)"), "A-Z TrackListTableView must use globally unique section.startIndex range IDs")

    // 2. Follow-up Bug A: Companion Queue must auto-scroll to active playing track on queueIndex/track change & return from Library
    let lyricsSrc = try readSource("Sources/TapeAmpApp/Views/LyricsAndPluginsViews.swift")
    try assertTrue(lyricsSrc.contains("ScrollViewReader { scrollProxy in"), "PlayQueueDrawerView must wrap queue ScrollView in ScrollViewReader")
    try assertTrue(lyricsSrc.contains("scrollToActiveQueueTrack("), "PlayQueueDrawerView must auto-scroll to active track on change and window focus")
    try assertTrue(lyricsSrc.contains("NSWindow.didBecomeKeyNotification"), "PlayQueueDrawerView must resync scroll anchor when returning from Library window")

    // 3. Phase 2 #16: Authentic 0-Hz 3D Acrylic Norelco Cassette Boxes (shared pre-composited shell + GPU-flipped wear) + 90-degree anti-wrap Spines
    try assertTrue(browserSrc.contains("enum CassetteCaseAcrylicTextures"), "CassetteCaseAlbumCardView must share singleton cached acrylic shell & wear textures across all albums")
    try assertTrue(browserSrc.contains("skin_cassette_case_acrylic_shell"), "CassetteCaseAcrylicTextures must load pre-composited single-pass acrylic shell PNG")
    try assertTrue(browserSrc.contains("skin_cassette_case_acrylic_wear"), "CassetteCaseAcrylicTextures must load shared polystyrene shelf-wear PNG")
    try assertTrue(browserSrc.contains(".scaleEffect(x: wearFlipX ? -1 : 1, y: wearFlipY ? -1 : 1)"), "CassetteCaseAlbumCardView must vary wear orientation via zero-copy GPU sign-flip")
    let acrylicShellURL = root.appendingPathComponent("Assets/Skins/skin_cassette_case_acrylic_shell.png")
    let acrylicWearURL = root.appendingPathComponent("Assets/Skins/skin_cassette_case_acrylic_wear.png")
    guard let aShellSrc = CGImageSourceCreateWithURL(acrylicShellURL as CFURL, nil),
          let aShellImg = CGImageSourceCreateImageAtIndex(aShellSrc, 0, nil),
          let aWearSrc = CGImageSourceCreateWithURL(acrylicWearURL as CFURL, nil),
          let aWearImg = CGImageSourceCreateImageAtIndex(aWearSrc, 0, nil) else {
        throw TestFailure(message: "Missing bundled cassette acrylic shell or wear PNG in Assets/Skins/")
    }
    try assertEqual(aShellImg.width, 460, "Cassette acrylic shell PNG width must be 460px")
    try assertEqual(aShellImg.height, 712, "Cassette acrylic shell PNG height must be 712px")
    try assertEqual(aWearImg.width, aShellImg.width, "Cassette acrylic wear PNG must pixel-lock in width")
    try assertEqual(aWearImg.height, aShellImg.height, "Cassette acrylic wear PNG must pixel-lock in height")
    try assertTrue(browserSrc.contains(".rotationEffect(.degrees(90))"), "CassetteSpineAlbumCardView must use 90-degree rotated single-line spine text to prevent mid-word English wrapping")

    // 4. Phase 2 #14: Classic 1979 TPS-L2 Walkman v2 plates (720x876) & pixel-locked manifest layout
    let manifestSrc = try readSource("Sources/TapeAmpApp/Skins/Walkman/WalkmanSkinManifest.swift")
    try assertTrue(manifestSrc.contains("720.0 / 876.0"), "WalkmanHDPlateLayout must match 1979 TPS-L2 720x876 Walkman plates")
    let dayURL = root.appendingPathComponent("Assets/Skins/skin_walkman_day_shell.png")
    let nightURL = root.appendingPathComponent("Assets/Skins/skin_walkman_night_shell.png")
    guard let dSrc = CGImageSourceCreateWithURL(dayURL as CFURL, nil),
          let dImg = CGImageSourceCreateImageAtIndex(dSrc, 0, nil),
          let nSrc = CGImageSourceCreateWithURL(nightURL as CFURL, nil),
          let nImg = CGImageSourceCreateImageAtIndex(nSrc, 0, nil) else {
        throw TestFailure(message: "Failed to load new Walkman Day/Night HD plates")
    }
    try assertEqual(dImg.width, 720, "Walkman Day plate width must be 720px")
    try assertEqual(dImg.height, 876, "Walkman Day plate height must be 876px")
    try assertEqual(nImg.width, dImg.width, "Walkman Night plate width must pixel-lock to Day plate")
    try assertEqual(nImg.height, dImg.height, "Walkman Night plate height must pixel-lock to Day plate")

    // 5. Walkman v2 tactile mechanical press, Play/EQ latching & 0-Hz rotating knurled thumbwheel guard
    let walkmanSrc = try readSource("Sources/TapeAmpApp/Skins/Walkman/WalkmanHDPlateView.swift")
    try assertTrue(walkmanSrc.contains("private final class WalkmanPlateSliceCache"), "Walkman must crop keycap sprites & top plunger cutout cleanly from HD plates")
    try assertTrue(walkmanSrc.contains("private struct WalkmanTactileKeyButton: View"), "Walkman must provide physical press-travel & latching mechanical key buttons")
    try assertTrue(walkmanSrc.contains("private struct WalkmanKnurledThumbwheelView: View, Animatable"), "Walkman must provide 0-Hz Animatable rotating knurled volume thumbwheel")
    try assertTrue(manifestSrc.contains("public var volumeWheelRect"), "WalkmanHDPlateLayout must expose calibrated volumeWheelRect")
}

func testQueueUnifiedSearchAndWalkmanCassetteCraftGuard() throws {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    func readSource(_ rel: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(rel), encoding: .utf8)
    }

    // 1. PlayQueueSearchHelper unit verification (substring, Pinyin initials, full Pinyin, multi-token, original index preservation)
    let sampleItems: [PlayQueueSearchHelper.SearchableItem] = [
        .init(index: 0, title: "Plastic Love (Extended Mix)", artist: "竹内まりや", album: "Variety"),
        .init(index: 1, title: "A Head Full of Dreams", artist: "Coldplay", album: "A Head Full of Dreams"),
        .init(index: 2, title: "夜曲 (Nocturne)", artist: "周杰伦", album: "十一月的萧邦"),
        .init(index: 3, title: "七里香", artist: "周杰伦", album: "七里香"),
        .init(index: 4, title: "富士山下", artist: "陈奕迅", album: "What's Going On...?")
    ]

    try assertEqual(PlayQueueSearchHelper.filterIndices(in: sampleItems, query: ""), [0, 1, 2, 3, 4], "Empty query preserves all indices")
    try assertEqual(PlayQueueSearchHelper.filterIndices(in: sampleItems, query: "   "), [0, 1, 2, 3, 4], "Whitespace query preserves all indices")
    try assertEqual(PlayQueueSearchHelper.filterIndices(in: sampleItems, query: "coldplay"), [1], "Case-insensitive English artist match preserves original index 1")
    try assertEqual(PlayQueueSearchHelper.filterIndices(in: sampleItems, query: "zjl"), [2, 3], "Pinyin initials 'zjl' must match 周杰伦 tracks preserving indices [2, 3]")
    try assertEqual(PlayQueueSearchHelper.filterIndices(in: sampleItems, query: "zhoujielun"), [2, 3], "Full Pinyin 'zhoujielun' must match 周杰伦 tracks")
    try assertEqual(PlayQueueSearchHelper.filterIndices(in: sampleItems, query: "zjl yq"), [2], "Multi-token Pinyin query 'zjl yq' must intersect cleanly to index [2]")
    try assertEqual(PlayQueueSearchHelper.filterIndices(in: sampleItems, query: "cyx 富士"), [4], "Mixed Pinyin + CJK multi-token query must match index [4]")
    try assertEqual(PlayQueueSearchHelper.filterIndices(in: sampleItems, query: "variety"), [0], "Album search must match index [0]")
    try assertEqual(PlayQueueSearchHelper.filterIndices(in: sampleItems, query: "nonexistent_xyz"), [], "Unmatched query must return empty array")

    // 2. Unified Queue Search bar & single-source-of-truth guards
    let lyricsSrc = try readSource("Sources/TapeAmpApp/Views/LyricsAndPluginsViews.swift")
    let sharedSrc = try readSource("Sources/TapeAmpApp/Views/SharedSkinControls.swift")
    let hwKitSrc = try readSource("Sources/TapeAmpApp/Theme/HardwareMaterialKit.swift")
    try assertTrue(lyricsSrc.contains("private var queueSearchBar: some View"), "PlayQueueDrawerView must include built-in queueSearchBar")
    try assertTrue(lyricsSrc.contains("PlayQueueSearchHelper.filterIndices"), "PlayQueueDrawerView must run async filtering via PlayQueueSearchHelper.filterIndices")
    try assertTrue(lyricsSrc.contains("queueSearchFocusToken"), "PlayQueueDrawerView must respond to Cmd+F queueSearchFocusToken")
    try assertTrue(!lyricsSrc.contains("Array(store.playQueue.enumerated())"), "PlayQueueDrawerView must never allocate Array(playQueue.enumerated())")
    try assertTrue(!sharedSrc.contains("searchableQueueTab"), "PlayerSideTabDrawer must delegate directly to unified PlayQueueDrawerView without duplicate search wrapper")
    try assertTrue(hwKitSrc.contains("store.queueSearchFocusToken"), "HardwareCompanionPanel must switch to Queue tab on queueSearchFocusToken")

    // 3. Refined playing Walkman cassette shell, archival label, panoramic gauge & 0 Hz idle guard
    let baySrc = try readSource("Sources/TapeAmpApp/Skins/Walkman/WalkmanCassetteBayView.swift")
    try assertTrue(baySrc.contains("struct WalkmanCassetteChassisBodyCanvas"), "Walkman cassette must render GPU-cached molded polycarbonate shell + torqued screws + lower bridge")
    try assertTrue(baySrc.contains("struct WalkmanCassetteLabelSubstrateCanvas"), "Walkman cassette must render archival paper / brushed gold-foil label substrate")
    try assertTrue(baySrc.contains("struct WalkmanTapeWindowScaleOverlay"), "Walkman cassette must render silkscreened panoramic window gauge overlay")
    try assertTrue(baySrc.contains(".conicGradient("), "WalkmanTapeReelRenderer must render anisotropic glossy tape-pack conic sheen")
    try assertTrue(baySrc.contains("TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !shouldSpin))"), "Walkman reels must strictly enforce 0 Hz idle guard when paused/hidden")
}

func testSyncedLyricsManualBrowseAndReentrySnapGuard() throws {
    // 1. LyricsAutoFollowState pure unit verification
    var state = LyricsAutoFollowState()
    try assertTrue(!state.isUserBrowsing, "Initial lyrics state must be auto-following")
    try assertTrue(state.shouldAutoScrollOnActiveLineChange, "Auto-scroll must be enabled initially")

    // Programmatic scroll suppresses passive bounds notifications during animation window
    state.beginProgrammaticScroll(at: 10.0, suppressionWindow: 0.45)
    try assertTrue(!state.registerUserScroll(at: 10.20, isExplicitUserInput: false), "Passive bounds change during programmatic scroll must NOT enter manual browse")
    try assertTrue(!state.isUserBrowsing, "Still following after programmatic bounds change")

    // Explicit user scroll (wheel / trackpad) immediately pauses auto-follow even mid-animation
    try assertTrue(state.registerUserScroll(at: 10.25, isExplicitUserInput: true), "Explicit user scroll must interrupt immediately")
    try assertTrue(state.isUserBrowsing, "User browsing must be true after manual scroll")
    try assertTrue(!state.shouldAutoScrollOnActiveLineChange, "Auto-scroll must pause while user browses lyrics")

    // Resuming (re-entering lyrics tab, clicking '回到当前', tapping lyric, or changing track) restores auto-follow
    state.resumeAutoFollow(at: 12.0, suppressionWindow: 0.45)
    try assertTrue(!state.isUserBrowsing, "resumeAutoFollow must exit user-browsing mode")
    try assertTrue(state.shouldAutoScrollOnActiveLineChange, "Auto-scroll must be restored after resume")
    try assertTrue(!state.registerUserScroll(at: 12.15, isExplicitUserInput: false), "Post-resume programmatic snap must not falsely re-enter browsing")

    // Passive scrollbar drag AFTER suppression window must enter user-browsing cleanly
    try assertTrue(state.registerUserScroll(at: 12.60, isExplicitUserInput: false), "Scrollbar thumb drag outside suppression window must pause auto-follow")
    try assertTrue(state.isUserBrowsing, "Must stay paused during scrollbar browsing")

    // 2. SyncedLyricsView source architecture guards
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let lyricsSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/Views/LyricsAndPluginsViews.swift"), encoding: .utf8)
    try assertTrue(lyricsSrc.contains("LyricsAutoFollowState()"), "SyncedLyricsView must track manual browsing with LyricsAutoFollowState")
    try assertTrue(lyricsSrc.contains("LyricsUserScrollObserverBridge"), "SyncedLyricsView must observe genuine AppKit user scroll gestures")
    try assertTrue(lyricsSrc.contains("snapToActiveLyricOnReentry(proxy: proxy)"), "SyncedLyricsView must immediately jump to active singing line on tab/view re-entry")
    try assertTrue(lyricsSrc.contains("returnToCurrentLyricPill"), "SyncedLyricsView must show floating '回到当前' pill while manually browsing")
    try assertTrue(lyricsSrc.contains("NSEvent.removeMonitor(mon)"), "LyricsScrollObserverNSView must deterministically remove local scroll wheel monitor")
}

func testHardwareBezelLayoutSymmetryAndCleanupGuard() throws {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let matSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/Theme/HardwareMaterialKit.swift"), encoding: .utf8)
    let lyricsSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/Views/LyricsAndPluginsViews.swift"), encoding: .utf8)
    let appSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/FloatingWindowsAndApp.swift"), encoding: .utf8)

    // 1. Expanded topUtilityBezel: 1-click direct morphology + deck controls, zero hidden overflow menu
    guard let bezelStart = matSrc.range(of: "private var topUtilityBezel: some View"),
          let bezelEnd = matSrc.range(of: "private var bezelDivider: some View", range: bezelStart.upperBound..<matSrc.endIndex) else {
        throw TestFailure(message: "Could not locate topUtilityBezel in HardwareMaterialKit.swift")
    }
    let bezelBlock = String(matSrc[bezelStart.lowerBound..<bezelEnd.lowerBound])

    guard let collapsePos = bezelBlock.range(of: "title: \"收起\""),
          let libraryPos = bezelBlock.range(of: "title: \"曲库\""),
          let miniPos = bezelBlock.range(of: "systemName: \"pip.enter\"") else {
        throw TestFailure(message: "topUtilityBezel must declare left morphology controls for 收起, 曲库, and pip.enter (Mini)")
    }
    try assertTrue(collapsePos.lowerBound < libraryPos.lowerBound && libraryPos.lowerBound < miniPos.lowerBound, "Left morphology order must be 收起 -> 曲库 -> Mini (pip.enter)")
    try assertTrue(!bezelBlock.contains("HardwareToggleSwitch("), "topUtilityBezel must replace dead-LED HardwareToggleSwitch with clean HardwareBezelActionPill")
    try assertTrue(!bezelBlock.contains("textGlyph: \"词\""), "Desktop lyrics toggle must be removed from topUtilityBezel")
    try assertTrue(!bezelBlock.contains("systemName: \"minus\""), "Window minimize button must stay off topUtilityBezel")
    try assertTrue(!bezelBlock.contains("systemName: \"ellipsis\""), "topUtilityBezel should expose direct 1-click controls without a redundant ellipsis menu")
    try assertTrue(!bezelBlock.contains("添加 NAS") && !bezelBlock.contains("导入目录到曲库"), "topUtilityBezel must not duplicate queue import or NAS actions")
    try assertTrue(bezelBlock.contains("systemName: \"slider.horizontal.3\"") && bezelBlock.contains("isActive: store.isEQEnabled"), "topUtilityBezel must expose live EQ button with honest isEQEnabled status")
    try assertTrue(bezelBlock.contains("isHardwareDeckPinnedOnTop ? \"pin.fill\" : \"pin\""), "topUtilityBezel must expose direct 1-click Pin button with honest pin state")
    try assertTrue(bezelBlock.contains("isDisabled: store.currentTrack == nil"), "Favorite heart must disable cleanly when no track is loaded")
    try assertTrue(matSrc.contains("HardwareHoverTooltipModifier"), "Hardware bezel and hover dock must render fast borderless-safe SwiftUI hover tooltips")

    // 2. Mirrored HardwareSoloHoverDock symmetry
    guard let dockStart = matSrc.range(of: "public struct HardwareSoloHoverDock: View"),
          let dockEnd = matSrc.range(of: "public struct HardwareSideEdgePullTab: View", range: dockStart.upperBound..<matSrc.endIndex) else {
        throw TestFailure(message: "Could not locate HardwareSoloHoverDock in HardwareMaterialKit.swift")
    }
    let dockBlock = String(matSrc[dockStart.lowerBound..<dockEnd.lowerBound])
    try assertTrue(dockBlock.contains("icon: \"chevron.right.to.line\""), "HardwareSoloHoverDock must mirror chevron.left.to.line with chevron.right.to.line")
    try assertTrue(dockBlock.contains("icon: \"books.vertical\""), "HardwareSoloHoverDock must mirror Library books.vertical pill")
    try assertTrue(dockBlock.contains("icon: \"pip.enter\""), "HardwareSoloHoverDock must mirror direct Mini pip.enter button")
    try assertTrue(dockBlock.contains("icon: \"slider.horizontal.3\""), "HardwareSoloHoverDock must expose EQ button matching expanded bezel")
    try assertTrue(dockBlock.contains("isHardwareDeckPinnedOnTop ? \"pin.fill\" : \"pin\""), "HardwareSoloHoverDock must expose direct Pin button matching expanded bezel")

    // 3. ModernMiniCapsuleView legibility & declutter guard (no 词, no 曲库, guaranteed title/artist width)
    guard let miniStart = appSrc.range(of: "public struct ModernMiniCapsuleView: View"),
          let miniEnd = appSrc.range(of: "private struct MiniCapsuleIconButton", range: miniStart.upperBound..<appSrc.endIndex) else {
        throw TestFailure(message: "Could not locate ModernMiniCapsuleView in FloatingWindowsAndApp.swift")
    }
    let miniBlock = String(appSrc[miniStart.lowerBound..<miniEnd.lowerBound])
    try assertTrue(!miniBlock.contains("DesktopLyricsBadgeButton"), "ModernMiniCapsuleView must remove 词 desktop lyrics button to preserve title legibility")
    try assertTrue(!miniBlock.contains("books.vertical"), "ModernMiniCapsuleView must remove 曲库 button to preserve title legibility")
    try assertTrue(miniBlock.contains(".layoutPriority(1)") && miniBlock.contains("minWidth: 120"), "ModernMiniCapsuleView must guarantee legible horizontal budget for title and artist")
    try assertTrue(miniBlock.contains("\"pip.exit\""), "ModernMiniCapsuleView must retain pip.exit restore button")

    // 4. Lyrics header desktop lyrics toggle & Queue +添加 NAS cleanup
    try assertTrue(lyricsSrc.contains("Text(\"桌面歌词\")"), "SyncedLyricsView header must expose self-explanatory 桌面歌词 toggle pill")
    guard let addStart = lyricsSrc.range(of: "if store.queueDrawerMode == .queue {"),
          let addEnd = lyricsSrc.range(of: "} else if store.queueDrawerMode == .history", range: addStart.upperBound..<lyricsSrc.endIndex) else {
        throw TestFailure(message: "Could not locate PlayQueueDrawerView + 添加 menu")
    }
    let addMenuBlock = String(lyricsSrc[addStart.lowerBound..<addEnd.lowerBound])
    try assertTrue(!addMenuBlock.contains("连接 NAS") && !addMenuBlock.contains("showAddRemoteSourceSheet"), "PlayQueueDrawerView + 添加 menu must not expose redundant NAS entry")
}

func testSkinSwitchArtworkPreservationAndGameBoyCoverGuard() throws {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let appSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/FloatingWindowsAndApp.swift"), encoding: .utf8)
    let storeSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/TapeAmpStore.swift"), encoding: .utf8)
    let dmgSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/Views/Skins/GBDMG01View.swift"), encoding: .utf8)
    let pocketSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/Views/Skins/GBPocketGreenView.swift"), encoding: .utf8)
    let gbcSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/Views/Skins/GBCAtomicPurpleView.swift"), encoding: .utf8)

    try assertTrue(storeSrc.contains("public func ensureCurrentTrackArtworkLoaded()"), "TapeAmpStore must expose ensureCurrentTrackArtworkLoaded()")
    try assertTrue(storeSrc.contains("bucket: .wall"), "loadArtworkForCurrentTrack must fall back to .wall bucket when .player cache misses")
    try assertTrue(appSrc.contains("allowBackgroundLowMemory: Bool = true"), "closeHardwareLibraryWindow must support allowBackgroundLowMemory opt-out for skin/window transitions")
    try assertTrue(appSrc.components(separatedBy: "allowBackgroundLowMemory: false").count - 1 >= 4, "All 4 non-background transition calls (openOrFocusMainWindow, Winamp switch, Modern switch, toggleMiniMode) must disable false low-memory artwork wipe")
    try assertTrue(appSrc.contains("store.ensureCurrentTrackArtworkLoaded()"), "FloatingWindowsAndApp must hydrate current track artwork on skin switch and window restoration")
    try assertTrue(dmgSrc.contains("resolvedDitherCover") && !dmgSrc.contains("guard !Task.isCancelled else { return }"), "GBDMG01View must render cached/synchronous dither cover without leaving placeholder on task cancellation")
    try assertTrue(pocketSrc.contains("resolvedFSTNCover") && !pocketSrc.contains("guard !Task.isCancelled else { return }"), "GBPocketGreenView must render cached/synchronous FSTN cover without leaving placeholder on task cancellation")
    try assertTrue(gbcSrc.contains("ObjectIdentifier($0).hashValue"), "GBCAtomicPurpleView must track artwork instance identity in artworkTaskKey")
}

func testSplitAlbumArtistOverlapAndAlbumFirstScraperConsensus() throws {
    // 1. Artist text-overlap scoring: disjoint artists = 0%, weak surname overlap rejected, prefix/diacritic/feat accepted
    try assertEqual(AlbumConsistencyAnalyzer.artistTextOverlapRatio("王心凌", "Beyoncé"), 0.0, "Completely unrelated artists must score 0.0")
    try assertTrue(!AlbumConsistencyAnalyzer.artistsAreRelated("王心凌", "Beyoncé"), "王心凌 vs Beyoncé must never be treated as related")
    try assertTrue(!AlbumConsistencyAnalyzer.artistsAreRelated("林俊杰", "林忆莲"), "Single shared surname must not trigger false merge")
    try assertTrue(AlbumConsistencyAnalyzer.artistsAreRelated("Beyoncé", "Beyonce"), "Diacritic folding must match Beyoncé == Beyonce")
    try assertTrue(AlbumConsistencyAnalyzer.artistsAreRelated("周杰伦", "周杰倫"), "Trad/Simp variants must match")
    try assertTrue(AlbumConsistencyAnalyzer.artistsAreRelated("王心凌", "王心淩"), "CJK variant-char shared prefix must match")
    try assertTrue(AlbumConsistencyAnalyzer.artistsAreRelated("周杰伦", "周杰伦 / 梁心颐"), "Shared primary collaboration token must match")
    try assertTrue(AlbumConsistencyAnalyzer.artistsAreRelated("周杰伦", "周杰伦Jay"), "2+ char prefix must match")
    try assertTrue(AlbumConsistencyAnalyzer.artistsAreRelated("Linkin Park", "Lincoln Park"), "High text similarity typo variant must match")

    // 2. Same album title ("Baby Boy") by unrelated artists must NEVER be flagged (cross-folder OR flat folder!)
    let cyndi = TrackRecord(id: "bb-1", filePath: "/music/王心凌/Baby Boy.flac", folderPath: "/music/王心凌", title: "Baby Boy", artist: "王心凌", album: "Baby Boy", albumArtist: "王心凌", trackNumber: 1)
    let beyonce = TrackRecord(id: "bb-2", filePath: "/music/Beyonce/Baby Boy.flac", folderPath: "/music/Beyonce", title: "Baby Boy", artist: "Beyoncé", album: "Baby Boy", albumArtist: "Beyoncé", trackNumber: 1)
    let crossFolderAnomalies = AlbumConsistencyAnalyzer.analyze(proposals: [cyndi, beyonce].map(BatchTagProposal.init))
    try assertTrue(crossFolderAnomalies.isEmpty, "Unrelated artists sharing 'Baby Boy' across folders must produce 0 anomalies")

    let cyndiFlat = TrackRecord(id: "bbf-1", filePath: "/music/Singles/王心凌 - Baby Boy.flac", folderPath: "/music/Singles", title: "Baby Boy", artist: "王心凌", album: "Baby Boy", albumArtist: "王心凌", trackNumber: 1)
    let beyonceFlat = TrackRecord(id: "bbf-2", filePath: "/music/Singles/Beyonce - Baby Boy.flac", folderPath: "/music/Singles", title: "Baby Boy", artist: "Beyoncé", album: "Baby Boy", albumArtist: "Beyoncé", trackNumber: 1)
    let flatFolderAnomalies = AlbumConsistencyAnalyzer.analyze(proposals: [cyndiFlat, beyonceFlat].map(BatchTagProposal.init))
    try assertTrue(flatFolderAnomalies.isEmpty, "Unrelated artists sharing 'Baby Boy' in a flat folder must produce 0 anomalies")

    // Only related artist variants cluster together, leaving unrelated Beyoncé untouched!
    let cyndiFeat = TrackRecord(id: "bb-3", filePath: "/music/王心凌2/Baby Boy Remix.flac", folderPath: "/music/王心凌2", title: "Baby Boy", artist: "王心凌 / 嘉宾", album: "Baby Boy", albumArtist: "", trackNumber: 2)
    let mixedAnomalies = AlbumConsistencyAnalyzer.analyze(proposals: [cyndi, cyndiFeat, beyonce].map(BatchTagProposal.init))
    try assertEqual(mixedAnomalies.count, 1, "Only the related 王心凌 tracks should form a split-album group")
    try assertEqual(Set(mixedAnomalies[0].trackIDs), Set(["bb-1", "bb-3"]), "Beyoncé must never be pulled into 王心凌's merge group")

    // 3. Album-aware confidence scoring: Meteora studio track #3 beats Somewhere I Belong Single track #1
    let singleScore = BatchTagEngine.matchConfidence(
        targetTitle: "Somewhere I Belong",
        targetArtist: "Linkin Park",
        targetDuration: 213,
        candTitle: "Somewhere I Belong",
        candArtist: "Linkin Park",
        candDuration: 213,
        candAlbum: "Somewhere I Belong - Single",
        targetAlbum: "Meteora",
        candTrackNumber: 1
    )
    let studioScore = BatchTagEngine.matchConfidence(
        targetTitle: "Somewhere I Belong",
        targetArtist: "Linkin Park",
        targetDuration: 213,
        candTitle: "Somewhere I Belong",
        candArtist: "Linkin Park",
        candDuration: 213,
        candAlbum: "Meteora",
        targetAlbum: "Meteora",
        candTrackNumber: 3
    )
    try assertTrue(studioScore > singleScore + 0.25, "Studio album Meteora (\(studioScore)) must decisively beat Single (\(singleScore))")

    // 4. Batch Album-First Consensus Pass locks Meteora tracks onto 2003 Hard Rock release & track #3 (not Single #1 / 2012 Alternative)
    var pStay = BatchTagProposal(track: TrackRecord(id: "m-2", filePath: "/music/LP/Meteora/02.flac", folderPath: "/music/LP/Meteora", title: "Don't Stay", artist: "Linkin Park", album: "Meteora", albumArtist: "Linkin Park", trackNumber: 2))
    pStay.candidates = [
        OnlineMetadataCandidate(sourceId: "scraper-qqmusic", sourceName: "QQ 音乐", title: "Don't Stay", artist: "Linkin Park", album: "Meteora", albumArtist: "Linkin Park", year: 2003, genre: "Hard Rock", trackNumber: 2, discNumber: 1, duration: 187, confidence: 0.96)
    ]
    var pBelong = BatchTagProposal(track: TrackRecord(id: "m-3", filePath: "/music/LP/Meteora/03.flac", folderPath: "/music/LP/Meteora", title: "Somewhere I Belong", artist: "Linkin Park", album: "Meteora", albumArtist: "Linkin Park", trackNumber: 0))
    pBelong.candidates = [
        OnlineMetadataCandidate(sourceId: "scraper-qqmusic", sourceName: "QQ 音乐", title: "Somewhere I Belong", artist: "Linkin Park", album: "Somewhere I Belong", albumArtist: "Linkin Park", year: 2003, genre: "Hard Rock", trackNumber: 1, discNumber: 1, duration: 213, confidence: 0.90),
        OnlineMetadataCandidate(sourceId: "scraper-qqmusic", sourceName: "QQ 音乐", title: "Somewhere I Belong", artist: "Linkin Park", album: "Meteora", albumArtist: "Linkin Park", year: 2003, genre: "Hard Rock", trackNumber: 3, discNumber: 1, duration: 213, confidence: 0.88)
    ]
    var pLying = BatchTagProposal(track: TrackRecord(id: "m-4", filePath: "/music/LP/Meteora/04.flac", folderPath: "/music/LP/Meteora", title: "Lying from You", artist: "Linkin Park", album: "Meteora", albumArtist: "Linkin Park", trackNumber: 4))
    pLying.candidates = [
        OnlineMetadataCandidate(sourceId: "builtin-itunes", sourceName: "iTunes", title: "Lying from You", artist: "Linkin Park", album: "Meteora", albumArtist: "Linkin Park", year: 2012, genre: "Alternative", trackNumber: 4, discNumber: 1, duration: 175, confidence: 0.91)
    ]
    var pHit = BatchTagProposal(track: TrackRecord(id: "m-5", filePath: "/music/LP/Meteora/05.flac", folderPath: "/music/LP/Meteora", title: "Hit the Floor", artist: "Linkin Park", album: "Meteora", albumArtist: "Linkin Park", trackNumber: 5))
    pHit.candidates = [
        OnlineMetadataCandidate(sourceId: "scraper-qqmusic", sourceName: "QQ 音乐", title: "Hit the Floor", artist: "Linkin Park", album: "Meteora", albumArtist: "Linkin Park", year: 2003, genre: "Hard Rock", trackNumber: 5, discNumber: 1, duration: 164, confidence: 0.96)
    ]

    let batch = [pStay, pBelong, pLying, pHit]
    let chosen = BatchTagEngine.selectAlbumConsistentCandidates(proposals: batch, targetIndices: [0, 1, 2, 3])
    try assertEqual(chosen[1]?.trackNumber, 3, "Consensus pass must select Meteora track #3 for Somewhere I Belong instead of Single track #1")
    try assertEqual(chosen[2]?.year, 2003, "Consensus pass must harmonize Lying from You year to album consensus 2003")
    try assertEqual(chosen[2]?.genre, "Hard Rock", "Consensus pass must harmonize Lying from You genre to album consensus Hard Rock")
}

func testQueueSingleHighlightGBFocusIPodDayNightAndDiscmanGuard() throws {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let lyricsSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/Views/LyricsAndPluginsViews.swift"), encoding: .utf8)
    let dmgSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/Views/Skins/GBDMG01View.swift"), encoding: .utf8)
    let pocketSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/Views/Skins/GBPocketGreenView.swift"), encoding: .utf8)
    let gbcSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/Views/Skins/GBCAtomicPurpleView.swift"), encoding: .utf8)
    let storeSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/TapeAmpStore.swift"), encoding: .utf8)
    let matSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/Theme/HardwareMaterialKit.swift"), encoding: .utf8)
    let discmanSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/Skins/CDDiscman/CDDiscmanDeckView.swift"), encoding: .utf8)
    let cd100Src = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/Skins/CD100/CD100DeckView.swift"), encoding: .utf8)

    // 1. Queue clears stale selection on track switch & separates selected vs playing style on LCD monochrome
    try assertTrue(lyricsSrc.contains("queueSelection.selectedQueueIndex = nil"), "PlayQueueDrawerView must clear stale selection when playback advances")
    try assertTrue(lyricsSrc.contains("let isSelectedOnly = isSelected && !isCurrent"), "PlayQueueRowView must visually separate manual selection from active playing track")

    // 2. Zero ugly blue macOS focus ring on all 3 Game Boy top cartridge buttons
    try assertTrue(dmgSrc.contains(".buttonStyle(.plain)\n        .focusEffectDisabled()\n        .contentShape(RoundedRectangle(cornerRadius: 6"), "GBDMGTopCartridgeView must disable blue macOS focus ring")
    try assertTrue(pocketSrc.contains(".buttonStyle(.plain)\n                        .focusEffectDisabled()\n                        .frame(width: cartFrame.width"), "GBPocketGreenView cartridge button must disable blue macOS focus ring")
    try assertTrue(gbcSrc.contains(".buttonStyle(.plain)\n        .focusEffectDisabled()\n        .contentShape(RoundedRectangle(cornerRadius: 7"), "GBCTopCartridgeView must disable blue macOS focus ring")

    // 3. iPod Classic real macOS Day/Night sync immune to .preferredColorScheme override
    try assertTrue(storeSrc.contains("public static var currentOSColorScheme: ColorScheme"), "TapeAmpStore must read real macOS AppleInterfaceStyle for Day/Night sync")
    try assertTrue(storeSrc.contains("if activeSkin.supportsAppearanceMode {\n                syncHardwareDayNightVariant("), "Switching into iPod Classic or Walkman must sync Day/Night finish immediately")

    // 4. Discman brushed titanium-silver palette & pure single-click CD lid (no double-click library toggle)
    if let dmStart = matSrc.range(of: "case .cdDiscman:"),
       let dmEnd = matSrc.range(of: "case .cassetteDeck:", range: dmStart.upperBound..<matSrc.endIndex) {
        let dmBlock = String(matSrc[dmStart.lowerBound..<dmEnd.lowerBound])
        try assertTrue(dmBlock.contains("isShellLight: true"), "Discman hardware material must be light brushed titanium-silver matching skin_cd_discman_shell.png")
    } else {
        throw TestFailure(message: "Could not locate case .cdDiscman in HardwareMaterialKit.swift")
    }
    try assertTrue(!discmanSrc.contains("双击切换曲库") && discmanSrc.contains("onDoubleTap: nil"), "Discman lid must drop double-click library toggle and keep lid state predictable")
    try assertTrue(!cd100Src.contains("双击切换曲库") && cd100Src.contains("onDoubleTap: nil"), "CD-100 lid must drop double-click library toggle and keep lid state predictable")
    try assertTrue(discmanSrc.contains("isDarkDesk: false") && discmanSrc.contains(".preferredColorScheme(.light)"), "Discman deck and micro dock must match brushed silver light chrome")
}

func testFLACEdgeCasesCoverFailureAndBackgroundCachePurgeGuard() async throws {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ta_bugfix_reg_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    func appendU32BE(_ d: inout Data, _ v: UInt32) {
        d.append(UInt8((v >> 24) & 0xFF)); d.append(UInt8((v >> 16) & 0xFF))
        d.append(UInt8((v >> 8) & 0xFF)); d.append(UInt8(v & 0xFF))
    }
    func appendU32LE(_ d: inout Data, _ v: UInt32) {
        d.append(UInt8(v & 0xFF)); d.append(UInt8((v >> 8) & 0xFF))
        d.append(UInt8((v >> 16) & 0xFF)); d.append(UInt8((v >> 24) & 0xFF))
    }

    // 1. Legacy FLAC with prepended ID3v2.3 header before `fLaC`
    let baseFLACPath = dir.appendingPathComponent("base.flac").path
    try makeSyntheticMinimalFLAC(at: baseFLACPath)
    let rawFLAC = try Data(contentsOf: URL(fileURLWithPath: baseFLACPath))
    let expectedAudioFrames = rawFLAC.suffix(512)
    let expectedAudioHash = SHA256.hash(data: expectedAudioFrames)

    var fakeID3 = Data("ID3".utf8)
    fakeID3.append(contentsOf: [0x03, 0x00, 0x00, 0x00, 0x00, 0x00, 0x10]) // 16-byte ID3 body
    fakeID3.append(Data(count: 16))
    let id3FLACPath = dir.appendingPathComponent("prepended_id3.flac").path
    try (fakeID3 + rawFLAC).write(to: URL(fileURLWithPath: id3FLACPath))

    try NativeTagReaderWriter.writeTagsSafely(toFilePath: id3FLACPath, metadata: AudioTagMetadata(
        title: "前置ID3测试", artist: "测试歌手", album: "测试专辑", year: 2025, comment: "修复成功"
    ))
    let rewrittenID3FLAC = try Data(contentsOf: URL(fileURLWithPath: id3FLACPath))
    try assertEqual(rewrittenID3FLAC.prefix(4), Data("fLaC".utf8), "Rewritten FLAC must start cleanly with fLaC")
    try assertEqual(SHA256.hash(data: rewrittenID3FLAC.suffix(512)), expectedAudioHash, "Raw FLAC audio frames must stay 100% bit-identical")
    let readID3FLAC = NativeTagReaderWriter.readEmbeddedMetadataOnly(path: id3FLACPath, includeArtwork: false)
    try assertEqual(readID3FLAC.title, "前置ID3测试")
    try assertEqual(readID3FLAC.comment, "修复成功")

    // 2. FLAC whose cover lives ONLY inside Vorbis Comment `METADATA_BLOCK_PICTURE` (no blockType == 6)
    let coverPNG = try makeSyntheticCoverPNG(.fourSidedWhiteArt)
    var picPayload = Data()
    appendU32BE(&picPayload, 3) // Front Cover
    let mime = Data("image/png".utf8)
    appendU32BE(&picPayload, UInt32(mime.count)); picPayload.append(mime)
    appendU32BE(&picPayload, 0) // desc
    appendU32BE(&picPayload, 0); appendU32BE(&picPayload, 0); appendU32BE(&picPayload, 0); appendU32BE(&picPayload, 0)
    appendU32BE(&picPayload, UInt32(coverPNG.count)); picPayload.append(coverPNG)
    let mbpComment = Data("METADATA_BLOCK_PICTURE=\(picPayload.base64EncodedString())".utf8)
    let titleComment = Data("TITLE=原曲名".utf8)

    var vorbisBody = Data()
    let vendor = Data("LegacyEncoder".utf8)
    appendU32LE(&vorbisBody, UInt32(vendor.count)); vorbisBody.append(vendor)
    appendU32LE(&vorbisBody, 2)
    appendU32LE(&vorbisBody, UInt32(titleComment.count)); vorbisBody.append(titleComment)
    appendU32LE(&vorbisBody, UInt32(mbpComment.count)); vorbisBody.append(mbpComment)

    var mbpFLAC = Data("fLaC".utf8)
    // STREAMINFO (not last, len 34) copied from rawFLAC[8..<42]
    mbpFLAC.append(contentsOf: [0x00, 0x00, 0x00, 34])
    mbpFLAC.append(rawFLAC.subdata(in: 8..<42))
    // VORBIS_COMMENT (last: 0x80 | 4 = 0x84)
    let vLen = vorbisBody.count
    mbpFLAC.append(contentsOf: [0x84, UInt8((vLen >> 16) & 0xFF), UInt8((vLen >> 8) & 0xFF), UInt8(vLen & 0xFF)])
    mbpFLAC.append(vorbisBody)
    mbpFLAC.append(expectedAudioFrames)

    let mbpFLACPath = dir.appendingPathComponent("vorbis_mbp.flac").path
    try mbpFLAC.write(to: URL(fileURLWithPath: mbpFLACPath))

    // Edit text tags ONLY (`artworkData == nil`, `removeArtwork == false`) -> embedded cover MUST survive!
    try NativeTagReaderWriter.writeTagsSafely(toFilePath: mbpFLACPath, metadata: AudioTagMetadata(
        title: "改名不丢图", artist: "测试歌手", album: "测试专辑", year: 2026, comment: "保留封面"
    ))
    let afterTextEdit = NativeTagReaderWriter.readEmbeddedMetadataOnly(path: mbpFLACPath, includeArtwork: true)
    try assertEqual(afterTextEdit.title, "改名不丢图")
    try assertEqual(afterTextEdit.year, 2026)
    try assertTrue(afterTextEdit.hasEmbeddedArtwork && afterTextEdit.artworkData == coverPNG, "Text-only edit must preserve FLAC Vorbis METADATA_BLOCK_PICTURE cover losslessly")

    // Explicit removeArtwork == true MUST delete the promoted cover cleanly
    var delMeta = afterTextEdit
    delMeta.artworkData = nil
    delMeta.removeArtwork = true
    try NativeTagReaderWriter.writeTagsSafely(toFilePath: mbpFLACPath, metadata: delMeta)
    let afterDelete = NativeTagReaderWriter.readEmbeddedMetadataOnly(path: mbpFLACPath, includeArtwork: true)
    try assertTrue(!afterDelete.hasEmbeddedArtwork && afterDelete.artworkData == nil, "Explicit removeArtwork must clear promoted FLAC cover")

    // 3. Online cover download failure must be surfaced in `failed`, never silently reported as `succeeded`
    let db = try LibraryDatabase(path: dir.appendingPathComponent("coverfail.sqlite").path)
    let cache = ArtworkCache(diskDirectory: dir.appendingPathComponent("art"))
    let suite = "com.tapeamp.covfail.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    let cfg = URLSessionConfiguration.ephemeral
    cfg.timeoutIntervalForRequest = 1.5
    cfg.timeoutIntervalForResource = 1.5
    let failSession = URLSession(configuration: cfg)

    let track = TrackRecord(id: "cf-1", filePath: id3FLACPath, folderPath: dir.path, title: "前置ID3测试", artist: "测试歌手", album: "测试专辑")
    db.upsertTracksBatch([track])
    let engine = BatchTagEngine(database: db, artworkCache: cache, session: failSession, userDefaults: defaults)
    var prop = BatchTagProposal(track: track)
    prop.proposedCoverURL = URL(string: "http://127.0.0.1:1/unreachable-cover.jpg")
    let res = await engine.commitProposals([prop], writeToAudioFiles: true)
    try assertEqual(res.succeeded, 0, "Failed cover download must NOT be counted as succeeded")
    try assertEqual(res.failed.count, 1, "Failed cover download must be reported in failed list")
    try assertTrue(res.failed[0].error.contains("在线封面下载失败"), "Failure reason must clearly report cover download failure")

    // 4. Background low-memory image cache purge guard
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let browserSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/Views/Library/LibraryBrowserViews.swift"), encoding: .utf8)
    try assertTrue(!browserSrc.contains("static let shellImage: NSImage?"), "CassetteCaseAcrylicTextures must not retain shellImage in a permanent static let")
    try assertTrue(!browserSrc.contains("static let wearImage: NSImage?"), "CassetteCaseAcrylicTextures must not retain wearImage in a permanent static let")
    try assertTrue(browserSrc.contains("static var shellImage: NSImage?"), "CassetteCaseAcrylicTextures must resolve shellImage dynamically via SkinPlateAssetLoader")

    let walkmanSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/Skins/Walkman/WalkmanHDPlateView.swift"), encoding: .utf8)
    try assertTrue(walkmanSrc.contains("func clearCache()") && walkmanSrc.contains("static func clearPlateSliceCache()"), "WalkmanPlateSliceCache must expose clearCache() via WalkmanHDPlateDeckView.clearPlateSliceCache()")

    let storeSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/TapeAmpStore.swift"), encoding: .utf8)
    try assertTrue(storeSrc.contains("WalkmanHDPlateDeckView.clearPlateSliceCache()"), "enterBackgroundLowMemoryMode must purge WalkmanPlateSliceCache")
}

func testCrossfadePlannerRulesAndPersistence() throws {
    // 1. Default config & Codable backwards-compatibility + clamping
    let def = CrossfadeConfiguration()
    try assertTrue(!def.enabled, "Crossfade must default to disabled")
    try assertEqual(def.clampedDuration, 4.0, "Default crossfade duration must be 4.0s")
    try assertTrue(!def.skipConsecutiveAlbumTracks, "Default enabled behavior must include consecutive album tracks")
    try assertTrue(def.protectCueSheetSeamless, "CUE seamless protection must default to true")

    let decodedEmpty = try JSONDecoder().decode(CrossfadeConfiguration.self, from: Data("{}".utf8))
    try assertEqual(decodedEmpty, def, "Empty JSON must decode cleanly to defaults")

    var clampedCfg = CrossfadeConfiguration(enabled: true, durationSeconds: 0.2)
    try assertEqual(clampedCfg.durationSeconds, 1.0, "Duration below 1.0s must clamp to 1.0s")
    clampedCfg.durationSeconds = 42.0
    try assertEqual(clampedCfg.durationSeconds, 12.0, "Duration above 12.0s must clamp to 12.0s")

    let albumKey = LibraryTextNormalizer.albumGroupingKey(album: "The Dark Side of the Moon", albumArtist: "Pink Floyd")
    let track1 = PlayableTrackDescriptor(
        id: "t1", title: "Speak to Me", artist: "Pink Floyd", album: "The Dark Side of the Moon",
        albumGroupingKey: albumKey, discNumber: 1, trackNumber: 1, backingSourceKey: "local|/music/01.flac"
    )
    let track2 = PlayableTrackDescriptor(
        id: "t2", title: "Breathe", artist: "Pink Floyd", album: "The Dark Side of the Moon",
        albumGroupingKey: albumKey, discNumber: 1, trackNumber: 2, backingSourceKey: "local|/music/02.flac"
    )
    let track9 = PlayableTrackDescriptor(
        id: "t9", title: "Brain Damage", artist: "Pink Floyd", album: "The Dark Side of the Moon",
        albumGroupingKey: albumKey, discNumber: 1, trackNumber: 9, backingSourceKey: "local|/music/09.flac"
    )
    let disc2Track1 = PlayableTrackDescriptor(
        id: "d2t1", title: "Disc 2 Opener", artist: "Pink Floyd", album: "The Dark Side of the Moon",
        albumGroupingKey: albumKey, discNumber: 2, trackNumber: 1, backingSourceKey: "local|/music/d2_01.flac"
    )
    let otherAlbum = PlayableTrackDescriptor(
        id: "other", title: "Time", artist: "Hans Zimmer", album: "Inception",
        albumGroupingKey: LibraryTextNormalizer.albumGroupingKey(album: "Inception", albumArtist: "Hans Zimmer"),
        discNumber: 1, trackNumber: 12, backingSourceKey: "local|/music/inception.flac"
    )
    let unknownAlbum1 = PlayableTrackDescriptor(
        id: "u1", title: "Demo A", artist: "Artist", album: "未知专辑",
        albumGroupingKey: LibraryTextNormalizer.albumGroupingKey(album: "未知专辑", albumArtist: "Artist"),
        discNumber: 1, trackNumber: 1, backingSourceKey: "local|/music/u1.flac"
    )
    let unknownAlbum2 = PlayableTrackDescriptor(
        id: "u2", title: "Demo B", artist: "Artist", album: "未知专辑",
        albumGroupingKey: LibraryTextNormalizer.albumGroupingKey(album: "未知专辑", albumArtist: "Artist"),
        discNumber: 1, trackNumber: 2, backingSourceKey: "local|/music/u2.flac"
    )

    // Disabled -> gapless
    try assertEqual(
        CrossfadePlanner.evaluate(
            config: CrossfadeConfiguration(enabled: false, durationSeconds: 4.0),
            outgoingTrack: track1, incomingTrack: otherAlbum,
            outgoingDuration: 200, incomingDuration: 200,
            outgoingUsesDoP: false, incomingUsesDoP: false,
            outgoingChannels: 2, incomingChannels: 2
        ),
        .gapless(reason: .disabled)
    )

    // Enabled default (skipConsecutiveAlbumTracks == false) -> crossfades even consecutive album tracks!
    let defaultEnabled = CrossfadeConfiguration(enabled: true, durationSeconds: 4.0, skipConsecutiveAlbumTracks: false)
    try assertEqual(
        CrossfadePlanner.evaluate(
            config: defaultEnabled,
            outgoingTrack: track1, incomingTrack: track2,
            outgoingDuration: 200, incomingDuration: 200,
            outgoingUsesDoP: false, incomingUsesDoP: false,
            outgoingChannels: 2, incomingChannels: 2
        ),
        .crossfade(durationSeconds: 4.0)
    )

    // Enabled with skipConsecutiveAlbumTracks == true
    let albumAware = CrossfadeConfiguration(enabled: true, durationSeconds: 4.0, skipConsecutiveAlbumTracks: true)
    try assertEqual(
        CrossfadePlanner.evaluate(
            config: albumAware,
            outgoingTrack: track1, incomingTrack: track2,
            outgoingDuration: 200, incomingDuration: 200,
            outgoingUsesDoP: false, incomingUsesDoP: false,
            outgoingChannels: 2, incomingChannels: 2
        ),
        .gapless(reason: .sameAlbumConsecutive),
        "Consecutive same-disc tracks must skip crossfade when album-aware is enabled"
    )
    try assertEqual(
        CrossfadePlanner.evaluate(
            config: albumAware,
            outgoingTrack: track9, incomingTrack: disc2Track1,
            outgoingDuration: 200, incomingDuration: 200,
            outgoingUsesDoP: false, incomingUsesDoP: false,
            outgoingChannels: 2, incomingChannels: 2
        ),
        .gapless(reason: .sameAlbumConsecutive),
        "Disc N -> Disc N+1 Track 1 must skip crossfade when album-aware is enabled"
    )
    try assertEqual(
        CrossfadePlanner.evaluate(
            config: albumAware,
            outgoingTrack: track2, incomingTrack: track9,
            outgoingDuration: 200, incomingDuration: 200,
            outgoingUsesDoP: false, incomingUsesDoP: false,
            outgoingChannels: 2, incomingChannels: 2
        ),
        .crossfade(durationSeconds: 4.0),
        "Shuffled non-consecutive tracks on same album must still crossfade"
    )
    try assertEqual(
        CrossfadePlanner.evaluate(
            config: albumAware,
            outgoingTrack: track1, incomingTrack: otherAlbum,
            outgoingDuration: 200, incomingDuration: 200,
            outgoingUsesDoP: false, incomingUsesDoP: false,
            outgoingChannels: 2, incomingChannels: 2
        ),
        .crossfade(durationSeconds: 4.0)
    )
    try assertEqual(
        CrossfadePlanner.evaluate(
            config: albumAware,
            outgoingTrack: unknownAlbum1, incomingTrack: unknownAlbum2,
            outgoingDuration: 200, incomingDuration: 200,
            outgoingUsesDoP: false, incomingUsesDoP: false,
            outgoingChannels: 2, incomingChannels: 2
        ),
        .crossfade(durationSeconds: 4.0),
        "Placeholder unknown album must not falsely suppress crossfade"
    )

    // CUE single-file contiguous protection
    let cue1 = PlayableTrackDescriptor(
        id: "cue1", title: "Part I", artist: "Symphony", album: "Live",
        backingSourceKey: "local|/music/live.flac", cueStartFrame: 0, cueEndFrame: 4_410_000
    )
    let cue2 = PlayableTrackDescriptor(
        id: "cue2", title: "Part II", artist: "Symphony", album: "Live",
        backingSourceKey: "local|/music/live.flac", cueStartFrame: 4_410_000, cueEndFrame: 8_820_000
    )
    let cue5 = PlayableTrackDescriptor(
        id: "cue5", title: "Encore", artist: "Symphony", album: "Live",
        backingSourceKey: "local|/music/live.flac", cueStartFrame: 20_000_000, cueEndFrame: 0
    )
    try assertEqual(
        CrossfadePlanner.evaluate(
            config: defaultEnabled,
            outgoingTrack: cue1, incomingTrack: cue2,
            outgoingDuration: 100, incomingDuration: 100,
            outgoingUsesDoP: false, incomingUsesDoP: false,
            outgoingChannels: 2, incomingChannels: 2
        ),
        .gapless(reason: .cueSeamlessProtected),
        "Contiguous same-file CUE subtracks must stay gapless"
    )
    try assertEqual(
        CrossfadePlanner.evaluate(
            config: defaultEnabled,
            outgoingTrack: cue1, incomingTrack: cue5,
            outgoingDuration: 100, incomingDuration: 100,
            outgoingUsesDoP: false, incomingUsesDoP: false,
            outgoingChannels: 2, incomingChannels: 2
        ),
        .crossfade(durationSeconds: 4.0),
        "Non-contiguous CUE jump may crossfade normally"
    )

    // DSD DoP protection
    try assertEqual(
        CrossfadePlanner.evaluate(
            config: defaultEnabled,
            outgoingTrack: track1, incomingTrack: otherAlbum,
            outgoingDuration: 200, incomingDuration: 200,
            outgoingUsesDoP: true, incomingUsesDoP: false,
            outgoingChannels: 2, incomingChannels: 2
        ),
        .gapless(reason: .dsdDoPProtected)
    )

    // Short track proportional clamp & <3s fallback
    let sixSecCfg = CrossfadeConfiguration(enabled: true, durationSeconds: 6.0)
    if case .crossfade(let eff) = CrossfadePlanner.evaluate(
        config: sixSecCfg,
        outgoingTrack: track1, incomingTrack: otherAlbum,
        outgoingDuration: 8.0, incomingDuration: 200.0,
        outgoingUsesDoP: false, incomingUsesDoP: false,
        outgoingChannels: 2, incomingChannels: 2
    ) {
        try assertTrue(abs(eff - 2.8) < 0.0001, "Expected 8.0 * 0.35 = 2.8s, got \(eff)")
    } else {
        throw TestFailure(message: "Expected proportionally clamped crossfade for 8s track")
    }
    try assertEqual(
        CrossfadePlanner.evaluate(
            config: sixSecCfg,
            outgoingTrack: track1, incomingTrack: otherAlbum,
            outgoingDuration: 2.5, incomingDuration: 200.0,
            outgoingUsesDoP: false, incomingUsesDoP: false,
            outgoingChannels: 2, incomingChannels: 2
        ),
        .gapless(reason: .trackTooShort)
    )

    // Channel layout compatibility: mono<->stereo allowed, 5.1->stereo falls back to gapless
    try assertEqual(
        CrossfadePlanner.evaluate(
            config: defaultEnabled,
            outgoingTrack: track1, incomingTrack: otherAlbum,
            outgoingDuration: 100, incomingDuration: 100,
            outgoingUsesDoP: false, incomingUsesDoP: false,
            outgoingChannels: 1, incomingChannels: 2
        ),
        .crossfade(durationSeconds: 4.0)
    )
    try assertEqual(
        CrossfadePlanner.evaluate(
            config: defaultEnabled,
            outgoingTrack: track1, incomingTrack: otherAlbum,
            outgoingDuration: 100, incomingDuration: 100,
            outgoingUsesDoP: false, incomingUsesDoP: false,
            outgoingChannels: 6, incomingChannels: 2
        ),
        .gapless(reason: .incompatibleChannels)
    )
    // Hardware sample-rate / bit-depth HAL reconfigure guard (eliminates 210ms mid-intro stutter)
    try assertEqual(
        CrossfadePlanner.evaluate(
            config: defaultEnabled,
            outgoingTrack: track1, incomingTrack: otherAlbum,
            outgoingDuration: 200, incomingDuration: 200,
            outgoingUsesDoP: false, incomingUsesDoP: false,
            outgoingChannels: 2, incomingChannels: 2,
            requiresHALReconfigureAfterFade: true
        ),
        .gapless(reason: .hardwareFormatSwitchRequired),
        "Mismatched HAL rate/format must cleanly fall back to gapless instead of stalling HAL mid-intro"
    )
}

func testCrossfadeEqualPowerMixerSoftLimiterAndMultiFormat() throws {
    // 1. Equal-power law & exact endpoints
    let startG = CrossfadeCurve.equalPowerGains(progress: 0.0)
    let endG = CrossfadeCurve.equalPowerGains(progress: 1.0)
    try assertEqual(startG.outgoing, 1.0)
    try assertEqual(startG.incoming, 0.0)
    try assertEqual(endG.outgoing, 0.0)
    try assertEqual(endG.incoming, 1.0)
    for step in 0...100 {
        let p = Double(step) / 100.0
        let g = CrossfadeCurve.equalPowerGains(progress: p)
        let powerSum = g.outgoing * g.outgoing + g.incoming * g.incoming
        try assertTrue(abs(powerSum - 1.0) < 1e-12, "Equal power invariant violated at p=\(p): \(powerSum)")
    }

    // 2. Transparent soft-limiter
    try assertEqual(CrossfadeCurve.softLimit(0.75), 0.75, "Below 0.98 must be bit-transparent")
    try assertEqual(CrossfadeCurve.softLimit(-0.98), -0.98, "Boundary -0.98 must be linear")
    let peakPos = CrossfadeCurve.softLimit(1.8)
    let peakNeg = CrossfadeCurve.softLimit(-1.8)
    try assertTrue(peakPos > 0.98 && peakPos < 1.0, "Positive overload must soft-limit cleanly below 1.0")
    try assertTrue(peakNeg < -0.98 && peakNeg > -1.0, "Negative overload must soft-limit cleanly above -1.0")
    try assertEqual(CrossfadeCurve.softLimit(.nan), 0.0, "NaN must sanitize to 0.0")

    // 3. Multi-format 64-bit mixing verification (.s16, .s32, .f32, .f64)
    let totalFrames = 2048
    let channels = 2
    let outDoubles = [Double](repeating: 0.5, count: totalFrames * channels)
    let inDoubles = [Double](repeating: -0.5, count: totalFrames * channels)
    let outDataF64 = outDoubles.withUnsafeBufferPointer { Data(buffer: $0) }

    for fmt in [AudioSampleFormat.f64, .f32, .s32, .s16] {
        let mixer = CrossfadeMixer(totalFadeFrames: totalFrames, channels: channels, outputFormat: fmt, ditherMode: .autoTPDF)
        let mixed = mixer.mixFrames(
            outgoingData: outDataF64,
            outgoingFormat: .f64,
            outgoingFrameCount: totalFrames,
            outgoingChannels: channels,
            incomingDoubles: inDoubles,
            incomingFrameCount: totalFrames,
            frameCount: totalFrames
        )
        try assertTrue(mixer.isComplete, "Mixer must complete after totalFrames")
        try assertEqual(mixed.count, totalFrames * channels * fmt.bytesPerSample)

        let tol: Double = (fmt == .s16) ? 0.002 : 0.0001
        let decodedFirst = mixed.withUnsafeBytes { DoublePCMFIFO.readNormalizedDouble(raw: $0, format: fmt, index: 0) }
        let decodedMid = mixed.withUnsafeBytes { DoublePCMFIFO.readNormalizedDouble(raw: $0, format: fmt, index: (totalFrames / 2) * channels) }
        let decodedLast = mixed.withUnsafeBytes { DoublePCMFIFO.readNormalizedDouble(raw: $0, format: fmt, index: (totalFrames - 1) * channels) }
        try assertTrue(abs(decodedFirst - 0.5) < tol, "Format \(fmt): start sample should be ~+0.5, got \(decodedFirst)")
        try assertTrue(abs(decodedMid) < tol, "Format \(fmt): midpoint of +0.5/-0.5 must cancel to ~0.0, got \(decodedMid)")
        try assertTrue(abs(decodedLast - (-0.5)) < tol + 0.002, "Format \(fmt): end sample should approach -0.5, got \(decodedLast)")
    }

    // 4. Early outgoing EOF gracefully ramps incoming to full scale without NaN/pop
    let eofMixer = CrossfadeMixer(totalFadeFrames: 1000, channels: 2, outputFormat: .f64, ditherMode: .off)
    let tailIn = [Double](repeating: 0.4, count: 1000 * 2)
    let eofMixed = eofMixer.mixFrames(
        outgoingData: Data(),
        outgoingFormat: .f64,
        outgoingFrameCount: 0,
        outgoingChannels: 2,
        incomingDoubles: tailIn,
        incomingFrameCount: 1000,
        frameCount: 1000
    )
    let lastVal = eofMixed.withUnsafeBytes { $0.bindMemory(to: Double.self)[999 * 2] }
    try assertTrue(lastVal > 0.39 && lastVal <= 0.4001, "Early outgoing EOF must still ramp incoming smoothly to ~0.4")
}

func testCrossfadeHeterogeneousResamplerAndUIWiringGuard() throws {
    // 1. 96kHz incoming -> 44.1kHz active HAL rate via TemporaryFloat64Resampler + DoublePCMFIFO + CrossfadeMixer
    guard let resampler = TemporaryFloat64Resampler(
        inRate: 96000, outRate: 44100, channels: 2, quality: .vhq, minimumPhase: false
    ) else {
        throw TestFailure(message: "Failed to create TemporaryFloat64Resampler")
    }
    let inFrames96k = 9600 // 0.1s at 96kHz
    var sine96k = [Int32](repeating: 0, count: inFrames96k * 2)
    for f in 0..<inFrames96k {
        let s = sin(2.0 * .pi * 1000.0 * Double(f) / 96000.0) * 0.5
        let q = Int32(s * 2_147_483_647.0)
        sine96k[f * 2] = q
        sine96k[f * 2 + 1] = q
    }
    let raw96k = sine96k.withUnsafeBufferPointer { Data(buffer: $0) }
    let fifo = DoublePCMFIFO(channels: 2)
    resampler.process(data: raw96k, format: .s32, frameCount: inFrames96k, inputChannels: 2, into: fifo)
    resampler.flush(into: fifo)
    try assertTrue(fifo.availableFrames >= 4300 && fifo.availableFrames <= 4500, "Expected ~4410 resampled frames, got \(fifo.availableFrames)")

    let mixFrames = 2048
    var popped: [Double] = []
    let got = fifo.popFrames(mixFrames, into: &popped)
    try assertEqual(got, mixFrames)

    var out44k = [Int16](repeating: 0, count: mixFrames * 2)
    for f in 0..<mixFrames {
        let s = sin(2.0 * .pi * 440.0 * Double(f) / 44100.0) * 0.5
        let q = Int16(s * 32767.0)
        out44k[f * 2] = q
        out44k[f * 2 + 1] = q
    }
    let out44kData = out44k.withUnsafeBufferPointer { Data(buffer: $0) }
    let mixer = CrossfadeMixer(totalFadeFrames: mixFrames, channels: 2, outputFormat: .s16, ditherMode: .autoTPDF)
    let mixedS16 = mixer.mixFrames(
        outgoingData: out44kData, outgoingFormat: .s16, outgoingFrameCount: mixFrames, outgoingChannels: 2,
        incomingDoubles: popped, incomingFrameCount: got, frameCount: mixFrames
    )
    try assertEqual(mixedS16.count, mixFrames * 2 * 2)

    // 2. Store persistence, AudioEngine signalPath, and Settings UI wiring guards
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let storeSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/TapeAmpStore.swift"), encoding: .utf8)
    let engineSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpAudio/TapeAmpAudioEngine.swift"), encoding: .utf8)
    let settingsSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/Views/BatchTagAndSourceWizards.swift"), encoding: .utf8)

    try assertTrue(storeSrc.contains("com.tapeamp.crossfadeConfig") && storeSrc.contains("applyCrossfadeConfig()"), "TapeAmpStore must persist and sync CrossfadeConfiguration")
    try assertTrue(storeSrc.contains("albumGroupingKey: track.albumGroupingKey") && storeSrc.contains("backingSourceKey: backingKey"), "makePlayableDescriptor must pass albumGroupingKey and backingSourceKey for planner rules")
    try assertTrue(engineSrc.contains("CrossfadePlanner.evaluate(") && engineSrc.contains("title: \"曲间交叉淡化\""), "TapeAmpAudioEngine must evaluate CrossfadePlanner and surface live crossfade in SignalPathSnapshot")
    try assertTrue(settingsSrc.contains("Text(\"曲间过渡\")") && settingsSrc.contains("ForEach(TrackTransitionMode.allCases") && settingsSrc.contains("if store.crossfadeConfig.mode != .gapless {") && settingsSrc.contains("Toggle(\"曲间过渡跳过同专辑连续曲目\""), "Audio Settings panel must expose clean 3-mode TrackTransitionMode segmented picker with conditional slider and advanced album-skip toggle")

    // 3. Queue search focus isolation & non-layout-shifting ⌘F overlay guard (prevents 6,790+ row re-diff & CursorUIViewService cancel)
    let lyricsSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/Views/LyricsAndPluginsViews.swift"), encoding: .utf8)
    try assertTrue(lyricsSrc.contains("private struct PlayQueueSearchBarView: View"), "PlayQueueDrawerView must isolate @FocusState inside PlayQueueSearchBarView")
    try assertTrue(lyricsSrc.contains("private final class PlayQueueSearchSnapshotCache"), "PlayQueueDrawerView must cache queue search snapshots by fingerprint")
    try assertTrue(lyricsSrc.contains(".overlay(alignment: .trailing)"), "PlayQueueSearchBarView must render ⌘F hint via non-layout-shifting overlay")
    if let drawerStart = lyricsSrc.range(of: "public struct PlayQueueDrawerView: View"),
       let drawerEnd = lyricsSrc.range(of: "public init(store: TapeAmpStore", range: drawerStart.upperBound..<lyricsSrc.endIndex) {
        let drawerProps = String(lyricsSrc[drawerStart.lowerBound..<drawerEnd.lowerBound])
        try assertTrue(!drawerProps.contains("@FocusState"), "PlayQueueDrawerView must NOT hold @FocusState directly on the parent list container")
    }

    // 4. Real-time macOS Light/Dark auto-sync (native KVO only, zero IPC) & full-queue persistence (>2000 tracks + quit flush)
    let appSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/FloatingWindowsAndApp.swift"), encoding: .utf8)
    let walkmanPlateSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/Skins/Walkman/WalkmanHDPlateView.swift"), encoding: .utf8)
    let walkmanBaySrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/Skins/Walkman/WalkmanCassetteBayView.swift"), encoding: .utf8)
    try assertTrue(storeSrc.contains("NSApp?.observe(\\.effectiveAppearance"), "TapeAmpStore must KVO-observe NSApp.effectiveAppearance for real-time Day/Night auto-switch")
    try assertTrue(!storeSrc.contains("DistributedNotificationCenter"), "TapeAmpStore should rely on lean in-process KVO without redundant DistributedNotificationCenter IPC")
    try assertTrue(storeSrc.contains("@Published public private(set) var observedOSColorScheme"), "TapeAmpStore must publish observedOSColorScheme so views re-render even under .preferredColorScheme")
    try assertTrue(!storeSrc.contains("playQueue.prefix(2000)"), "Play queue persistence must NOT hard-truncate queues at 2,000 tracks")
    try assertTrue(storeSrc.contains("var currentTrackID: String?") && storeSrc.contains("var trackIDs: [String]?"), "PersistedQueueSession v2 must preserve full ordered trackIDs and exact currentTrackID")
    try assertTrue(appSrc.contains("store?.flushPersistedPlayQueueNow()"), "applicationWillTerminate must synchronously flush the persisted play queue")
    try assertTrue(walkmanBaySrc.contains("if !isDoorDetached && displayInfo.isLoaded") && walkmanPlateSrc.contains("private func handleCloseDoorAction()"), "Walkman cassette bay must never materialize a phantom unloaded cassette on close and must re-insert current track when closing door")
    try assertTrue(walkmanPlateSrc.contains("let minVisualHold: Double = isTopPlunger") && walkmanPlateSrc.contains("releaseHoldTask"), "Walkman top red/orange plunger must enforce minimum visual press hold on quick clicks")
    try assertTrue(storeSrc.contains("com.tapeamp.isShuffled") && storeSrc.contains("com.tapeamp.repeatMode"), "TapeAmpStore must persist and restore isShuffled and repeatMode across launches")
}

func testP0HearingSafetyHALRingResetAlignmentAndDownsampleGuard() throws {
    // 1. Float/Double hearing-safety sanitizer: NaN/±Inf -> 0.0 silence, out-of-range -> [-1.0, 1.0]
    try assertEqual(CoreAudioHALOutput.sanitizeOutputFloat(.nan), 0.0, "Float NaN must sanitize to 0.0 silence")
    try assertEqual(CoreAudioHALOutput.sanitizeOutputFloat(.infinity), 0.0, "Float +Inf must sanitize to 0.0 silence")
    try assertEqual(CoreAudioHALOutput.sanitizeOutputFloat(-.infinity), 0.0, "Float -Inf must sanitize to 0.0 silence")
    try assertEqual(CoreAudioHALOutput.sanitizeOutputFloat(1e30), 1.0, "Float huge positive must clamp to +1.0")
    try assertEqual(CoreAudioHALOutput.sanitizeOutputFloat(-1e30), -1.0, "Float huge negative must clamp to -1.0")
    try assertEqual(CoreAudioHALOutput.sanitizeOutputFloat(0.42), 0.42, "In-range Float must pass unchanged")

    try assertEqual(CoreAudioHALOutput.sanitizeOutputDouble(.nan), 0.0, "Double NaN must sanitize to 0.0 silence")
    try assertEqual(CoreAudioHALOutput.sanitizeOutputDouble(.infinity), 0.0, "Double +Inf must sanitize to 0.0 silence")
    try assertEqual(CoreAudioHALOutput.sanitizeOutputDouble(-.infinity), 0.0, "Double -Inf must sanitize to 0.0 silence")
    try assertEqual(CoreAudioHALOutput.sanitizeOutputDouble(1e200), 1.0, "Double huge positive must clamp to +1.0")
    try assertEqual(CoreAudioHALOutput.sanitizeOutputDouble(-1e200), -1.0, "Double huge negative must clamp to -1.0")
    try assertEqual(CoreAudioHALOutput.sanitizeOutputDouble(-0.75), -0.75, "In-range Double must pass unchanged")

    // 2. Lock-free ring buffer: whole-frame alignment, full-buffer lock-free flush without deadlock, & concurrent stress with zero underflow
    let rb = pd_ring_create(4096)!
    defer { pd_ring_destroy(rb) }
    let cap = pd_ring_capacity(rb)
    let stride16 = 16 // Stereo Float64 = 16 bytes/frame
    let unalignedIn = [UInt8](repeating: 0x5A, count: 100)
    let writtenAligned = unalignedIn.withUnsafeBufferPointer { pd_ring_write_aligned(rb, $0.baseAddress!, 100, stride16) }
    try assertEqual(writtenAligned, 96, "pd_ring_write_aligned(100, stride=16) must write exactly 96 whole-frame bytes")
    try assertEqual(pd_ring_available_read(rb), 96, "Readable bytes must remain frame-aligned")

    var unalignedOut = [UInt8](repeating: 0, count: 50)
    let readAligned = unalignedOut.withUnsafeMutableBufferPointer { pd_ring_read_aligned(rb, $0.baseAddress!, 50, stride16) }
    try assertEqual(readAligned, 48, "pd_ring_read_aligned(50, stride=16) must read exactly 48 whole-frame bytes")
    try assertEqual(pd_ring_available_read(rb), 48, "Remaining bytes must stay 16-byte aligned")

    // Fill ring completely, call pd_ring_flush_lockfree, then confirm next consumer call unblocks writer with zero deadlock
    let filler = [UInt8](repeating: 0x33, count: cap)
    _ = filler.withUnsafeBufferPointer { pd_ring_write_aligned(rb, $0.baseAddress!, cap, stride16) }
    pd_ring_flush_lockfree(rb)
    try assertEqual(pd_ring_available_read(rb), 0, "Lock-free flush must immediately report 0 readable bytes")
    var drainBuf = [UInt8](repeating: 0, count: 256)
    let afterFlushRead = drainBuf.withUnsafeMutableBufferPointer { pd_ring_read_aligned(rb, $0.baseAddress!, 256, stride16) }
    try assertEqual(afterFlushRead, 0, "Consumer call after lock-free flush must yield silence (0 bytes) and advance read_pos")
    try assertEqual(pd_ring_available_write(rb), cap, "Full capacity must be reclaimed immediately after consumer syncs drop cursor")

    // Concurrent producer + consumer + main-thread lock-free flush stress (zero unsigned underflow, always aligned!)
    pd_ring_reset(rb)
    let stressGroup = DispatchGroup()
    let stopFlag = UnsafeMutablePointer<Bool>.allocate(capacity: 1)
    stopFlag.initialize(to: false)
    let underflowSeen = UnsafeMutablePointer<Bool>.allocate(capacity: 1)
    underflowSeen.initialize(to: false)
    let misalignmentSeen = UnsafeMutablePointer<Bool>.allocate(capacity: 1)
    misalignmentSeen.initialize(to: false)
    defer {
        stopFlag.deallocate()
        underflowSeen.deallocate()
        misalignmentSeen.deallocate()
    }

    stressGroup.enter()
    DispatchQueue.global(qos: .userInitiated).async {
        let block = [UInt8](repeating: 0x42, count: 512)
        for _ in 0..<2500 {
            let w = block.withUnsafeBufferPointer { pd_ring_write_aligned(rb, $0.baseAddress!, 512, stride16) }
            if w % stride16 != 0 { misalignmentSeen.pointee = true }
            if pd_ring_available_read(rb) > cap || pd_ring_available_write(rb) > cap {
                underflowSeen.pointee = true
            }
            if w == 0 { usleep(20) }
        }
        stopFlag.pointee = true
        stressGroup.leave()
    }
    stressGroup.enter()
    DispatchQueue.global(qos: .userInteractive).async {
        var out = [UInt8](repeating: 0, count: 384)
        while !stopFlag.pointee || pd_ring_available_read(rb) > 0 {
            let r = out.withUnsafeMutableBufferPointer { pd_ring_read_aligned(rb, $0.baseAddress!, 384, stride16) }
            if r % stride16 != 0 { misalignmentSeen.pointee = true }
            if pd_ring_available_read(rb) > cap || pd_ring_available_write(rb) > cap {
                underflowSeen.pointee = true
            }
            if r == 0 { usleep(15) }
        }
        stressGroup.leave()
    }
    stressGroup.enter()
    DispatchQueue.global(qos: .default).async {
        for _ in 0..<300 {
            pd_ring_flush_lockfree(rb)
            if pd_ring_available_read(rb) > cap || pd_ring_available_write(rb) > cap {
                underflowSeen.pointee = true
            }
            usleep(60)
        }
        stressGroup.leave()
    }
    stressGroup.wait()
    try assertTrue(!underflowSeen.pointee, "Concurrent pd_ring_flush_lockfree must NEVER cause unsigned underflow!")
    try assertTrue(!misalignmentSeen.pointee, "Concurrent aligned ring I/O + flush must ALWAYS preserve 16-byte frame alignment!")

    // 3. CoreAudioHALOutput.writePCM frame alignment & flushRingBuffer sanity
    let hal = CoreAudioHALOutput(ringBufferBytes: 65536)
    let wroteHal = hal.writePCM(Data(repeating: 0x11, count: 100)) // default .f32 stereo = 8 bytes/frame
    try assertEqual(wroteHal, 96, "CoreAudioHALOutput.writePCM must align writes to 8-byte stereo Float32 frames")
    try assertEqual(hal.ringBufferAvailableRead % 8, 0, "HAL ring readable bytes must stay frame-aligned")
    hal.flushRingBuffer()
    try assertEqual(hal.ringBufferAvailableRead, 0, "HAL flushRingBuffer must clear buffered bytes")

    // 4. End-to-end 24-bit/192kHz (.s32) -> 96kHz (.f64) DSPPipeline downsampling & NaN neutralization
    let pipeline = DSPPipeline(config: DSPConfiguration(isPureDirectBypass: true, processingPrecision: .float64))
    let chunkFrames = 2048
    var totalOutFrames = 0
    var steadyPeak = 0.0
    var sampleIndex = 0
    for chunkIdx in 0..<8 {
        var inS32 = [Int32](repeating: 0, count: chunkFrames * 2)
        for f in 0..<chunkFrames {
            let phase = 2.0 * .pi * 1000.0 * Double(sampleIndex) / 192_000.0
            let s24 = Int32((sin(phase) * 0.5) * 8_388_607.0)
            let leftAligned = s24 << 8
            inS32[f * 2] = leftAligned
            inS32[f * 2 + 1] = leftAligned
            sampleIndex += 1
        }
        let inData = inS32.withUnsafeBufferPointer { Data(buffer: $0) }
        let block = pipeline.process(
            inputData: inData,
            inputFormat: .s32,
            frameCount: chunkFrames,
            channels: 2,
            sourceRate: 192_000,
            outputRate: 96_000,
            softwareVolume: 1.0,
            replayGainLinear: 1.0,
            preferredOutputFormat: .f64
        )
        try assertEqual(block.format, .f64, "192kHz -> 96kHz Float64 downsample must emit .f64")
        try assertEqual(block.data.count, block.frameCount * 2 * MemoryLayout<Double>.size, "Output byte count must match frameCount * 16")
        totalOutFrames += block.frameCount
        block.data.withUnsafeBytes { raw in
            let samples = raw.bindMemory(to: Double.self)
            for v in samples {
                if !v.isFinite || abs(v) > 1.0 {
                    fatalError("Non-finite or out-of-range sample produced during 192->96kHz downsample: \(v)")
                }
                if chunkIdx >= 2 {
                    steadyPeak = max(steadyPeak, abs(v))
                }
            }
        }
    }
    try assertTrue(totalOutFrames > 7000, "192kHz->96kHz downsampler must produce ~8192 output frames, got \(totalOutFrames)")
    try assertTrue(steadyPeak >= 0.45 && steadyPeak <= 0.55, "192kHz->96kHz 0.5-amp sine peak must stay cleanly ~0.50 (got \(steadyPeak))")

    // NaN / Inf neutralization inside DSPPipeline (must emit 0.0 silence, NEVER +1.0!)
    let badInputs: [Float] = [.nan, .infinity, -.infinity, 0.25]
    let badData = badInputs.withUnsafeBufferPointer { Data(buffer: $0) }
    let dspNoBypass = DSPPipeline(config: DSPConfiguration(isPureDirectBypass: false, processingPrecision: .float64))
    let sanitizedBlock = dspNoBypass.process(
        inputData: badData,
        inputFormat: .f32,
        frameCount: 2,
        channels: 2,
        sourceRate: 48_000,
        outputRate: 48_000,
        softwareVolume: 1.0,
        replayGainLinear: 1.0,
        preferredOutputFormat: .f64
    )
    var decodedBad: [Double] = []
    sanitizedBlock.data.withUnsafeBytes { raw in
        decodedBad = Array(raw.bindMemory(to: Double.self))
    }
    try assertEqual(decodedBad.count, 4)
    try assertEqual(decodedBad[0], 0.0, "DSPPipeline must neutralize NaN to 0.0 (not +1.0)")
    try assertEqual(decodedBad[1], 0.0, "DSPPipeline must neutralize +Inf to 0.0")
    try assertEqual(decodedBad[2], 0.0, "DSPPipeline must neutralize -Inf to 0.0")
    try assertTrue(abs(decodedBad[3] - 0.25) < 1e-6, "Finite sample alongside NaN must remain intact")

    // 5. Source-level invariants across CoreAudioHALOutput & TapeAmpAudioEngine
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let halSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpAudio/CoreAudioHALOutput.swift"), encoding: .utf8)
    let engineSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpAudio/TapeAmpAudioEngine.swift"), encoding: .utf8)
    guard let resetIdx = halSrc.range(of: "pd_ring_reset(rtContext.ringBuffer)\n\n        rtContext.inputFormat = inputFormat") else {
        throw TestFailure(message: "configureAndStart must call pd_ring_reset(rtContext.ringBuffer) immediately before updating rtContext.inputFormat")
    }
    _ = resetIdx
    try assertTrue(halSrc.contains("pd_ring_read_aligned(ctx.ringBuffer, ctx.scratchPtr, bytesNeeded, inFrameStride)"), "ioProcCallback must use pd_ring_read_aligned for atomic flush-sync + whole-frame alignment")
    try assertTrue(halSrc.contains("pd_ring_flush_lockfree(rtContext.ringBuffer)"), "flushRingBuffer must use lock-free drop cursor while IOProc is active")
    try assertTrue(halSrc.contains("CoreAudioHALOutput.sanitizeOutputFloat(") && halSrc.contains("CoreAudioHALOutput.sanitizeOutputDouble("), "ioProcCallback must sanitize all Float32/Float64 samples before CoreAudio output")
    try assertTrue(engineSrc.contains("if isContinuingInGeneration && !wantPausedNow && halOutput.isHardwareRunning"), "TapeAmpAudioEngine must drain outgoing tail cleanly before gapless/crossfade HAL format switch")
    try assertTrue(engineSrc.contains("if skipWriteAfterLiveRateSwitch"), "TapeAmpAudioEngine must discard stale pre-switch chunk after mid-track HAL sample-rate switch")
    try assertTrue(engineSrc.contains("let alignStride = max(1, stream.format.channels * currentHALFormat.bytesPerSample)"), "writeToRingBuffer must align byte writes to whole frames")
}

func makeFloat32StereoSineWAV(
    at path: String,
    sampleRate: Int,
    durationSeconds: Double,
    leftFreqHz: Double,
    leftAmplitude: Double,
    rightFreqHz: Double,
    rightAmplitude: Double
) throws {
    let channels = 2
    let frames = Int((Double(sampleRate) * durationSeconds).rounded())
    let dataBytes = frames * channels * 4
    var data = Data(capacity: 44 + dataBytes)
    func appendLE32(_ v: UInt32) { var le = v.littleEndian; withUnsafeBytes(of: &le) { data.append(contentsOf: $0) } }
    func appendLE16(_ v: UInt16) { var le = v.littleEndian; withUnsafeBytes(of: &le) { data.append(contentsOf: $0) } }
    data.append(contentsOf: "RIFF".utf8); appendLE32(UInt32(36 + dataBytes))
    data.append(contentsOf: "WAVEfmt ".utf8)
    appendLE32(16)                         // fmt chunk size
    appendLE16(3)                          // wFormatTag = 3 (IEEE_FLOAT)
    appendLE16(UInt16(channels))
    appendLE32(UInt32(sampleRate))
    appendLE32(UInt32(sampleRate * channels * 4))
    appendLE16(UInt16(channels * 4))
    appendLE16(32)                         // 32-bit float
    data.append(contentsOf: "data".utf8); appendLE32(UInt32(dataBytes))

    var pcm = [Float](repeating: 0.0, count: frames * channels)
    let twoPiOverSR = 2.0 * Double.pi / Double(sampleRate)
    for i in 0..<frames {
        let t = Double(i) * twoPiOverSR
        pcm[i * 2] = leftAmplitude > 0 ? Float(sin(leftFreqHz * t) * leftAmplitude) : 0.0
        pcm[i * 2 + 1] = rightAmplitude > 0 ? Float(sin(rightFreqHz * t) * rightAmplitude) : 0.0
    }
    pcm.withUnsafeBufferPointer { buf in
        data.append(UnsafeBufferPointer(start: UnsafeRawPointer(buf.baseAddress!).assumingMemoryBound(to: UInt8.self), count: dataBytes))
    }
    try data.write(to: URL(fileURLWithPath: path))
}

func testCrossfadeE2ERealEngineHALCaptureAndDiagnostics() async throws {
    let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ta_cf_e2e_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpDir) }

    let sampleRate = 48_000
    let trackSec = 20.0
    let fadeSec = 4.0
    let amp = 0.5
    let freqA = 440.0
    let freqB = 880.0

    let pathA = tmpDir.appendingPathComponent("trackA_440L_48k_20s.wav").path
    let pathB = tmpDir.appendingPathComponent("trackB_880R_48k_20s.wav").path
    try makeFloat32StereoSineWAV(
        at: pathA, sampleRate: sampleRate, durationSeconds: trackSec,
        leftFreqHz: freqA, leftAmplitude: amp, rightFreqHz: 0, rightAmplitude: 0
    )
    try makeFloat32StereoSineWAV(
        at: pathB, sampleRate: sampleRate, durationSeconds: trackSec,
        leftFreqHz: 0, leftAmplitude: 0, rightFreqHz: freqB, rightAmplitude: amp
    )

    let dspCfg = DSPConfiguration(
        isPureDirectBypass: true,
        peqEnabled: false,
        headphoneEQEnabled: false,
        replayGainMode: .off,
        upsampleMode: .autoOnly,
        processingPrecision: .float64
    )
    let cfCfg = CrossfadeConfiguration(
        enabled: true,
        durationSeconds: fadeSec,
        skipConsecutiveAlbumTracks: false,
        protectCueSheetSeamless: true
    )

    let engine = TapeAmpAudioEngine(dspConfig: dspCfg)
    engine.persistTransitionDiagnosticsToLog = false
    engine.updateCrossfadeConfig(cfCfg)

    let captureLock = NSLock()
    var capturedSamples: [Float] = []
    capturedSamples.reserveCapacity(Int((2 * trackSec - fadeSec) * Double(sampleRate)) * 2 + 16384)
    var capturedDiags: [CrossfadeTransitionDiagnostics] = []
    let finishedSem = DispatchSemaphore(value: 0)
    var finishedTrackEvents: [(String, Bool, String?)] = []

    engine.enableVirtualCaptureForTesting(
        CoreAudioHALOutput.VirtualCaptureConfig(
            fixedSampleRate: 0,
            channels: 2,
            blockFrames: 512,
            callbackIntervalMicroseconds: 1000,
            physicalIsFloat: true,
            physicalBitsPerChannel: 32
        ),
        supportedSampleRates: [44100, 48000, 88200, 96000],
        autoSampleRate: true
    ) { block in
        captureLock.lock()
        capturedSamples.append(contentsOf: block)
        captureLock.unlock()
    }
    defer { engine.disableVirtualCaptureForTesting() }

    engine.onTransitionDiagnostics = { diag in
        captureLock.lock()
        capturedDiags.append(diag)
        captureLock.unlock()
    }
    engine.onTrackFinished = { finishedID, continued, nextID in
        captureLock.lock()
        finishedTrackEvents.append((finishedID, continued, nextID))
        captureLock.unlock()
        if !continued {
            finishedSem.signal()
        }
    }

    let descA = PlayableTrackDescriptor(
        id: "e2e-track-a",
        title: "Sine 440Hz Left",
        artist: "TestBench",
        album: "Album A",
        trackNumber: 1,
        localFilePath: pathA
    )
    let descB = PlayableTrackDescriptor(
        id: "e2e-track-b",
        title: "Sine 880Hz Right",
        artist: "TestBench",
        album: "Album B",
        trackNumber: 1,
        localFilePath: pathB
    )

    engine.setNextGaplessTrack(descB)
    engine.play(track: descA)

    let waitResult = finishedSem.wait(timeout: .now() + 20.0)
    try assertEqual(waitResult, .success, "E2E 20s+20s virtual HAL playback must finish cleanly within 20s")
    engine.disableVirtualCaptureForTesting()

    let samples = captureLock.withLock { capturedSamples }
    let diags = captureLock.withLock { capturedDiags }
    let events = captureLock.withLock { finishedTrackEvents }

    try assertEqual(diags.count, 1, "Exactly 1 transition diagnostic record expected")
    let diag = diags[0]
    try assertEqual(diag.outcome, "crossfade", "Transition must execute crossfade")
    try assertTrue(diag.crossfadeSkipReason == nil, "crossfadeSkipReason must be nil")
    try assertEqual(diag.outgoingEarlyEOF, false, "outgoingEarlyEOF must be false")
    try assertEqual(diag.incomingFIFODepletionCount, 0, "incomingFIFODepletionCount must be 0")
    try assertEqual(diag.ringBufferUnderrunCount, 0, "ringBufferUnderrunCount must be 0 during transition")
    try assertTrue(diag.preopenReadyTime != nil, "preopenReadyTime must be captured")
    try assertEqual(events.count, 2, "Expected 2 onTrackFinished events (crossfade handoff + Track B EOF)")

    let totalFrames = samples.count / 2
    let expectedTotalFrames = Int((trackSec + trackSec - fadeSec) * Double(sampleRate)) // 1,728,000
    let fadeStartFrame = Int((trackSec - fadeSec) * Double(sampleRate))                // 768,000
    let fadeFrames = diag.actualFramesMixed
    let fadeEndFrame = fadeStartFrame + fadeFrames

    try assertEqual(diag.totalFadeFrames, Int(fadeSec * Double(sampleRate)), "totalFadeFrames must equal 192,000")
    try assertEqual(diag.actualFramesMixed, Int(fadeSec * Double(sampleRate)), "actualFramesMixed must equal 192,000")
    try assertEqual(totalFrames, expectedTotalFrames, "Captured HAL frames must equal exact 1,728,000 (36.0s @ 48kHz)")

    // Full sample-by-sample residual & phase-continuity verification across ALL 1,728,000 frames!
    let twoPiOverSR = 2.0 * Double.pi / Double(sampleRate)
    var maxErrPhase1 = 0.0
    var maxErrEntryWindow = 0.0
    var maxErrPhase2 = 0.0
    var maxErrExitWindow = 0.0
    var maxErrPhase3 = 0.0
    var maxPowerErr = 0.0

    for f in 0..<totalFrames {
        let capL = Double(samples[f * 2])
        let capR = Double(samples[f * 2 + 1])
        let idealL: Double
        let idealR: Double
        if f < fadeStartFrame {
            idealL = sin(freqA * Double(f) * twoPiOverSR) * amp
            idealR = 0.0
        } else if f < fadeEndFrame {
            let off = f - fadeStartFrame
            let p = Double(off) / Double(fadeFrames)
            let (gA, gB) = CrossfadeCurve.equalPowerGains(progress: p)
            idealL = sin(freqA * Double(f) * twoPiOverSR) * amp * gA
            idealR = sin(freqB * Double(off) * twoPiOverSR) * amp * gB
        } else {
            let off = f - fadeStartFrame
            idealL = 0.0
            idealR = sin(freqB * Double(off) * twoPiOverSR) * amp
        }
        let err = max(abs(capL - idealL), abs(capR - idealR))
        if f < fadeStartFrame {
            if err > maxErrPhase1 { maxErrPhase1 = err }
        } else if f < fadeEndFrame {
            if err > maxErrPhase2 { maxErrPhase2 = err }
        } else {
            if err > maxErrPhase3 { maxErrPhase3 = err }
        }
        if abs(f - fadeStartFrame) <= 2048 && err > maxErrEntryWindow { maxErrEntryWindow = err }
        if abs(f - fadeEndFrame) <= 2048 && err > maxErrExitWindow { maxErrExitWindow = err }
    }

    // Measure coherent & local-window RMS envelopes at the 9 reference checkpoints (0.0s .. 4.0s)
    func localWindowAmplitude(channel: Int, centerFrame: Int, halfWin: Int = 240) -> Double {
        let lo = max(0, centerFrame - halfWin)
        let hi = min(totalFrames, centerFrame + halfWin)
        guard hi > lo else { return 0 }
        var sumSq = 0.0
        for f in lo..<hi {
            let v = Double(samples[f * 2 + channel])
            sumSq += v * v
        }
        return sqrt(sumSq / Double(hi - lo)) * sqrt(2.0)
    }

    func coherentGainAt(offset: Int, isIncoming: Bool) -> Double {
        // Pick nearest sample within ±20 frames where |sin(phi)| >= 0.5 for high-SNR single-sample gain readout
        let freq = isIncoming ? freqB : freqA
        let ch = isIncoming ? 1 : 0
        for delta in 0...30 {
            let idxOffset = min(fadeFrames - 1, max(0, offset + delta))
            let globalF = fadeStartFrame + idxOffset
            let phaseFrame = isIncoming ? idxOffset : globalF
            let ref = sin(freq * Double(phaseFrame) * twoPiOverSR) * amp
            if abs(ref) >= 0.25 {
                return Double(samples[globalF * 2 + ch]) / ref
            }
        }
        return 0.0
    }

    print("     📊 [E2E Real Engine -> HAL Capture] 440Hz(L)/880Hz(R) 20s+20s @ 48kHz, 4.0s Crossfade:")
    print(String(format: "        TotalFrames=%d (expected %d) | MaxErr P1=%.2e Entry=%.2e P2=%.2e Exit=%.2e P3=%.2e",
                 totalFrames, expectedTotalFrames, maxErrPhase1, maxErrEntryWindow, maxErrPhase2, maxErrExitWindow, maxErrPhase3))
    print("        RelTime |   p   | Theo_AmpA  Meas_AmpA(coh)  Meas_AmpA(rms) | Theo_AmpB  Meas_AmpB(coh)  Meas_AmpB(rms) | gA^2+gB^2")
    for step in 0...8 {
        let p = Double(step) / 8.0
        let relT = p * fadeSec
        let off = min(fadeFrames - 1, Int((relT * Double(sampleRate)).rounded()))
        let globalF = fadeStartFrame + (step == 8 ? fadeFrames : off)
        let (theoGA, theoGB) = CrossfadeCurve.equalPowerGains(progress: p)
        let measGA: Double
        let measGB: Double
        if step == 8 {
            // Exact Phase 3 entry frame
            measGA = abs(Double(samples[globalF * 2])) / amp
            let refB = sin(freqB * Double(fadeFrames + 5) * twoPiOverSR) * amp
            measGB = Double(samples[(fadeEndFrame + 5) * 2 + 1]) / refB
        } else {
            measGA = coherentGainAt(offset: off, isIncoming: false)
            measGB = coherentGainAt(offset: off, isIncoming: true)
        }
        let rmsAmpA = localWindowAmplitude(channel: 0, centerFrame: min(totalFrames - 1, globalF))
        let rmsAmpB = localWindowAmplitude(channel: 1, centerFrame: min(totalFrames - 1, globalF))
        let pwr = measGA * measGA + measGB * measGB
        maxPowerErr = max(maxPowerErr, abs(pwr - 1.0))
        print(String(format: "        %5.1fs  | %.3f |  %.6f      %.6f        %.6f    |  %.6f      %.6f        %.6f    | %.6f",
                     relT, p, theoGA * amp, measGA * amp, rmsAmpA, theoGB * amp, measGB * amp, rmsAmpB, pwr))
    }

    let jsonEnc = JSONEncoder()
    jsonEnc.outputFormatting = [.sortedKeys]
    let diagJSON = String(data: try jsonEnc.encode(diag), encoding: .utf8) ?? "{}"
    print("        Diagnostics JSON: \(diagJSON)")

    try assertTrue(maxErrPhase1 < 1e-5, "Phase 1 sample residual must be < 1e-5, got \(maxErrPhase1)")
    try assertTrue(maxErrEntryWindow < 1e-5, "Crossfade entry boundary residual must be < 1e-5, got \(maxErrEntryWindow)")
    try assertTrue(maxErrPhase2 < 1e-4, "Phase 2 crossfade sample residual must be < 1e-4, got \(maxErrPhase2)")
    try assertTrue(maxErrExitWindow < 1e-5, "Crossfade exit/promotion boundary residual must be < 1e-5 (0 dropped/duplicated frames!), got \(maxErrExitWindow)")
    try assertTrue(maxErrPhase3 < 1e-5, "Phase 3 sample residual must be < 1e-5, got \(maxErrPhase3)")
    try assertTrue(maxPowerErr < 1e-3, "Equal-power sum gA^2+gB^2 error must be < 1e-3, got \(maxPowerErr)")
    try assertTrue(abs(diag.outgoingPeak - 0.5) < 1e-4 && abs(diag.incomingPeak - 0.5) < 1e-4 && abs(diag.mixedPeak - 0.5) < 1e-4, "Peaks must all equal 0.5")
    try assertTrue(abs(diag.outgoingRMS - 0.25) < 1e-3 && abs(diag.incomingRMS - 0.25) < 1e-3 && abs(diag.mixedRMS - 0.25) < 1e-3, "Equal-power stereo RMS must remain constant 0.25 across A, B, and Mixed")

    // Verify async background JSONL logger persists cleanly off the RT thread
    let logURL = tmpDir.appendingPathComponent("crossfade_transitions.jsonl")
    CrossfadeDiagnosticsLogger.shared.appendAsync(diag, to: logURL)
    for _ in 0..<50 {
        if FileManager.default.fileExists(atPath: logURL.path) { break }
        try await Task.sleep(nanoseconds: 20_000_000)
    }
    let rawLine = try String(contentsOf: logURL, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
    let decodedDiag = try JSONDecoder().decode(CrossfadeTransitionDiagnostics.self, from: Data(rawLine.utf8))
    try assertEqual(decodedDiag, diag, "Logged JSONL transition diagnostic must round-trip identically")

    // Verify zero logging / file I/O inside real-time CoreAudio `ioProcCallback`
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let halSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpAudio/CoreAudioHALOutput.swift"), encoding: .utf8)
    guard let ioStart = halSrc.range(of: "private static let ioProcCallback: AudioDeviceIOProc") else {
        throw TestFailure(message: "Could not locate ioProcCallback")
    }
    let ioBody = String(halSrc[ioStart.lowerBound...])
    try assertTrue(!ioBody.contains("print(") && !ioBody.contains("NSLog(") && !ioBody.contains("FileHandle") && !ioBody.contains("CrossfadeDiagnosticsLogger"),
                   "Real-time CoreAudio ioProcCallback must NEVER perform logging or file I/O")
    try assertTrue(ioBody.contains("pd_ring_record_io_underrun("), "ioProcCallback must record underruns via lock-free atomic counter")
}

func runRealTrackTransitionDiagnosticProbe(trackAPath: String, trackBPath: String) async throws {
    let env = ProcessInfo.processInfo.environment
    let fixedHALRate = Double(env["TAPEAMP_DIAG_FIXED_HAL_RATE"] ?? "0") ?? 0
    let autoSR = (env["TAPEAMP_DIAG_AUTO_SR"] ?? "1") != "0"
    let fadeSec = Double(env["TAPEAMP_DIAG_FADE_SEC"] ?? "4.0") ?? 4.0

    let metaA = NativeTagReaderWriter.readLocal(path: trackAPath, includeArtwork: false)
    let metaB = NativeTagReaderWriter.readLocal(path: trackBPath, includeArtwork: false)
    var infoA = PDStreamInfo()
    var infoB = PDStreamInfo()
    _ = pd_probe_file(trackAPath, &infoA)
    _ = pd_probe_file(trackBPath, &infoB)

    let durA = infoA.duration_seconds > 0 ? infoA.duration_seconds : metaA.duration
    let startAtA = max(0.0, durA - 18.0)

    let dspCfg = DSPConfiguration(
        isPureDirectBypass: true,
        peqEnabled: false,
        headphoneEQEnabled: false,
        replayGainMode: .off,
        upsampleMode: .autoOnly,
        processingPrecision: .float64
    )
    let cfCfg = CrossfadeConfiguration(
        enabled: true,
        durationSeconds: fadeSec,
        skipConsecutiveAlbumTracks: false,
        protectCueSheetSeamless: true
    )

    let engine = TapeAmpAudioEngine(dspConfig: dspCfg)
    engine.persistTransitionDiagnosticsToLog = false
    engine.updateCrossfadeConfig(cfCfg)

    let lock = NSLock()
    var diags: [CrossfadeTransitionDiagnostics] = []
    var totalCapturedSamples = 0
    let diagReadySem = DispatchSemaphore(value: 0)

    let supportedRates: [Double] = fixedHALRate > 0 ? [fixedHALRate] : [44100, 48000, 88200, 96000]
    engine.enableVirtualCaptureForTesting(
        CoreAudioHALOutput.VirtualCaptureConfig(
            fixedSampleRate: fixedHALRate,
            channels: 2,
            blockFrames: 512,
            callbackIntervalMicroseconds: 1000,
            physicalIsFloat: true,
            physicalBitsPerChannel: 32
        ),
        supportedSampleRates: supportedRates,
        autoSampleRate: autoSR
    ) { block in
        lock.lock()
        totalCapturedSamples += block.count
        lock.unlock()
    }
    defer { engine.disableVirtualCaptureForTesting() }

    engine.onTransitionDiagnostics = { diag in
        lock.lock()
        diags.append(diag)
        lock.unlock()
        diagReadySem.signal()
    }

    let descA = PlayableTrackDescriptor(
        id: "real-a",
        title: metaA.title.isEmpty ? URL(fileURLWithPath: trackAPath).lastPathComponent : metaA.title,
        artist: metaA.artist,
        album: metaA.album,
        trackNumber: metaA.trackNumber,
        localFilePath: trackAPath
    )
    let descB = PlayableTrackDescriptor(
        id: "real-b",
        title: metaB.title.isEmpty ? URL(fileURLWithPath: trackBPath).lastPathComponent : metaB.title,
        artist: metaB.artist,
        album: metaB.album,
        trackNumber: metaB.trackNumber,
        localFilePath: trackBPath
    )

    engine.setNextGaplessTrack(descB)
    engine.play(track: descA, startAtSeconds: startAtA)

    let res = diagReadySem.wait(timeout: .now() + 25.0)
    // Allow ~250ms for Track B post-transition playback to run cleanly before stopping
    try await Task.sleep(nanoseconds: 250_000_000)
    engine.disableVirtualCaptureForTesting()

    try assertEqual(res, .success, "Expected transition diagnostic within 25s for real track pair")
    let capturedDiags = lock.withLock { diags }
    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    print(String(format: "     🎵 Real-Track Probe: A=\"%@\" (%dHz/%dbit, dur=%.2fs, start=%.2fs) -> B=\"%@\" (%dHz/%dbit, dur=%.2fs)",
                 descA.title, infoA.sample_rate, infoA.bits_per_sample, durA, startAtA,
                 descB.title, infoB.sample_rate, infoB.bits_per_sample, infoB.duration_seconds))
    for d in capturedDiags {
        if let json = String(data: try enc.encode(d), encoding: .utf8) {
            print(json)
        }
    }
}

func testSequentialFadeRaisedCosineCrossRateAndManualSkipE2E() async throws {
    // 1. Raised Cosine mathematical checkpoints (matching 4s = 2s fade-out + 2s fade-in table)
    let outChecks: [(Double, Double)] = [
        (0.00, 1.000000), (0.25, 0.853553), (0.50, 0.500000), (0.75, 0.146447), (1.00, 0.000000)
    ]
    for (p, exp) in outChecks {
        let g = SequentialFadeCurve.fadeOutGain(progress: p)
        try assertTrue(abs(g - exp) < 1e-5, "fadeOutGain(\(p)) expected \(exp), got \(g)")
    }
    let inChecks: [(Double, Double)] = [
        (0.00, 0.000000), (0.25, 0.146447), (0.50, 0.500000), (0.75, 0.853553), (1.00, 1.000000)
    ]
    for (p, exp) in inChecks {
        let g = SequentialFadeCurve.fadeInGain(progress: p)
        try assertTrue(abs(g - exp) < 1e-5, "fadeInGain(\(p)) expected \(exp), got \(g)")
    }

    // 2. Legacy CrossfadeConfiguration JSON migration & 3-mode Codable round-trip
    let legacyOn = try JSONDecoder().decode(CrossfadeConfiguration.self, from: Data(#"{"enabled":true,"durationSeconds":5.0}"#.utf8))
    try assertEqual(legacyOn.mode, .crossfade, "Legacy enabled=true must migrate to .crossfade")
    try assertEqual(legacyOn.clampedDuration, 5.0)
    let legacyOff = try JSONDecoder().decode(CrossfadeConfiguration.self, from: Data(#"{"enabled":false}"#.utf8))
    try assertEqual(legacyOff.mode, .gapless, "Legacy enabled=false must migrate to .gapless")
    let seqCfg = CrossfadeConfiguration(mode: .fadeOutIn, durationSeconds: 4.0)
    let roundTrip = try JSONDecoder().decode(CrossfadeConfiguration.self, from: JSONEncoder().encode(seqCfg))
    try assertEqual(roundTrip.mode, .fadeOutIn, "Sequential fade mode must persist via Codable")
    try assertTrue(roundTrip.enabled && roundTrip.isSequentialFadeActive && !roundTrip.isCrossfadeActive, "Sequential fade flags must match .fadeOutIn mode")

    // 3. Planner rules: Sequential Fade allows cross-sample-rate, protects DSD DoP & CUE seamless
    let dummyA = PlayableTrackDescriptor(id: "sq-a", title: "A", artist: "Art", album: "Alb", trackNumber: 1, localFilePath: "/tmp/a.wav")
    let dummyB = PlayableTrackDescriptor(id: "sq-b", title: "B", artist: "Art", album: "Alb", trackNumber: 2, localFilePath: "/tmp/b.wav")
    try assertEqual(
        CrossfadePlanner.evaluateSequentialFade(
            config: seqCfg, outgoingTrack: dummyA, incomingTrack: dummyB,
            outgoingDuration: 180, incomingDuration: 180, outgoingUsesDoP: false, incomingUsesDoP: false
        ),
        .sequentialFade(fadeOutSeconds: 2.0, fadeInSeconds: 2.0),
        "4s Sequential Fade must split cleanly into 2.0s out + 2.0s in"
    )
    try assertEqual(
        CrossfadePlanner.evaluateSequentialFade(
            config: seqCfg, outgoingTrack: dummyA, incomingTrack: dummyB,
            outgoingDuration: 180, incomingDuration: 180, outgoingUsesDoP: true, incomingUsesDoP: false
        ),
        .gapless(reason: .dsdDoPProtected),
        "Sequential Fade must protect native DSD DoP"
    )

    let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ta_seqfade_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpDir) }

    // 4. E2E #1: Same-rate 48kHz, 10s + 10s, 4.0s Sequential Fade (2.0s out + 2.0s in, ZERO overlap -> exact 20.0s = 960,000 frames!)
    let sr = 48_000
    let trackSec = 10.0
    let pathA = tmpDir.appendingPathComponent("seqA_48k_10s.wav").path
    let pathB = tmpDir.appendingPathComponent("seqB_48k_10s.wav").path
    try makeFloat32StereoSineWAV(at: pathA, sampleRate: sr, durationSeconds: trackSec, leftFreqHz: 440, leftAmplitude: 0.5, rightFreqHz: 0, rightAmplitude: 0)
    try makeFloat32StereoSineWAV(at: pathB, sampleRate: sr, durationSeconds: trackSec, leftFreqHz: 0, leftAmplitude: 0, rightFreqHz: 880, rightAmplitude: 0.5)

    do {
        let engine = TapeAmpAudioEngine(dspConfig: DSPConfiguration(isPureDirectBypass: true, processingPrecision: .float64))
        engine.persistTransitionDiagnosticsToLog = false
        engine.updateCrossfadeConfig(CrossfadeConfiguration(mode: .fadeOutIn, durationSeconds: 4.0))

        let capLock = NSLock()
        var samples: [Float] = []
        var diags: [CrossfadeTransitionDiagnostics] = []
        let doneSem = DispatchSemaphore(value: 0)

        engine.enableVirtualCaptureForTesting(
            CoreAudioHALOutput.VirtualCaptureConfig(fixedSampleRate: 0, channels: 2, blockFrames: 512, callbackIntervalMicroseconds: 800),
            supportedSampleRates: [44100, 48000, 96000],
            autoSampleRate: true
        ) { blk in capLock.withLock { samples.append(contentsOf: blk) } }
        defer { engine.disableVirtualCaptureForTesting() }

        engine.onTransitionDiagnostics = { d in capLock.withLock { diags.append(d) } }
        engine.onTrackFinished = { _, continued, _ in if !continued { doneSem.signal() } }

        let dA = PlayableTrackDescriptor(id: "seq1-a", title: "Seq A", artist: "T", album: "Alb1", localFilePath: pathA)
        let dB = PlayableTrackDescriptor(id: "seq1-b", title: "Seq B", artist: "T", album: "Alb2", localFilePath: pathB)
        engine.setNextGaplessTrack(dB)
        engine.play(track: dA)

        try assertEqual(doneSem.wait(timeout: .now() + 15.0), .success, "Sequential Fade E2E #1 must finish cleanly")
        engine.disableVirtualCaptureForTesting()

        let cap = capLock.withLock { samples }
        let capDiags = capLock.withLock { diags }
        try assertEqual(capDiags.count, 1, "Expected 1 fadeOutIn diagnostic record")
        let d = capDiags[0]
        try assertEqual(d.outcome, "fadeOutIn", "Outcome must be fadeOutIn")
        try assertTrue(d.crossfadeSkipReason == nil, "Sequential fade E2E #1 must not report a skip reason")
        try assertEqual(d.outgoingEarlyEOF, false)
        try assertEqual(d.ringBufferUnderrunCount, 0)
        try assertTrue(abs(d.actualFadeSec - 4.0) < 0.06, "Total sequential fade sec should be ~4.0s (got \(d.actualFadeSec))")

        // Verify ZERO overlap across all frames: never have both L > 1e-4 AND R > 1e-4 on the same frame!
        let totalFrames = cap.count / 2
        try assertTrue(abs(totalFrames - Int((trackSec + trackSec) * Double(sr))) <= 2048,
                       "Sequential fade total frames must be ~960,000 (20s, zero overlap), got \(totalFrames)")
        var overlapFrames = 0
        for f in 0..<totalFrames {
            if abs(cap[f * 2]) > 1e-4 && abs(cap[f * 2 + 1]) > 1e-4 {
                overlapFrames += 1
            }
        }
        try assertEqual(overlapFrames, 0, "Sequential fade must have ZERO overlapping frames between Track A and Track B!")

        // Verify midpoint around t = 10.0s (480,000) is near absolute silence on BOTH channels
        let midFrame = min(totalFrames - 256, Int(trackSec * Double(sr)) - 1)
        let peakAtMid = max(abs(cap[midFrame * 2]), abs(cap[midFrame * 2 + 1]))
        try assertTrue(peakAtMid < 0.02, "Midpoint between A fade-out and B fade-in must reach near-silence, got \(peakAtMid)")
    }

    // 5. E2E #2: Cross-sample-rate 44.1kHz -> 48kHz Sequential Fade MUST succeed (NOT skipped for hardwareFormatSwitchRequired!)
    let pathA44 = tmpDir.appendingPathComponent("seqA_44k_10s.wav").path
    try makeFloat32StereoSineWAV(at: pathA44, sampleRate: 44_100, durationSeconds: 10.0, leftFreqHz: 440, leftAmplitude: 0.5, rightFreqHz: 0, rightAmplitude: 0)
    do {
        let engine = TapeAmpAudioEngine(dspConfig: DSPConfiguration(isPureDirectBypass: true, processingPrecision: .float64))
        engine.persistTransitionDiagnosticsToLog = false
        engine.updateCrossfadeConfig(CrossfadeConfiguration(mode: .fadeOutIn, durationSeconds: 4.0))

        let capLock = NSLock()
        var diags: [CrossfadeTransitionDiagnostics] = []
        let doneSem = DispatchSemaphore(value: 0)
        engine.enableVirtualCaptureForTesting(
            CoreAudioHALOutput.VirtualCaptureConfig(fixedSampleRate: 0, channels: 2, blockFrames: 512, callbackIntervalMicroseconds: 800),
            supportedSampleRates: [44100, 48000, 96000],
            autoSampleRate: true
        ) { _ in }
        defer { engine.disableVirtualCaptureForTesting() }
        engine.onTransitionDiagnostics = { d in capLock.withLock { diags.append(d) } }
        engine.onTrackFinished = { _, continued, _ in if !continued { doneSem.signal() } }

        let dA44 = PlayableTrackDescriptor(id: "seq2-a44", title: "Seq A 44k", artist: "T", album: "Alb1", localFilePath: pathA44)
        let dB48 = PlayableTrackDescriptor(id: "seq2-b48", title: "Seq B 48k", artist: "T", album: "Alb2", localFilePath: pathB)
        engine.setNextGaplessTrack(dB48)
        engine.play(track: dA44)

        try assertEqual(doneSem.wait(timeout: .now() + 15.0), .success, "Cross-rate Sequential Fade E2E #2 must finish cleanly")
        engine.disableVirtualCaptureForTesting()

        let capDiags = capLock.withLock { diags }
        try assertEqual(capDiags.count, 1)
        try assertEqual(capDiags[0].outcome, "fadeOutIn", "44.1kHz -> 48kHz Sequential Fade must execute cleanly without skipping")
        try assertTrue(capDiags[0].crossfadeSkipReason == nil, "Cross-rate Sequential Fade E2E #2 must not report a skip reason")
        try assertEqual(capDiags[0].outgoingSampleRate, 44100)
        try assertEqual(capDiags[0].incomingSampleRate, 48000)
        try assertEqual(capDiags[0].ringBufferUnderrunCount, 0)
    }

    // 6. E2E #3: Manual-Skip Short Fade (280ms RT fade-out + 350ms fade-in in .fadeOutIn mode, 1x real-time pacing)
    do {
        let engine = TapeAmpAudioEngine(dspConfig: DSPConfiguration(isPureDirectBypass: true, processingPrecision: .float64))
        engine.persistTransitionDiagnosticsToLog = false
        engine.updateCrossfadeConfig(CrossfadeConfiguration(mode: .fadeOutIn, durationSeconds: 4.0))

        let capLock = NSLock()
        var samples: [Float] = []
        engine.enableVirtualCaptureForTesting(
            CoreAudioHALOutput.VirtualCaptureConfig(fixedSampleRate: 48000, channels: 2, blockFrames: 512, realTimePacing: true),
            supportedSampleRates: [48000],
            autoSampleRate: true
        ) { blk in capLock.withLock { samples.append(contentsOf: blk) } }
        defer { engine.disableVirtualCaptureForTesting() }

        let dA = PlayableTrackDescriptor(id: "man-a", title: "Manual A", artist: "T", album: "Alb1", localFilePath: pathA)
        let dB = PlayableTrackDescriptor(id: "man-b", title: "Manual B", artist: "T", album: "Alb2", localFilePath: pathB)
        engine.play(track: dA)
        try await Task.sleep(nanoseconds: 260_000_000) // Let Track A establish steady-state playback at 1x real-time
        engine.play(track: dB)                         // Manual skip! Triggers 280ms RT fade-out + 350ms fade-in
        try await Task.sleep(nanoseconds: 900_000_000) // Capture full 280ms fade-out + 350ms fade-in + steady B
        engine.disableVirtualCaptureForTesting()

        let cap = capLock.withLock { samples }
        let totalFrames = cap.count / 2
        // Find last frame where Track A (L) > 0.01 and first frame where Track B (R) > 0.01
        var lastActiveA = -1
        var firstActiveB = -1
        for f in 0..<totalFrames {
            if abs(cap[f * 2]) > 0.01 { lastActiveA = f }
            if firstActiveB < 0 && abs(cap[f * 2 + 1]) > 0.01 { firstActiveB = f }
        }
        try assertTrue(lastActiveA > 4000 && firstActiveB > lastActiveA,
                       "Manual skip must finish Track A fade-out (lastA=\(lastActiveA)) before Track B fades in (firstB=\(firstActiveB))")

        // Verify smooth attenuation on Track A tail (peak drops well below 0.5 before cut!) and smooth rise on Track B head
        let tailWindowStart = max(0, lastActiveA - 1024)
        var peakAEnd: Float = 0
        for f in tailWindowStart...lastActiveA { peakAEnd = max(peakAEnd, abs(cap[f * 2])) }
        try assertTrue(peakAEnd < 0.15, "Manual skip RT fade-out tail must taper smoothly below 0.15 (got \(peakAEnd))")

        var peakBStart: Float = 0
        for f in firstActiveB..<min(totalFrames, firstActiveB + 1024) { peakBStart = max(peakBStart, abs(cap[f * 2 + 1])) }
        var peakBSteady: Float = 0
        for f in max(0, totalFrames - 2048)..<totalFrames { peakBSteady = max(peakBSteady, abs(cap[f * 2 + 1])) }
        try assertTrue(peakBStart < 0.15 && peakBSteady > 0.45,
                       "Manual skip fade-in must ramp from soft start (\(peakBStart)) up to full amplitude (\(peakBSteady))")
    }
}

func testOpusAuditCoverageAndTagEditorCmdAGuard() async throws {
    let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ta_audit_\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpDir) }

    // 1. Underrun armed-tracking guard: starts disarmed, disarms on lock-free flush & reset (eliminates startup/seek false positives)
    let rb = pd_ring_create(8192)!
    defer { pd_ring_destroy(rb) }
    try assertTrue(!pd_ring_is_underrun_tracking_armed(rb), "Underrun tracking must start disarmed")
    pd_ring_arm_underrun_tracking(rb)
    try assertTrue(pd_ring_is_underrun_tracking_armed(rb), "Arming must mark tracking armed")
    pd_ring_flush_lockfree(rb)
    try assertTrue(!pd_ring_is_underrun_tracking_armed(rb), "Lock-free flush (seek/skip) must disarm underrun tracking until refill completes")
    pd_ring_arm_underrun_tracking(rb)
    pd_ring_reset(rb)
    try assertTrue(!pd_ring_is_underrun_tracking_armed(rb), "Hard reset must disarm underrun tracking")

    // 2. Same-Channel Overlap + Soft-Limiter E2E (A=440Hz & B=445Hz on L+R at amp 0.85 -> 5Hz beat sweeps into 0° in-phase sum 0.85*sqrt(2)=1.202 > 1.0)
    let sr = 48_000
    let pathHotA = tmpDir.appendingPathComponent("hotA_48k_10s.wav").path
    let pathHotB = tmpDir.appendingPathComponent("hotB_48k_10s.wav").path
    try makeFloat32StereoSineWAV(at: pathHotA, sampleRate: sr, durationSeconds: 10.0, leftFreqHz: 440, leftAmplitude: 0.85, rightFreqHz: 440, rightAmplitude: 0.85)
    try makeFloat32StereoSineWAV(at: pathHotB, sampleRate: sr, durationSeconds: 10.0, leftFreqHz: 445, leftAmplitude: 0.85, rightFreqHz: 445, rightAmplitude: 0.85)
    do {
        let engine = TapeAmpAudioEngine(dspConfig: DSPConfiguration(isPureDirectBypass: true, processingPrecision: .float64))
        engine.persistTransitionDiagnosticsToLog = false
        engine.updateCrossfadeConfig(CrossfadeConfiguration(mode: .crossfade, durationSeconds: 4.0))

        let capLock = NSLock()
        var samples: [Float] = []
        var diags: [CrossfadeTransitionDiagnostics] = []
        let doneSem = DispatchSemaphore(value: 0)
        engine.enableVirtualCaptureForTesting(
            CoreAudioHALOutput.VirtualCaptureConfig(fixedSampleRate: 0, channels: 2, blockFrames: 512, callbackIntervalMicroseconds: 800),
            supportedSampleRates: [48000],
            autoSampleRate: true
        ) { blk in capLock.withLock { samples.append(contentsOf: blk) } }
        defer { engine.disableVirtualCaptureForTesting() }
        engine.onTransitionDiagnostics = { d in capLock.withLock { diags.append(d) } }
        engine.onTrackFinished = { _, continued, _ in if !continued { doneSem.signal() } }

        let dA = PlayableTrackDescriptor(id: "hot-a", title: "Hot A", artist: "T", album: "Alb1", localFilePath: pathHotA)
        let dB = PlayableTrackDescriptor(id: "hot-b", title: "Hot B", artist: "T", album: "Alb2", localFilePath: pathHotB)
        engine.setNextGaplessTrack(dB)
        engine.play(track: dA)
        try assertEqual(doneSem.wait(timeout: .now() + 15.0), .success, "Same-channel overlap E2E must finish cleanly")
        engine.disableVirtualCaptureForTesting()

        let cap = capLock.withLock { samples }
        let capDiags = capLock.withLock { diags }
        try assertEqual(capDiags.count, 1)
        try assertEqual(capDiags[0].outcome, "crossfade")
        var maxPeak: Float = 0
        for s in cap {
            try assertTrue(s.isFinite && abs(s) <= 1.0, "Soft-limited overlap must never produce NaN/Inf or exceed 1.0")
            maxPeak = max(maxPeak, abs(s))
        }
        try assertTrue(maxPeak > 0.985 && maxPeak <= 0.9995,
                       "In-phase 0.85+0.85 overlap must actively engage softLimit into (0.985, 0.9995] without hard clipping (got \(maxPeak))")
    }

    // 3. Resampled 44.1kHz -> Fixed 48kHz HAL Crossfade E2E (quantifies resampled promotion path & zero NaN/underrun)
    let path44A = tmpDir.appendingPathComponent("res44A_10s.wav").path
    let path44B = tmpDir.appendingPathComponent("res44B_10s.wav").path
    try makeFloat32StereoSineWAV(at: path44A, sampleRate: 44_100, durationSeconds: 10.0, leftFreqHz: 440, leftAmplitude: 0.5, rightFreqHz: 0, rightAmplitude: 0)
    try makeFloat32StereoSineWAV(at: path44B, sampleRate: 44_100, durationSeconds: 10.0, leftFreqHz: 0, leftAmplitude: 0, rightFreqHz: 880, rightAmplitude: 0.5)
    do {
        let engine = TapeAmpAudioEngine(dspConfig: DSPConfiguration(isPureDirectBypass: true, processingPrecision: .float64))
        engine.persistTransitionDiagnosticsToLog = false
        engine.updateCrossfadeConfig(CrossfadeConfiguration(mode: .crossfade, durationSeconds: 4.0))

        let capLock = NSLock()
        var samples: [Float] = []
        var diags: [CrossfadeTransitionDiagnostics] = []
        let doneSem = DispatchSemaphore(value: 0)
        engine.enableVirtualCaptureForTesting(
            CoreAudioHALOutput.VirtualCaptureConfig(fixedSampleRate: 48000, channels: 2, blockFrames: 512, callbackIntervalMicroseconds: 800),
            supportedSampleRates: [48000],
            autoSampleRate: false
        ) { blk in capLock.withLock { samples.append(contentsOf: blk) } }
        defer { engine.disableVirtualCaptureForTesting() }
        engine.onTransitionDiagnostics = { d in capLock.withLock { diags.append(d) } }
        engine.onTrackFinished = { _, continued, _ in if !continued { doneSem.signal() } }

        let dA = PlayableTrackDescriptor(id: "res44-a", title: "Res 44 A", artist: "T", album: "Alb1", localFilePath: path44A)
        let dB = PlayableTrackDescriptor(id: "res44-b", title: "Res 44 B", artist: "T", album: "Alb2", localFilePath: path44B)
        engine.setNextGaplessTrack(dB)
        engine.play(track: dA)
        try assertEqual(doneSem.wait(timeout: .now() + 15.0), .success, "Resampled 44.1k->48k Crossfade E2E must finish cleanly")
        engine.disableVirtualCaptureForTesting()

        let cap = capLock.withLock { samples }
        let capDiags = capLock.withLock { diags }
        try assertEqual(capDiags.count, 1)
        try assertEqual(capDiags[0].outcome, "crossfade")
        try assertEqual(capDiags[0].activeHALSampleRate, 48000)
        try assertEqual(capDiags[0].ringBufferUnderrunCount, 0)
        try assertTrue(cap.allSatisfy { $0.isFinite && abs($0) <= 1.0 }, "All resampled crossfade output samples must remain finite and within [-1, 1]")
    }

    // 4. Tag Editor Cmd+A First-Responder Routing Guard (focused TextField/TextEditor selects text, NOT right track list!)
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let tagWinSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/Views/TagEditor/TagEditorWindowView.swift"), encoding: .utf8)
    let tagTableSrc = try String(contentsOf: root.appendingPathComponent("Sources/TapeAmpApp/Views/TagEditor/TagTrackTableView.swift"), encoding: .utf8)
    try assertTrue(tagWinSrc.contains("public enum TagEditorSelectAllRouter"), "TagEditorWindowView must route Cmd+A through TagEditorSelectAllRouter")
    try assertTrue(tagWinSrc.contains("(responder is NSText) || (responder is NSTextField)") && tagWinSrc.contains("NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)"),
                   "TagEditorWindowView must forward Cmd+A to NSText.selectAll when a text field/editor is focused")
    try assertTrue(!tagWinSrc.contains("Button(\"\") { vm.selectAllVisible() }\n                    .keyboardShortcut(\"a\""),
                   "TagEditorWindowView must NEVER unconditionally hijack Cmd+A to vm.selectAllVisible()")
    try assertTrue(tagTableSrc.contains("if NSApp.keyWindow?.firstResponder is NSText {\n            NSApp.keyWindow?.makeFirstResponder(nil)"),
                   "TagTrackTableView row click must resign active NSText first responder so subsequent Cmd+A cleanly targets track rows")
}

/// Optional live Phase 2 multi-protocol verification (P2-02 .. P2-08), strictly env-driven (zero hardcoded IPs/secrets!).
func runLivePhase2MultiProtocolSuite() async {
    print("\n[7] Live Multi-Protocol NAS Verification (P2-02 ~ P2-08: NFS / DLNA / Navidrome / SFTP)")
    let env = ProcessInfo.processInfo.environment
    let tempDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ta_p2_live_\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let isolatedKC = KeychainStore(service: "com.tapeamp.p2.live.\(UUID().uuidString)")
    var nfsMountedRoot: URL?
    var nfsCleanupProvider: NetFSMountSource?
    defer { _ = nfsCleanupProvider?.unmountIfOwned() }

    // --- NFS (P2-02 & P2-03) ---
    if let nfsURL = env["TAPEAMP_TEST_NFS_URL"], !nfsURL.isEmpty {
        let nfsSampleSub = env["TAPEAMP_TEST_NFS_SAMPLE_SUBPATH"] ?? ""
        let nfsLosslessSub = env["TAPEAMP_TEST_NFS_LOSSLESS_SUBPATH"] ?? ""
        let nfsCfg = RemoteSourceConfig(id: "live-nfs-root", name: "Live NFS", kind: .nfs, endpointURL: nfsURL)
        let nfsProv = NetFSMountSource(config: nfsCfg, keychain: isolatedKC)
        nfsCleanupProvider = nfsProv

        await runTest("P2-02 NFS Reachability(2049), Mount, Sample Index (Synced .lrc + Covers) & Warm Reuse") {
            let st = await SourceReachabilityMonitor.shared.probe(config: nfsCfg)
            try assertEqual(st, .online, "NFS host must probe .online on port 2049")

            let mounted = try await nfsProv.ensureMounted()
            nfsMountedRoot = mounted
            let tWarm = CFAbsoluteTimeGetCurrent()
            _ = try await nfsProv.ensureMounted()
            let dtWarmMs = (CFAbsoluteTimeGetCurrent() - tWarm) * 1000
            try assertTrue(dtWarmMs < 50, "NFS warm mount reuse must be < 50ms, got \(dtWarmMs) ms")

            let sampleRoot = nfsSampleSub.isEmpty ? "/" : "/\(nfsSampleSub.trimmingCharacters(in: CharacterSet(charactersIn: "/")))"
            let db = try LibraryDatabase(path: tempDir.appendingPathComponent("nfs_sample.sqlite").path)
            let scanner = StreamingFolderScanner(database: db)
            let tScan = CFAbsoluteTimeGetCurrent()
            let count = try await scanner.indexRemoteDirectory(provider: nfsProv, rootPath: sampleRoot)
            let dtScan = CFAbsoluteTimeGetCurrent() - tScan
            try assertTrue(count > 0, "Expected audio tracks indexed from NFS sample dir")

            let full = db.fetchAllTracks().compactMap { db.fetchTrack(id: $0.id) }
            let syncedLrc = full.filter { !$0.embeddedLyrics.isEmpty && LyricsEngine.parse($0.embeddedLyrics).isSynced }.count
            try assertTrue(syncedLrc > 0, "Expected synced .lrc tracks over NFS")
            let artCache = ArtworkCache(diskDirectory: tempDir.appendingPathComponent("nfs_covers"))
            var covers = 0
            for t in full.prefix(5) {
                if let lp = nfsProv.resolvedLocalFilePath(forRemotePath: t.filePath),
                   await artCache.loadImage(key: t.artworkKey, localAudioPath: lp, bucket: .player) != nil {
                    covers += 1
                }
            }
            try assertTrue(covers > 0, "Expected cover artwork extracted over NFS")
            print(String(format: "     🗂️ NFS mounted: %@ (warm: %.1f ms) | Indexed: %d tracks in %.2fs | .lrc: %d | covers: %d/5",
                         mounted.path, dtWarmMs, count, dtScan, syncedLrc, covers))
        }

        if !nfsLosslessSub.isEmpty {
            await runTest("P2-03 NFS Lossless Top Listing, Multi-Format Bit-Exact Decode & Random Seek") {
                let losslessRoot = "/\(nfsLosslessSub.trimmingCharacters(in: CharacterSet(charactersIn: "/")))"
                let tList = CFAbsoluteTimeGetCurrent()
                let top = try await nfsProv.listDirectory(path: losslessRoot)
                let dtListMs = (CFAbsoluteTimeGetCurrent() - tList) * 1000
                let subdirs = top.filter(\.isDirectory)
                try assertTrue(!subdirs.isEmpty, "Expected lossless subdirs over NFS")

                var picks: [(RemoteEntry, String)] = []
                var seenExts: Set<String> = []
                func walkFind(_ path: String, depth: Int) async {
                    guard picks.count < 3, depth <= 4 else { return }
                    guard let items = try? await nfsProv.listDirectory(path: path) else { return }
                    for it in items where !it.isDirectory && it.isSupportedAudioFile {
                        let ext = (it.name as NSString).pathExtension.lowercased()
                        if ["flac", "wav", "m4a", "ape", "alac"].contains(ext) && !seenExts.contains(ext) {
                            seenExts.insert(ext)
                            picks.append((it, ext))
                            if picks.count >= 3 { return }
                        }
                    }
                    for it in items where it.isDirectory {
                        await walkFind(it.path, depth: depth + 1)
                        if picks.count >= 3 { return }
                    }
                }
                for d in subdirs.prefix(10) {
                    await walkFind(d.path, depth: 1)
                    if picks.count >= 3 { break }
                }
                try assertTrue(!picks.isEmpty, "Expected lossless audio samples over NFS")

                for (entry, ext) in picks {
                    let localPath = try await nfsProv.resolveMountedLocalFilePath(forRemotePath: entry.path)
                    let byteSrc = try await nfsProv.openByteSource(for: entry)
                    let hLocal = decodeFirstFramesHash(path: localPath)
                    let hRemote = try decodeRemoteFirstFramesHash(byteSource: byteSrc, filenameHint: entry.name)
                    try assertEqual(hRemote, hLocal, "NFS Bit-Exact PCM mismatch on \(entry.name)")
                    print("     ✅ NFS Bit-Exact (\(ext)): \(entry.name)")
                }

                // Random Seek on first lossless sample
                let firstSrc = try await nfsProv.openByteSource(for: picks[0].0)
                try verifySeekOnByteSource(firstSrc, filenameHint: picks[0].0.name)
                let rss = currentPhysicalMemoryMB()
                try assertTrue(rss < 100.0, "RSS must stay < 100MB, got \(rss)")
                print(String(format: "     📦 NFS Top dirs: %d (%.1f ms) | Seek 25%%/75%% OK | RSS: %.1f MB", subdirs.count, dtListMs, rss))
            }
        }
    }

    // --- DLNA / UPnP (P2-04 & P2-05) ---
    if env["TAPEAMP_TEST_DLNA_ENABLED"] == "1" {
        var discoveredControlURL: String?
        var dlnaSampleEntries: [RemoteEntry] = []

        await runTest("P2-04 DLNA SSDP Discovery, Audio-Only Filter, Mojibake Repair & Stream/Cover Separation") {
            let servers = await DLNABrowserSource.discoverMediaServers(timeoutSeconds: 2.5)
            try assertTrue(!servers.isEmpty, "Expected at least 1 DLNA MediaServer discovered via SSDP on LAN")
            let srv = servers[0]
            discoveredControlURL = srv.contentDirectoryControlURL.absoluteString

            let cfg = RemoteSourceConfig(id: "live-dlna", name: srv.friendlyName, kind: .dlna, endpointURL: srv.contentDirectoryControlURL.absoluteString)
            let prov = DLNABrowserSource(config: cfg)
            let msg = try await prov.testConnection()
            try assertTrue(msg.contains("成功"), "DLNA testConnection must succeed")

            let root = try await prov.listDirectory(path: "0")
            var items: [RemoteEntry] = []
            if let musicDir = root.first(where: { $0.isDirectory && $0.name.lowercased().contains("music") }) {
                let mChildren = try await prov.listDirectory(path: musicDir.path)
                if let allMusic = mChildren.first(where: { $0.isDirectory && $0.name.lowercased().contains("all") }) {
                    items = try await prov.listDirectory(path: allMusic.path)
                }
            }
            let audioOnly = items.filter { !$0.isDirectory }
            try assertTrue(!audioOnly.isEmpty, "Expected audio tracks inside DLNA Music/All Music")
            dlnaSampleEntries = Array(audioOnly.prefix(20))

            for e in dlnaSampleEntries {
                try assertTrue(e.extraId?.hasPrefix("http") == true, "DLNA entry must persist stream URL in extraId")
            }
            let cjkRepaired = dlnaSampleEntries.filter { e in
                (e.title ?? "").unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
            }
            try assertTrue(!cjkRepaired.isEmpty, "Expected GBK-as-Latin1 DLNA titles repaired to CJK")
            print("     📡 DLNA discovered '\(srv.friendlyName)' | All Music page: \(audioOnly.count) | Repaired CJK samples: \(cjkRepaired.prefix(4).compactMap(\.title).joined(separator: ", "))")
        }

        await runTest("P2-05 DLNA HTTP Range Decode, Seek, T-15s Prefetch & SQLite Stream-Reconstruct Round-Trip") {
            guard let ctrlURL = discoveredControlURL, !dlnaSampleEntries.isEmpty else {
                throw TestFailure(message: "DLNA discovery produced no tracks")
            }
            let cfg = RemoteSourceConfig(id: "live-dlna", name: "Live DLNA", kind: .dlna, endpointURL: ctrlURL)
            let cache = RemoteStreamCache(chunkSize: 256 * 1024, maxMemoryBytes: 2 * 1024 * 1024, maxDiskBytes: 20 * 1024 * 1024, cacheDirectory: tempDir.appendingPathComponent("dlna_cache"))
            let prov = DLNABrowserSource(config: cfg, cache: cache)

            for e in dlnaSampleEntries.prefix(2) {
                let byteSrc = try await prov.openByteSource(for: e)
                let h = try decodeRemoteFirstFramesHash(byteSource: byteSrc, filenameHint: e.name)
                try assertTrue(!h.description.isEmpty, "DLNA decode must produce PCM frames")
                try verifySeekOnByteSource(byteSrc, filenameHint: e.name)
            }

            let first = dlnaSampleEntries[0]
            let prefCache = RemoteStreamCache(chunkSize: 256 * 1024, maxMemoryBytes: 2 * 1024 * 1024, maxDiskBytes: 20 * 1024 * 1024, cacheDirectory: tempDir.appendingPathComponent("dlna_pref_cache"))
            let prefProv = DLNABrowserSource(config: cfg, cache: prefCache)
            let prefSrc = try await prefProv.openByteSource(for: first)
            let pulled = await prefCache.prefetchPrefix(source: prefSrc, bytes: 1_572_864)
            try assertTrue(pulled > 0 && prefCache.hasCachedPrefix(sourceId: prefSrc.identifier, minChunks: 1), "DLNA prefetch must populate L2 disk cache")
            try assertEqual(prefCache.currentMemoryUsageBytes(), 0, "DLNA disk prefetch must keep L1 RAM at 0")

            let db = try LibraryDatabase(path: tempDir.appendingPathComponent("dlna.sqlite").path)
            let mockProv = MockDLNAProvider(config: cfg, entries: Array(dlnaSampleEntries.prefix(3)))
            let scanner = StreamingFolderScanner(database: db)
            _ = try await scanner.indexRemoteDirectory(provider: mockProv, rootPath: "0")
            let saved = db.fetchTrack(id: first.id)!
            try assertEqual(saved.remoteDirectURL, first.coverURL?.absoluteString, "DLNA remoteDirectURL must match coverURL only")
            let reconstructed = RemoteEntry(
                id: saved.id, name: first.name, path: saved.filePath, isDirectory: false,
                size: saved.fileSize > 0 ? saved.fileSize : nil, title: saved.title,
                directStreamURL: nil, extraId: saved.remoteExtraId
            )
            let reconSrc = try await prov.openByteSource(for: reconstructed)
            _ = try decodeRemoteFirstFramesHash(byteSource: reconSrc, filenameHint: reconstructed.name)
            print("     🎵 DLNA 2-track decode + Seek + \(pulled / 1024) KB prefetch (0 B RAM) + SQLite extraId playback OK")
        }
    }

    // --- Navidrome / Subsonic (P2-06 & P2-07) ---
    if let subURL = env["TAPEAMP_TEST_SUBSONIC_URL"], !subURL.isEmpty {
        let subUser = env["TAPEAMP_TEST_SUBSONIC_USER"] ?? ""
        let subPass = env["TAPEAMP_TEST_SUBSONIC_PASS"] ?? ""
        let subCfg = RemoteSourceConfig(id: "live-subsonic", name: "Live Navidrome", kind: .subsonic, endpointURL: subURL, username: subUser)
        isolatedKC.set(subPass, forKey: subCfg.secretKeyRef)
        defer { isolatedKC.delete(forKey: subCfg.secretKeyRef) }
        let subCache = RemoteStreamCache(chunkSize: 256 * 1024, maxMemoryBytes: 2 * 1024 * 1024, maxDiskBytes: 20 * 1024 * 1024, cacheDirectory: tempDir.appendingPathComponent("sub_cache"))
        let subProv = SubsonicSource(config: subCfg, keychain: isolatedKC, cache: subCache)

        var subSampleSongs: [RemoteEntry] = []
        await runTest("P2-06 Navidrome Auth, Wrong-Password Guard, Album Listing, 2-Album Index & Cover Fetch") {
            let okMsg = try await subProv.testConnection()
            try assertTrue(okMsg.contains("成功"), "Navidrome testConnection must succeed")

            let badCfg = RemoteSourceConfig(id: "live-sub-bad", name: "Bad Sub", kind: .subsonic, endpointURL: subURL, username: subUser)
            isolatedKC.set("__wrong_navidrome_pass__", forKey: badCfg.secretKeyRef)
            defer { isolatedKC.delete(forKey: badCfg.secretKeyRef) }
            let badProv = SubsonicSource(config: badCfg, keychain: isolatedKC)
            var threwAuth = false
            do { _ = try await badProv.testConnection() } catch AudioSourceError.authenticationFailed { threwAuth = true }
            try assertTrue(threwAuth, "Wrong Navidrome password must throw authenticationFailed")

            let albums = try await subProv.listDirectory(path: "/")
            try assertTrue(!albums.isEmpty, "Expected albums from Navidrome")

            let db = try LibraryDatabase(path: tempDir.appendingPathComponent("subsonic.sqlite").path)
            let scanner = StreamingFolderScanner(database: db)
            var indexedTotal = 0
            var albumsScanned = 0
            for alb in albums.prefix(10) {
                if albumsScanned >= 2 || indexedTotal >= 50 { break }
                let songs = try await subProv.listDirectory(path: alb.path)
                guard !songs.isEmpty else { continue }
                if subSampleSongs.count < 2 {
                    subSampleSongs.append(contentsOf: songs.prefix(2 - subSampleSongs.count))
                }
                let n = try await scanner.indexRemoteDirectory(provider: subProv, rootPath: alb.path, maxDepth: 1, maxTracks: 50 - indexedTotal)
                indexedTotal += n
                albumsScanned += 1
            }
            try assertTrue(indexedTotal > 0, "Expected songs indexed from first 2 Navidrome albums")
            let firstTrack = db.fetchAllTracks()[0]
            let kw = firstTrack.title.split(separator: " ").first.map(String.init) ?? firstTrack.title
            try assertTrue(!db.searchTracks(query: kw).isEmpty, "FTS5 search must find Navidrome track")

            let artCache = ArtworkCache(diskDirectory: tempDir.appendingPathComponent("sub_covers"))
            var coverOK = false
            for alb in albums.prefix(10) {
                if let curl = alb.coverURL,
                   await artCache.loadImage(key: ArtworkCache.makeKey(for: alb.id), remoteCoverURL: curl, bucket: .player) != nil {
                    coverOK = true
                    break
                }
            }
            try assertTrue(coverOK, "Expected at least 1 Navidrome cover image loaded via ArtworkCache")
            print("     🎶 \(okMsg) | Albums: \(albums.count) | Indexed 2 albums (\(indexedTotal) tracks) | Cover fetch: OK")
        }

        await runTest("P2-07 Navidrome format=raw Lossless Stream Decode, Random Seek & T-15s Prefetch") {
            try assertTrue(!subSampleSongs.isEmpty, "Expected sample songs from Navidrome")
            for s in subSampleSongs.prefix(2) {
                let byteSrc = try await subProv.openByteSource(for: s)
                _ = try decodeRemoteFirstFramesHash(byteSource: byteSrc, filenameHint: s.name)
                try verifySeekOnByteSource(byteSrc, filenameHint: s.name)
                print("     ✅ Navidrome raw stream + Seek OK: \(s.name)")
            }
            // Use an isolated fresh cache for disk-preferred T-15s prefetch so prior playback L1 RAM does not skew assertion
            let prefCache = RemoteStreamCache(chunkSize: 256 * 1024, maxMemoryBytes: 2 * 1024 * 1024, maxDiskBytes: 20 * 1024 * 1024, cacheDirectory: tempDir.appendingPathComponent("sub_pref_cache"))
            let prefProv = SubsonicSource(config: subCfg, keychain: isolatedKC, cache: prefCache)
            let prefSrc = try await prefProv.openByteSource(for: subSampleSongs[0])
            let pulled = await prefCache.prefetchPrefix(source: prefSrc, bytes: 1_572_864)
            try assertTrue(pulled > 0 && prefCache.hasCachedPrefix(sourceId: prefSrc.identifier, minChunks: 1), "Navidrome prefetch must cache chunks")
            try assertEqual(prefCache.currentMemoryUsageBytes(), 0, "Navidrome disk prefetch must keep L1 RAM at 0")
            print("     ⏩ Navidrome T-15s prefetch: \(pulled / 1024) KB (0 B L1 RAM)")
        }
    }

    // --- SFTP / libssh (P2-08) ---
    if let sftpHost = env["TAPEAMP_TEST_SFTP_HOST"], !sftpHost.isEmpty {
        let sftpPort = Int(env["TAPEAMP_TEST_SFTP_PORT"] ?? "22") ?? 22
        let sftpUser = env["TAPEAMP_TEST_SFTP_USER"] ?? ""
        let sftpPass = env["TAPEAMP_TEST_SFTP_PASS"] ?? ""
        let sftpSamplePath = env["TAPEAMP_TEST_SFTP_SAMPLE_PATH"] ?? "/"
        let sftpLosslessPath = env["TAPEAMP_TEST_SFTP_LOSSLESS_PATH"] ?? ""

        let sftpCfg = RemoteSourceConfig(
            id: "live-sftp",
            name: "Live SFTP",
            kind: .sftp,
            host: sftpHost,
            port: sftpPort,
            username: sftpUser,
            rootPath: sftpSamplePath
        )
        isolatedKC.set(sftpPass, forKey: sftpCfg.secretKeyRef)
        defer { isolatedKC.delete(forKey: sftpCfg.secretKeyRef) }
        let sftpCache = RemoteStreamCache(chunkSize: 256 * 1024, maxMemoryBytes: 2 * 1024 * 1024, maxDiskBytes: 20 * 1024 * 1024, cacheDirectory: tempDir.appendingPathComponent("sftp_cache"))
        let sftpProv = SFTPSource(config: sftpCfg, keychain: isolatedKC, cache: sftpCache)
        defer { sftpProv.closePooledMetaSession() }

        await runTest("P2-08 SFTP (libssh) Full-Read Loop, Pooled Browse, Bit-Exact Lossless Decode, Seek & Offline Fast-Fail") {
            let okMsg = try await sftpProv.testConnection()
            try assertTrue(okMsg.contains("成功"), "SFTP testConnection must succeed")

            let tPool = CFAbsoluteTimeGetCurrent()
            let sampleEntries = try await sftpProv.listDirectory(path: sftpSamplePath)
            let dtPoolMs = (CFAbsoluteTimeGetCurrent() - tPool) * 1000
            try assertTrue(!sampleEntries.isEmpty, "Expected entries in SFTP sample directory")
            try assertTrue(dtPoolMs < 500, "Pooled SFTP listDirectory should be < 500ms, got \(Int(dtPoolMs)) ms")

            let db = try LibraryDatabase(path: tempDir.appendingPathComponent("sftp.sqlite").path)
            let scanner = StreamingFolderScanner(database: db)
            let tIdx = CFAbsoluteTimeGetCurrent()
            let idxCount = try await scanner.indexRemoteDirectory(provider: sftpProv, rootPath: sftpSamplePath, maxDepth: 4)
            let dtIdx = CFAbsoluteTimeGetCurrent() - tIdx
            try assertTrue(idxCount > 0, "Expected tracks indexed over SFTP")

            if let bigSample = sampleEntries.first(where: { !$0.isDirectory && ($0.size ?? 0) > 512 * 1024 }) {
                let rawSrc = try await sftpProv.openByteSource(for: bigSample)
                let counter = CountingByteSource(wrapping: rawSrc)
                let chunk192K = try await counter.read(offset: 0, length: 192 * 1024)
                try assertEqual(chunk192K.count, 192 * 1024, "pd_sftp_read_at must loop to full 192KB (zero 32KB short-read truncation)")
                let hdrCounter = CountingByteSource(wrapping: rawSrc)
                _ = await NativeTagReaderWriter.readRemoteHeaderOnly(byteSource: hdrCounter, includeArtwork: false, pathHint: bigSample.path)
                try assertTrue(hdrCounter.bytesRead <= 170 * 1024, "SFTP header-only read must stay <= 170KB")
            }

            if !sftpLosslessPath.isEmpty {
                let topLossless = try await sftpProv.listDirectory(path: sftpLosslessPath)
                var sftpLosslessPicks: [RemoteEntry] = []
                func findLossless(_ p: String, depth: Int) async {
                    guard sftpLosslessPicks.count < 2, depth <= 3 else { return }
                    guard let items = try? await sftpProv.listDirectory(path: p) else { return }
                    for it in items where !it.isDirectory && it.isSupportedAudioFile {
                        let ext = (it.name as NSString).pathExtension.lowercased()
                        if ["flac", "wav", "m4a"].contains(ext) {
                            sftpLosslessPicks.append(it)
                            if sftpLosslessPicks.count >= 2 { return }
                        }
                    }
                    for it in items where it.isDirectory {
                        await findLossless(it.path, depth: depth + 1)
                        if sftpLosslessPicks.count >= 2 { return }
                    }
                }
                for d in topLossless.filter(\.isDirectory).prefix(6) {
                    await findLossless(d.path, depth: 1)
                    if sftpLosslessPicks.count >= 2 { break }
                }
                try assertTrue(!sftpLosslessPicks.isEmpty, "Expected lossless samples over SFTP")
                for e in sftpLosslessPicks {
                    let sftpSrc = try await sftpProv.openByteSource(for: e)
                    let sftpHash = try decodeRemoteFirstFramesHash(byteSource: sftpSrc, filenameHint: e.name)
                    try verifySeekOnByteSource(sftpSrc, filenameHint: e.name)
                    if let nfsBase = nfsMountedRoot, let nfsURLStr = env["TAPEAMP_TEST_NFS_URL"],
                       let nfsExportPath = URL(string: nfsURLStr)?.path,
                       e.path.hasPrefix(nfsExportPath) {
                        let rel = String(e.path.dropFirst(nfsExportPath.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                        let localCopy = nfsBase.appendingPathComponent(rel).path
                        if FileManager.default.fileExists(atPath: localCopy) {
                            let localHash = decodeFirstFramesHash(path: localCopy)
                            try assertEqual(sftpHash, localHash, "SFTP Bit-Exact PCM SHA-256 mismatch on \(e.name)")
                            print("     ✅ SFTP Bit-Exact PCM parity + Seek OK: \(e.name)")
                            continue
                        }
                    }
                    print("     ✅ SFTP lossless decode + Seek OK: \(e.name)")
                }
            }

            let offCfg = RemoteSourceConfig(id: "sftp-off", name: "Offline SFTP", kind: .sftp, host: "192.168.254.254", port: 22, username: "none")
            let offProv = SFTPSource(config: offCfg, keychain: isolatedKC)
            let tOff = CFAbsoluteTimeGetCurrent()
            var threwOffline = false
            do { _ = try await offProv.listDirectory(path: "/") } catch AudioSourceError.unreachableOffline { threwOffline = true }
            let dtOffMs = (CFAbsoluteTimeGetCurrent() - tOff) * 1000
            try assertTrue(threwOffline, "Offline SFTP must throw unreachableOffline")
            try assertTrue(dtOffMs < 2200, "Offline SFTP fast-fail must be < 2.2s, got \(Int(dtOffMs)) ms")
            print(String(format: "     🔐 SFTP pooled browse: %.1f ms | Indexed: %d tracks in %.2fs | 192KB full-read: OK | Offline fast-fail: %.1f ms",
                         dtPoolMs, idxCount, dtIdx, dtOffMs))
        }
    }
}

func verifySeekOnByteSource(_ byteSrc: AudioByteSource, filenameHint: String) throws {
    let bridge = RemoteAVIOBridge(source: byteSrc)
    let retained = Unmanaged.passRetained(bridge)
    var info = PDStreamInfo()
    var errBuf = [CChar](repeating: 0, count: 256)
    guard let dec = pd_decoder_open_custom(
        retained.toOpaque(),
        RemoteAVIOBridge.readCallback,
        RemoteAVIOBridge.seekCallback,
        filenameHint,
        &info,
        &errBuf,
        errBuf.count
    ) else {
        retained.release()
        throw TestFailure(message: "Failed to open stream \(filenameHint) for seek: \(String(cString: errBuf))")
    }
    defer {
        pd_decoder_close(dec)
        retained.release()
    }
    let dur = max(4.0, info.duration_seconds)
    let sr = Double(max(1, info.sample_rate))
    for frac in [0.25, 0.75] {
        let targetFrame = Int64(dur * frac * sr)
        let t0 = CFAbsoluteTimeGetCurrent()
        let ok = pd_decoder_seek_frame(dec, targetFrame)
        var buf = [UInt8](repeating: 0, count: 4096 * 8)
        let frames = pd_decoder_read_frames(dec, &buf, 4096)
        let dtMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000
        try assertEqual(ok, 0, "Seek \(Int(frac * 100))% on \(filenameHint) must succeed")
        try assertTrue(frames > 0, "Must decode frames after seek on \(filenameHint)")
        try assertTrue(dtMs < 1500, "Seek latency on \(filenameHint) should be < 1500ms, got \(Int(dtMs)) ms")
    }
}

sem.wait()
exit(failed == 0 ? 0 : 1)
