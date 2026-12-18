import Foundation
import TapeAmpSources

/// Native Sony DSF & Philips DFF (DSDIFF) decoder supporting:
/// 1. DoP (DSD over PCM, 0x05/0xFA alternating marker framing into 24-bit PCM at 176.4kHz/352.8kHz)
/// 2. High-precision 64-tap windowed-sinc FIR DSD-to-PCM decimation fallback (88.2kHz / 176.4kHz float32)
public final class DSDDecoder {
    public enum ContainerFormat: String, Sendable {
        case dsf
        case dff
    }

    public struct DSDHeaderInfo: Sendable {
        public let container: ContainerFormat
        public let dsdSampleRate: Int      // e.g. 2_822_400 (DSD64), 5_644_800 (DSD128)
        public let dsdMultiplier: Int      // 64, 128, 256
        public let channels: Int
        public let bitsPerSample: Int      // 1 (LSB-first in DSF) or 8 (MSB-first in DSF/DFF)
        public let lsbFirst: Bool
        public let blockSizePerChannel: Int // 4096 for DSF; 1 for interleaved DFF
        public let dataOffset: Int64
        public let dataByteLength: Int64
        public let totalDSDSamplesPerChannel: Int64
        public let metadataOffset: Int64   // ID3v2 offset in DSF (0 if none)

        public var durationSeconds: Double {
            guard dsdSampleRate > 0 else { return 0 }
            return Double(totalDSDSamplesPerChannel) / Double(dsdSampleRate)
        }

        public var dopPCMRate: Int {
            // DoP packs 16 DSD bits per PCM frame -> DSD64 (2.8224MHz) / 16 = 176.4kHz
            dsdSampleRate / 16
        }
    }

    public let header: DSDHeaderInfo
    private let byteSource: AudioByteSource
    private var currentDataByteOffset: Int64 = 0
    private var dopMarkerToggle: UInt8 = 0x05

    // Bit-reversal lookup table for LSB-first DSF -> MSB-first DoP/FIR order
    private static let bitReverseLUT: [UInt8] = {
        (0..<256).map { i -> UInt8 in
            var b = UInt8(i)
            b = ((b & 0xF0) >> 4) | ((b & 0x0F) << 4)
            b = ((b & 0xCC) >> 2) | ((b & 0x33) << 2)
            b = ((b & 0xAA) >> 1) | ((b & 0x55) << 1)
            return b
        }
    }()

    // Precomputed 64-tap windowed-sinc FIR filter coefficients (decimate by 32 -> 88.2kHz for DSD64)
    private static let firCoeffs64: [Float] = {
        let taps = 64
        let cutoff = 0.015 // Normalized frequency (~21kHz @ 2.8224MHz)
        var coeffs = [Float](repeating: 0, count: taps)
        var sum: Double = 0
        let m = Double(taps - 1) / 2.0
        for i in 0..<taps {
            let n = Double(i) - m
            let sinc = (abs(n) < 1e-9) ? (2.0 * cutoff) : (sin(2.0 * .pi * cutoff * n) / (.pi * n))
            // Blackman window for ultra-deep ultrasonic stopband rejection (>75dB)
            let w = 0.42 - 0.5 * cos(2.0 * .pi * Double(i) / Double(taps - 1))
                + 0.08 * cos(4.0 * .pi * Double(i) / Double(taps - 1))
            let val = sinc * w
            coeffs[i] = Float(val)
            sum += val
        }
        // Normalize unity passband gain
        if sum > 0 {
            for i in 0..<taps { coeffs[i] /= Float(sum) }
        }
        return coeffs
    }()

    // 8-byte (64-bit) shift history per channel for FIR decimation
    private var firHistory: [[UInt8]]

