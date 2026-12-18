import Foundation
import Testing
import CryptoKit
import CAudioBridge
@testable import TapeAmpSources

@Suite("TapeAmpSources Multi-Protocol & RemoteAVIO Tests")
struct TapeAmpSourcesTests {

    @Test("AWS Signature V4 matches official AWS S3 GET reference vector")
    func awsSigV4ReferenceVector() {
        let signer = AWSSigV4Signer(
            accessKey: "AKIAIOSFODNN7EXAMPLE",
            secretKey: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY",
            region: "us-east-1",
            service: "s3"
        )
        let url = URL(string: "https://examplebucket.s3.amazonaws.com/test.txt")!
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(secondsFromGMT: 0)
        df.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let testDate = df.date(from: "20130524T000000Z")!

        let headers = signer.signedHeaders(
            method: "GET",
            url: url,
            extraHeaders: ["Range": "bytes=0-9"],
            date: testDate
        )
        let auth = headers["Authorization"] ?? ""
        #expect(auth.contains("Signature=f0e8bdb87c964420e857bd35b5d6ed310bd44f0170aba48dd91039c6036bdb41"))
    }

    @Test("RemoteAVIOBridge decodes audio bit-for-bit identical to local file decode")
    func remoteAVIOBitExactParity() throws {
        let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pd_avio_test_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let sampleWAV = tmpDir.appendingPathComponent("sample.wav").path
        try Self.writeSyntheticWAV(to: sampleWAV, sampleRate: 44100, channels: 2, frames: 44100)

        var localInfo = PDStreamInfo()
        let localDec = pd_decoder_open_file(sampleWAV, &localInfo, nil, 0)!
        defer { pd_decoder_close(localDec) }
        let stride = Int(localInfo.channels) * (localInfo.sample_format == PD_SAMPLE_S16 ? 2 : 4)
        var localBuf = Data(count: 16384 * stride)
        let localFrames = localBuf.withUnsafeMutableBytes { raw in
            pd_decoder_read_frames(localDec, raw.bindMemory(to: UInt8.self).baseAddress!, 16384)
        }
        #expect(localFrames == 16384)

        let tmpCacheDir = tmpDir.appendingPathComponent("cache")
        let cache = RemoteStreamCache(chunkSize: 64 * 1024, maxMemoryBytes: 512 * 1024, maxDiskBytes: 2 * 1024 * 1024, cacheDirectory: tmpCacheDir)
        let cachedSource = CachedAudioByteSource(wrapped: try LocalFileByteSource(path: sampleWAV), cache: cache, enablePrefetch: false)
        let bridge = RemoteAVIOBridge(source: cachedSource)
        let retained = Unmanaged.passRetained(bridge)
        defer { retained.release() }

        var remoteInfo = PDStreamInfo()
        let remoteDec = pd_decoder_open_custom(
            retained.toOpaque(),
            RemoteAVIOBridge.readCallback,
            RemoteAVIOBridge.seekCallback,
            "sample.wav",
            &remoteInfo,
            nil,
            0
        )!
        defer { pd_decoder_close(remoteDec) }

        var remoteBuf = Data(count: 16384 * stride)
        let remoteFrames = remoteBuf.withUnsafeMutableBytes { raw in
            pd_decoder_read_frames(remoteDec, raw.bindMemory(to: UInt8.self).baseAddress!, 16384)
        }
        #expect(remoteFrames == 16384)
        #expect(SHA256.hash(data: localBuf) == SHA256.hash(data: remoteBuf))
        #expect(cache.currentMemoryUsageBytes() <= 512 * 1024)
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

    @Test("RemoteStreamCache strictly enforces RAM cap and disk LRU eviction")
    func remoteStreamCacheBounds() {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pd_lru_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let cache = RemoteStreamCache(chunkSize: 64 * 1024, maxMemoryBytes: 256 * 1024, maxDiskBytes: 300 * 1024, cacheDirectory: dir)
        let block = Data(repeating: 0x42, count: 64 * 1024)
        for i: Int64 in 0..<10 {
            cache.putChunk(sourceId: "s3://bucket/song.flac", chunkIndex: i, data: block)
        }
        #expect(cache.currentMemoryUsageBytes() <= 256 * 1024)
        #expect(cache.currentDiskUsageBytes() <= 300 * 1024)

        cache.purgeMemoryCache()
        #expect(cache.currentMemoryUsageBytes() == 0)
    }

    @Test("S3 ListObjectsV2, WebDAV PROPFIND, and DLNA SOAP DIDL-Lite XML parsers")
    func protocolXMLParsers() {
        let s3XML = """
        <ListBucketResult>
          <CommonPrefixes><Prefix>Lossless/Radiohead/</Prefix></CommonPrefixes>
          <Contents><Key>Lossless/01 - Creep.flac</Key><Size>32500123</Size></Contents>
          <Contents><Key>Lossless/cover.jpg</Key><Size>120000</Size></Contents>
        </ListBucketResult>
        """.data(using: .utf8)!
        let s3Entries = S3StorageSource.parseListObjectsV2XML(s3XML, currentPrefix: "Lossless/", sourceId: "oss1")
        #expect(s3Entries.count == 2)
        #expect(s3Entries[0].isDirectory)
        #expect(s3Entries[0].name == "Radiohead")
        #expect(s3Entries[1].name == "01 - Creep.flac")

        let davXML = """
        <d:multistatus xmlns:d="DAV:">
          <d:response><d:href>/music/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat></d:response>
          <d:response><d:href>/music/FLAC/</d:href><d:propstat><d:prop><d:displayname>FLAC</d:displayname><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat></d:response>
          <d:response><d:href>/music/test.ape</d:href><d:propstat><d:prop><d:displayname>test.ape</d:displayname><d:getcontentlength>41234567</d:getcontentlength></d:prop></d:propstat></d:response>
        </d:multistatus>
        """.data(using: .utf8)!
        let davEntries = WebDAVSource.parsePropfindXML(davXML, basePath: "/music", endpointBasePath: "/music", sourceId: "dav1")
        #expect(davEntries.count == 2)
        #expect(davEntries[0].name == "FLAC")
        #expect(davEntries[1].name == "test.ape")

        let dlnaSOAP = """
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/">
          <s:Body><u:BrowseResponse xmlns:u="urn:schemas-upnp-org:service:ContentDirectory:1">
            <Result>&lt;DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/"&gt;&lt;container id="1"&gt;&lt;dc:title&gt;Albums&lt;/dc:title&gt;&lt;/container&gt;&lt;item id="42"&gt;&lt;dc:title&gt;Paranoid Android&lt;/dc:title&gt;&lt;upnp:artist&gt;Radiohead&lt;/upnp:artist&gt;&lt;res protocolInfo="http-get:*:audio/flac:*" size="50000000" duration="0:06:23.000"&gt;http://192.168.1.10:50001/42.flac&lt;/res&gt;&lt;/item&gt;&lt;/DIDL-Lite&gt;</Result>
          </u:BrowseResponse></s:Body>
        </s:Envelope>
        """.data(using: .utf8)!
        let dlnaEntries = DLNABrowserSource.parseBrowseSOAPResponse(dlnaSOAP, sourceId: "dlna1")
        #expect(dlnaEntries.count == 2)
        #expect(dlnaEntries[1].title == "Paranoid Android")
        #expect(dlnaEntries[1].artist == "Radiohead")
        #expect(dlnaEntries[1].directStreamURL?.absoluteString == "http://192.168.1.10:50001/42.flac")
    }
}
