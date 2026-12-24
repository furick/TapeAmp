import SwiftUI
import TapeAmpAudio
import TapeAmpLibrary

// ============================================================================
// 1. HiFi Studio: Illuminated Dual Analog VU Meter (McIntosh Blue Backlit)
// ============================================================================

public enum AnalogVUDialStyle: Sendable {
    case compact
    case standard
    case flagship
}

public struct DualAnalogVUMeterView: View {
    public let leftLevel: Float
    public let rightLevel: Float
    public var compact: Bool = false
    public var style: AnalogVUDialStyle? = nil

    public init(
        leftLevel: Float,
        rightLevel: Float,
        compact: Bool = false,
        style: AnalogVUDialStyle? = nil
    ) {
        self.leftLevel = leftLevel
        self.rightLevel = rightLevel
        self.compact = compact
        self.style = style
    }

    private var resolvedStyle: AnalogVUDialStyle {
        style ?? (compact ? .compact : .standard)
    }

    public var body: some View {
        let s = resolvedStyle
        HStack(spacing: s == .compact ? 8 : (s == .flagship ? 14 : 12)) {
            SingleAnalogVUDialView(channelLabel: "L · CH1", level: leftLevel, style: s)
            SingleAnalogVUDialView(channelLabel: "R · CH2", level: rightLevel, style: s)
        }
    }
}

/// High-precision backlit McIntosh-blue Analog VU Meter dial (supports compact, standard & flagship oversized Pre-Amp).
public struct SingleAnalogVUDialView: View {
    public let channelLabel: String
    public let level: Float
    public var style: AnalogVUDialStyle = .standard

    public init(channelLabel: String, level: Float, style: AnalogVUDialStyle = .standard) {
        self.channelLabel = channelLabel
        self.level = level
        self.style = style
    }

    private var dialWidth: CGFloat {
        switch style {
        case .compact: return 105
        case .standard: return 148
        case .flagship: return 232
        }
    }

    private var dialHeight: CGFloat {
        switch style {
        case .compact: return 44
        case .standard: return 62
        case .flagship: return 112
        }
    }