    public init(byteSource: AudioByteSource) async throws {
        self.byteSource = byteSource
        let head = try await byteSource.read(offset: 0, length: 256)
        guard head.count >= 16 else {
            throw AudioSourceError.protocolError("DSD 文件头过短")
        }
        let magic = String(data: head.prefix(4), encoding: .ascii) ?? ""
        if magic == "DSD " {
            self.header = try DSDDecoder.parseDSFHeader(head)
        } else if magic == "FRM8" {
            let extended = try await byteSource.read(offset: 0, length: 4096)
            self.header = try DSDDecoder.parseDFFHeader(extended)
        } else {
            throw AudioSourceError.protocolError("无法识别的 DSD 容器头: \(magic)")
        }
        self.firHistory = Array(repeating: [UInt8](repeating: 0x69, count: 8), count: max(2, header.channels))
    }

    public static func parseDSFHeader(_ data: Data) throws -> DSDHeaderInfo {
        guard data.count >= 92 else {
            throw AudioSourceError.protocolError("DSF 头部不完整")
        }
        func u32LE(_ off: Int) -> UInt32 {
            data.subdata(in: off..<(off + 4)).withUnsafeBytes { $0.load(as: UInt32.self).littleEndian }
        }
        func u64LE(_ off: Int) -> UInt64 {
            data.subdata(in: off..<(off + 8)).withUnsafeBytes { $0.load(as: UInt64.self).littleEndian }
        }

        let dsdChunkSize = u64LE(4)
        let metadataOffset = Int64(u64LE(20))

        // fmt chunk starts at offset 28 (dsdChunkSize)
        let fmtOff = Int(dsdChunkSize)
        guard fmtOff + 52 <= data.count,
              String(data: data.subdata(in: fmtOff..<(fmtOff + 4)), encoding: .ascii) == "fmt " else {
            throw AudioSourceError.protocolError("DSF 缺少 fmt 块")
        }
        let fmtSize = Int(u64LE(fmtOff + 4))
        let channels = Int(u32LE(fmtOff + 24))
        let sampleRate = Int(u32LE(fmtOff + 28))
        let bitsPerSample = Int(u32LE(fmtOff + 32))
        let sampleCount = Int64(u64LE(fmtOff + 36))
        let blockSize = Int(u32LE(fmtOff + 44))

        let dataOff = fmtOff + fmtSize
        guard dataOff + 12 <= data.count,
              String(data: data.subdata(in: dataOff..<(dataOff + 4)), encoding: .ascii) == "data" else {
            throw AudioSourceError.protocolError("DSF 缺少 data 块")
        }
        let dataChunkSize = Int64(u64LE(dataOff + 4))
        let payloadOffset = Int64(dataOff + 12)
        let payloadLen = max(0, dataChunkSize - 12)
        let mult = max(64, Int((Double(sampleRate) / 44100.0).rounded()))

        return DSDHeaderInfo(
            container: .dsf,
            dsdSampleRate: sampleRate,
            dsdMultiplier: mult,
            channels: max(1, channels),
            bitsPerSample: bitsPerSample,
            lsbFirst: bitsPerSample == 1,
            blockSizePerChannel: max(1, blockSize),
            dataOffset: payloadOffset,
            dataByteLength: payloadLen,
            totalDSDSamplesPerChannel: sampleCount,
            metadataOffset: metadataOffset
        )
    }

