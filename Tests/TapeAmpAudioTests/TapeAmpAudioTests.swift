import Foundation
import Testing
import CryptoKit
import CAudioBridge
@testable import TapeAmpAudio

@Suite("TapeAmpAudio Bit-Perfect & Engine Tests")
struct TapeAmpAudioTests {

    @Test("Pure Direct True Bypass preserves 100% SHA-256 bit-identical 24-bit PCM")
    func pureDirectBypassBitExact() {
        let pipeline = DSPPipeline(config: DSPConfiguration(isPureDirectBypass: true))

        var samples = [Int32](repeating: 0, count: 4096 * 2)
        for i in 0..<samples.count {
            let s24 = Int32((i * 1987 - 4_000_000) & 0x00FF_FFFF)
            samples[i] = s24 << 8
        }
        let inputData = samples.withUnsafeBufferPointer { Data(buffer: $0) }
        let inputHash = SHA256.hash(data: inputData)

        let block = pipeline.process(
            inputData: inputData,
            inputFormat: .s32,
            frameCount: 4096,
            channels: 2,
            sourceRate: 96000,
            outputRate: 96000,
            softwareVolume: 1.0,
            replayGainLinear: 1.0
        )

        #expect(block.wasBitExactBypass)
        #expect(block.format == .s32)
        #expect(block.frameCount == 4096)
        #expect(SHA256.hash(data: block.data) == inputHash)
    }