    public var body: some View {
        let isCompact = (style == .compact)
        let isFlagship = (style == .flagship)

        Canvas { ctx, size in
            let rect = CGRect(origin: .zero, size: size)
            let cornerR: CGFloat = isFlagship ? 9 : 6
            let rounded = Path(roundedRect: rect.insetBy(dx: 1, dy: 1), cornerRadius: cornerR)

            // Backlit McIntosh ocean-blue radial + linear illumination
            ctx.fill(rounded, with: .linearGradient(
                Gradient(colors: [
                    Color(red: 0.04, green: 0.14, blue: 0.27),
                    Color(red: 0.08, green: 0.30, blue: 0.50),
                    Color(red: 0.05, green: 0.21, blue: 0.38),
                    Color(red: 0.03, green: 0.11, blue: 0.22)
                ]),
                startPoint: CGPoint(x: size.width * 0.5, y: 0),
                endPoint: CGPoint(x: size.width * 0.5, y: size.height)
            ))

            if isFlagship {
                // Soft top backlight bulb bloom
                let bloomCenter = CGPoint(x: size.width * 0.5, y: size.height * 0.12)
                ctx.fill(rounded, with: .radialGradient(
                    Gradient(colors: [
                        Color(red: 0.35, green: 0.78, blue: 1.0).opacity(0.24),
                        Color.clear
                    ]),
                    center: bloomCenter,
                    startRadius: 4,
                    endRadius: size.width * 0.62
                ))
            }

            ctx.stroke(rounded, with: .color(Color.white.opacity(isFlagship ? 0.34 : 0.28)), lineWidth: isFlagship ? 1.3 : 1.0)

            let pivot = CGPoint(x: size.width * 0.5, y: size.height * (isFlagship ? 1.16 : 1.18))
            let radius = min(size.width * 0.56, size.height * (isFlagship ? 0.90 : 0.96))
            let startAngle = -132.0 * Double.pi / 180.0
            let endAngle = -48.0 * Double.pi / 180.0

            // Draw dB arc scale (ice-cyan up to 0dB, crimson overload zone)
            let zeroFrac = 0.76
            let zeroAngle = startAngle + (endAngle - startAngle) * zeroFrac

            var normalArc = Path()
            normalArc.addArc(center: pivot, radius: radius, startAngle: .radians(startAngle), endAngle: .radians(zeroAngle), clockwise: false)
            ctx.stroke(normalArc, with: .color(Color(red: 0.58, green: 0.90, blue: 1.0)), lineWidth: isCompact ? 1.5 : (isFlagship ? 2.4 : 2.0))

            var redArc = Path()
            redArc.addArc(center: pivot, radius: radius, startAngle: .radians(zeroAngle), endAngle: .radians(endAngle), clockwise: false)
            ctx.stroke(redArc, with: .color(Color(red: 1.0, green: 0.30, blue: 0.26)), lineWidth: isCompact ? 2.0 : (isFlagship ? 3.2 : 2.8))

            // Secondary subtle inner power-wattage arc on Flagship model
            if isFlagship {
                var subArc = Path()
                subArc.addArc(center: pivot, radius: radius - 14, startAngle: .radians(startAngle + 0.04), endAngle: .radians(endAngle - 0.04), clockwise: false)
                ctx.stroke(subArc, with: .color(Color.white.opacity(0.20)), lineWidth: 0.8)
            }

            // Tick marks
            let tickCount = isFlagship ? 16 : 10
            for i in 0...tickCount {
                let t = Double(i) / Double(tickCount)
                let ang = startAngle + (endAngle - startAngle) * t
                let major = (i % 2 == 0)
                let innerR = radius - (major ? (isFlagship ? 8.5 : 6.0) : (isFlagship ? 4.5 : 3.5))
                let p0 = CGPoint(x: pivot.x + CGFloat(cos(ang)) * innerR, y: pivot.y + CGFloat(sin(ang)) * innerR)
                let p1 = CGPoint(x: pivot.x + CGFloat(cos(ang)) * (radius + (isFlagship ? 3 : 2)), y: pivot.y + CGFloat(sin(ang)) * (radius + (isFlagship ? 3 : 2)))
                var tick = Path()
                tick.move(to: p0); tick.addLine(to: p1)
                ctx.stroke(tick, with: .color(t >= zeroFrac ? Color(red: 1.0, green: 0.36, blue: 0.32) : Color.white.opacity(major ? 0.88 : 0.55)), lineWidth: major ? 1.2 : 0.8)
            }

            // Crisp dB numeric scale markers on Flagship model
            if isFlagship {
                let scaleMarks: [(String, Double)] = [
                    ("-20", 0.03), ("-10", 0.26), ("-5", 0.48), ("-3", 0.62), ("0", 0.76), ("+3", 0.96)
                ]
                for (lbl, t) in scaleMarks {
                    let ang = startAngle + (endAngle - startAngle) * t
                    let labelR = radius + 12
                    let pt = CGPoint(x: pivot.x + CGFloat(cos(ang)) * labelR, y: pivot.y + CGFloat(sin(ang)) * labelR)
                    ctx.draw(
                        Text(lbl)
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .foregroundColor(t >= zeroFrac ? Color(red: 1.0, green: 0.42, blue: 0.38) : Color(red: 0.78, green: 0.94, blue: 1.0)),
                        at: pt
                    )
                }
            }

            // Channel & VU typography
            ctx.draw(
                Text(channelLabel)
                    .font(.system(size: isCompact ? 7 : (isFlagship ? 9.5 : 8.5), weight: .bold, design: .monospaced))
                    .foregroundColor(Color.white.opacity(0.72)),
                at: CGPoint(x: size.width * (isFlagship ? 0.16 : 0.22), y: size.height * (isFlagship ? 0.16 : 0.22))
            )
            ctx.draw(
                Text("VU")
                    .font(.system(size: isCompact ? 8 : (isFlagship ? 13 : 10), weight: .heavy, design: .serif))
                    .foregroundColor(Color(red: 0.74, green: 0.94, blue: 1.0)),
                at: CGPoint(x: size.width * (isFlagship ? 0.86 : 0.82), y: size.height * (isFlagship ? 0.17 : 0.22))
            )

            // Peak overload indicator dot on flagship meter
            let clamped = Double(max(0, min(1, level)))
            if isFlagship {
                let isPeaking = clamped >= 0.78
                let ledRect = CGRect(x: size.width * 0.86 - 3.5, y: size.height * 0.82 - 3.5, width: 7, height: 7)
                ctx.fill(Path(ellipseIn: ledRect), with: .color(isPeaking ? Color(red: 1.0, green: 0.28, blue: 0.24) : Color.red.opacity(0.22)))
                if isPeaking {
                    ctx.stroke(Path(ellipseIn: ledRect.insetBy(dx: -2, dy: -2)), with: .color(Color.red.opacity(0.45)), lineWidth: 1.5)
                }
                ctx.draw(
                    Text("PEAK")
                        .font(.system(size: 7, weight: .bold, design: .monospaced))
                        .foregroundColor(isPeaking ? Color(red: 1.0, green: 0.45, blue: 0.4) : Color.white.opacity(0.35)),
                    at: CGPoint(x: size.width * 0.76, y: size.height * 0.82)
                )
                ctx.draw(
                    Text("dB OUTPUT")
                        .font(.system(size: 7.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(Color.white.opacity(0.42)),
                    at: CGPoint(x: size.width * 0.5, y: size.height * 0.66)
                )
            }

            // Deflected analog needle with warm shadow
            let needleAngle = startAngle + (endAngle - startAngle) * clamped
            let needleTip = CGPoint(
                x: pivot.x + CGFloat(cos(needleAngle)) * (radius + (isFlagship ? 5 : 3)),
                y: pivot.y + CGFloat(sin(needleAngle)) * (radius + (isFlagship ? 5 : 3))
            )
            var needle = Path()
            needle.move(to: pivot)
            needle.addLine(to: needleTip)
            ctx.stroke(needle, with: .color(Color.black.opacity(0.48)), lineWidth: isFlagship ? 3.4 : 3.0)
            ctx.stroke(needle, with: .color(Color(red: 1.0, green: 0.85, blue: 0.38)), lineWidth: isFlagship ? 1.9 : 1.6)

            // Bottom pivot cap shadow
            if isFlagship {
                let capRect = CGRect(x: size.width * 0.5 - 14, y: size.height - 9, width: 28, height: 18)
                ctx.fill(Path(ellipseIn: capRect), with: .color(Color.black.opacity(0.72)))
                ctx.stroke(Path(ellipseIn: capRect), with: .color(Color.white.opacity(0.22)), lineWidth: 0.9)

                // Subtle top glass reflection sheen
                let sheenRect = CGRect(x: 2, y: 2, width: size.width - 4, height: size.height * 0.36)
                ctx.fill(Path(roundedRect: sheenRect, cornerRadius: cornerR - 1), with: .linearGradient(
                    Gradient(colors: [Color.white.opacity(0.11), Color.clear]),
                    startPoint: CGPoint(x: size.width * 0.5, y: 2),
                    endPoint: CGPoint(x: size.width * 0.5, y: sheenRect.maxY)
                ))
            }
        }
        .frame(width: dialWidth, height: dialHeight)
    }
}

// ============================================================================
// 2. Winamp Classic Skin: Compact / Fallback Beveled Retro LCD + Spectrum Deck
// ============================================================================

public struct WinampDeckView: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject var clock: PlaybackClockStore
    public var shadeMode: Bool = false

    public init(store: TapeAmpStore, shadeMode: Bool = false) {
        self.store = store
        self.clock = store.clock
        self.shadeMode = shadeMode
    }

    public var body: some View {
        VStack(spacing: 6) {
            // Iconic Winamp Title Bar with gold/blue metallic stripes
            HStack(spacing: 6) {
                Text("TAPEAMP · WINAMP DECK")
                    .font(.system(size: 9, weight: .heavy, design: .monospaced))
                    .foregroundColor(Color(red: 0.96, green: 0.86, blue: 0.42))
                Rectangle()
                    .fill(LinearGradient(colors: [Color(red: 0.42, green: 0.50, blue: 0.68), Color(red: 0.22, green: 0.26, blue: 0.38)], startPoint: .top, endPoint: .bottom))
                    .frame(height: 5)
                if store.signalPath.purity == .bitPerfect {
                    Text("BIT-PERFECT")
                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 4)
                        .background(Color(red: 0.08, green: 0.96, blue: 0.36).opacity(0.2))
                        .foregroundColor(Color(red: 0.08, green: 0.96, blue: 0.36))
                }
                if shadeMode {
                    Button(action: { store.onToggleMiniPlayer?() }) {
                        Image(systemName: "pip.exit")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundColor(Color(red: 0.96, green: 0.86, blue: 0.42))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.white.opacity(0.12))
                            .cornerRadius(3)
                    }
                    .buttonStyle(.plain)
                    .help("还原主窗口 (⌘⇧M)")
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 5)

            if shadeMode {
                winampShadeRow
            } else {
                winampFullDeckBody
            }
        }
        .padding(.bottom, 8)
        .background(
            LinearGradient(
                colors: [Color(red: 0.20, green: 0.22, blue: 0.28), Color(red: 0.11, green: 0.12, blue: 0.16)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(Color(red: 0.48, green: 0.52, blue: 0.64), lineWidth: 1.2)
        )
        .cornerRadius(4)
    }

    private var winampShadeRow: some View {
        HStack(spacing: 8) {
            Text(formatClock(clock.currentTime))
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundColor(Color(red: 0.08, green: 0.96, blue: 0.36))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.black)
                .cornerRadius(2)

            Text(store.currentTrack.map { "\($0.artist) - \($0.title)" } ?? "TAPEAMP READY")
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundColor(Color(red: 0.08, green: 0.96, blue: 0.36))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Color.black)
                .cornerRadius(2)

            winampTransportButtons(compact: true)
        }
        .padding(.horizontal, 8)
    }

