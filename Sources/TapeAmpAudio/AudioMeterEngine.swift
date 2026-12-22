import Foundation
import Accelerate

public struct AudioMeterSnapshot: Sendable, Equatable {
    public let leftRMS: Float          // 0.0 ... 1.0 normalized VU deflection
    public let rightRMS: Float         // 0.0 ... 1.0 normalized VU deflection
    public let leftPeak: Float         // 0.0 ... 1.0 instantaneous peak
    public let rightPeak: Float        // 0.0 ... 1.0 instantaneous peak
    public let leftDB: Float           // -60 ... 0 dBFS
    public let rightDB: Float          // -60 ... 0 dBFS
    public let spectrumBands: [Float]  // 32 logarithmic bands (0.0 ... 1.0)
    public let spectrumPeaks: [Float]  // 32 falling peak-hold dots (0.0 ... 1.0)
    public let bassEnergy: Float       // 0.0 ... 1.0 low-end groove energy (20-180 Hz)
    public let kickImpulse: Float      // 0.0 ... 1.0 transient kick-drum onset pulse
    public let highEnergy: Float       // 0.0 ... 1.0 vocal/cymbal shimmer energy (2-12 kHz)

    public static let silent = AudioMeterSnapshot(
        leftRMS: 0,
        rightRMS: 0,
        leftPeak: 0,
        rightPeak: 0,
        leftDB: -60,
        rightDB: -60,
        spectrumBands: [Float](repeating: 0, count: 32),
        spectrumPeaks: [Float](repeating: 0, count: 32),
        bassEnergy: 0,
        kickImpulse: 0,
        highEnergy: 0
    )
}

/// Zero-mutation read-only audio metering & FFT spectrum analyzer powered by Apple Accelerate (vDSP).
/// Automatically sleeps at 0% CPU when main window is closed or the active skin hides meters.
public final class AudioMeterEngine: @unchecked Sendable {
    private let lock = NSLock()
    private var _isEnabled: Bool = false
    private var snapshot: AudioMeterSnapshot = .silent

    private let fftSize = 1024
    private let log2n: vDSP_Length = 10
    private var fftSetup: FFTSetup?
    private var hannWindow: [Float]
    private var monoRing: [Float]
    private var monoWriteIdx: Int = 0

    // Smoothed analog VU ballistics & falling peak dots
    private var vuLeft: Float = 0
    private var vuRight: Float = 0
    private var smoothBands = [Float](repeating: 0, count: 32)
    private var peakDots = [Float](repeating: 0, count: 32)
    private var bassEMA: Float = 0
    private var kickPulse: Float = 0
    private var lastComputeTime: CFAbsoluteTime = 0