    public static func parseDFFHeader(_ data: Data) throws -> DSDHeaderInfo {
        guard data.count >= 64,
              String(data: data.subdata(in: 12..<16), encoding: .ascii) == "DSD " else {
            throw AudioSourceError.protocolError("无效的 DFF / DSDIFF 文件")
        }
        func u16BE(_ off: Int) -> UInt16 {
            data.subdata(in: off..<(off + 2)).withUnsafeBytes { $0.load(as: UInt16.self).bigEndian }
        }
        func u32BE(_ off: Int) -> UInt32 {
            data.subdata(in: off..<(off + 4)).withUnsafeBytes { $0.load(as: UInt32.self).bigEndian }
        }
        func u64BE(_ off: Int) -> UInt64 {
            data.subdata(in: off..<(off + 8)).withUnsafeBytes { $0.load(as: UInt64.self).bigEndian }
        }

        var sampleRate = 2_822_400
        var channels = 2
        var dataOffset: Int64 = 0
        var dataLength: Int64 = 0

        var cursor = 16
        while cursor + 12 <= data.count {
            let chunkID = String(data: data.subdata(in: cursor..<(cursor + 4)), encoding: .ascii) ?? ""
            let chunkSize = Int64(u64BE(cursor + 4))
            let bodyStart = cursor + 12

            if chunkID == "PROP" && bodyStart + 4 <= data.count {
                // Parse nested SND property chunks
                var p = bodyStart + 4
                let propEnd = min(data.count, bodyStart + Int(chunkSize))
                while p + 12 <= propEnd {
                    let subID = String(data: data.subdata(in: p..<(p + 4)), encoding: .ascii) ?? ""
                    let subSize = Int(u64BE(p + 4))
                    let subBody = p + 12
                    if subID == "FS  " && subBody + 4 <= propEnd {
                        sampleRate = Int(u32BE(subBody))
                    } else if subID == "CHNL" && subBody + 2 <= propEnd {
                        channels = Int(u16BE(subBody))
                    }
                    p = subBody + subSize + (subSize % 2)
                }
            } else if chunkID == "DSD " {
                dataOffset = Int64(bodyStart)
                dataLength = chunkSize
                break
            }

            if chunkSize <= 0 { break }
            let next = bodyStart + Int(chunkSize) + Int(chunkSize % 2)
            if next <= cursor { break }
            cursor = next
        }

        guard dataOffset > 0 && dataLength > 0 else {
            throw AudioSourceError.protocolError("DFF 文件未找到 DSD 音频数据块")
        }

        let samplesPerCh = (dataLength / Int64(max(1, channels))) * 8
        let mult = max(64, Int((Double(sampleRate) / 44100.0).rounded()))

        return DSDHeaderInfo(
            container: .dff,
            dsdSampleRate: sampleRate,
            dsdMultiplier: mult,
            channels: max(1, channels),
            bitsPerSample: 8,
            lsbFirst: false,
            blockSizePerChannel: 1,
            dataOffset: dataOffset,
            dataByteLength: dataLength,
            totalDSDSamplesPerChannel: samplesPerCh,
            metadataOffset: 0
        )
    }

    public func seek(toSeconds seconds: Double) {
        let clamped = max(0, min(seconds, header.durationSeconds))
        let targetBitsPerCh = Int64(clamped * Double(header.dsdSampleRate))
        let targetBytesPerCh = targetBitsPerCh / 8
        let blockStride = Int64(header.blockSizePerChannel * header.channels)
        let blockIndex = targetBytesPerCh / Int64(header.blockSizePerChannel)
        currentDataByteOffset = min(header.dataByteLength, blockIndex * blockStride)
        dopMarkerToggle = 0x05
        firHistory = Array(repeating: [UInt8](repeating: 0x69, count: 8), count: max(2, header.channels))
    }

    public var currentSeconds: Double {
        let bytesPerCh = currentDataByteOffset / Int64(max(1, header.channels))
        return Double(bytesPerCh * 8) / Double(max(1, header.dsdSampleRate))
    }

    /// Reads next block of raw DSD bytes normalized to MSB-first, per-channel planar arrays.
    private func readNextDSDPlanarBlock() async throws -> [[UInt8]]? {
        guard currentDataByteOffset < header.dataByteLength else { return nil }
        let ch = header.channels
        let bytesPerChToRead: Int = (header.container == .dsf) ? header.blockSizePerChannel : 2048
        let rawBytesNeeded = min(Int(header.dataByteLength - currentDataByteOffset), bytesPerChToRead * ch)
        guard rawBytesNeeded >= ch * 2 else { return nil }

        let raw = try await byteSource.read(offset: header.dataOffset + currentDataByteOffset, length: rawBytesNeeded)
        guard raw.count >= ch * 2 else { return nil }
        currentDataByteOffset += Int64(raw.count)

        let actualPerCh = raw.count / ch
        var planar = Array(repeating: [UInt8](repeating: 0x69, count: actualPerCh), count: ch)

        raw.withUnsafeBytes { buf in
            let ptr = buf.bindMemory(to: UInt8.self)
            if header.container == .dsf {
                // DSF stores block-interleaved chunks: [ch0: blockSize][ch1: blockSize]...
                let bs = min(header.blockSizePerChannel, actualPerCh)
                for c in 0..<ch {
                    let srcBase = c * bs
                    for i in 0..<bs {
                        let b = ptr[srcBase + i]
                        planar[c][i] = header.lsbFirst ? DSDDecoder.bitReverseLUT[Int(b)] : b
                    }
                }
            } else {
                // DFF stores byte-interleaved: [ch0_b0, ch1_b0, ch0_b1, ch1_b1, ...]
                for i in 0..<actualPerCh {
                    for c in 0..<ch {
                        planar[c][i] = ptr[i * ch + c]
                    }
                }
            }
        }
        return planar
    }