    private var winampFullDeckBody: some View {
        VStack(spacing: 7) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Circle()
                            .fill(store.playbackState == .playing ? Color(red: 0.08, green: 0.96, blue: 0.36) : Color.orange)
                            .frame(width: 7, height: 7)
                        Text(formatClock(clock.currentTime))
                            .font(.system(size: 20, weight: .bold, design: .monospaced))
                            .foregroundColor(Color(red: 0.08, green: 0.96, blue: 0.36))
                    }
                    WinampSpectrumCanvas(
                        bands: clock.meterSnapshot.spectrumBands,
                        peaks: clock.meterSnapshot.spectrumPeaks
                    )
                    .frame(width: 126, height: 26)
                }
                .padding(6)
                .background(Color.black)
                .overlay(Rectangle().stroke(Color(red: 0.32, green: 0.35, blue: 0.44), lineWidth: 1))

                VStack(alignment: .leading, spacing: 5) {
                    Text(marqueeText)
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(Color(red: 0.08, green: 0.96, blue: 0.36))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .background(Color.black)
                        .overlay(Rectangle().stroke(Color(red: 0.30, green: 0.34, blue: 0.42), lineWidth: 1))

                    HStack(spacing: 6) {
                        winampPill(kbpsText)
                        winampPill(khzText)
                        winampPill(bitDepthText)
                        Spacer()
                        Text("STEREO")
                            .font(.system(size: 9, weight: .heavy, design: .monospaced))
                            .foregroundColor(Color(red: 0.08, green: 0.96, blue: 0.36))
                    }

                    Slider(
                        value: Binding(
                            get: { clock.duration > 0 ? clock.currentTime / clock.duration : 0 },
                            set: { store.seek(to: $0 * clock.duration) }
                        ),
                        in: 0...1
                    )
                    .tint(Color(red: 0.96, green: 0.78, blue: 0.14))
                    .controlSize(.mini)
                }
            }
            .padding(.horizontal, 8)

            HStack(spacing: 8) {
                winampTransportButtons(compact: false)
                Spacer()
                Button(action: { store.togglePureDirectBypass() }) {
                    Text(store.dspConfig.isPureDirectBypass ? "DIRECT" : "EQ ON")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(store.dspConfig.isPureDirectBypass ? Color(red: 0.08, green: 0.96, blue: 0.36).opacity(0.22) : Color.orange.opacity(0.25))
                        .foregroundColor(store.dspConfig.isPureDirectBypass ? Color(red: 0.08, green: 0.96, blue: 0.36) : Color.orange)
                        .overlay(Rectangle().stroke(Color.white.opacity(0.25), lineWidth: 0.8))
                }
                .buttonStyle(.plain)

                Button(action: { store.showAudioSettingsSheet = true }) {
                    Text("EQ / DAC")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(Color(red: 0.25, green: 0.28, blue: 0.36))
                        .foregroundColor(.white)
                        .overlay(Rectangle().stroke(Color.white.opacity(0.25), lineWidth: 0.8))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 8)
        }
    }

    private func winampTransportButtons(compact: Bool) -> some View {
        HStack(spacing: 3) {
            bevelBtn("backward.end.fill", compact: compact) { store.playPreviousTrack() }
            bevelBtn("play.fill", compact: compact) {
                if store.playbackState != .playing { store.togglePlayPause() }
            }
            bevelBtn("pause.fill", compact: compact) {
                if store.playbackState == .playing { store.togglePlayPause() }
            }
            bevelBtn("stop.fill", compact: compact) { store.audioEngine.stop() }
            bevelBtn("forward.end.fill", compact: compact) { store.playNextTrack() }
        }
    }

    private func bevelBtn(_ symbol: String, compact: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: compact ? 9 : 11, weight: .bold))
                .foregroundColor(Color(red: 0.86, green: 0.94, blue: 0.98))
                .frame(width: compact ? 22 : 28, height: compact ? 18 : 22)
                .background(
                    LinearGradient(
                        colors: [Color(red: 0.36, green: 0.40, blue: 0.48), Color(red: 0.18, green: 0.20, blue: 0.26)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(Rectangle().stroke(Color.white.opacity(0.32), lineWidth: 0.8))
        }
        .buttonStyle(.plain)
    }

    private func winampPill(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .bold, design: .monospaced))
            .foregroundColor(Color(red: 0.08, green: 0.96, blue: 0.36))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(Color.black)
            .overlay(Rectangle().stroke(Color(red: 0.30, green: 0.34, blue: 0.42), lineWidth: 0.8))
    }

    private var marqueeText: String {
        guard let t = store.currentTrack else { return "*** TAPEAMP LOSSLESS AUDIO ENGINE ***" }
        return "\(t.artist) - \(t.title)  [\(t.album)]  (\(formatClock(clock.duration)))"
    }

    private var kbpsText: String {
        let br = store.currentStreamFormat?.bitrate ?? store.currentTrack?.bitrate ?? 0
        return br > 0 ? "\(br / 1000) kbps" : "LOSSLESS"
    }

    private var khzText: String {
        let sr = store.currentStreamFormat?.sampleRate ?? store.currentTrack?.sampleRate ?? 44100
        return sr % 1000 == 0 ? "\(sr / 1000) kHz" : String(format: "%.1f kHz", Double(sr) / 1000.0)
    }

    private var bitDepthText: String {
        let bd = store.currentStreamFormat?.bitsPerSample ?? store.currentTrack?.bitDepth ?? 16
        return "\(bd)-BIT"
    }
}

