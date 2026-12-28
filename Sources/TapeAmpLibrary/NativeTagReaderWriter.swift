import Foundation
import CryptoKit
import CAudioBridge
import TapeAmpSources

public struct AudioTagMetadata: Sendable, Equatable {
    public var title: String
    public var artist: String
    public var album: String
    public var albumArtist: String
    public var genre: String
    public var year: Int
    public var trackNumber: Int
    public var discNumber: Int
    public var comment: String
    public var lyrics: String
    public var replayGainTrackDB: Double?
    public var replayGainAlbumDB: Double?
    public var replayGainPeak: Double?
    public var artworkData: Data?
    public var artworkMimeType: String
    public var hasEmbeddedArtwork: Bool
    public var removeArtwork: Bool
    public var encodingRepaired: Bool

    // Optional fast header-parsed audio specs (avoids opening FFmpeg during remote Range scans!)
    public var sampleRate: Int
    public var bitDepth: Int
    public var channels: Int
    public var duration: Double
    public var bitrate: Int64
    public var formatName: String

    public init(
        title: String = "",
        artist: String = "",
        album: String = "",
        albumArtist: String = "",
        genre: String = "",
        year: Int = 0,
        trackNumber: Int = 0,
        discNumber: Int = 1,
        comment: String = "",
        lyrics: String = "",
        replayGainTrackDB: Double? = nil,
        replayGainAlbumDB: Double? = nil,
        replayGainPeak: Double? = nil,
        artworkData: Data? = nil,
        artworkMimeType: String = "image/jpeg",
        hasEmbeddedArtwork: Bool = false,
        removeArtwork: Bool = false,
        encodingRepaired: Bool = false,
        sampleRate: Int = 0,
        bitDepth: Int = 0,
        channels: Int = 0,
        duration: Double = 0,
        bitrate: Int64 = 0,
        formatName: String = ""
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.albumArtist = albumArtist
        self.genre = genre
        self.year = year
        self.trackNumber = trackNumber
        self.discNumber = discNumber
        self.comment = comment
        self.lyrics = lyrics
        self.replayGainTrackDB = replayGainTrackDB
        self.replayGainAlbumDB = replayGainAlbumDB
        self.replayGainPeak = replayGainPeak
        self.artworkData = artworkData
        self.artworkMimeType = artworkMimeType
        self.hasEmbeddedArtwork = hasEmbeddedArtwork || (artworkData != nil)
        self.removeArtwork = removeArtwork
        self.encodingRepaired = encodingRepaired
        self.sampleRate = sampleRate
        self.bitDepth = bitDepth
        self.channels = channels
        self.duration = duration
        self.bitrate = bitrate
        self.formatName = formatName
    }
}

public enum TagWriteError: Error, LocalizedError {
    case unsupportedFormat(String)
    case audioIntegrityCheckFailed
    case ioFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let f): return "暂不支持直接写回该格式标签: \(f)"
        case .audioIntegrityCheckFailed: return "安全保护中止：写入后音频帧 SHA-256 校验不一致，原文件未受任何改动"
        case .ioFailed(let m): return "标签写入失败: \(m)"
        }
    }
}

/// Native raw binary multi-format tag reader & SHA-256-verified atomic tag writer.
/// Supports FLAC (Vorbis Comment + PICTURE), WAV (RIFF INFO + embedded ID3v2), MP3/DSF (ID3v2/v1),
/// APE (APEv2), and M4A/ALAC (MP4 ilst), with automatic GBK/GB18030 mojibake decoding and Range header-only scanning!
public enum NativeTagReaderWriter {

    // MARK: - Unified Entry Points

    /// Fast local file metadata reader (reads headers/footers only; never loads full audio payload into RAM).
    public static func readLocal(path: String, includeArtwork: Bool = true) -> AudioTagMetadata {
        let url = URL(fileURLWithPath: path)
        let ext = url.pathExtension.lowercased()
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int64) ?? 0

        guard let fh = FileHandle(forReadingAtPath: path) else {
            return fallbackMetadata(filename: url.lastPathComponent, ext: ext)
        }
        defer { try? fh.close() }

        if ext == "flac" {
            // O(1) FLAC metadata block walker: reads STREAMINFO + VORBIS_COMMENT and detects/reads PICTURE
            // regardless of embedded artwork size without loading full audio frames or capping header reads at 256 KB.
            var flacMeta = parseFLACViaFileHandle(fh: fh, fileSize: fileSize, includeArtwork: includeArtwork)
            if flacMeta.sampleRate == 0 || flacMeta.duration <= 0 {
                probeViaFFmpeg(path: path, ext: ext, into: &flacMeta)
            }
            if let sidecar = LyricsEngine.loadSidecarLyrics(forAudioFilePath: path) {
                flacMeta.lyrics = LyricsEngine.preferredLyrics(embedded: flacMeta.lyrics, sidecar: sidecar)
            }
            if !flacMeta.hasEmbeddedArtwork && hasSidecarArtwork(near: url) {
                flacMeta.hasEmbeddedArtwork = true
            }
            if includeArtwork && flacMeta.artworkData == nil {
                flacMeta.artworkData = findSidecarArtwork(near: url)
            }
            applyFilenameFallback(&flacMeta, filename: url.lastPathComponent, ext: ext, filePath: path)
            return flacMeta
        }

        if ext == "mp3" {
            // O(1) ID3v2 frame walker + ID3v1 tail fallback: detects APIC frames of any size without reading image bytes when !includeArtwork.
            var mp3Meta = parseMP3ViaFileHandle(fh: fh, fileSize: fileSize, includeArtwork: includeArtwork)
            if mp3Meta.sampleRate == 0 || mp3Meta.duration <= 0 {
                probeViaFFmpeg(path: path, ext: ext, into: &mp3Meta)
            }
            if let sidecar = LyricsEngine.loadSidecarLyrics(forAudioFilePath: path) {
                mp3Meta.lyrics = LyricsEngine.preferredLyrics(embedded: mp3Meta.lyrics, sidecar: sidecar)
            }
            if !mp3Meta.hasEmbeddedArtwork && hasSidecarArtwork(near: url) {
                mp3Meta.hasEmbeddedArtwork = true
            }
            if includeArtwork && mp3Meta.artworkData == nil {
                mp3Meta.artworkData = findSidecarArtwork(near: url)
            }
            applyFilenameFallback(&mp3Meta, filename: url.lastPathComponent, ext: ext, filePath: path)
            return mp3Meta
        }

        if ext == "wav" {
            // O(1) RIFF chunk walker: skips straight over giant PCM `data` chunk to read exact trailing `id3 ` & `LIST/INFO` chunks!
            var wavMeta = parseWAVViaFileHandle(fh: fh, fileSize: fileSize, includeArtwork: includeArtwork)
            if let sidecar = LyricsEngine.loadSidecarLyrics(forAudioFilePath: path) {
                wavMeta.lyrics = LyricsEngine.preferredLyrics(embedded: wavMeta.lyrics, sidecar: sidecar)
            }
            if !wavMeta.hasEmbeddedArtwork && hasSidecarArtwork(near: url) {
                wavMeta.hasEmbeddedArtwork = true
            }
            if includeArtwork && wavMeta.artworkData == nil {
                wavMeta.artworkData = findSidecarArtwork(near: url)
            }
            applyFilenameFallback(&wavMeta, filename: url.lastPathComponent, ext: ext, filePath: path)
            return wavMeta
        }

        if ext == "m4a" || ext == "alac" || ext == "mp4" {
            // O(1) top-level MP4 atom walker: locates `moov` cleanly whether before OR after giant `mdat`!
            var mp4Meta = parseMP4ViaFileHandle(fh: fh, fileSize: fileSize, ext: ext, includeArtwork: includeArtwork)
            if mp4Meta.sampleRate == 0 || mp4Meta.duration <= 0 {
                probeViaFFmpeg(path: path, ext: ext, into: &mp4Meta)
            }
            if let sidecar = LyricsEngine.loadSidecarLyrics(forAudioFilePath: path) {
                mp4Meta.lyrics = LyricsEngine.preferredLyrics(embedded: mp4Meta.lyrics, sidecar: sidecar)
            }
            if !mp4Meta.hasEmbeddedArtwork && hasSidecarArtwork(near: url) {
                mp4Meta.hasEmbeddedArtwork = true
            }
            if includeArtwork && mp4Meta.artworkData == nil {
                mp4Meta.artworkData = findSidecarArtwork(near: url)
            }
            applyFilenameFallback(&mp4Meta, filename: url.lastPathComponent, ext: ext, filePath: path)
            return mp4Meta
        }

        let headLen = min(Int(fileSize), includeArtwork ? 2 * 1024 * 1024 : 256 * 1024)
        let headData = (try? fh.read(upToCount: headLen)) ?? Data()

        var tailData = Data()
        if fileSize > 32 * 1024 && (ext == "ape" || ext == "mp3") {
            let tailLen = min(Int(fileSize), includeArtwork ? 512 * 1024 : 64 * 1024)
            try? fh.seek(toOffset: UInt64(max(0, fileSize - Int64(tailLen))))
            tailData = (try? fh.read(upToCount: tailLen)) ?? Data()
        }

        var meta = parseHeaderAndTail(
            headData: headData,
            tailData: tailData,
            fileSize: fileSize,
            filename: url.lastPathComponent,
            ext: ext,
            includeArtwork: includeArtwork
        )

        // Probe exact audio specs via FFmpeg only if native header parser didn't already get sampleRate/duration
        if meta.sampleRate == 0 || meta.duration <= 0 {
            probeViaFFmpeg(path: path, ext: ext, into: &meta)
        }

        // Prefer synced sidecar .lrc over missing or unsynced embedded USLT lyrics
        if let sidecar = LyricsEngine.loadSidecarLyrics(forAudioFilePath: path) {
            meta.lyrics = LyricsEngine.preferredLyrics(embedded: meta.lyrics, sidecar: sidecar)
        }

        if !meta.hasEmbeddedArtwork && hasSidecarArtwork(near: url) {
            meta.hasEmbeddedArtwork = true
        }

        // Check folder cover art if embedded artwork requested & missing
        if includeArtwork && meta.artworkData == nil {
            meta.artworkData = findSidecarArtwork(near: url)
        }