    public init() {
        self.fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))
        self.hannWindow = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&self.hannWindow, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))
        self.monoRing = [Float](repeating: 0, count: fftSize)
    }

    deinit {
        if let setup = fftSetup {
            vDSP_destroy_fftsetup(setup)
        }
    }

    public var isEnabled: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _isEnabled
        }
        set {
            lock.lock()
            _isEnabled = newValue
            if !newValue {
                snapshot = .silent
                vuLeft = 0
                vuRight = 0
                smoothBands = [Float](repeating: 0, count: 32)
                peakDots = [Float](repeating: 0, count: 32)
                bassEMA = 0
                kickPulse = 0
            }
            lock.unlock()
        }
    }

    public func latestSnapshot() -> AudioMeterSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return snapshot
    }

    public func reset() {
        lock.lock()
        snapshot = .silent
        vuLeft = 0
        vuRight = 0
        smoothBands = [Float](repeating: 0, count: 32)
        peakDots = [Float](repeating: 0, count: 32)
        lock.unlock()
    }

    /// Read-only tap invoked from decode/feeder thread (never mutates output buffer, never blocks RT audio thread).
    public func ingestReadOnly(data: Data, format: AudioSampleFormat, frameCount: Int, channels: Int) {
        guard frameCount > 0, channels > 0, format != .dop24 else { return }

        lock.lock()
        guard _isEnabled else {
            lock.unlock()
            return
        }
        let now = CFAbsoluteTimeGetCurrent()
        // Throttle heavy FFT math to ~45-60Hz max to keep CPU tiny
        let shouldComputeFFT = (now - lastComputeTime) >= 0.016
        lock.unlock()
        guard shouldComputeFFT else { return }

        let sampleCount = min(frameCount, fftSize)
        var left = [Float](repeating: 0, count: sampleCount)
        var right = [Float](repeating: 0, count: sampleCount)

        data.withUnsafeBytes { raw in
            switch format {
            case .s16:
                let ptr = raw.bindMemory(to: Int16.self)
                let scale: Float = 1.0 / 32768.0
                for i in 0..<sampleCount {
                    let l = Float(ptr[i * channels]) * scale
                    let r = channels > 1 ? Float(ptr[i * channels + 1]) * scale : l
                    left[i] = l
                    right[i] = r
                }
            case .s32:
                let ptr = raw.bindMemory(to: Int32.self)
                let scale: Float = 1.0 / 2147483648.0
                for i in 0..<sampleCount {
                    let l = Float(ptr[i * channels]) * scale
                    let r = channels > 1 ? Float(ptr[i * channels + 1]) * scale : l
                    left[i] = l
                    right[i] = r
                }
            case .f32:
                let ptr = raw.bindMemory(to: Float.self)
                for i in 0..<sampleCount {
                    let l = ptr[i * channels]
                    let r = channels > 1 ? ptr[i * channels + 1] : l
                    left[i] = l
                    right[i] = r
                }
            case .f64:
                let ptr = raw.bindMemory(to: Double.self)
                for i in 0..<sampleCount {
                    let l = Float(ptr[i * channels])
                    let r = channels > 1 ? Float(ptr[i * channels + 1]) : l
                    left[i] = l
                    right[i] = r
                }
            case .dop24:
                return
            }
        }

        // Stereo RMS & Peak via vDSP
        var lRMS: Float = 0
        var rRMS: Float = 0
        var lPeak: Float = 0
        var rPeak: Float = 0
        vDSP_rmsqv(left, 1, &lRMS, vDSP_Length(sampleCount))
        vDSP_rmsqv(right, 1, &rRMS, vDSP_Length(sampleCount))
        vDSP_maxmgv(left, 1, &lPeak, vDSP_Length(sampleCount))
        vDSP_maxmgv(right, 1, &rPeak, vDSP_Length(sampleCount))

        let lDB = max(-60.0, 20.0 * log10(max(1e-6, lRMS)))
        let rDB = max(-60.0, 20.0 * log10(max(1e-6, rRMS)))

        // Map -48dB..0dB onto analog VU needle deflection 0..1 with realistic inertia
        let targetVUL = max(0, min(1, (lDB + 48.0) / 48.0))
        let targetVUR = max(0, min(1, (rDB + 48.0) / 48.0))

        lock.lock()
        // Update mono ring for FFT
        for i in 0..<sampleCount {
            monoRing[monoWriteIdx] = 0.5 * (left[i] + right[i])
            monoWriteIdx = (monoWriteIdx + 1) % fftSize
        }

        // Analog VU ballistics: brisk attack (0.38), warm decay (0.14)
        vuLeft = targetVUL > vuLeft ? (vuLeft + (targetVUL - vuLeft) * 0.38) : (vuLeft + (targetVUL - vuLeft) * 0.14)
        vuRight = targetVUR > vuRight ? (vuRight + (targetVUR - vuRight) * 0.38) : (vuRight + (targetVUR - vuRight) * 0.14)

        let bands = computeLogSpectrumLocked()
        for i in 0..<32 {
            let b = bands[i]
            smoothBands[i] = b > smoothBands[i] ? (smoothBands[i] * 0.3 + b * 0.7) : (smoothBands[i] * 0.72 + b * 0.28)
            if smoothBands[i] >= peakDots[i] {
                peakDots[i] = smoothBands[i]
            } else {
                peakDots[i] = max(0, peakDots[i] - 0.022)
            }
        }

        // Zero-cost musical beat/groove estimation from the already-computed 32-band FFT
        let bass = (smoothBands[0] + smoothBands[1] + smoothBands[2] + smoothBands[3] + smoothBands[4] + smoothBands[5]) / 6.0
        let onset = max(0, (bass - bassEMA) * 3.0)
        bassEMA = bassEMA * 0.85 + bass * 0.15
        kickPulse = max(min(1.0, onset), kickPulse * 0.84)
        let highs = (smoothBands[18] + smoothBands[20] + smoothBands[22] + smoothBands[24] + smoothBands[26] + smoothBands[28]) / 6.0

        snapshot = AudioMeterSnapshot(
            leftRMS: vuLeft,
            rightRMS: vuRight,
            leftPeak: min(1.0, lPeak),
            rightPeak: min(1.0, rPeak),
            leftDB: lDB,
            rightDB: rDB,
            spectrumBands: smoothBands,
            spectrumPeaks: peakDots,
            bassEnergy: min(1.0, max(0, bass)),
            kickImpulse: min(1.0, max(0, kickPulse)),
            highEnergy: min(1.0, max(0, highs))
        )
        lastComputeTime = now
        lock.unlock()
    }

    private func computeLogSpectrumLocked() -> [Float] {
        guard let setup = fftSetup else { return [Float](repeating: 0, count: 32) }
        var windowed = [Float](repeating: 0, count: fftSize)
        for i in 0..<fftSize {
            windowed[i] = monoRing[(monoWriteIdx + i) % fftSize] * hannWindow[i]
        }

        let halfN = fftSize / 2
        var real = [Float](repeating: 0, count: halfN)
        var imag = [Float](repeating: 0, count: halfN)
        var mags = [Float](repeating: 0, count: halfN)

        real.withUnsafeMutableBufferPointer { rBuf in
            imag.withUnsafeMutableBufferPointer { iBuf in
                var split = DSPSplitComplex(realp: rBuf.baseAddress!, imagp: iBuf.baseAddress!)
                windowed.withUnsafeBytes { raw in
                    let complexPtr = raw.bindMemory(to: DSPComplex.self)
                    vDSP_ctoz(complexPtr.baseAddress!, 2, &split, 1, vDSP_Length(halfN))
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &mags, 1, vDSP_Length(halfN))
            }
        }

        // Group 512 FFT bins logarithmically into 32 perceptual bands
        var bands = [Float](repeating: 0, count: 32)
        let minBin: Double = 1
        let maxBin = Double(halfN - 1)
        for b in 0..<32 {
            let f0 = minBin * pow(maxBin / minBin, Double(b) / 32.0)
            let f1 = minBin * pow(maxBin / minBin, Double(b + 1) / 32.0)
            let start = max(1, Int(floor(f0)))
            let end = max(start + 1, min(halfN, Int(ceil(f1))))
            var sum: Float = 0
            for k in start..<end { sum += mags[k] }
            let avg = sum / Float(end - start)
            let db = 10.0 * log10(max(1e-10, avg)) - 22.0
            bands[b] = max(0, min(1, (db + 55.0) / 55.0))
        }
        return bands
    }
}