public struct WinampSpectrumCanvas: View {
    public let bands: [Float]
    public let peaks: [Float]

    public var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
            let barCount = min(24, bands.count)
            guard barCount > 0 else { return }
            let spacing: CGFloat = 1.5
            let barW = (size.width - CGFloat(barCount - 1) * spacing) / CGFloat(barCount)

            for i in 0..<barCount {
                let x = CGFloat(i) * (barW + spacing)
                let val = CGFloat(max(0, min(1, bands[i])))
                let barH = max(1, val * size.height)
                let rect = CGRect(x: x, y: size.height - barH, width: barW, height: barH)
                ctx.fill(Path(rect), with: .linearGradient(
                    Gradient(colors: [
                        Color(red: 1.0, green: 0.22, blue: 0.16),
                        Color(red: 0.98, green: 0.86, blue: 0.12),
                        Color(red: 0.08, green: 0.96, blue: 0.36)
                    ]),
                    startPoint: CGPoint(x: x, y: 0),
                    endPoint: CGPoint(x: x, y: size.height)
                ))

                if i < peaks.count {
                    let pk = CGFloat(max(0, min(1, peaks[i])))
                    let pkY = max(0, size.height - pk * size.height - 1.5)
                    ctx.fill(Path(CGRect(x: x, y: pkY, width: barW, height: 1.8)), with: .color(.white))
                }
            }
        }
    }
}

public func formatClock(_ seconds: Double) -> String {
    guard seconds.isFinite && seconds >= 0 else { return "00:00" }
    let total = Int(seconds)
    let m = total / 60
    let s = total % 60
    return String(format: "%02d:%02d", m, s)
}