        applyFilenameFallback(&meta, filename: url.lastPathComponent, ext: ext, filePath: path)
        return meta
    }

    /// Low-bandwidth Remote Range Header-Only tag reader (reads <= 128KB head + optional 32KB tail; NEVER downloads full file!).
    public static func readRemoteHeaderOnly(
        byteSource: AudioByteSource,
        includeArtwork: Bool = false,
        pathHint: String? = nil
    ) async -> AudioTagMetadata {
        let filename = byteSource.filenameHint
        let ext = (filename as NSString).pathExtension.lowercased()
        let headLimit = includeArtwork ? 256 * 1024 : 128 * 1024
        let headData = (try? await byteSource.read(offset: 0, length: headLimit)) ?? Data()
        let totalSize = byteSource.totalSize ?? Int64(headData.count)

        var tailData = Data()
        if byteSource.supportsRangeSeek && totalSize > Int64(headLimit) && (ext == "ape" || ext == "mp3" || ext == "wav") {
            let tailLen = 32 * 1024
            tailData = (try? await byteSource.read(offset: max(0, totalSize - Int64(tailLen)), length: tailLen)) ?? Data()
        }

        var meta = parseHeaderAndTail(
            headData: headData,
            tailData: tailData,
            fileSize: totalSize,
            filename: filename,
            ext: ext,
            includeArtwork: includeArtwork
        )
        applyFilenameFallback(&meta, filename: filename, ext: ext, filePath: pathHint)
        return meta
    }

    /// Reads ONLY embedded tags/lyrics/artwork stored directly inside the audio file itself.
    /// Does NOT merge sidecar `.lrc` / `cover.jpg` files and does NOT apply filename fallbacks.
    public static func readEmbeddedMetadataOnly(path: String, includeArtwork: Bool = true) -> AudioTagMetadata {
        let url = URL(fileURLWithPath: path)
        let ext = url.pathExtension.lowercased()
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int64) ?? 0
        guard let fh = FileHandle(forReadingAtPath: path) else {
            return AudioTagMetadata(formatName: normalizeFormatName(ext: ext, codec: ""))
        }
        defer { try? fh.close() }

        if ext == "flac" {
            return parseFLACViaFileHandle(fh: fh, fileSize: fileSize, includeArtwork: includeArtwork)
        }
        if ext == "mp3" {
            return parseMP3ViaFileHandle(fh: fh, fileSize: fileSize, includeArtwork: includeArtwork)
        }
        if ext == "wav" {
            return parseWAVViaFileHandle(fh: fh, fileSize: fileSize, includeArtwork: includeArtwork)
        }
        if ext == "m4a" || ext == "alac" || ext == "mp4" {
            return parseMP4ViaFileHandle(fh: fh, fileSize: fileSize, ext: ext, includeArtwork: includeArtwork)
        }

        let headLen = min(Int(fileSize), includeArtwork ? 2 * 1024 * 1024 : 256 * 1024)
        let headData = (try? fh.read(upToCount: headLen)) ?? Data()
        var tailData = Data()
        if fileSize > 32 * 1024 && (ext == "ape" || ext == "mp3" || ext == "dsf") {
            let tailLen = min(Int(fileSize), includeArtwork ? 512 * 1024 : 64 * 1024)
            try? fh.seek(toOffset: UInt64(max(0, fileSize - Int64(tailLen))))
            tailData = (try? fh.read(upToCount: tailLen)) ?? Data()
        }

        return parseHeaderAndTail(
            headData: headData,
            tailData: tailData,
            fileSize: fileSize,
            filename: url.lastPathComponent,
            ext: ext,
            includeArtwork: includeArtwork
        )
    }

    /// Extracts ONLY embedded cover art from a local audio file (never falls back to folder `cover.jpg`).
    public static func extractEmbeddedArtworkData(localPath: String) -> Data? {
        readEmbeddedMetadataOnly(path: localPath, includeArtwork: true).artworkData
    }

    /// Returns the sidecar `.lrc` file URL next to a local audio track if one exists on disk.
    public static func sidecarLyricsURL(forAudioFilePath path: String) -> URL? {
        let lrcURL = URL(fileURLWithPath: path).deletingPathExtension().appendingPathExtension("lrc")
        return FileManager.default.fileExists(atPath: lrcURL.path) ? lrcURL : nil
    }

    /// Ultra-fast cover-only extractor for local files (used lazily by ArtworkCache).
    /// Strictly skips FFmpeg `pd_probe_file` and `.lrc` sidecar reads so scrolling 4,000 tracks is instant!
    public static func extractArtworkData(localPath: String) -> Data? {
        let url = URL(fileURLWithPath: localPath)
        let ext = url.pathExtension.lowercased()
        guard let fh = FileHandle(forReadingAtPath: localPath) else { return nil }
        defer { try? fh.close() }
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: localPath)[.size] as? Int64) ?? 0

        if ext == "flac" {
            let flacMeta = parseFLACViaFileHandle(fh: fh, fileSize: fileSize, includeArtwork: true)
            return flacMeta.artworkData ?? findSidecarArtwork(near: url)
        }
        if ext == "mp3" {
            let mp3Meta = parseMP3ViaFileHandle(fh: fh, fileSize: fileSize, includeArtwork: true)
            return mp3Meta.artworkData ?? findSidecarArtwork(near: url)
        }
        if ext == "wav" {
            let wavMeta = parseWAVViaFileHandle(fh: fh, fileSize: fileSize, includeArtwork: true)
            return wavMeta.artworkData ?? findSidecarArtwork(near: url)
        }
        if ext == "m4a" || ext == "alac" || ext == "mp4" {
            let mp4Meta = parseMP4ViaFileHandle(fh: fh, fileSize: fileSize, ext: ext, includeArtwork: true)
            return mp4Meta.artworkData ?? findSidecarArtwork(near: url)
        }

        let headLen = min(Int(fileSize), 2 * 1024 * 1024)
        let headData = (try? fh.read(upToCount: headLen)) ?? Data()
        var tailData = Data()
        if fileSize > 32 * 1024 && (ext == "ape" || ext == "mp3") {
            let tailLen = min(Int(fileSize), 512 * 1024)
            try? fh.seek(toOffset: UInt64(max(0, fileSize - Int64(tailLen))))
            tailData = (try? fh.read(upToCount: tailLen)) ?? Data()
        }

        let meta = parseHeaderAndTail(
            headData: headData,
            tailData: tailData,
            fileSize: fileSize,
            filename: url.lastPathComponent,
            ext: ext,
            includeArtwork: true
        )
        return meta.artworkData ?? findSidecarArtwork(near: url)
    }

    // MARK: - Format Dispatch Parser

    public static func parseHeaderAndTail(
        headData: Data,
        tailData: Data,
        fileSize: Int64,
        filename: String,
        ext: String,
        includeArtwork: Bool
    ) -> AudioTagMetadata {
        var meta = AudioTagMetadata(formatName: normalizeFormatName(ext: ext, codec: ""))

        switch ext {
        case "flac":
            parseFLAC(headData, fileSize: fileSize, includeArtwork: includeArtwork, into: &meta)
        case "wav":
            parseWAV(headData: headData, tailData: tailData, fileSize: fileSize, includeArtwork: includeArtwork, into: &meta)
        case "ape":
            parseAPE(headData: headData, tailData: tailData, includeArtwork: includeArtwork, into: &meta)
        case "mp3":
            parseID3v2(headData, includeArtwork: includeArtwork, into: &meta)
            if meta.title.isEmpty { parseID3v1(tailData.isEmpty ? headData : tailData, into: &meta) }
        case "m4a", "alac", "mp4":
            parseMP4(headData, includeArtwork: includeArtwork, into: &meta)
            if meta.formatName == "M4A" { meta.formatName = "ALAC" }
        case "dsf":
            parseDSFHeaderAndID3(headData, tailData: tailData, includeArtwork: includeArtwork, into: &meta)
        default:
            if headData.prefix(3) == Data("ID3".utf8) {
                parseID3v2(headData, includeArtwork: includeArtwork, into: &meta)
            }
        }

        if meta.bitrate == 0 && meta.duration > 0 && fileSize > 0 {
            meta.bitrate = Int64((Double(fileSize) * 8.0) / meta.duration)
        }
        return meta
    }

    // MARK: - 1. FLAC Native Parser (STREAMINFO + VORBIS_COMMENT + PICTURE)

    /// Walks FLAC metadata blocks directly via FileHandle so large embedded PICTURE blocks (>256 KB or >2 MB)
    /// are always detected (and skipped with zero RAM allocation when `includeArtwork == false`) without truncating
    /// subsequent VORBIS_COMMENT or PICTURE blocks.
    private static func parseFLACViaFileHandle(fh: FileHandle, fileSize: Int64, includeArtwork: Bool) -> AudioTagMetadata {
        var meta = AudioTagMetadata(formatName: "FLAC")
        guard fileSize >= 42 else { return meta }

        try? fh.seek(toOffset: 0)
        guard let probe = try? fh.read(upToCount: 10), probe.count >= 4 else { return meta }

        var pos: UInt64 = 0
        // Some FLAC files carry a legacy prepended ID3v2 tag before the `fLaC` marker.
        if probe.count >= 10 && probe.prefix(3) == Data("ID3".utf8) {
            let flags = probe[5]
            let id3BodySize = syncsafeInt(probe[6], probe[7], probe[8], probe[9])
            let footerLen = (flags & 0x10) != 0 ? 10 : 0
            let id3Total = UInt64(10 + id3BodySize + footerLen)
            if id3Total < UInt64(fileSize) {
                pos = id3Total
            }
        }

        try? fh.seek(toOffset: pos)
        guard let magic = try? fh.read(upToCount: 4), magic == Data("fLaC".utf8) else { return meta }
        pos += 4

        while pos + 4 <= UInt64(fileSize) {
            try? fh.seek(toOffset: pos)
            guard let hdr = try? fh.read(upToCount: 4), hdr.count == 4 else { break }
            let headerByte = hdr[0]
            let isLast = (headerByte & 0x80) != 0
            let blockType = headerByte & 0x7F
            let blockLen = (Int(hdr[1]) << 16) | (Int(hdr[2]) << 8) | Int(hdr[3])
            pos += 4

            let blockLenU64 = UInt64(blockLen)
            guard pos + blockLenU64 <= UInt64(fileSize) else {
                if blockType == 6 {
                    meta.hasEmbeddedArtwork = true
                }
                break
            }

            if blockType == 0 && blockLen >= 18 && blockLen <= 128 {
                if let block = try? fh.read(upToCount: blockLen), block.count >= 18 {
                    parseFLACStreamInfo(block, into: &meta)
                }
            } else if blockType == 4 && blockLen > 0 && blockLen <= 16 * 1024 * 1024 {
                if let block = try? fh.read(upToCount: blockLen), block.count == blockLen {
                    parseVorbisComment(block, includeArtwork: includeArtwork, into: &meta)
                }
            } else if blockType == 6 {
                meta.hasEmbeddedArtwork = true
                if includeArtwork && meta.artworkData == nil && blockLen > 0 && blockLen <= 32 * 1024 * 1024 {
                    if let block = try? fh.read(upToCount: blockLen), block.count == blockLen,
                       let pic = parseFLACPicture(block) {
                        meta.artworkData = pic.data
                        meta.artworkMimeType = pic.mime
                    }
                }
            }

            pos += blockLenU64
            if isLast { break }
        }

        if meta.bitrate == 0 && meta.duration > 0 && fileSize > 0 {
            meta.bitrate = Int64((Double(fileSize) * 8.0) / meta.duration)
        }
        return meta
    }

    private static func parseFLACStreamInfo(_ block: Data, into meta: inout AudioTagMetadata) {
        guard block.count >= 18 else { return }
        let b10 = UInt64(block[10])
        let b11 = UInt64(block[11])
        let b12 = UInt64(block[12])
        let b13 = UInt64(block[13])
        let b14 = UInt64(block[14])
        let b15 = UInt64(block[15])
        let b16 = UInt64(block[16])
        let b17 = UInt64(block[17])

        let sr = Int((b10 << 12) | (b11 << 4) | (b12 >> 4))
        let ch = Int(((b12 >> 1) & 0x07) + 1)
        let bps = Int((((b12 & 0x01) << 4) | (b13 >> 4)) + 1)
        let totalSamples = ((b13 & 0x0F) << 32) | (b14 << 24) | (b15 << 16) | (b16 << 8) | b17

        meta.sampleRate = sr
        meta.channels = ch
        meta.bitDepth = bps
        if sr > 0 && totalSamples > 0 {
            meta.duration = Double(totalSamples) / Double(sr)
        }
    }

    private static func parseFLAC(_ data: Data, fileSize: Int64, includeArtwork: Bool, into meta: inout AudioTagMetadata) {
        var offset = 0
        if data.count >= 10 && data.prefix(3) == Data("ID3".utf8) {
            let flags = data[5]
            let id3BodySize = syncsafeInt(data[6], data[7], data[8], data[9])
            let footerLen = (flags & 0x10) != 0 ? 10 : 0
            offset = 10 + id3BodySize + footerLen
        }
        guard offset + 42 <= data.count, data.subdata(in: offset..<(offset + 4)) == Data("fLaC".utf8) else { return }
        meta.formatName = "FLAC"
        offset += 4

        while offset + 4 <= data.count {
            let headerByte = data[offset]
            let isLast = (headerByte & 0x80) != 0
            let blockType = headerByte & 0x7F
            let blockLen = (Int(data[offset + 1]) << 16) | (Int(data[offset + 2]) << 8) | Int(data[offset + 3])
            offset += 4
            if offset + blockLen > data.count {
                // Even if a header-only remote read truncated inside a large PICTURE block,
                // record its presence so UI / Tag Editor does not falsely flag missing artwork.
                if blockType == 6 {
                    meta.hasEmbeddedArtwork = true
                }
                break
            }

            let block = data.subdata(in: offset..<(offset + blockLen))

            if blockType == 0 && block.count >= 18 {
                parseFLACStreamInfo(block, into: &meta)
            } else if blockType == 4 {
                // VORBIS_COMMENT
                parseVorbisComment(block, includeArtwork: includeArtwork, into: &meta)
            } else if blockType == 6 {
                // PICTURE
                meta.hasEmbeddedArtwork = true
                if includeArtwork && meta.artworkData == nil, let pic = parseFLACPicture(block) {
                    meta.artworkData = pic.data
                    meta.artworkMimeType = pic.mime
                }
            }

            offset += blockLen
            if isLast { break }
        }
    }

    private static func parseVorbisComment(_ block: Data, includeArtwork: Bool = false, into meta: inout AudioTagMetadata) {
        guard block.count >= 8 else { return }
        func u32LE(_ off: Int) -> Int {
            Int(block[off]) | (Int(block[off + 1]) << 8) | (Int(block[off + 2]) << 16) | (Int(block[off + 3]) << 24)
        }
        let vendorLen = u32LE(0)
        var pos = 4 + vendorLen
        guard pos + 4 <= block.count else { return }
        let commentCount = u32LE(pos)
        pos += 4

        for _ in 0..<min(commentCount, 500) {
            guard pos + 4 <= block.count else { break }
            let len = u32LE(pos)
            pos += 4
            guard len >= 0, pos + len <= block.count else { break }
            let rawBytes = block.subdata(in: pos..<(pos + len))
            pos += len

            if let eqIdx = rawBytes.firstIndex(of: 0x3D) { // '='
                let key = (String(data: rawBytes[..<eqIdx], encoding: .ascii) ?? "").uppercased()
                let valBytes = rawBytes[(eqIdx + 1)...]
                if key == "METADATA_BLOCK_PICTURE" {
                    meta.hasEmbeddedArtwork = true
                    if includeArtwork && meta.artworkData == nil,
                       let b64 = String(data: Data(valBytes), encoding: .ascii),
                       let decoded = Data(base64Encoded: b64, options: .ignoreUnknownCharacters),
                       let pic = parseFLACPicture(decoded) {
                        meta.artworkData = pic.data
                        meta.artworkMimeType = pic.mime
                    }
                    continue
                }
                let (val, repaired) = EncodingFixer.decodeRawBytes(Data(valBytes))
                if repaired { meta.encodingRepaired = true }
                assignTagField(key: key, value: val, into: &meta)
            }
        }
    }

    private static func parseFLACPicture(_ block: Data) -> (data: Data, mime: String)? {
        guard block.count >= 32 else { return nil }
        func u32BE(_ off: Int) -> Int {
            (Int(block[off]) << 24) | (Int(block[off + 1]) << 16) | (Int(block[off + 2]) << 8) | Int(block[off + 3])
        }
        var pos = 4 // skip picture type
        let mimeLen = u32BE(pos); pos += 4
        guard pos + mimeLen + 4 <= block.count else { return nil }
        let mime = String(data: block.subdata(in: pos..<(pos + mimeLen)), encoding: .ascii) ?? "image/jpeg"
        pos += mimeLen
        let descLen = u32BE(pos); pos += 4
        pos += descLen + 16 // skip description + width/height/depth/colors
        guard pos + 4 <= block.count else { return nil }
        let dataLen = u32BE(pos); pos += 4
        guard dataLen > 0, pos + dataLen <= block.count else { return nil }
        return (block.subdata(in: pos..<(pos + dataLen)), mime)
    }

    // MARK: - 2. WAV Native Parser (O(1) RIFF Chunk Walker + Embedded ID3v2 + LIST/INFO GBK Auto-Fix)

    /// Walks RIFF chunks directly via FileHandle seeking past the huge PCM `data` chunk in O(1),
    /// landing precisely on trailing `id3 ` / `ID3 ` and `LIST/INFO` chunks regardless of embedded cover size.
    private static func parseWAVViaFileHandle(fh: FileHandle, fileSize: Int64, includeArtwork: Bool) -> AudioTagMetadata {
        var meta = AudioTagMetadata(formatName: "WAV")
        guard fileSize >= 12 else { return meta }
        try? fh.seek(toOffset: 0)
        guard let riffHdr = try? fh.read(upToCount: 12),
              riffHdr.count == 12,
              riffHdr.prefix(4) == Data("RIFF".utf8),
              riffHdr.subdata(in: 8..<12) == Data("WAVE".utf8) else {
            return meta
        }

        var pos: UInt64 = 12
        var dataChunkBytes: Int64 = 0
        var infoChunks: [Data] = []
        var id3Chunks: [Data] = []

        while pos + 8 <= UInt64(fileSize) {
            try? fh.seek(toOffset: pos)
            guard let chHdr = try? fh.read(upToCount: 8), chHdr.count == 8 else { break }
            let id = String(data: chHdr.prefix(4), encoding: .ascii) ?? ""
            let sz = UInt64(readU32LE(chHdr, offset: 4))
            let bodyStart = pos + 8
            guard bodyStart + sz <= UInt64(fileSize) + 1 else { break }
            let clampedSz = min(sz, UInt64(fileSize) - bodyStart)

            if id == "fmt " && clampedSz >= 16 {
                if let fmtData = try? fh.read(upToCount: Int(min(clampedSz, 64))), fmtData.count >= 16 {
                    meta.channels = Int(readU16LE(fmtData, offset: 2))
                    meta.sampleRate = Int(readU32LE(fmtData, offset: 4))
                    meta.bitDepth = Int(readU16LE(fmtData, offset: 14))
                }
            } else if id == "data" {
                dataChunkBytes = Int64(clampedSz)
                // Skip straight over the 50MB+ PCM payload without reading a single audio byte!
            } else if id == "LIST" && clampedSz >= 4 && clampedSz <= 2 * 1024 * 1024 {
                if let listData = try? fh.read(upToCount: Int(clampedSz)), listData.count >= 4 {
                    let listType = String(data: listData.prefix(4), encoding: .ascii) ?? ""
                    if listType == "INFO" {
                        infoChunks.append(listData.subdata(in: 4..<listData.count))
                    }
                }
            } else if (id == "id3 " || id == "ID3 ") && clampedSz >= 10 && clampedSz <= 16 * 1024 * 1024 {
                if let id3Data = try? fh.read(upToCount: Int(clampedSz)) {
                    id3Chunks.append(id3Data)
                }
            }

            let step = 8 + sz + (sz % 2)
            if step <= 8 { break }
            pos += step
        }

        // Parse ID3v2 first (rich UTF-8/UTF-16/USLT/APIC), then fill missing fields from LIST/INFO (GBK auto-fix!)
        for id3 in id3Chunks {
            parseID3v2(id3, includeArtwork: includeArtwork, into: &meta)
        }
        for info in infoChunks {
            parseRIFFInfo(info, into: &meta)
        }

        if dataChunkBytes > 0 && meta.sampleRate > 0 && meta.channels > 0 && meta.bitDepth > 0 {
            let bytesPerSec = Double(meta.sampleRate * meta.channels * (meta.bitDepth / 8))
            if bytesPerSec > 0 {
                meta.duration = Double(dataChunkBytes) / bytesPerSec
                meta.bitrate = Int64(bytesPerSec * 8)
            }
        }
        return meta
    }

    private static func parseWAV(headData: Data, tailData: Data, fileSize: Int64, includeArtwork: Bool, into meta: inout AudioTagMetadata) {
        meta.formatName = "WAV"
        var dataChunkBytes: Int64 = 0

        if headData.count >= 12 && headData.prefix(4) == Data("RIFF".utf8) && headData.subdata(in: 8..<12) == Data("WAVE".utf8) {
            var pos = 12
            while pos + 8 <= headData.count {
                let id = String(data: headData.subdata(in: pos..<(pos + 4)), encoding: .ascii) ?? ""
                let size = readU32LE(headData, offset: pos + 4)
                let bodyStart = pos + 8
                let bodyEnd = min(headData.count, bodyStart + Int(size))

                if id == "fmt " && bodyStart + 16 <= headData.count {
                    meta.channels = Int(readU16LE(headData, offset: bodyStart + 2))
                    meta.sampleRate = Int(readU32LE(headData, offset: bodyStart + 4))
                    meta.bitDepth = Int(readU16LE(headData, offset: bodyStart + 14))
                } else if id == "data" {
                    dataChunkBytes = Int64(size)
                } else if id == "LIST" && bodyStart + 4 <= bodyEnd {
                    let listType = String(data: headData.subdata(in: bodyStart..<(bodyStart + 4)), encoding: .ascii) ?? ""
                    if listType == "INFO" {
                        parseRIFFInfo(headData.subdata(in: (bodyStart + 4)..<bodyEnd), into: &meta)
                    }
                } else if (id == "id3 " || id == "ID3 ") && bodyStart < bodyEnd {
                    parseID3v2(headData.subdata(in: bodyStart..<bodyEnd), includeArtwork: includeArtwork, into: &meta)
                }

                let advance = 8 + Int(size) + (Int(size) % 2)
                if advance <= 8 || pos + advance > headData.count { break }
                pos += advance
            }
        }

        // Also scan tailData for trailing LIST/INFO or ID3 chunk (very common in WAV files!)
        if !tailData.isEmpty {
            if let id3Range = tailData.range(of: Data("ID3".utf8)) {
                parseID3v2(tailData.subdata(in: id3Range.lowerBound..<tailData.count), includeArtwork: includeArtwork, into: &meta)
            }
            if let infoRange = tailData.range(of: Data("LIST".utf8)) {
                let start = infoRange.lowerBound
                if start + 12 <= tailData.count {
                    let listSize = Int(readU32LE(tailData, offset: start + 4))
                    let listType = String(data: tailData.subdata(in: (start + 8)..<(start + 12)), encoding: .ascii) ?? ""
                    if listType == "INFO" {
                        let end = min(tailData.count, start + 8 + listSize)
                        parseRIFFInfo(tailData.subdata(in: (start + 12)..<end), into: &meta)
                    }
                }
            }
        }

        if dataChunkBytes > 0 && meta.sampleRate > 0 && meta.channels > 0 && meta.bitDepth > 0 {
            let bytesPerSec = Double(meta.sampleRate * meta.channels * (meta.bitDepth / 8))
            if bytesPerSec > 0 {
                meta.duration = Double(dataChunkBytes) / bytesPerSec
                meta.bitrate = Int64(bytesPerSec * 8)
            }
        }
    }

    private static func parseRIFFInfo(_ infoData: Data, into meta: inout AudioTagMetadata) {
        var pos = 0
        while pos + 8 <= infoData.count {
            let subId = String(data: infoData.subdata(in: pos..<(pos + 4)), encoding: .ascii) ?? ""
            let subSize = Int(readU32LE(infoData, offset: pos + 4))
            let bodyStart = pos + 8
            guard subSize >= 0, bodyStart + subSize <= infoData.count else { break }

            let rawBytes = infoData.subdata(in: bodyStart..<(bodyStart + subSize))
            let (decoded, repaired) = EncodingFixer.decodeRawBytes(rawBytes)
            if repaired { meta.encodingRepaired = true }

            switch subId {
            case "INAM": if meta.title.isEmpty { meta.title = decoded }
            case "IART": if meta.artist.isEmpty { meta.artist = decoded }
            case "IPRD": if meta.album.isEmpty { meta.album = decoded }
            case "IGNR": if meta.genre.isEmpty { meta.genre = decoded }
            case "ICRD": if meta.year == 0, let y = Int(decoded.prefix(4)) { meta.year = y }
            case "ITRK", "IPRT": if meta.trackNumber == 0, let n = Int(decoded.split(separator: "/").first ?? "") { meta.trackNumber = n }
            case "ICMT": if meta.comment.isEmpty { meta.comment = decoded }
            default: break
            }

            pos = bodyStart + subSize + (subSize % 2)
        }
    }

    // MARK: - 3. ID3v2.3 / v2.4 & ID3v1 Parser (with GBK/GB18030 Auto-Fix + USLT Lyrics + APIC Cover)

    /// Walks ID3v2 frames via FileHandle so large APIC frames (>256 KB / >2 MB) never truncate tag parsing
    /// and never load image bytes into RAM when `includeArtwork == false`.
    private static func parseMP3ViaFileHandle(fh: FileHandle, fileSize: Int64, includeArtwork: Bool) -> AudioTagMetadata {
        var meta = AudioTagMetadata(formatName: "MP3")
        guard fileSize >= 10 else { return meta }

        parseID3v2ViaFileHandle(fh: fh, fileSize: fileSize, includeArtwork: includeArtwork, into: &meta)

        if (meta.title.isEmpty || meta.artist.isEmpty || meta.album.isEmpty) && fileSize >= 128 {
            try? fh.seek(toOffset: UInt64(fileSize - 128))
            if let v1Tail = try? fh.read(upToCount: 128), v1Tail.count == 128 {
                parseID3v1(v1Tail, into: &meta)
            }
        }
        return meta
    }

    private static func parseID3v2ViaFileHandle(
        fh: FileHandle,
        fileSize: Int64,
        includeArtwork: Bool,
        into meta: inout AudioTagMetadata
    ) {
        try? fh.seek(toOffset: 0)
        guard let hdr = try? fh.read(upToCount: 10),
              hdr.count == 10,
              hdr.prefix(3) == Data("ID3".utf8) else {
            return
        }

        let version = hdr[3]
        let flags = hdr[5]
        let tagSize = syncsafeInt(hdr[6], hdr[7], hdr[8], hdr[9])
        let endOffset = min(UInt64(fileSize), UInt64(10 + tagSize))
        var pos: UInt64 = 10

        // Skip optional ID3v2.3 / v2.4 extended header if present.
        if (flags & 0x40) != 0 && pos + 4 <= endOffset {
            try? fh.seek(toOffset: pos)
            if let extHdr = try? fh.read(upToCount: 4), extHdr.count == 4 {
                let extSize: Int = version >= 4
                    ? syncsafeInt(extHdr[0], extHdr[1], extHdr[2], extHdr[3])
                    : Int(readU32BE(extHdr, offset: 0)) + 4
                if extSize > 0 && pos + UInt64(extSize) <= endOffset {
                    pos += UInt64(extSize)
                }
            }
        }

        while pos + 10 <= endOffset {
            try? fh.seek(toOffset: pos)
            guard let frameHdr = try? fh.read(upToCount: 10), frameHdr.count == 10 else { break }
            if frameHdr[0] == 0 { break }
            let frameId = String(data: frameHdr.prefix(4), encoding: .ascii) ?? ""
            if frameId.isEmpty { break }

            let frameSize: Int
            if version >= 4 {
                frameSize = syncsafeInt(frameHdr[4], frameHdr[5], frameHdr[6], frameHdr[7])
            } else {
                frameSize = Int(readU32BE(frameHdr, offset: 4))
            }
            pos += 10
            guard frameSize > 0 else { break }

            let frameSizeU64 = UInt64(frameSize)
            if pos + frameSizeU64 > endOffset {
                if frameId == "APIC" {
                    meta.hasEmbeddedArtwork = true
                }
                break
            }

            if frameId == "APIC" {
                meta.hasEmbeddedArtwork = true
                if includeArtwork && meta.artworkData == nil && frameSize <= 32 * 1024 * 1024 {
                    if let payload = try? fh.read(upToCount: frameSize), payload.count == frameSize,
                       let (img, mime) = decodeID3APIC(payload) {
                        meta.artworkData = img
                        meta.artworkMimeType = mime
                    }
                }
            } else if frameSize <= 4 * 1024 * 1024 && (frameId.hasPrefix("T") || frameId == "USLT" || frameId == "COMM") {
                if let payload = try? fh.read(upToCount: frameSize), payload.count == frameSize {
                    applyID3Frame(frameId: frameId, payload: payload, includeArtwork: includeArtwork, into: &meta)
                }
            }

            pos += frameSizeU64
        }
    }

    private static func applyID3Frame(
        frameId: String,
        payload: Data,
        includeArtwork: Bool,
        into meta: inout AudioTagMetadata
    ) {
        if frameId.hasPrefix("T") && frameId != "TXXX" {
            let (text, repaired) = decodeID3TextPayload(payload)
            if repaired { meta.encodingRepaired = true }
            switch frameId {
            case "TIT2": if !text.isEmpty { meta.title = text }
            case "TPE1": if !text.isEmpty { meta.artist = text }
            case "TALB": if !text.isEmpty { meta.album = text }
            case "TPE2": if !text.isEmpty { meta.albumArtist = text }
            case "TCON": if !text.isEmpty { meta.genre = text }
            case "TYER", "TDRC": if let y = Int(text.prefix(4)) { meta.year = y }
            case "TRCK": if let n = Int(text.split(separator: "/").first ?? "") { meta.trackNumber = n }
            case "TPOS": if let n = Int(text.split(separator: "/").first ?? "") { meta.discNumber = n }
            default: break
            }
        } else if frameId == "TXXX" {
            if let (desc, val, repaired) = decodeID3TXXX(payload) {
                if repaired { meta.encodingRepaired = true }
                assignTagField(key: desc.uppercased(), value: val, into: &meta)
            }
        } else if frameId == "USLT" {
            let (lyr, repaired) = decodeID3USLT(payload)
            if repaired { meta.encodingRepaired = true }
            if !lyr.isEmpty { meta.lyrics = lyr }
        } else if frameId == "COMM" {
            let (cmt, repaired) = decodeID3USLT(payload)
            if repaired { meta.encodingRepaired = true }
            if !cmt.isEmpty && meta.comment.isEmpty { meta.comment = cmt }
        } else if frameId == "APIC" {
            meta.hasEmbeddedArtwork = true
            if includeArtwork && meta.artworkData == nil, let (img, mime) = decodeID3APIC(payload) {
                meta.artworkData = img
                meta.artworkMimeType = mime
            }
        }
    }

    public static func parseID3v2(_ data: Data, includeArtwork: Bool, into meta: inout AudioTagMetadata) {
        guard data.count >= 10, data.prefix(3) == Data("ID3".utf8) else { return }
        let version = data[3]
        let flags = data[5]
        let tagSize = syncsafeInt(data[6], data[7], data[8], data[9])
        let endOffset = min(data.count, 10 + tagSize)
        var pos = 10

        if (flags & 0x40) != 0 && pos + 4 <= endOffset {
            let extSize: Int = version >= 4
                ? syncsafeInt(data[pos], data[pos + 1], data[pos + 2], data[pos + 3])
                : Int(readU32BE(data, offset: pos)) + 4
            if extSize > 0 && pos + extSize <= endOffset {
                pos += extSize
            }
        }

        while pos + 10 <= endOffset {
            let frameId = String(data: data.subdata(in: pos..<(pos + 4)), encoding: .ascii) ?? ""
            if frameId.isEmpty || data[pos] == 0 { break }
            let frameSize: Int
            if version >= 4 {
                frameSize = syncsafeInt(data[pos + 4], data[pos + 5], data[pos + 6], data[pos + 7])
            } else {
                frameSize = Int(readU32BE(data, offset: pos + 4))
            }
            pos += 10
            guard frameSize > 0 else { break }
            if pos + frameSize > endOffset {
                if frameId == "APIC" {
                    meta.hasEmbeddedArtwork = true
                }
                break
            }

            let payload = data.subdata(in: pos..<(pos + frameSize))
            pos += frameSize
            applyID3Frame(frameId: frameId, payload: payload, includeArtwork: includeArtwork, into: &meta)
        }
    }

    private static func decodeID3TextPayload(_ payload: Data) -> (String, Bool) {
        guard payload.count >= 2 else { return ("", false) }
        let enc = payload[0]
        let body = payload.subdata(in: 1..<payload.count)
        switch enc {
        case 0: // Declared ISO-8859-1 — very frequently actually GBK/GB18030 in Chinese MP3/WAV libraries!
            return EncodingFixer.decodeRawBytes(body)
        case 1: // UTF-16 with BOM
            if let s = String(data: body, encoding: .utf16) {
                return (s.replacingOccurrences(of: "\0", with: "").trimmingCharacters(in: .whitespacesAndNewlines), false)
            }
            return EncodingFixer.decodeRawBytes(body)
        case 2: // UTF-16BE
            if let s = String(data: body, encoding: .utf16BigEndian) {
                return (s.replacingOccurrences(of: "\0", with: "").trimmingCharacters(in: .whitespacesAndNewlines), false)
            }
            return ("", false)
        case 3: // UTF-8
            return EncodingFixer.decodeRawBytes(body)
        default:
            return EncodingFixer.decodeRawBytes(body)
        }
    }

    private static func decodeID3TXXX(_ payload: Data) -> (String, String, Bool)? {
        guard payload.count >= 3 else { return nil }
        let enc = payload[0]
        let body = payload.subdata(in: 1..<payload.count)
        if enc == 1 || enc == 2 {
            // Double NUL split
            var split = 0
            while split + 1 < body.count {
                if body[split] == 0 && body[split + 1] == 0 { break }
                split += 2
            }
            let d = String(data: body.prefix(split), encoding: enc == 1 ? .utf16 : .utf16BigEndian) ?? ""
            let v = split + 2 < body.count ? (String(data: body.dropFirst(split + 2), encoding: enc == 1 ? .utf16 : .utf16BigEndian) ?? "") : ""
            return (d.replacingOccurrences(of: "\0", with: ""), v.replacingOccurrences(of: "\0", with: ""), false)
        } else {
            guard let nul = body.firstIndex(of: 0) else { return nil }
            let d = EncodingFixer.decodeRawBytes(Data(body[..<nul]))
            let v = EncodingFixer.decodeRawBytes(Data(body[(nul + 1)...]))
            return (d.text, v.text, d.wasRepaired || v.wasRepaired)
        }
    }

    private static func decodeID3USLT(_ payload: Data) -> (String, Bool) {
        // [encoding:1][lang:3][content descriptor\0(\0)][lyrics]
        guard payload.count >= 6 else { return ("", false) }
        let enc = payload[0]
        let rest = payload.subdata(in: 4..<payload.count)
        if enc == 1 || enc == 2 {
            var pos = 0
            while pos + 1 < rest.count {
                if rest[pos] == 0 && rest[pos + 1] == 0 { pos += 2; break }
                pos += 2
            }
            let textBytes = pos < rest.count ? rest.subdata(in: pos..<rest.count) : Data()
            if let s = String(data: textBytes, encoding: enc == 1 ? .utf16 : .utf16BigEndian) {
                return (s.replacingOccurrences(of: "\0", with: ""), false)
            }
            return EncodingFixer.decodeRawBytes(textBytes)
        } else {
            let textBytes: Data
            if let nul = rest.firstIndex(of: 0) {
                textBytes = Data(rest[(nul + 1)...])
            } else {
                textBytes = rest
            }
            return EncodingFixer.decodeRawBytes(textBytes)
        }
    }

    private static func decodeID3APIC(_ payload: Data) -> (Data, String)? {
        guard payload.count >= 16 else { return nil }
        let enc = payload[0]
        var pos = 1
        guard let mimeEnd = payload[pos...].firstIndex(of: 0) else { return nil }
        let mime = String(data: payload[pos..<mimeEnd], encoding: .ascii) ?? "image/jpeg"
        pos = mimeEnd + 2 // skip NUL + picture type byte
        guard pos < payload.count else { return nil }
        if enc == 1 || enc == 2 {
            while pos + 1 < payload.count {
                if payload[pos] == 0 && payload[pos + 1] == 0 { pos += 2; break }
                pos += 2
            }
        } else {
            if let descEnd = payload[pos...].firstIndex(of: 0) {
                pos = descEnd + 1
            }
        }
        guard pos < payload.count else { return nil }
        return (payload.subdata(in: pos..<payload.count), mime)
    }

    private static func parseID3v1(_ tailData: Data, into meta: inout AudioTagMetadata) {
        guard tailData.count >= 128 else { return }
        // Copy suffix slice into zero-indexed Data to prevent out-of-bounds crash on non-zero startIndex!
        let v1 = Data(tailData.suffix(128))
        guard v1.prefix(3) == Data("TAG".utf8) else { return }
        let t = EncodingFixer.decodeRawBytes(v1.subdata(in: 3..<33))
        let a = EncodingFixer.decodeRawBytes(v1.subdata(in: 33..<63))
        let al = EncodingFixer.decodeRawBytes(v1.subdata(in: 63..<93))
        let yr = EncodingFixer.decodeRawBytes(v1.subdata(in: 93..<97))
        let cm = EncodingFixer.decodeRawBytes(v1.subdata(in: 97..<125))
        if t.wasRepaired || a.wasRepaired || al.wasRepaired || cm.wasRepaired { meta.encodingRepaired = true }
        if meta.title.isEmpty { meta.title = t.text }
        if meta.artist.isEmpty { meta.artist = a.text }
        if meta.album.isEmpty { meta.album = al.text }
        if meta.year == 0, let y = Int(yr.text) { meta.year = y }
        if meta.comment.isEmpty && !cm.text.isEmpty { meta.comment = cm.text }
    }

    // MARK: - 4. APEv2 Parser (Monkey's Audio .ape)

    private static func parseAPE(headData: Data, tailData: Data, includeArtwork: Bool, into meta: inout AudioTagMetadata) {
        meta.formatName = "APE"
        let source = tailData.isEmpty ? headData : tailData
        guard let footerRange = source.range(of: Data("APETAGEX".utf8), options: .backwards) else { return }
        let fOff = footerRange.lowerBound
        guard fOff + 32 <= source.count else { return }

        let tagSize = Int(readU32LE(source, offset: fOff + 12)) // includes footer (32B), excludes header
        let itemCount = Int(readU32LE(source, offset: fOff + 16))
        let itemsStart = fOff + 32 - tagSize
        guard itemsStart >= 0, itemsStart < fOff else { return }

        var pos = itemsStart
        for _ in 0..<min(itemCount, 300) {
            guard pos + 8 < fOff else { break }
            let valSize = Int(readU32LE(source, offset: pos))
            let flags = readU32LE(source, offset: pos + 4)
            pos += 8
            guard let nul = source[pos..<fOff].firstIndex(of: 0) else { break }
            let key = (String(data: source[pos..<nul], encoding: .ascii) ?? "").uppercased()
            pos = nul + 1
            guard valSize >= 0, pos + valSize <= fOff else { break }
            let valData = source.subdata(in: pos..<(pos + valSize))
            pos += valSize

            let isBinary = ((flags >> 1) & 0x03) == 1
            if isBinary && key.contains("COVER") {
                meta.hasEmbeddedArtwork = true
                if includeArtwork && meta.artworkData == nil {
                    // APE cover art format: [filename\0][image bytes]
                    if let fnNul = valData.firstIndex(of: 0), fnNul + 1 < valData.count {
                        meta.artworkData = Data(valData[(fnNul + 1)...])
                    }
                }
            } else if !isBinary {
                let (val, repaired) = EncodingFixer.decodeRawBytes(valData)
                if repaired { meta.encodingRepaired = true }
                assignTagField(key: key, value: val, into: &meta)
            }
        }
    }

    // MARK: - 5. MP4 / M4A / ALAC Atom Parser

    private static func parseMP4(_ data: Data, includeArtwork: Bool, into meta: inout AudioTagMetadata) {
        // Scan for 'ilst' atom directly within header bytes
        guard let ilstRange = data.range(of: Data("ilst".utf8)), ilstRange.lowerBound >= 4 else { return }
        let ilstSize = Int(readU32BE(data, offset: ilstRange.lowerBound - 4))
        var pos = ilstRange.upperBound
        let end = min(data.count, ilstRange.lowerBound - 4 + ilstSize)

        while pos + 8 <= end {
            let atomSize = Int(readU32BE(data, offset: pos))
            guard atomSize >= 8, pos + atomSize <= end else { break }
            let atomType = data.subdata(in: (pos + 4)..<(pos + 8))
            let atomBody = data.subdata(in: (pos + 8)..<(pos + atomSize))

            if let dataRange = atomBody.range(of: Data("data".utf8)), dataRange.upperBound + 8 <= atomBody.count {
                let valStart = dataRange.upperBound + 8
                let payload = atomBody.subdata(in: valStart..<atomBody.count)

                if atomType == Data("covr".utf8) {
                    meta.hasEmbeddedArtwork = true
                    if includeArtwork && meta.artworkData == nil {
                        meta.artworkData = payload
                    }
                } else if atomType == Data("trkn".utf8) && payload.count >= 4 {
                    meta.trackNumber = Int(readU16BE(payload, offset: 2))
                } else if atomType == Data("disk".utf8) && payload.count >= 4 {
                    meta.discNumber = Int(readU16BE(payload, offset: 2))
                } else {
                    let (text, repaired) = EncodingFixer.decodeRawBytes(payload)
                    if repaired { meta.encodingRepaired = true }
                    let keyHex = atomType.map { String(format: "%02x", $0) }.joined()
                    switch keyHex {
                    case "a96e616d": meta.title = text       // ©nam
                    case "a9415254": meta.artist = text      // ©ART
                    case "a9616c62": meta.album = text       // ©alb
                    case "61415254": meta.albumArtist = text // aART
                    case "a967656e": meta.genre = text       // ©gen
                    case "a9646179": if let y = Int(text.prefix(4)) { meta.year = y } // ©day
                    case "a96c7972": meta.lyrics = text      // ©lyr
                    case "a9636d74": meta.comment = text     // ©cmt
                    default: break
                    }
                }
            }
            pos += atomSize
        }
    }

    // MARK: - 6. DSF Header + Trailing ID3v2 Parser

    private static func parseDSFHeaderAndID3(_ headData: Data, tailData: Data, includeArtwork: Bool, into meta: inout AudioTagMetadata) {
        meta.formatName = "DSF"
        if headData.count >= 92 && headData.prefix(4) == Data("DSD ".utf8) {
            meta.channels = Int(readU32LE(headData, offset: 28 + 24))
            meta.sampleRate = Int(readU32LE(headData, offset: 28 + 28))
            meta.bitDepth = 1
            let samples = readU64LE(headData, offset: 28 + 36)
            if meta.sampleRate > 0 {
                meta.duration = Double(samples) / Double(meta.sampleRate)
            }
        }
        if let id3Range = tailData.range(of: Data("ID3".utf8)) {
            parseID3v2(tailData.subdata(in: id3Range.lowerBound..<tailData.count), includeArtwork: includeArtwork, into: &meta)
        }
    }

    // MARK: - Atomic Safe Tag Writer with Audio-Frame SHA-256 Verification

    /// Safely writes updated metadata/lyrics/artwork back into a local FLAC, WAV, MP3, or APE file.
    /// Verifies that the raw lossless audio frame section's SHA-256 hash is 100% bit-identical before atomic replace!
    public static func writeTagsSafely(toFilePath path: String, metadata: AudioTagMetadata) throws {
        let url = URL(fileURLWithPath: path)
        let ext = url.pathExtension.lowercased()

        switch ext {
        case "flac":
            try writeFLACAtomicVerified(url: url, metadata: metadata)
        case "wav":
            try writeWAVAtomicVerified(url: url, metadata: metadata)
        case "mp3":
            try writeMP3AtomicVerified(url: url, metadata: metadata)
        case "ape":
            try writeAPEAtomicVerified(url: url, metadata: metadata)
        case "m4a", "alac", "mp4":
            try writeMP4AtomicVerified(url: url, metadata: metadata)
        default:
            throw TagWriteError.unsupportedFormat(ext.uppercased())
        }
    }

    private static func writeFLACAtomicVerified(url: URL, metadata: AudioTagMetadata) throws {
        let inFH = try FileHandle(forReadingFrom: url)
        defer { try? inFH.close() }
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
        guard fileSize >= 42, let probe = try inFH.read(upToCount: 10), probe.count >= 4 else {
            throw TagWriteError.ioFailed("不是有效的 FLAC 文件")
        }

        // Support FLAC files carrying a legacy prepended ID3v2 header before `fLaC`
        // (strips the non-standard prepended ID3v2 header on write while verifying 100% bit-exact FLAC audio frames).
        var flacStart: UInt64 = 0
        if probe.count >= 10 && probe.prefix(3) == Data("ID3".utf8) {
            let flags = probe[5]
            let id3BodySize = syncsafeInt(probe[6], probe[7], probe[8], probe[9])
            let footerLen = (flags & 0x10) != 0 ? 10 : 0
            let id3Total = UInt64(10 + id3BodySize + footerLen)
            if id3Total + 4 <= UInt64(fileSize) {
                flacStart = id3Total
            }
        }

        try inFH.seek(toOffset: flacStart)
        guard let magic = try inFH.read(upToCount: 4), magic == Data("fLaC".utf8) else {
            throw TagWriteError.ioFailed("不是有效的 FLAC 文件")
        }

        // Walk ONLY metadata blocks (tiny header!) to locate exact start of raw FLAC audio frames
        var preservedBlocks: [(type: UInt8, body: Data)] = []
        var hasPreservedPictureBlock = false
        var vorbisFallbackPicture: (data: Data, mime: String)? = nil
        var offset: UInt64 = flacStart + 4
        while offset + 4 <= UInt64(fileSize) {
            try inFH.seek(toOffset: offset)
            guard let hdr = try inFH.read(upToCount: 4), hdr.count == 4 else { break }
            let isLast = (hdr[0] & 0x80) != 0
            let type = hdr[0] & 0x7F
            let len = (Int(hdr[1]) << 16) | (Int(hdr[2]) << 8) | Int(hdr[3])
            offset += 4
            guard offset + UInt64(len) <= UInt64(fileSize) else { throw TagWriteError.ioFailed("FLAC 元数据块损坏") }

            if type == 4 && !metadata.removeArtwork && metadata.artworkData == nil && len > 0 && len <= 16 * 1024 * 1024 {
                // Preserve cover art stored solely inside legacy Vorbis Comment `METADATA_BLOCK_PICTURE`
                // so editing text tags never silently drops embedded artwork.
                if let oldVorbis = try inFH.read(upToCount: len), oldVorbis.count == len {
                    var probeMeta = AudioTagMetadata()
                    parseVorbisComment(oldVorbis, includeArtwork: true, into: &probeMeta)
                    if let picData = probeMeta.artworkData, !picData.isEmpty {
                        vorbisFallbackPicture = (picData, probeMeta.artworkMimeType)
                    }
                }
            } else if type != 4 && type != 1 && !(type == 6 && (metadata.removeArtwork || metadata.artworkData != nil)) {
                if let body = try inFH.read(upToCount: len) {
                    preservedBlocks.append((type, body))
                    if type == 6 { hasPreservedPictureBlock = true }
                }
            }
            offset += UInt64(len)
            if isLast { break }
        }

        let audioFramesOffset = offset
        var newBlocks = preservedBlocks
        newBlocks.append((4, buildVorbisCommentBlock(metadata)))
        if !metadata.removeArtwork {
            if let art = metadata.artworkData, !art.isEmpty {
                newBlocks.append((6, buildFLACPictureBlock(data: art, mime: metadata.artworkMimeType)))
            } else if !hasPreservedPictureBlock, let fallback = vorbisFallbackPicture {
                newBlocks.append((6, buildFLACPictureBlock(data: fallback.data, mime: fallback.mime)))
            }
        }
        newBlocks.append((1, Data(count: 4096)))

        // Stream-write new header + 256KB-chunked audio copy with incremental SHA-256 verification (<1MB RAM!)
        let tmpURL = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).tapeamp.\(UUID().uuidString).tmp")
        FileManager.default.createFile(atPath: tmpURL.path, contents: nil)
        do {
            let outFH = try FileHandle(forWritingTo: tmpURL)
            var hdrBytes = Data("fLaC".utf8)
            for (idx, blk) in newBlocks.enumerated() {
                let isLast = (idx == newBlocks.count - 1)
                let hdrByte: UInt8 = (isLast ? 0x80 : 0x00) | (blk.type & 0x7F)
                let len = blk.body.count
                hdrBytes.append(hdrByte)
                hdrBytes.append(UInt8((len >> 16) & 0xFF))
                hdrBytes.append(UInt8((len >> 8) & 0xFF))
                hdrBytes.append(UInt8(len & 0xFF))
                hdrBytes.append(blk.body)
            }
            try outFH.write(contentsOf: hdrBytes)
            let newAudioOffset = UInt64(hdrBytes.count)

            let srcHash = try streamCopyAndHash(from: inFH, startOffset: audioFramesOffset, length: UInt64(fileSize) - audioFramesOffset, to: outFH)
            try outFH.close()

            let verifyFH = try FileHandle(forReadingFrom: tmpURL)
            let dstHash = try streamHashOnly(from: verifyFH, startOffset: newAudioOffset, length: UInt64(fileSize) - audioFramesOffset)
            try verifyFH.close()

            guard srcHash == dstHash else {
                try? FileManager.default.removeItem(at: tmpURL)
                throw TagWriteError.audioIntegrityCheckFailed
            }
            _ = try FileManager.default.replaceItemAt(url, withItemAt: tmpURL)
        } catch {
            try? FileManager.default.removeItem(at: tmpURL)
            throw error
        }
    }

    private static func writeWAVAtomicVerified(url: URL, metadata: AudioTagMetadata) throws {
        let inFH = try FileHandle(forReadingFrom: url)
        defer { try? inFH.close() }
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
        guard fileSize >= 12,
              let riffHdr = try inFH.read(upToCount: 12),
              riffHdr.prefix(4) == Data("RIFF".utf8),
              riffHdr.subdata(in: 8..<12) == Data("WAVE".utf8) else {
            throw TagWriteError.ioFailed("不是有效的 WAV 文件")
        }

        // Index chunk ranges without loading 50MB+ PCM data into memory!
        struct ChunkRange { let id: String; let bodyOffset: UInt64; let size: UInt64 }
        var keptChunks: [ChunkRange] = []
        var pcmChunk: ChunkRange?
        var pos: UInt64 = 12
        while pos + 8 <= UInt64(fileSize) {
            try inFH.seek(toOffset: pos)
            guard let ch = try inFH.read(upToCount: 8), ch.count == 8 else { break }
            let id = String(data: ch.prefix(4), encoding: .ascii) ?? ""
            let sz = UInt64(readU32LE(ch, offset: 4))
            let bodyStart = pos + 8
            guard bodyStart + sz <= UInt64(fileSize) + 1 else { break }
            let clamped = min(sz, UInt64(fileSize) - bodyStart)

            var skip = (id == "ID3 " || id == "id3 ")
            if id == "LIST" && clamped >= 4 {
                if let lt = try inFH.read(upToCount: 4), String(data: lt, encoding: .ascii) == "INFO" {
                    skip = true
                }
            }
            if !skip {
                let cr = ChunkRange(id: id, bodyOffset: bodyStart, size: clamped)
                keptChunks.append(cr)
                if id == "data" { pcmChunk = cr }
            }
            let step = 8 + sz + (sz % 2)
            if step <= 8 { break }
            pos += step
        }

        guard let expectedPCM = pcmChunk else {
            throw TagWriteError.ioFailed("WAV 文件缺少 data 音频块")
        }

        let id3Block = buildID3v23Tag(metadata)
        var totalWaveBodySize: UInt64 = 4 // "WAVE"
        for c in keptChunks { totalWaveBodySize += 8 + c.size + (c.size % 2) }
        totalWaveBodySize += 8 + UInt64(id3Block.count) + UInt64(id3Block.count % 2)

        let tmpURL = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).tapeamp.\(UUID().uuidString).tmp")
        FileManager.default.createFile(atPath: tmpURL.path, contents: nil)
        do {
            let outFH = try FileHandle(forWritingTo: tmpURL)
            var riffOut = Data("RIFF".utf8)
            appendU32LE(&riffOut, UInt32(min(UInt64(UInt32.max), totalWaveBodySize)))
            riffOut.append(Data("WAVE".utf8))
            try outFH.write(contentsOf: riffOut)

            var srcPCMHash: SHA256Digest?
            var dstPCMOffset: UInt64 = 0

            for c in keptChunks {
                var chHdr = Data(c.id.utf8.prefix(4))
                appendU32LE(&chHdr, UInt32(c.size))
                try outFH.write(contentsOf: chHdr)
                let outBodyStart = try outFH.offset()
                let digest = try streamCopyAndHash(from: inFH, startOffset: c.bodyOffset, length: c.size, to: outFH)
                if c.id == "data" {
                    srcPCMHash = digest
                    dstPCMOffset = outBodyStart
                }
                if c.size % 2 == 1 { try outFH.write(contentsOf: Data([0])) }
            }

            var id3Hdr = Data("ID3 ".utf8)
            appendU32LE(&id3Hdr, UInt32(id3Block.count))
            try outFH.write(contentsOf: id3Hdr)
            try outFH.write(contentsOf: id3Block)
            if id3Block.count % 2 == 1 { try outFH.write(contentsOf: Data([0])) }
            try outFH.close()

            let verifyFH = try FileHandle(forReadingFrom: tmpURL)
            let dstPCMHash = try streamHashOnly(from: verifyFH, startOffset: dstPCMOffset, length: expectedPCM.size)
            try verifyFH.close()

            guard let srcPCMHash, srcPCMHash == dstPCMHash else {
                try? FileManager.default.removeItem(at: tmpURL)
                throw TagWriteError.audioIntegrityCheckFailed
            }
            _ = try FileManager.default.replaceItemAt(url, withItemAt: tmpURL)
        } catch {
            try? FileManager.default.removeItem(at: tmpURL)
            throw error
        }
    }

    private static func streamCopyAndHash(from inFH: FileHandle, startOffset: UInt64, length: UInt64, to outFH: FileHandle) throws -> SHA256Digest {
        try inFH.seek(toOffset: startOffset)
        var hasher = SHA256()
        var remaining = length
        let bufSize = 256 * 1024
        while remaining > 0 {
            let toRead = Int(min(UInt64(bufSize), remaining))
            try autoreleasepool {
                guard let chunk = try inFH.read(upToCount: toRead), !chunk.isEmpty else {
                    remaining = 0
                    return
                }
                hasher.update(data: chunk)
                try outFH.write(contentsOf: chunk)
                remaining -= UInt64(chunk.count)
            }
        }
        return hasher.finalize()
    }

    private static func streamHashOnly(from inFH: FileHandle, startOffset: UInt64, length: UInt64) throws -> SHA256Digest {
        try inFH.seek(toOffset: startOffset)
        var hasher = SHA256()
        var remaining = length
        let bufSize = 256 * 1024
        while remaining > 0 {
            let toRead = Int(min(UInt64(bufSize), remaining))
            try autoreleasepool {
                guard let chunk = try inFH.read(upToCount: toRead), !chunk.isEmpty else {
                    remaining = 0
                    return
                }
                hasher.update(data: chunk)
                remaining -= UInt64(chunk.count)
            }
        }
        return hasher.finalize()
    }

    private static func writeMP3AtomicVerified(url: URL, metadata: AudioTagMetadata) throws {
        let original = try Data(contentsOf: url)
        var audioStart = 0
        if original.count >= 10 && original.prefix(3) == Data("ID3".utf8) {
            let tagLen = syncsafeInt(original[6], original[7], original[8], original[9])
            audioStart = min(original.count, 10 + tagLen)
        }
        var audioEnd = original.count
        if audioEnd - audioStart >= 128 && original.subdata(in: (audioEnd - 128)..<(audioEnd - 125)) == Data("TAG".utf8) {
            audioEnd -= 128
        }

        let audioFrames = original.subdata(in: audioStart..<audioEnd)
        let origHash = SHA256.hash(data: audioFrames)

        var output = buildID3v23Tag(metadata)
        let newAudioStart = output.count
        output.append(audioFrames)

        let newHash = SHA256.hash(data: output.subdata(in: newAudioStart..<output.count))
        guard origHash == newHash else {
            throw TagWriteError.audioIntegrityCheckFailed
        }
        try atomicReplace(originalURL: url, newData: output)
    }

    private static func writeAPEAtomicVerified(url: URL, metadata: AudioTagMetadata) throws {
        let original = try Data(contentsOf: url)
        var audioEnd = original.count
        if let footerRange = original.range(of: Data("APETAGEX".utf8), options: .backwards),
           footerRange.lowerBound + 32 <= original.count {
            let tagSize = Int(readU32LE(original, offset: footerRange.lowerBound + 12))
            let startOfItems = footerRange.lowerBound + 32 - tagSize
            if startOfItems >= 32 && original.subdata(in: (startOfItems - 32)..<(startOfItems - 24)) == Data("APETAGEX".utf8) {
                audioEnd = startOfItems - 32
            } else if startOfItems >= 0 {
                audioEnd = startOfItems
            }
        }

        let audioFrames = original.subdata(in: 0..<audioEnd)
        let origHash = SHA256.hash(data: audioFrames)

        var output = audioFrames
        output.append(buildAPEv2Tag(metadata))

        let newHash = SHA256.hash(data: output.subdata(in: 0..<audioEnd))
        guard origHash == newHash else {
            throw TagWriteError.audioIntegrityCheckFailed
        }
        try atomicReplace(originalURL: url, newData: output)
    }

    private struct MP4TopAtom {
        let type: String
        let offset: UInt64
        let headerSize: UInt64
        let totalSize: UInt64
    }

    private static func walkMP4TopAtoms(fh: FileHandle, fileSize: Int64) -> [MP4TopAtom] {
        var atoms: [MP4TopAtom] = []
        var pos: UInt64 = 0
        let total = UInt64(max(0, fileSize))
        while pos + 8 <= total {
            try? fh.seek(toOffset: pos)
            guard let hdr = try? fh.read(upToCount: 8), hdr.count == 8 else { break }
            let rawSz = UInt64(readU32BE(hdr, offset: 0))
            let typ = String(data: hdr.subdata(in: 4..<8), encoding: .isoLatin1) ?? ""
            var headerSz: UInt64 = 8
            var sz: UInt64 = rawSz
            if rawSz == 1 {
                guard pos + 16 <= total, let ext = try? fh.read(upToCount: 8), ext.count == 8 else { break }
                sz = readU64BE(ext, offset: 0)
                headerSz = 16
            } else if rawSz == 0 {
                sz = total - pos
            }
            guard sz >= headerSz, pos + sz <= total else { break }
            atoms.append(MP4TopAtom(type: typ, offset: pos, headerSize: headerSz, totalSize: sz))
            pos += sz
        }
        return atoms
    }

    private static func parseMP4ViaFileHandle(fh: FileHandle, fileSize: Int64, ext: String, includeArtwork: Bool) -> AudioTagMetadata {
        var meta = AudioTagMetadata(formatName: ext == "m4a" ? "ALAC" : normalizeFormatName(ext: ext, codec: ""))
        let atoms = walkMP4TopAtoms(fh: fh, fileSize: fileSize)
        if let moov = atoms.first(where: { $0.type == "moov" }), moov.totalSize <= 16 * 1024 * 1024 {
            try? fh.seek(toOffset: moov.offset)
            if let moovData = try? fh.read(upToCount: Int(moov.totalSize)) {
                parseMP4(moovData, includeArtwork: includeArtwork, into: &meta)
            }
        }
        return meta
    }

    private static func probeViaFFmpeg(path: String, ext: String, into meta: inout AudioTagMetadata) {
        var info = PDStreamInfo()
        if pd_probe_file(path, &info) == 0 {
            if meta.sampleRate == 0 { meta.sampleRate = Int(info.sample_rate) }
            if meta.bitDepth == 0 { meta.bitDepth = Int(info.bits_per_sample) }
            if meta.channels == 0 { meta.channels = Int(info.channels) }
            if meta.duration <= 0 { meta.duration = info.duration_seconds }
            if meta.bitrate == 0 { meta.bitrate = info.bitrate }
            let c = withUnsafePointer(to: info.codec_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: 64) { String(cString: $0) }
            }
            if !c.isEmpty {
                meta.formatName = normalizeFormatName(ext: ext, codec: c)
            }
        }
    }

    private static func writeMP4AtomicVerified(url: URL, metadata: AudioTagMetadata) throws {
        let inFH = try FileHandle(forReadingFrom: url)
        defer { try? inFH.close() }
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
        let atoms = walkMP4TopAtoms(fh: inFH, fileSize: fileSize)
        guard let moovIdx = atoms.firstIndex(where: { $0.type == "moov" }),
              let mdatIdx = atoms.firstIndex(where: { $0.type == "mdat" }) else {
            throw TagWriteError.ioFailed("不是有效的 MP4/M4A 音频文件")
        }
        let oldMoov = atoms[moovIdx]
        guard oldMoov.totalSize <= 32 * 1024 * 1024 else {
            throw TagWriteError.ioFailed("MP4 moov 块过大")
        }

        try inFH.seek(toOffset: oldMoov.offset)
        guard let moovBytes = try inFH.read(upToCount: Int(oldMoov.totalSize)), moovBytes.count == Int(oldMoov.totalSize) else {
            throw TagWriteError.ioFailed("无法读取 MP4 moov 元数据")
        }

        // Preserve all non-udta children of moov (mvhd, trak, mvex, etc.)
        var keptMoovBody = Data()
        var pos = Int(oldMoov.headerSize)
        while pos + 8 <= moovBytes.count {
            let childSz = Int(readU32BE(moovBytes, offset: pos))
            let childType = String(data: moovBytes.subdata(in: (pos + 4)..<(pos + 8)), encoding: .isoLatin1) ?? ""
            guard childSz >= 8, pos + childSz <= moovBytes.count else { break }
            if childType != "udta" {
                keptMoovBody.append(moovBytes.subdata(in: pos..<(pos + childSz)))
            }
            pos += childSz
        }

        let newUdta = buildMP4UdtaAtom(metadata)
        keptMoovBody.append(newUdta)

        var newMoov = Data()
        appendU32BE(&newMoov, UInt32(8 + keptMoovBody.count))
        newMoov.append(Data("moov".utf8))
        newMoov.append(keptMoovBody)

        // If moov precedes mdat, shift every stco/co64 chunk offset inside newMoov by delta!
        if moovIdx < mdatIdx {
            let delta = Int64(newMoov.count) - Int64(oldMoov.totalSize)
            if delta != 0 {
                shiftMP4ChunkOffsets(in: &newMoov, start: 8, end: newMoov.count, delta: delta)
            }
        }

        let tmpURL = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).tapeamp.\(UUID().uuidString).tmp")
        FileManager.default.createFile(atPath: tmpURL.path, contents: nil)
        do {
            let outFH = try FileHandle(forWritingTo: tmpURL)
            var srcMdatHash: SHA256Digest?
            var dstMdatOffset: UInt64 = 0
            let expectedMdatLen = atoms[mdatIdx].totalSize

            for (idx, atom) in atoms.enumerated() {
                if idx == moovIdx {
                    try outFH.write(contentsOf: newMoov)
                } else if idx == mdatIdx {
                    dstMdatOffset = try outFH.offset()
                    srcMdatHash = try streamCopyAndHash(from: inFH, startOffset: atom.offset, length: atom.totalSize, to: outFH)
                } else {
                    _ = try streamCopyAndHash(from: inFH, startOffset: atom.offset, length: atom.totalSize, to: outFH)
                }
            }
            try outFH.close()

            let verifyFH = try FileHandle(forReadingFrom: tmpURL)
            let dstMdatHash = try streamHashOnly(from: verifyFH, startOffset: dstMdatOffset, length: expectedMdatLen)
            try verifyFH.close()

            guard let srcMdatHash, srcMdatHash == dstMdatHash else {
                try? FileManager.default.removeItem(at: tmpURL)
                throw TagWriteError.audioIntegrityCheckFailed
            }
            _ = try FileManager.default.replaceItemAt(url, withItemAt: tmpURL)
        } catch {
            try? FileManager.default.removeItem(at: tmpURL)
            throw error
        }
    }

    private static func shiftMP4ChunkOffsets(in data: inout Data, start: Int, end: Int, delta: Int64) {
        let containers: Set<String> = ["trak", "mdia", "minf", "stbl"]
        var pos = start
        while pos + 8 <= end {
            let sz = Int(readU32BE(data, offset: pos))
            guard sz >= 8, pos + sz <= end else { break }
            let typ = String(data: data.subdata(in: (pos + 4)..<(pos + 8)), encoding: .isoLatin1) ?? ""
            if containers.contains(typ) {
                shiftMP4ChunkOffsets(in: &data, start: pos + 8, end: pos + sz, delta: delta)
            } else if typ == "stco" && sz >= 16 {
                let count = Int(readU32BE(data, offset: pos + 12))
                for i in 0..<count {
                    let off = pos + 16 + i * 4
                    guard off + 4 <= pos + sz else { break }
                    let oldVal = Int64(readU32BE(data, offset: off))
                    let newVal = UInt32(max(0, oldVal + delta))
                    data[off] = UInt8((newVal >> 24) & 0xFF)
                    data[off + 1] = UInt8((newVal >> 16) & 0xFF)
                    data[off + 2] = UInt8((newVal >> 8) & 0xFF)
                    data[off + 3] = UInt8(newVal & 0xFF)
                }
            } else if typ == "co64" && sz >= 16 {
                let count = Int(readU32BE(data, offset: pos + 12))
                for i in 0..<count {
                    let off = pos + 16 + i * 8
                    guard off + 8 <= pos + sz else { break }
                    let oldVal = Int64(readU64BE(data, offset: off))
                    let newVal = UInt64(max(0, oldVal + delta))
                    for b in 0..<8 {
                        data[off + b] = UInt8((newVal >> UInt64((7 - b) * 8)) & 0xFF)
                    }
                }
            }
            pos += sz
        }
    }

    private static func buildMP4UdtaAtom(_ meta: AudioTagMetadata) -> Data {
        func makeAtom(_ typeBytes: [UInt8], body: Data) -> Data {
            var d = Data()
            appendU32BE(&d, UInt32(8 + body.count))
            d.append(contentsOf: typeBytes)
            d.append(body)
            return d
        }
        func makeDataBox(typeIndicator: UInt32, payload: Data) -> Data {
            var body = Data()
            appendU32BE(&body, typeIndicator)
            appendU32BE(&body, 0) // locale
            body.append(payload)
            return makeAtom(Array("data".utf8), body: body)
        }
        func appendText(_ ilst: inout Data, _ typeBytes: [UInt8], _ text: String) {
            guard !text.isEmpty else { return }
            ilst.append(makeAtom(typeBytes, body: makeDataBox(typeIndicator: 1, payload: Data(text.utf8))))
        }

        var ilstBody = Data()
        appendText(&ilstBody, [0xA9, 0x6E, 0x61, 0x6D], meta.title)        // ©nam
        appendText(&ilstBody, [0xA9, 0x41, 0x52, 0x54], meta.artist)       // ©ART
        appendText(&ilstBody, [0xA9, 0x61, 0x6C, 0x62], meta.album)        // ©alb
        appendText(&ilstBody, [0x61, 0x41, 0x52, 0x54], meta.albumArtist)  // aART
        appendText(&ilstBody, [0xA9, 0x67, 0x65, 0x6E], meta.genre)        // ©gen
        if meta.year > 0 {
            appendText(&ilstBody, [0xA9, 0x64, 0x61, 0x79], "\(meta.year)") // ©day
        }
        if meta.trackNumber > 0 {
            let n = UInt16(min(meta.trackNumber, 65535))
            let payload = Data([0, 0, UInt8((n >> 8) & 0xFF), UInt8(n & 0xFF), 0, 0, 0, 0])
            ilstBody.append(makeAtom(Array("trkn".utf8), body: makeDataBox(typeIndicator: 0, payload: payload)))
        }
        if meta.discNumber > 0 {
            let d = UInt16(min(meta.discNumber, 65535))
            let payload = Data([0, 0, UInt8((d >> 8) & 0xFF), UInt8(d & 0xFF), 0, 0])
            ilstBody.append(makeAtom(Array("disk".utf8), body: makeDataBox(typeIndicator: 0, payload: payload)))
        }
        appendText(&ilstBody, [0xA9, 0x6C, 0x79, 0x72], meta.lyrics)       // ©lyr
        appendText(&ilstBody, [0xA9, 0x63, 0x6D, 0x74], meta.comment)      // ©cmt
        appendText(&ilstBody, [0xA9, 0x74, 0x6F, 0x6F], "TapeAmp TagEngine 1.0") // ©too
        if !meta.removeArtwork, let art = meta.artworkData, !art.isEmpty {
            let isPNG = art.count >= 4 && art[0] == 0x89 && art[1] == 0x50 && art[2] == 0x4E && art[3] == 0x47
            ilstBody.append(makeAtom(Array("covr".utf8), body: makeDataBox(typeIndicator: isPNG ? 14 : 13, payload: art)))
        }

        let ilstAtom = makeAtom(Array("ilst".utf8), body: ilstBody)

        // Standard Apple iTunes metadata handler atom (hdlr)
        var hdlrBody = Data([0, 0, 0, 0, 0, 0, 0, 0])
        hdlrBody.append(Data("mdir".utf8))
        hdlrBody.append(Data("appl".utf8))
        hdlrBody.append(Data(count: 9))
        let hdlrAtom = makeAtom(Array("hdlr".utf8), body: hdlrBody)

        var metaBody = Data([0, 0, 0, 0]) // FullBox version/flags
        metaBody.append(hdlrAtom)
        metaBody.append(ilstAtom)
        let metaAtom = makeAtom(Array("meta".utf8), body: metaBody)
        return makeAtom(Array("udta".utf8), body: metaAtom)
    }

    private static func readU64BE(_ data: Data, offset: Int) -> UInt64 {
        var v: UInt64 = 0
        for i in 0..<8 { v = (v << 8) | UInt64(data[offset + i]) }
        return v
    }

    private static func atomicReplace(originalURL: URL, newData: Data) throws {
        let tmpURL = originalURL.deletingLastPathComponent()
            .appendingPathComponent(".\(originalURL.lastPathComponent).tapeamp.\(UUID().uuidString).tmp")
        do {
            try newData.write(to: tmpURL, options: .atomic)
            _ = try FileManager.default.replaceItemAt(originalURL, withItemAt: tmpURL)
        } catch {
            try? FileManager.default.removeItem(at: tmpURL)
            throw TagWriteError.ioFailed(error.localizedDescription)
        }
    }

    // MARK: - Tag Block Serializers

    private static func buildVorbisCommentBlock(_ meta: AudioTagMetadata) -> Data {
        var entries: [(String, String)] = []
        if !meta.title.isEmpty { entries.append(("TITLE", meta.title)) }
        if !meta.artist.isEmpty { entries.append(("ARTIST", meta.artist)) }
        if !meta.album.isEmpty { entries.append(("ALBUM", meta.album)) }
        if !meta.albumArtist.isEmpty { entries.append(("ALBUMARTIST", meta.albumArtist)) }
        if !meta.genre.isEmpty { entries.append(("GENRE", meta.genre)) }
        if meta.year > 0 { entries.append(("DATE", "\(meta.year)")) }
        if meta.trackNumber > 0 { entries.append(("TRACKNUMBER", "\(meta.trackNumber)")) }
        if meta.discNumber > 0 { entries.append(("DISCNUMBER", "\(meta.discNumber)")) }
        if !meta.comment.isEmpty { entries.append(("COMMENT", meta.comment)) }
        if !meta.lyrics.isEmpty { entries.append(("LYRICS", meta.lyrics)) }
        if let rgT = meta.replayGainTrackDB { entries.append(("REPLAYGAIN_TRACK_GAIN", String(format: "%.2f dB", rgT))) }
        if let rgA = meta.replayGainAlbumDB { entries.append(("REPLAYGAIN_ALBUM_GAIN", String(format: "%.2f dB", rgA))) }
        if let pk = meta.replayGainPeak { entries.append(("REPLAYGAIN_TRACK_PEAK", String(format: "%.6f", pk))) }

        var block = Data()
        let vendor = Data("TapeAmp TagEngine 1.0".utf8)
        appendU32LE(&block, UInt32(vendor.count))
        block.append(vendor)
        appendU32LE(&block, UInt32(entries.count))

        for (k, v) in entries {
            let line = Data("\(k)=\(v)".utf8)
            appendU32LE(&block, UInt32(line.count))
            block.append(line)
        }
        return block
    }

    private static func buildFLACPictureBlock(data: Data, mime: String) -> Data {
        var block = Data()
        appendU32BE(&block, 3) // Cover (front)
        let mimeBytes = Data(mime.utf8)
        appendU32BE(&block, UInt32(mimeBytes.count))
        block.append(mimeBytes)
        appendU32BE(&block, 0) // empty description
        appendU32BE(&block, 0); appendU32BE(&block, 0); appendU32BE(&block, 0); appendU32BE(&block, 0)
        appendU32BE(&block, UInt32(data.count))
        block.append(data)
        return block
    }

    private static func buildID3v23Tag(_ meta: AudioTagMetadata) -> Data {
        var frames = Data()
        func appendTextFrame(_ id: String, _ text: String) {
            guard !text.isEmpty else { return }
            var body = Data([0x01]) // UTF-16 with BOM for universal ID3v2.3 CJK compatibility
            if let utf16 = text.data(using: .utf16) { body.append(utf16) }
            frames.append(Data(id.utf8.prefix(4)))
            appendU32BE(&frames, UInt32(body.count))
            frames.append(contentsOf: [0, 0]) // flags
            frames.append(body)
        }

        appendTextFrame("TIT2", meta.title)
        appendTextFrame("TPE1", meta.artist)
        appendTextFrame("TALB", meta.album)
        appendTextFrame("TPE2", meta.albumArtist)
        appendTextFrame("TCON", meta.genre)
        if meta.year > 0 { appendTextFrame("TYER", "\(meta.year)") }
        if meta.trackNumber > 0 { appendTextFrame("TRCK", "\(meta.trackNumber)") }
        if meta.discNumber > 0 { appendTextFrame("TPOS", "\(meta.discNumber)") }

        if !meta.lyrics.isEmpty {
            var body = Data([0x01]) // UTF-16 with BOM
            body.append(Data("eng".utf8))
            body.append(contentsOf: [0xFF, 0xFE, 0x00, 0x00]) // empty descriptor
            if let utf16 = meta.lyrics.data(using: .utf16) { body.append(utf16) }
            frames.append(Data("USLT".utf8))
            appendU32BE(&frames, UInt32(body.count))
            frames.append(contentsOf: [0, 0])
            frames.append(body)
        }

        if !meta.comment.isEmpty {
            var body = Data([0x01]) // UTF-16 with BOM
            body.append(Data("eng".utf8))
            body.append(contentsOf: [0xFF, 0xFE, 0x00, 0x00]) // empty short content description
            if let utf16 = meta.comment.data(using: .utf16) { body.append(utf16) }
            frames.append(Data("COMM".utf8))
            appendU32BE(&frames, UInt32(body.count))
            frames.append(contentsOf: [0, 0])
            frames.append(body)
        }

        if !meta.removeArtwork, let art = meta.artworkData, !art.isEmpty {
            var body = Data([0x00]) // Latin-1 mime + empty desc
            body.append(Data(meta.artworkMimeType.utf8))
            body.append(0x00)
            body.append(0x03) // Front Cover
            body.append(0x00) // empty description
            body.append(art)
            frames.append(Data("APIC".utf8))
            appendU32BE(&frames, UInt32(body.count))
            frames.append(contentsOf: [0, 0])
            frames.append(body)
        }

        var tag = Data("ID3".utf8)
        tag.append(contentsOf: [0x03, 0x00, 0x00]) // v2.3.0
        let sz = frames.count
        tag.append(UInt8((sz >> 21) & 0x7F))
        tag.append(UInt8((sz >> 14) & 0x7F))
        tag.append(UInt8((sz >> 7) & 0x7F))
        tag.append(UInt8(sz & 0x7F))
        tag.append(frames)
        return tag
    }

    private static func buildAPEv2Tag(_ meta: AudioTagMetadata) -> Data {
        var items: [(String, Data, UInt32)] = []
        func addText(_ k: String, _ v: String) {
            guard !v.isEmpty else { return }
            items.append((k, Data(v.utf8), 0))
        }
        addText("Title", meta.title)
        addText("Artist", meta.artist)
        addText("Album", meta.album)
        addText("Album Artist", meta.albumArtist)
        addText("Genre", meta.genre)
        if meta.year > 0 { addText("Year", "\(meta.year)") }
        if meta.trackNumber > 0 { addText("Track", "\(meta.trackNumber)") }
        if meta.discNumber > 0 { addText("Disc", "\(meta.discNumber)") }
        if !meta.comment.isEmpty { addText("Comment", meta.comment) }
        if !meta.lyrics.isEmpty { addText("UNSYNCEDLYRICS", meta.lyrics) }
        if !meta.removeArtwork, let art = meta.artworkData, !art.isEmpty {
            var cover = Data("cover.jpg".utf8)
            cover.append(0)
            cover.append(art)
            items.append(("Cover Art (Front)", cover, 0x02)) // binary flag
        }

        var body = Data()
        for (k, v, flags) in items {
            appendU32LE(&body, UInt32(v.count))
            appendU32LE(&body, flags)
            body.append(Data(k.utf8))
            body.append(0)
            body.append(v)
        }

        let totalSize = UInt32(body.count + 32)
        var footer = Data("APETAGEX".utf8)
        appendU32LE(&footer, 2000)
        appendU32LE(&footer, totalSize)
        appendU32LE(&footer, UInt32(items.count))
        appendU32LE(&footer, 0x8000_0000) // footer marker
        footer.append(Data(count: 8))

        var out = body
        out.append(footer)
        return out
    }

    // MARK: - Helpers

    private static func assignTagField(key: String, value: String, into meta: inout AudioTagMetadata) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        switch key {
        case "TITLE": meta.title = trimmed
        case "ARTIST": meta.artist = trimmed
        case "ALBUM": meta.album = trimmed
        case "ALBUMARTIST", "ALBUM ARTIST": meta.albumArtist = trimmed
        case "GENRE": meta.genre = trimmed
        case "DATE", "YEAR":
            if let y = Int(trimmed.prefix(4)) { meta.year = y }
        case "TRACKNUMBER", "TRACK":
            if let n = Int(trimmed.split(separator: "/").first ?? "") { meta.trackNumber = n }
        case "DISCNUMBER", "DISC":
            if let n = Int(trimmed.split(separator: "/").first ?? "") { meta.discNumber = n }
        case "COMMENT":
            meta.comment = trimmed
        case "DESCRIPTION":
            if meta.comment.isEmpty { meta.comment = trimmed }
        case "LYRICS", "UNSYNCEDLYRICS", "UNSYNCED LYRICS", "LYRICS-XXX", "SYNCEDLYRICS":
            if meta.lyrics.isEmpty || trimmed.contains("[0") { meta.lyrics = trimmed }
        case "REPLAYGAIN_TRACK_GAIN":
            meta.replayGainTrackDB = parseGainDB(trimmed)
        case "REPLAYGAIN_ALBUM_GAIN":
            meta.replayGainAlbumDB = parseGainDB(trimmed)
        case "REPLAYGAIN_TRACK_PEAK", "REPLAYGAIN_ALBUM_PEAK":
            meta.replayGainPeak = Double(trimmed)
        default:
            break
        }
    }

    private static func parseGainDB(_ s: String) -> Double? {
        let cleaned = s.lowercased().replacingOccurrences(of: "db", with: "").trimmingCharacters(in: .whitespaces)
        return Double(cleaned)
    }

    /// Smartly extracts clean `(title, artist, trackNumber)` hints from a filename + parent folder path
    /// when embedded tags are missing or contain raw fallback names.
    /// Handles patterns like `"张学友 - 01.吻别.flac"`, `"张学友-情网.flac"`, `"06 - Karma Police.m4a"`,
    /// `"05 寂寞的男人.wav"`, `"Maroon-What_Lovers_Do.flac"`, and `"07 下雨天(林憶蓮／BLUE JEANS).wav"`.
    public static func inferHintsFromPath(_ filePath: String) -> (title: String, artist: String, trackNumber: Int) {
        let url = URL(fileURLWithPath: filePath)
        let rawBase = url.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        var working = rawBase
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "　", with: " ")

        // Strip trailing format/release noise brackets like [FLAC], [24bit], (FLAC), [MQA]
        working = stripNoiseBrackets(working)

        var trackNo = 0
        var artist = ""
        var title = working

        func extractLeadingTrackNumber(_ s: String) -> (Int, String) {
            let trimmed = s.trimmingCharacters(in: .whitespaces)
            // Match "01. Title", "01 - Title", "01 Title", "01、Title", "01.Title"
            if let rx = try? NSRegularExpression(pattern: #"^(\d{1,3})\s*(?:[\.、\-–—]+|\s+)\s*(.+)$"#),
               let m = rx.firstMatch(in: trimmed, range: NSRange(location: 0, length: (trimmed as NSString).length)) {
                let ns = trimmed as NSString
                let numStr = ns.substring(with: m.range(at: 1))
                let rest = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
                if let n = Int(numStr), n > 0, n < 200, !rest.isEmpty {
                    return (n, rest)
                }
            }
            return (0, trimmed)
        }

        // 1. Strip leading track number BEFORE splitting "artist - title" so "06 - Karma Police" NEVER makes artist="06"!
        let (leadNum, afterLeadNum) = extractLeadingTrackNumber(working)
        if leadNum > 0 {
            trackNo = leadNum
            working = afterLeadNum
        }

        // 2. Try splitting artist and title on " - " first, then tight "-" (only when neither side is pure digits)
        let parentArtist = inferArtistFromParentFolders(of: url)
        let spacedParts = working.components(separatedBy: " - ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if spacedParts.count >= 2 && !isPureDigits(spacedParts[0]) {
            let left = spacedParts[0]
            let rightJoined = spacedParts[1...].joined(separator: " - ")
            // Detect reversed "Title - Artist" filenames when right side matches parent artist folder (e.g. "明天 - 林俊杰.flac" inside "林俊杰/")!
            if !parentArtist.isEmpty && rightJoined.lowercased() == parentArtist.lowercased() && left.lowercased() != parentArtist.lowercased() {
                artist = rightJoined
                let (innerNum, cleanTitle) = extractLeadingTrackNumber(left)
                if innerNum > 0 && trackNo == 0 { trackNo = innerNum }
                title = cleanTitle
            } else {
                artist = left
                let (innerNum, cleanTitle) = extractLeadingTrackNumber(rightJoined)
                if innerNum > 0 && trackNo == 0 { trackNo = innerNum }
                title = cleanTitle
            }
        } else if let dashIdx = working.firstIndex(of: "-") {
            let left = String(working[..<dashIdx]).trimmingCharacters(in: .whitespaces)
            let right = String(working[working.index(after: dashIdx)...]).trimmingCharacters(in: .whitespaces)
            if !left.isEmpty && !right.isEmpty && !isPureDigits(left) && left.count <= 32 {
                if !parentArtist.isEmpty && right.lowercased() == parentArtist.lowercased() && left.lowercased() != parentArtist.lowercased() {
                    artist = right
                    let (innerNum, cleanTitle) = extractLeadingTrackNumber(left)
                    if innerNum > 0 && trackNo == 0 { trackNo = innerNum }
                    title = cleanTitle
                } else {
                    artist = left
                    let (innerNum, cleanTitle) = extractLeadingTrackNumber(right)
                    if innerNum > 0 && trackNo == 0 { trackNo = innerNum }
                    title = cleanTitle
                }
            } else {
                title = working
            }
        } else {
            title = working
        }

        // 3. Clean parenthetical artist/feature credit if title looks like "下雨天(林憶蓮／BLUE JEANS)"
        if let parenRange = title.range(of: #"\s*[\(（][^\)）]{2,40}[\)）]\s*$"#, options: .regularExpression) {
            let stripped = String(title[..<parenRange.lowerBound]).trimmingCharacters(in: .whitespaces)
            if !stripped.isEmpty {
                title = stripped
            }
        }

        // 4. If artist is still empty (or abbreviated like "Maroon" inside "Maroon 5 (魔力红乐团)/"), inspect parent folders!
        if artist.isEmpty {
            artist = parentArtist
        } else if !parentArtist.isEmpty,
                  parentArtist.lowercased().hasPrefix(artist.lowercased()),
                  parentArtist.count > artist.count,
                  !artist.contains(" ") {
            // e.g. file "Maroon-What_Lovers_Do.flac" inside folder "Maroon 5 (魔力红乐团)/" -> prefer "Maroon 5"!
            artist = parentArtist
        }

        title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty { title = rawBase }
        return (title, artist, trackNo)
    }

    private static func isPureDigits(_ s: String) -> Bool {
        !s.isEmpty && s.unicodeScalars.allSatisfy { CharacterSet.decimalDigits.contains($0) }
    }

    private static func stripNoiseBrackets(_ s: String) -> String {
        var out = s
        let patterns = [
            #"\s*[\[\(（](?:flac|wav|ape|alac|dsd|mqa|hi-?res|24bit[^\])）]*|44\.1k[^\])）]*|96k[^\])）]*|flac分轨|无损|母带)[\]\)）]"#
        ]
        for pat in patterns {
            out = out.replacingOccurrences(of: pat, with: "", options: [.regularExpression, .caseInsensitive])
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func inferArtistFromParentFolders(of fileURL: URL) -> String {
        let ignoredFolderNames: Set<String> = [
            "music", "downloads", "desktop", "documents", "tmp", "temp",
            "无损音乐", "音乐", "flac", "wav", "mp3", "alac", "hires", "hi-res", "albums", "tracks", "audio"
        ]
        var dir = fileURL.deletingLastPathComponent()
        for _ in 0..<2 {
            let rawName = dir.lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
            if rawName.isEmpty || rawName == "/" { break }
            let low = rawName.lowercased()
            if ignoredFolderNames.contains(low) || low.hasPrefix("cd") && rawName.count <= 4 {
                dir = dir.deletingLastPathComponent()
                continue
            }
            // If folder looks like "Artist - Album [1997]" -> take left of " - "
            var candidate = rawName
            if let sep = candidate.range(of: " - ") {
                let left = String(candidate[..<sep.lowerBound]).trimmingCharacters(in: .whitespaces)
                if !left.isEmpty && !isPureDigits(left) {
                    candidate = left
                }
            } else if candidate.contains("／") {
                // e.g. "电台司令／Radiohead" -> take right or cleaner segment
                let segs = candidate.components(separatedBy: "／").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                if let last = segs.last { candidate = last }
            }
            // Remove trailing Chinese/English alias parentheses e.g. "Maroon 5 (魔力红乐团)" -> "Maroon 5"
            candidate = candidate.replacingOccurrences(of: #"\s*[\(（\[][^\)）\]]+[\)）\]]\s*$"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)

            // Skip album-year folders like "1997 - OK Computer" or "2008 长大越孤单"
            if candidate.range(of: #"^(19|20)\d{2}\b"#, options: .regularExpression) != nil {
                dir = dir.deletingLastPathComponent()
                continue
            }
            if !candidate.isEmpty && candidate.count <= 40 && !isPureDigits(candidate) {
                return candidate
            }
            dir = dir.deletingLastPathComponent()
        }
        return ""
    }

    private static func applyFilenameFallback(_ meta: inout AudioTagMetadata, filename: String, ext: String, filePath: String? = nil) {
        let hints = inferHintsFromPath(filePath ?? filename)
        if meta.title.isEmpty {
            meta.title = hints.title
        }
        if meta.artist.isEmpty && !hints.artist.isEmpty {
            meta.artist = hints.artist
        }
        if meta.trackNumber == 0 && hints.trackNumber > 0 {
            meta.trackNumber = hints.trackNumber
        }
        if meta.artist.isEmpty { meta.artist = "未知艺术家" }
        if meta.album.isEmpty { meta.album = "未知专辑" }
        if meta.formatName.isEmpty { meta.formatName = normalizeFormatName(ext: ext, codec: "") }
    }

    private static func fallbackMetadata(filename: String, ext: String) -> AudioTagMetadata {
        var m = AudioTagMetadata(formatName: normalizeFormatName(ext: ext, codec: ""))
        applyFilenameFallback(&m, filename: filename, ext: ext)
        return m
    }

    private static func normalizeFormatName(ext: String, codec: String) -> String {
        let c = codec.lowercased()
        if c.contains("alac") { return "ALAC" }
        if c.contains("flac") { return "FLAC" }
        if c.contains("ape") { return "APE" }
        if c.contains("pcm") { return ext == "aiff" || ext == "aif" ? "AIFF" : "WAV" }
        if c.contains("mp3") { return "MP3" }
        if c.contains("aac") { return "AAC" }
        return ext.uppercased()
    }

    public static func hasSidecarArtwork(near audioURL: URL) -> Bool {
        sidecarArtworkURL(near: audioURL) != nil
    }

    public static func sidecarArtworkURL(near audioURL: URL) -> URL? {
        let dir = audioURL.deletingLastPathComponent()
        let fm = FileManager.default
        let candidates = [
            "cover.jpg", "cover.jpeg", "cover.png",
            "folder.jpg", "folder.jpeg", "folder.png",
            "front.jpg", "front.jpeg", "front.png",
            "Cover.jpg", "Cover.jpeg", "Cover.png",
            "Folder.jpg", "Folder.jpeg", "Folder.png",
            "Front.jpg", "Front.jpeg", "Front.png"
        ]
        for c in candidates {
            let u = dir.appendingPathComponent(c)
            if fm.fileExists(atPath: u.path) {
                return u
            }
        }
        // Fallback for case-variant cover names and legacy music folders (`AlbumArt_{...}_Large.jpg`, `AlbumArtSmall.jpg`)
        if let items = try? fm.contentsOfDirectory(atPath: dir.path) {
            let preferredBaseNames: Set<String> = ["cover", "folder", "front", "album"]
            let artImages = items.filter { name in
                guard !name.hasPrefix(".") else { return false }
                let low = name.lowercased()
                guard low.hasSuffix(".jpg") || low.hasSuffix(".jpeg") || low.hasSuffix(".png") || low.hasSuffix(".webp") else {
                    return false
                }
                let stem = ((low as NSString).deletingPathExtension)
                return preferredBaseNames.contains(stem) || low.hasPrefix("albumart")
            }.sorted { a, b in
                let aLow = a.lowercased()
                let bLow = b.lowercased()
                let aCover = aLow.hasPrefix("cover.") || aLow.hasPrefix("folder.") || aLow.hasPrefix("front.")
                let bCover = bLow.hasPrefix("cover.") || bLow.hasPrefix("folder.") || bLow.hasPrefix("front.")
                if aCover != bCover { return aCover }
                let aLarge = aLow.contains("large")
                let bLarge = bLow.contains("large")
                if aLarge != bLarge { return aLarge }
                return a.localizedStandardCompare(b) == .orderedAscending
            }
            if let first = artImages.first {
                return dir.appendingPathComponent(first)
            }
        }
        return nil
    }

    private static func findSidecarArtwork(near audioURL: URL) -> Data? {
        guard let u = sidecarArtworkURL(near: audioURL) else { return nil }
        return try? Data(contentsOf: u)
    }

    private static func syncsafeInt(_ b0: UInt8, _ b1: UInt8, _ b2: UInt8, _ b3: UInt8) -> Int {
        (Int(b0 & 0x7F) << 21) | (Int(b1 & 0x7F) << 14) | (Int(b2 & 0x7F) << 7) | Int(b3 & 0x7F)
    }

    private static func readU16LE(_ data: Data, offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readU16BE(_ data: Data, offset: Int) -> UInt16 {
        (UInt16(data[offset]) << 8) | UInt16(data[offset + 1])
    }

    private static func readU32LE(_ data: Data, offset: Int) -> UInt32 {
        UInt32(data[offset]) | (UInt32(data[offset + 1]) << 8) | (UInt32(data[offset + 2]) << 16) | (UInt32(data[offset + 3]) << 24)
    }

    private static func readU32BE(_ data: Data, offset: Int) -> UInt32 {
        (UInt32(data[offset]) << 24) | (UInt32(data[offset + 1]) << 16) | (UInt32(data[offset + 2]) << 8) | UInt32(data[offset + 3])
    }

    private static func readU64LE(_ data: Data, offset: Int) -> UInt64 {
        var v: UInt64 = 0
        for i in 0..<8 { v |= UInt64(data[offset + i]) << (UInt64(i) * 8) }
        return v
    }

    private static func appendU32LE(_ data: inout Data, _ v: UInt32) {
        data.append(UInt8(v & 0xFF))
        data.append(UInt8((v >> 8) & 0xFF))
        data.append(UInt8((v >> 16) & 0xFF))
        data.append(UInt8((v >> 24) & 0xFF))
    }

    private static func appendU32BE(_ data: inout Data, _ v: UInt32) {
        data.append(UInt8((v >> 24) & 0xFF))
        data.append(UInt8((v >> 16) & 0xFF))
        data.append(UInt8((v >> 8) & 0xFF))
        data.append(UInt8(v & 0xFF))
    }
}
