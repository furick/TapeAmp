import Foundation
import CoreAudio
import TapeAmpSources

public enum AudioSampleFormat: String, Codable, Sendable, Equatable {
    case s16     // Interleaved signed 16-bit integer
    case s32     // Interleaved signed 32-bit integer (24-bit sources left-aligned in top 24 bits)
    case f32     // Interleaved 32-bit IEEE float
    case f64     // Interleaved 64-bit IEEE double (end-to-end 64-bit DSP path)
    case dop24   // DSD-over-PCM 24-bit frames packed in Int32 top 24 bits with 0x05/0xFA markers

    public var bytesPerSample: Int {
        switch self {
        case .s16: return 2
        case .s32, .f32, .dop24: return 4
        case .f64: return 8
        }
    }
}

public struct AudioStreamFormat: Sendable, Equatable {
    public let sampleRate: Int
    public let channels: Int
    public let bitsPerSample: Int
    public let sampleFormat: AudioSampleFormat
    public let codecName: String
    public let durationSeconds: Double
    public let bitrate: Int64
    public let isDSD: Bool
    public let dsdMultiplier: Int // 64, 128, 256 for DSD; 0 for PCM

    public init(
        sampleRate: Int,
        channels: Int,
        bitsPerSample: Int,
        sampleFormat: AudioSampleFormat,
        codecName: String,
        durationSeconds: Double,
        bitrate: Int64 = 0,
        isDSD: Bool = false,
        dsdMultiplier: Int = 0
    ) {
        self.sampleRate = sampleRate
        self.channels = channels
        self.bitsPerSample = bitsPerSample
        self.sampleFormat = sampleFormat
        self.codecName = codecName
        self.durationSeconds = durationSeconds
        self.bitrate = bitrate
        self.isDSD = isDSD
        self.dsdMultiplier = dsdMultiplier
    }

    public var displayBadge: String {
        if isDSD && dsdMultiplier > 0 {
            return "DSD\(dsdMultiplier) · 1-BIT"
        }
        let khz = sampleRate % 1000 == 0
            ? "\(sampleRate / 1000)kHz"
            : String(format: "%.1fkHz", Double(sampleRate) / 1000.0)
        return "\(bitsPerSample)-BIT / \(khz) \(codecName.uppercased())"
    }

    public var isHiRes: Bool {
        isDSD || bitsPerSample >= 24 || sampleRate > 48000
    }
}

public enum DeviceTransportKind: String, Codable, Sendable {
    case usb = "USB DAC"
    case thunderbolt = "Thunderbolt"
    case hdmi = "HDMI / DisplayPort"
    case builtIn = "内置音频"
    case bluetooth = "蓝牙音频"
    case airPlay = "AirPlay"
    case virtual = "虚拟设备"
    case unknown = "其他设备"

    public var isWireless: Bool {
        self == .bluetooth || self == .airPlay
    }

    public var isExternalWiredDAC: Bool {
        self == .usb || self == .thunderbolt || self == .hdmi
    }
}

public struct AudioOutputDevice: Identifiable, Sendable, Equatable {
    public let id: AudioDeviceID
    public let uid: String
    public let name: String
    public let transport: DeviceTransportKind
    public let supportedSampleRates: [Double]
    public let supportsIntegerMode: Bool
    public let supportsHardwareVolume: Bool
    public let isDefault: Bool

    public init(
        id: AudioDeviceID,
        uid: String,
        name: String,
        transport: DeviceTransportKind,
        supportedSampleRates: [Double],
        supportsIntegerMode: Bool,
        supportsHardwareVolume: Bool,
        isDefault: Bool
    ) {
        self.id = id
        self.uid = uid
        self.name = name
        self.transport = transport
        self.supportedSampleRates = supportedSampleRates
        self.supportsHardwareVolume = supportsHardwareVolume
        self.supportsIntegerMode = supportsIntegerMode
        self.isDefault = isDefault
    }
}

/// Per-device audiophile playback strategy persisted by device UID.
public struct DeviceAudioProfile: Codable, Sendable, Equatable {
    public var deviceUID: String
    public var exclusiveHogMode: Bool
    public var integerMode: Bool
    public var autoSampleRate: Bool
    public var enableDoP: Bool
    public var fixedVolumeBypass: Bool

    public init(
        deviceUID: String,
        exclusiveHogMode: Bool,
        integerMode: Bool,
        autoSampleRate: Bool,
        enableDoP: Bool,
        fixedVolumeBypass: Bool
    ) {
        self.deviceUID = deviceUID
        self.exclusiveHogMode = exclusiveHogMode
        self.integerMode = integerMode
        self.autoSampleRate = autoSampleRate
        self.enableDoP = enableDoP
        self.fixedVolumeBypass = fixedVolumeBypass
    }