    @Test("Lock-free SPSC ring buffer maintains byte integrity across 4M concurrent bytes")
    func lockFreeSPSCRingBufferConcurrentIntegrity() {
        let rb = pd_ring_create(65536)!
        defer { pd_ring_destroy(rb) }

        let totalBytes = 4_000_000
        let group = DispatchGroup()
        var readMismatch = false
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
                    let w = chunk.withUnsafeBufferPointer { ptr in
                        pd_ring_write(rb, ptr.baseAddress! + off, n - off)
                    }
                    off += w
                    if w == 0 { usleep(50) }
                }
                written += n
            }
            group.leave()
        }

        group.enter()
        DispatchQueue.global(qos: .userInteractive).async {
            var out = [UInt8](repeating: 0, count: 3111)
            while totalRead < totalBytes {
                let r = out.withUnsafeMutableBufferPointer { ptr in
                    pd_ring_read(rb, ptr.baseAddress!, min(out.count, totalBytes - totalRead))
                }
                if r == 0 { usleep(50); continue }
                for i in 0..<r {
                    if out[i] != UInt8((totalRead + i) & 0xFF) {
                        readMismatch = true
                        break
                    }
                }
                totalRead += r
                if readMismatch { break }
            }
            group.leave()
        }

        group.wait()
        #expect(!readMismatch)
        #expect(totalRead == totalBytes)
    }

    @Test("DoP 0x05/0xFA framing packs 16-bit DSD lossless into 24-bit PCM")
    func dopFramingLossless() {
        let leftDSD: [UInt8] = [0xAA, 0x55, 0x12, 0x34, 0xDE, 0xAD, 0xBE, 0xEF]
        let rightDSD: [UInt8] = [0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88]
        var marker: UInt8 = 0x05

        let dop = DSDDecoder.packDoPFrames(planarMSBFirst: [leftDSD, rightDSD], markerToggle: &marker)
        #expect(dop.count == 8)

        let expectedMarkers: [UInt8] = [0x05, 0xFA, 0x05, 0xFA]
        for f in 0..<4 {
            let lWord = UInt32(bitPattern: dop[f * 2])
            let rWord = UInt32(bitPattern: dop[f * 2 + 1])
            #expect(UInt8((lWord >> 24) & 0xFF) == expectedMarkers[f])
            #expect(UInt8((rWord >> 24) & 0xFF) == expectedMarkers[f])
            #expect(UInt8((lWord >> 16) & 0xFF) == leftDSD[f * 2])
            #expect(UInt8((lWord >> 8) & 0xFF) == leftDSD[f * 2 + 1])
            #expect(UInt8((rWord >> 16) & 0xFF) == rightDSD[f * 2])
            #expect(UInt8((rWord >> 8) & 0xFF) == rightDSD[f * 2 + 1])
            #expect(UInt8(lWord & 0xFF) == 0x00)
        }
    }

    @Test("Parametric EQ flat unity and extreme filter stability")
    func peqStability() {
        let eq = ParametricEQ(sampleRate: 48000, channels: 2)
        eq.configure(bands: PEQPreset.flat.bands, preampDB: 0, sampleRate: 48000, channels: 2)
        #expect(!eq.hasActiveAdjustment)
        #expect(abs(eq.magnitudeDB(atFrequency: 1000)) < 0.001)

        let extremeBands = [
            PEQBand(id: 0, type: .lowShelf, frequency: 30, gainDB: 12, q: 0.5),
            PEQBand(id: 1, type: .peak, frequency: 1000, gainDB: -12, q: 12.0),
            PEQBand(id: 2, type: .highShelf, frequency: 16000, gainDB: 10, q: 0.7)
        ]
        eq.configure(bands: extremeBands, preampDB: -6, sampleRate: 96000, channels: 2)
        var samples = (0..<2048).map { Float(sin(Double($0) * 0.1)) * 0.5 }
        eq.processInterleaved(&samples, frameCount: 1024)
        #expect(samples.allSatisfy { $0.isFinite && abs($0) <= 1.0 })
    }

    @Test("libsoxr VHQ resampler 44.1kHz -> 96kHz")
    func soxrResampler() {
        let r = pd_soxr_create(44100, 96000, 2, false)!
        defer { pd_soxr_destroy(r) }

        let inFrames = 4410
        var input = [Float](repeating: 0, count: inFrames * 2)
        for i in 0..<inFrames {
            let v = Float(sin(2.0 * .pi * 1000.0 * Double(i) / 44100.0) * 0.5)
            input[i * 2] = v
            input[i * 2 + 1] = v
        }
        var output = [Float](repeating: 0, count: 12000 * 2)
        var consumed = 0
        let produced = input.withUnsafeBufferPointer { ip in
            output.withUnsafeMutableBufferPointer { op in
                pd_soxr_process_f32(r, ip.baseAddress, inFrames, op.baseAddress!, 12000, &consumed)
            }
        }
        #expect(produced > 8000)
        #expect(output.prefix(Int(produced) * 2).allSatisfy { $0.isFinite })
    }

    @Test("EarPods 1x/2x/3x inline remote multi-click state machine & deduplication")
    func earPodsMultiClick() async throws {
        let queue = DispatchQueue(label: "test.earpods")
        let lock = NSLock()
        var actions: [RemoteMediaAction] = []

        let recognizer = MultiClickGestureRecognizer(clickWindowSeconds: 0.18, isMultiClickEnabled: true, queue: queue) { action in
            lock.withLock { actions.append(action) }
        }

        // 1. Single click -> Play/Pause
        recognizer.handlePlayPausePulse()
        try await Task.sleep(nanoseconds: 280_000_000)
        #expect(lock.withLock { actions.last } == .togglePlayPause)

        // 2. Double click -> Next Track
        recognizer.handlePlayPausePulse()
        recognizer.handlePlayPausePulse()
        try await Task.sleep(nanoseconds: 280_000_000)
        #expect(lock.withLock { actions.last } == .nextTrack)

        // 3. Triple click -> Previous Track (immediate!)
        recognizer.handlePlayPausePulse()
        recognizer.handlePlayPausePulse()
        recognizer.handlePlayPausePulse()
        try await Task.sleep(nanoseconds: 60_000_000)
        #expect(lock.withLock { actions.last } == .previousTrack)

        // 4. Native nextTrack cancels pending single click (zero double trigger!)
        recognizer.handlePlayPausePulse()
        recognizer.handleNativeCommand(.nextTrack)
        try await Task.sleep(nanoseconds: 260_000_000)
        let finalActions = lock.withLock { actions }
        #expect(finalActions.count == 4)
        #expect(finalActions.last == .nextTrack)
    }
}
