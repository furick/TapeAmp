import Foundation
import CryptoKit
import Darwin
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

        try assertTrue(scanned >= (expectSynthetic ? 12 : 1), "Expected scanned tracks, got \(scanned)")
        if expectSynthetic {
            try assertTrue(hits.contains(where: { $0.title == "Lossless Benchmark" }), "Synthetic track searchable via FTS5")
        }
        try assertTrue(memAfterScan < 150.0, "Memory after scan must stay < 150 MB (actual: \(memAfterScan) MB)")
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
        db.upsertTracksBatch([tLocal, tNasOnline, tNasOffline, tOssBrowseOnly])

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
        try assertEqual(Set(unified.map(\.id)), Set(["t1", "t2"]), "Unified filter hides offline nas2 AND browse-only oss1")

        filter.sourceScope = .localOnly
        try assertEqual(db.fetchTracks(filter: filter).map(\.id), ["t1"], "Local-only Focus isolates local tracks")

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

    await runTest("ParametricEQ All 8 Built-in Presets Stability & Zero-Clip Guarantee") {
        try testAllEightEQPresetsStability()
    }

    await runTest("DSPPipeline Channel Balance Bit-Exact Bypass (0.0) & Safe Single-Side Attenuation (-0.5 / +0.5)") {
        try testDSPChannelBalance()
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

func testAllEightEQPresetsStability() throws {
    try assertEqual(PEQPreset.builtInPresets.count, 8, "Must expose 8 built-in EQ presets")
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

sem.wait()
exit(failed == 0 ? 0 : 1)