    /// Pure stateless DoP packer (also directly unit-testable!).
    /// Packs 2 DSD bytes (16 DSD bits) per channel into 24-bit PCM left-aligned in Int32 with alternating 0x05/0xFA markers.
    public static func packDoPFrames(
        planarMSBFirst: [[UInt8]],
        markerToggle: inout UInt8
    ) -> [Int32] {
        let ch = planarMSBFirst.count
        guard ch > 0 else { return [] }
        let frameCount = planarMSBFirst[0].count / 2
        var out = [Int32](repeating: 0, count: frameCount * ch)

        for f in 0..<frameCount {
            let marker = UInt32(markerToggle)
            markerToggle = (markerToggle == 0x05) ? 0xFA : 0x05
            for c in 0..<ch {
                let msb = UInt32(planarMSBFirst[c][f * 2])
                let lsb = UInt32(planarMSBFirst[c][f * 2 + 1])
                // 24-bit DoP word left-aligned into 32-bit signed container: [marker][msb][lsb][0x00]
                let word: UInt32 = (marker << 24) | (msb << 16) | (lsb << 8)
                out[f * ch + c] = Int32(bitPattern: word)
            }
        }
        return out
    }

    /// Reads next chunk as bit-exact DoP 24-bit PCM frames (left-aligned Int32).
    public func readNextDoPFrames() async throws -> [Int32] {
        guard let planar = try await readNextDSDPlanarBlock() else { return [] }
        return DSDDecoder.packDoPFrames(planarMSBFirst: planar, markerToggle: &dopMarkerToggle)
    }

    /// High-precision FIR DSD-to-PCM fallback (decimates by 32 -> 88.2kHz for DSD64, 176.4kHz for DSD128).
    public func readNextPCMFloatFrames(gainDB: Double = 6.0) async throws -> [Float] {
        guard let planar = try await readNextDSDPlanarBlock() else { return [] }
        let ch = planar.count
        let bytesPerCh = planar[0].count
        let outFrames = bytesPerCh / 4 // 4 DSD bytes = 32 DSD bits = 1 PCM frame (decimate by 32)
        guard outFrames > 0 else { return [] }

        let linearGain = Float(pow(10.0, gainDB / 20.0))
        var out = [Float](repeating: 0, count: outFrames * ch)
        let coeffs = DSDDecoder.firCoeffs64

        for f in 0..<outFrames {
            for c in 0..<ch {
                // Shift 4 new DSD bytes into 8-byte (64-bit) sliding history
                var hist = firHistory[c]
                for i in 0..<4 { hist[i] = hist[i + 4] }
                for i in 0..<4 { hist[4 + i] = planar[c][f * 4 + i] }
                firHistory[c] = hist

                // Convolve 64 1-bit DSD samples (+1/-1) with 64-tap Blackman-sinc FIR
                var acc: Float = 0
                for byteIdx in 0..<8 {
                    let b = hist[byteIdx]
                    let baseTap = byteIdx * 8
                    for bit in 0..<8 {
                        let sample: Float = ((b & (0x80 >> bit)) != 0) ? 1.0 : -1.0
                        acc += sample * coeffs[baseTap + bit]
                    }
                }
                out[f * ch + c] = max(-1.0, min(1.0, acc * linearGain))
            }
        }
        return out
    }
}