    /// Hybrid smart default based on hardware transport type.
    public static func smartDefault(for device: AudioOutputDevice) -> DeviceAudioProfile {
        switch device.transport {
        case .usb, .thunderbolt:
            return DeviceAudioProfile(
                deviceUID: device.uid,
                exclusiveHogMode: true,
                integerMode: device.supportsIntegerMode,
                autoSampleRate: true,
                enableDoP: true,
                fixedVolumeBypass: !device.supportsHardwareVolume
            )
        case .hdmi:
            return DeviceAudioProfile(
                deviceUID: device.uid,
                exclusiveHogMode: true,
                integerMode: device.supportsIntegerMode,
                autoSampleRate: true,
                enableDoP: false,
                fixedVolumeBypass: true
            )
        case .builtIn:
            return DeviceAudioProfile(
                deviceUID: device.uid,
                exclusiveHogMode: false,
                integerMode: false,
                autoSampleRate: true,
                enableDoP: false,
                fixedVolumeBypass: false
            )
        case .bluetooth, .airPlay, .virtual, .unknown:
            return DeviceAudioProfile(
                deviceUID: device.uid,
                exclusiveHogMode: false,
                integerMode: false,
                autoSampleRate: false,
                enableDoP: false,
                fixedVolumeBypass: false
            )
        }
    }
}

public enum SignalPathPurity: String, Sendable, Equatable {
    case bitPerfect = "原样直出"
    case highQuality = "高解析直通"
    case resampled = "重采样 / DSP 处理"
}

public struct SignalPathStep: Identifiable, Sendable, Equatable {
    public let id: String
    public let title: String
    public let detail: String
    public let purity: SignalPathPurity

    public init(id: String, title: String, detail: String, purity: SignalPathPurity) {
        self.id = id
        self.title = title
        self.detail = detail
        self.purity = purity
    }
}

public struct SignalPathSnapshot: Sendable, Equatable {
    public let purity: SignalPathPurity
    public let deviceName: String
    public let deviceTransport: DeviceTransportKind
    public let sourceRate: Int
    public let outputRate: Int
    public let sourceBits: Int
    public let isHogActive: Bool
    public let isIntegerActive: Bool
    public let isDoPActive: Bool
    public let isDSPActive: Bool
    public let isFullMemoryPreload: Bool
    public let steps: [SignalPathStep]

    public static let idle = SignalPathSnapshot(
        purity: .bitPerfect,
        deviceName: "等待播放",
        deviceTransport: .unknown,
        sourceRate: 0,
        outputRate: 0,
        sourceBits: 0,
        isHogActive: false,
        isIntegerActive: false,
        isDoPActive: false,
        isDSPActive: false,
        isFullMemoryPreload: false,
        steps: []
    )
}

public enum PlaybackState: String, Sendable, Equatable {
    case stopped
    case buffering
    case playing
    case paused
}

public enum ReplayGainMode: String, Codable, Sendable, CaseIterable {
    case off = "关闭"
    case track = "按曲目"
    case album = "按专辑"
}

public enum SoxrUpsampleMode: String, Codable, Sendable, CaseIterable {
    case autoOnly = "仅在硬件不支持时重采样"
    case twoX = "2x 整数倍升频"
    case fourX = "4x 整数倍升频"
    case maxDAC = "升频至 DAC 最高采样率"
}

public enum DSPProcessingPrecision: String, Codable, Sendable, CaseIterable {
    case float64 = "64-bit 双精度"
    case float32 = "32-bit 浮点"

    public var shortTag: String {
        switch self {
        case .float64: return "64-bit"
        case .float32: return "32-bit"
        }
    }
}

public enum SoxrQualityTier: String, Codable, Sendable, CaseIterable {
    case hq = "标准 (HQ)"
    case vhq = "高精度 (VHQ)"
    case ultra32 = "最高 (32-bit)"

    public var shortTag: String {
        switch self {
        case .hq: return "HQ"
        case .vhq: return "VHQ"
        case .ultra32: return "32-bit"
        }
    }
}

public enum DitherMode: String, Codable, Sendable, CaseIterable {
    case autoTPDF = "自动 (TPDF)"
    case off = "关闭"
}

/// User-selectable track-to-track transition behavior.
public enum TrackTransitionMode: String, Codable, Sendable, CaseIterable, Equatable {
    case gapless = "gapless"
    case fadeOutIn = "fadeOutIn"
    case crossfade = "crossfade"

    public var displayTitle: String {
        switch self {
        case .gapless: return "无缝"
        case .fadeOutIn: return "淡出淡入"
        case .crossfade: return "交叉淡化"
        }
    }
}

/// Configuration for automatic track transitions (`gapless`, sequential `fadeOutIn`, or overlapping `crossfade`).
/// In `fadeOutIn` mode, manual track skips also apply a responsive short raised-cosine fade-out/in.
public struct CrossfadeConfiguration: Codable, Sendable, Equatable {
    public static let minDurationSeconds: Double = 1.0
    public static let maxDurationSeconds: Double = 12.0
    public static let defaultDurationSeconds: Double = 4.0
    public static let manualSkipFadeOutSeconds: Double = 0.28
    public static let manualSkipFadeInSeconds: Double = 0.35

    public var mode: TrackTransitionMode

    /// Backward-compatible boolean view (`true` whenever transition mode is not `.gapless`).
    /// Setting `true` activates `.crossfade` if currently `.gapless`; setting `false` switches to `.gapless`.
    public var enabled: Bool {
        get { mode != .gapless }
        set {
            if newValue {
                if mode == .gapless { mode = .crossfade }
            } else {
                mode = .gapless
            }
        }
    }

    public var isCrossfadeActive: Bool { mode == .crossfade }
    public var isSequentialFadeActive: Bool { mode == .fadeOutIn }

    public var durationSeconds: Double {
        didSet {
            let clamped = Self.clampDuration(durationSeconds)
            if durationSeconds != clamped {
                durationSeconds = clamped
            }
        }
    }
    public var skipConsecutiveAlbumTracks: Bool
    public var protectCueSheetSeamless: Bool

    public var clampedDuration: Double {
        Self.clampDuration(durationSeconds)
    }

    public static func clampDuration(_ value: Double) -> Double {
        guard value.isFinite else { return defaultDurationSeconds }
        return max(minDurationSeconds, min(maxDurationSeconds, value))
    }

    public init(
        mode: TrackTransitionMode? = nil,
        enabled: Bool = false,
        durationSeconds: Double = CrossfadeConfiguration.defaultDurationSeconds,
        skipConsecutiveAlbumTracks: Bool = false,
        protectCueSheetSeamless: Bool = true
    ) {
        self.mode = mode ?? (enabled ? .crossfade : .gapless)
        self.durationSeconds = Self.clampDuration(durationSeconds)
        self.skipConsecutiveAlbumTracks = skipConsecutiveAlbumTracks
        self.protectCueSheetSeamless = protectCueSheetSeamless
    }

    private enum CodingKeys: String, CodingKey {
        case mode
        case enabled
        case durationSeconds
        case skipConsecutiveAlbumTracks
        case protectCueSheetSeamless
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let decodedMode = try c.decodeIfPresent(TrackTransitionMode.self, forKey: .mode) {
            self.mode = decodedMode
        } else {
            let legacyEnabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
            self.mode = legacyEnabled ? .crossfade : .gapless
        }
        let rawDuration = try c.decodeIfPresent(Double.self, forKey: .durationSeconds) ?? Self.defaultDurationSeconds
        self.durationSeconds = Self.clampDuration(rawDuration)
        self.skipConsecutiveAlbumTracks = try c.decodeIfPresent(Bool.self, forKey: .skipConsecutiveAlbumTracks) ?? false
        self.protectCueSheetSeamless = try c.decodeIfPresent(Bool.self, forKey: .protectCueSheetSeamless) ?? true
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(mode, forKey: .mode)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(durationSeconds, forKey: .durationSeconds)
        try c.encode(skipConsecutiveAlbumTracks, forKey: .skipConsecutiveAlbumTracks)
        try c.encode(protectCueSheetSeamless, forKey: .protectCueSheetSeamless)
    }
}

/// Describes a playable track (either local file or remote AudioByteSource) with optional CUE bounds.
public struct PlayableTrackDescriptor: Sendable {
    public let id: String
    public let title: String
    public let artist: String
    public let album: String
    public let albumGroupingKey: String
    public let discNumber: Int
    public let trackNumber: Int
    public let backingSourceKey: String
    public let sourceOriginLabel: String // e.g. "本地无损", "NAS · SMB", "阿里云 OSS", "阿里云盘"
    public let localFilePath: String?
    public let remoteByteSourceFactory: (@Sendable () async throws -> AudioByteSource)?
    public let filenameHint: String
    public let cueStartFrame: Int64
    public let cueEndFrame: Int64
    public let replayGainTrackDB: Double?
    public let replayGainAlbumDB: Double?
    public let replayGainPeak: Double?

    public init(
        id: String,
        title: String,
        artist: String,
        album: String,
        albumGroupingKey: String = "",
        discNumber: Int = 1,
        trackNumber: Int = 0,
        backingSourceKey: String = "",
        sourceOriginLabel: String = "本地无损",
        localFilePath: String? = nil,
        remoteByteSourceFactory: (@Sendable () async throws -> AudioByteSource)? = nil,
        filenameHint: String = "",
        cueStartFrame: Int64 = 0,
        cueEndFrame: Int64 = 0,
        replayGainTrackDB: Double? = nil,
        replayGainAlbumDB: Double? = nil,
        replayGainPeak: Double? = nil
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.albumGroupingKey = albumGroupingKey
        self.discNumber = discNumber
        self.trackNumber = trackNumber
        self.backingSourceKey = backingSourceKey
        self.sourceOriginLabel = sourceOriginLabel
        self.localFilePath = localFilePath
        self.remoteByteSourceFactory = remoteByteSourceFactory
        self.filenameHint = filenameHint.isEmpty
            ? (localFilePath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "\(title).flac")
            : filenameHint
        self.cueStartFrame = cueStartFrame
        self.cueEndFrame = cueEndFrame
        self.replayGainTrackDB = replayGainTrackDB
        self.replayGainAlbumDB = replayGainAlbumDB
        self.replayGainPeak = replayGainPeak
    }

    public var isDSDFile: Bool {
        let ext = (filenameHint as NSString).pathExtension.lowercased()
        return ext == "dsf" || ext == "dff"
    }
}
