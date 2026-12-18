import SwiftUI
import TapeAmpAudio
import TapeAmpLibrary

// ============================================================================
// 1. HiFi Studio: Illuminated Dual Analog VU Meter (McIntosh / Warm Amber)
// ============================================================================

public struct DualAnalogVUMeterView: View {
    public let leftLevel: Float
    public let rightLevel: Float
    public var compact: Bool = false

    public init(leftLevel: Float, rightLevel: Float, compact: Bool = false) {
        self.leftLevel = leftLevel
        self.rightLevel = rightLevel
        self.compact = compact
    }

    public var body: some View {
        HStack(spacing: compact ? 8 : 12) {
            SingleVUDial(channelLabel: "L · CH1", level: leftLevel, compact: compact)
            SingleVUDial(channelLabel: "R · CH2", level: rightLevel, compact: compact)
        }
    }
}

private struct SingleVUDial: View {
    let channelLabel: String
    let level: Float
    let compact: Bool

    var body: some View {
        Canvas { ctx, size in
            let rect = CGRect(origin: .zero, size: size)
            let rounded = Path(roundedRect: rect.insetBy(dx: 1, dy: 1), cornerRadius: 6)

            // Backlit McIntosh blue / warm vintage meter dial face
            ctx.fill(rounded, with: .linearGradient(
                Gradient(colors: [
                    Color(red: 0.05, green: 0.16, blue: 0.28),
                    Color(red: 0.08, green: 0.28, blue: 0.45),
                    Color(red: 0.04, green: 0.13, blue: 0.24)
                ]),
                startPoint: .zero,
                endPoint: CGPoint(x: size.width, y: size.height)
            ))
            ctx.stroke(rounded, with: .color(Color.white.opacity(0.28)), lineWidth: 1)

            let pivot = CGPoint(x: size.width * 0.5, y: size.height * 1.18)
            let radius = min(size.width * 0.62, size.height * 0.96)
            let startAngle = -132.0 * Double.pi / 180.0
            let endAngle = -48.0 * Double.pi / 180.0

            // Draw dB arc scale (green/cyan up to 0dB, red overload zone)
            let zeroFrac = 0.76
            let zeroAngle = startAngle + (endAngle - startAngle) * zeroFrac

            var normalArc = Path()
            normalArc.addArc(center: pivot, radius: radius, startAngle: .radians(startAngle), endAngle: .radians(zeroAngle), clockwise: false)
            ctx.stroke(normalArc, with: .color(Color(red: 0.55, green: 0.88, blue: 1.0)), lineWidth: compact ? 1.5 : 2.0)

            var redArc = Path()
            redArc.addArc(center: pivot, radius: radius, startAngle: .radians(zeroAngle), endAngle: .radians(endAngle), clockwise: false)
            ctx.stroke(redArc, with: .color(Color(red: 1.0, green: 0.30, blue: 0.26)), lineWidth: compact ? 2.0 : 2.8)

            // Tick marks
            for i in 0...10 {
                let t = Double(i) / 10.0
                let ang = startAngle + (endAngle - startAngle) * t
                let innerR = radius - (i % 2 == 0 ? 6 : 3.5)
                let p0 = CGPoint(x: pivot.x + CGFloat(cos(ang)) * innerR, y: pivot.y + CGFloat(sin(ang)) * innerR)
                let p1 = CGPoint(x: pivot.x + CGFloat(cos(ang)) * (radius + 2), y: pivot.y + CGFloat(sin(ang)) * (radius + 2))
                var tick = Path()
                tick.move(to: p0); tick.addLine(to: p1)
                ctx.stroke(tick, with: .color(t >= zeroFrac ? Color.red.opacity(0.9) : Color.white.opacity(0.75)), lineWidth: 1)
            }

            // Channel & VU text
            ctx.draw(Text(channelLabel).font(.system(size: compact ? 7 : 8.5, weight: .bold, design: .monospaced)).foregroundColor(Color.white.opacity(0.65)), at: CGPoint(x: size.width * 0.22, y: size.height * 0.22))
            ctx.draw(Text("VU").font(.system(size: compact ? 8 : 10, weight: .heavy, design: .serif)).foregroundColor(Color(red: 0.72, green: 0.92, blue: 1.0)), at: CGPoint(x: size.width * 0.82, y: size.height * 0.22))

            // Deflected analog needle with warm shadow
            let clamped = Double(max(0, min(1, level)))
            let needleAngle = startAngle + (endAngle - startAngle) * clamped
            let needleTip = CGPoint(
                x: pivot.x + CGFloat(cos(needleAngle)) * (radius + 3),
                y: pivot.y + CGFloat(sin(needleAngle)) * (radius + 3)
            )
            var needle = Path()
            needle.move(to: pivot)
            needle.addLine(to: needleTip)
            ctx.stroke(needle, with: .color(Color.black.opacity(0.45)), lineWidth: 3.0)
            ctx.stroke(needle, with: .color(Color(red: 1.0, green: 0.84, blue: 0.36)), lineWidth: 1.6)
        }
        .frame(width: compact ? 105 : 148, height: compact ? 44 : 62)
    }
}

// ============================================================================
// 2. Winamp Classic Skin: Iconic Beveled Retro LCD + 32-Band Spectrum Deck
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
                // Left LCD Box: Playback icon + Digital Clock + Real-Time 32-Band Spectrum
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

                // Right LCD Box: Marquee Track Title + kHz / kbps / STEREO LCD Pills + Volume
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

                    // Retro Seek Bar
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

            // Bottom Row: Chunky Beveled Winamp Transport Buttons + EQ / DSP / MINI Triggers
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

// ============================================================================
// 3. Signature Cassette Tape Deck Skin (Spinning Reels + Physical Spool Transfer!)
// ============================================================================

public struct CassetteTapeDeckView: View {
    @ObservedObject var store: TapeAmpStore
    @ObservedObject var clock: PlaybackClockStore
    public var compact: Bool = false

    public init(store: TapeAmpStore, compact: Bool = false) {
        self.store = store
        self.clock = store.clock
        self.compact = compact
    }

    private var progress: Double {
        guard clock.duration > 0 else { return 0 }
        return max(0, min(1, clock.currentTime / clock.duration))
    }

    public var body: some View {
        VStack(spacing: compact ? 8 : 10) {
            // Animated Translucent Cassette Shell (TimelineView only animates when playing!)
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: store.playbackState != .playing)) { timeline in
                let angle = store.playbackState == .playing
                    ? timeline.date.timeIntervalSinceReferenceDate * 2.4
                    : 0.0
                ZStack {
                    CassetteShellCanvas(
                        progress: progress,
                        spinRadians: angle,
                        isPlaying: store.playbackState == .playing,
                        trackTitle: store.currentTrack?.title ?? "INSERT HI-RES CASSETTE",
                        artistName: store.currentTrack?.artist ?? "TAPEAMP WALKMAN",
                        tapeGradeBadge: tapeGradeBadge,
                        compact: compact
                    )
                    // Small album art decal on left of cassette sticker
                    if let img = store.currentArtworkImage {
                        HStack {
                            Image(nsImage: img)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: compact ? 28 : 38, height: compact ? 28 : 38)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.black.opacity(0.35), lineWidth: 1))
                                .padding(.leading, compact ? 18 : 26)
                                .padding(.bottom, compact ? 42 : 66)
                            Spacer()
                        }
                    }
                }
                .frame(height: compact ? 122 : 178)
            }

            // Warm Amber/Teal Peak LED Meter Strip + Progress Counter
            HStack(spacing: 10) {
                Text(formatClock(clock.currentTime))
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(Color(red: 0.95, green: 0.56, blue: 0.24))

                CassetteLEDMeterStrip(left: clock.meterSnapshot.leftRMS, right: clock.meterSnapshot.rightRMS)
                    .frame(height: 10)

                Text(formatClock(clock.duration))
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(Color(red: 0.67, green: 0.63, blue: 0.58))
            }
            .padding(.horizontal, 12)

            // Tactile Mechanical Deck Controls
            HStack(spacing: compact ? 6 : 10) {
                deckMechanicalButton("backward.fill", label: "REW", active: false) { store.playPreviousTrack() }
                deckMechanicalButton(store.playbackState == .playing ? "pause.fill" : "play.fill", label: store.playbackState == .playing ? "PAUSE" : "PLAY", active: store.playbackState == .playing) {
                    store.togglePlayPause()
                }
                deckMechanicalButton("stop.fill", label: "STOP", active: false) { store.audioEngine.stop() }
                deckMechanicalButton("forward.fill", label: "FF", active: false) { store.playNextTrack() }

                if !compact {
                    Spacer()
                    if let track = store.currentTrack {
                        Button(action: { store.toggleFavorite(for: track) }) {
                            Image(systemName: track.isFavorite ? "heart.fill" : "heart")
                                .foregroundColor(track.isFavorite ? .red : Color(red: 0.78, green: 0.74, blue: 0.68))
                        }
                        .buttonStyle(.plain)
                    }
                    Button(action: { store.showAudioSettingsSheet = true }) {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(store.signalPath.purity == .bitPerfect ? Color(red: 0.25, green: 0.88, blue: 0.72) : Color.orange)
                                .frame(width: 6, height: 6)
                            Text(store.signalPath.purity == .bitPerfect ? "DIRECT" : "DSP")
                                .font(.system(size: 9.5, weight: .heavy, design: .monospaced))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.black.opacity(0.45))
                        .cornerRadius(4)
                        .foregroundColor(Color(red: 0.96, green: 0.93, blue: 0.88))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
        }
        .padding(.vertical, 10)
        .background(
            LinearGradient(
                colors: [Color(red: 0.18, green: 0.17, blue: 0.16), Color(red: 0.11, green: 0.10, blue: 0.095)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color(red: 0.95, green: 0.88, blue: 0.76).opacity(0.18), lineWidth: 1)
        )
        .cornerRadius(12)
    }

    private var tapeGradeBadge: String {
        if let fmt = store.currentStreamFormat {
            let grade = fmt.isHiRes ? "TYPE IV METAL" : "CrO2 CHROME"
            return "\(grade) · \(fmt.displayBadge)"
        }
        if let t = store.currentTrack {
            let grade = t.isHiRes ? "TYPE IV METAL" : "CrO2 CHROME"
            return "\(grade) · \(t.specBadge)"
        }
        return "TYPE IV METAL · 90 MIN"
    }

    private func deckMechanicalButton(_ icon: String, label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: icon)
                    .font(.system(size: compact ? 10 : 12, weight: .bold))
                Text(label)
                    .font(.system(size: 7.5, weight: .heavy, design: .monospaced))
            }
            .foregroundColor(active ? Color(red: 0.98, green: 0.50, blue: 0.22) : Color(red: 0.86, green: 0.83, blue: 0.78))
            .frame(width: compact ? 42 : 52, height: compact ? 30 : 36)
            .background(
                LinearGradient(
                    colors: active
                        ? [Color(red: 0.13, green: 0.12, blue: 0.11), Color(red: 0.22, green: 0.20, blue: 0.19)]
                        : [Color(red: 0.28, green: 0.26, blue: 0.24), Color(red: 0.17, green: 0.16, blue: 0.15)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .stroke(active ? Color(red: 0.95, green: 0.45, blue: 0.20) : Color.white.opacity(0.18), lineWidth: 1)
            )
            .cornerRadius(5)
        }
        .buttonStyle(.plain)
    }
}

/// Renders the translucent cassette shell, spinning toothed reels, and physically accurate tape spool transfer!
private struct CassetteShellCanvas: View {
    let progress: Double
    let spinRadians: Double
    let isPlaying: Bool
    let trackTitle: String
    let artistName: String
    let tapeGradeBadge: String
    let compact: Bool

    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height
            let shellRect = CGRect(x: 8, y: 4, width: w - 16, height: h - 8)
            let shellPath = Path(roundedRect: shellRect, cornerRadius: 10)

            // Smoked translucent cassette shell body
            ctx.fill(shellPath, with: .linearGradient(
                Gradient(colors: [
                    Color(red: 0.24, green: 0.23, blue: 0.22),
                    Color(red: 0.14, green: 0.135, blue: 0.13),
                    Color(red: 0.18, green: 0.175, blue: 0.17)
                ]),
                startPoint: CGPoint(x: shellRect.minX, y: shellRect.minY),
                endPoint: CGPoint(x: shellRect.maxX, y: shellRect.maxY)
            ))
            ctx.stroke(shellPath, with: .color(Color.white.opacity(0.20)), lineWidth: 1.2)

            // 4 corner metal screws
            let screwInset: CGFloat = 16
            let screwPts = [
                CGPoint(x: shellRect.minX + screwInset, y: shellRect.minY + 12),
                CGPoint(x: shellRect.maxX - screwInset, y: shellRect.minY + 12),
                CGPoint(x: shellRect.minX + screwInset, y: shellRect.maxY - 12),
                CGPoint(x: shellRect.maxX - screwInset, y: shellRect.maxY - 12)
            ]
            for pt in screwPts {
                ctx.fill(Path(ellipseIn: CGRect(x: pt.x - 3, y: pt.y - 3, width: 6, height: 6)), with: .color(Color.white.opacity(0.25)))
            }

            // Printed warm cream cassette label sticker (top half)
            let labelRect = CGRect(x: shellRect.minX + 12, y: shellRect.minY + 10, width: shellRect.width - 24, height: shellRect.height * 0.42)
            let labelPath = Path(roundedRect: labelRect, cornerRadius: 5)
            ctx.fill(labelPath, with: .color(Color(red: 0.94, green: 0.90, blue: 0.82)))
            // Classic Walkman orange + chrome stripe across bottom of label
            let stripeRect = CGRect(x: labelRect.minX, y: labelRect.maxY - 8, width: labelRect.width, height: 8)
            ctx.fill(Path(stripeRect), with: .linearGradient(
                Gradient(colors: [Color(red: 0.95, green: 0.45, blue: 0.20), Color(red: 0.22, green: 0.78, blue: 0.68)]),
                startPoint: CGPoint(x: stripeRect.minX, y: stripeRect.midY),
                endPoint: CGPoint(x: stripeRect.maxX, y: stripeRect.midY)
            ))

            // Track Title & Tape Grade Typography on Sticker
            let textX = labelRect.minX + (compact ? 46 : 60)
            ctx.draw(
                Text(trackTitle)
                    .font(.system(size: compact ? 10 : 12.5, weight: .bold, design: .rounded))
                    .foregroundColor(Color(red: 0.12, green: 0.11, blue: 0.10)),
                at: CGPoint(x: textX, y: labelRect.minY + (compact ? 11 : 15)),
                anchor: .leading
            )
            ctx.draw(
                Text(artistName)
                    .font(.system(size: compact ? 8.5 : 10, weight: .medium))
                    .foregroundColor(Color(red: 0.36, green: 0.33, blue: 0.30)),
                at: CGPoint(x: textX, y: labelRect.minY + (compact ? 23 : 30)),
                anchor: .leading
            )
            ctx.draw(
                Text(tapeGradeBadge)
                    .font(.system(size: compact ? 7.5 : 8.5, weight: .heavy, design: .monospaced))
                    .foregroundColor(Color(red: 0.80, green: 0.32, blue: 0.10)),
                at: CGPoint(x: labelRect.maxX - 8, y: labelRect.minY + (compact ? 23 : 45)),
                anchor: .trailing
            )

            // Translucent Tape Window housing the two spinning reels!
            let winY = labelRect.maxY + 6
            let winH = shellRect.height * 0.39
            let winW = min(shellRect.width - 36, 260)
            let winRect = CGRect(x: (w - winW) / 2, y: winY, width: winW, height: winH)
            let winPath = Path(roundedRect: winRect, cornerRadius: 8)
            ctx.fill(winPath, with: .color(Color.black.opacity(0.74)))
            ctx.stroke(winPath, with: .color(Color.white.opacity(0.24)), lineWidth: 1)

            // Physical constant-area magnetic tape pack radii:
            // Supply reel (left) shrinks as progress goes 0 -> 1; Take-up reel (right) grows as 0 -> 1!
            let hubR: CGFloat = compact ? 10 : 14
            let maxTapeR: CGFloat = min(winH * 0.45, compact ? 20 : 28)
            let minArea = hubR * hubR + 25
            let maxArea = maxTapeR * maxTapeR
            let leftTapeR = sqrt(maxArea - CGFloat(progress) * (maxArea - minArea))
            let rightTapeR = sqrt(minArea + CGFloat(progress) * (maxArea - minArea))

            let leftCenter = CGPoint(x: winRect.minX + winRect.width * 0.27, y: winRect.midY)
            let rightCenter = CGPoint(x: winRect.minX + winRect.width * 0.73, y: winRect.midY)

            // Draw magnetic oxide tape packs (dark chocolate/metallic sheen)
            drawTapePack(ctx: ctx, center: leftCenter, radius: leftTapeR)
            drawTapePack(ctx: ctx, center: rightCenter, radius: rightTapeR)

            // Draw taut magnetic tape strand running between bottom of both spools
            var tapeStrand = Path()
            tapeStrand.move(to: CGPoint(x: leftCenter.x, y: leftCenter.y + leftTapeR - 1))
            tapeStrand.addLine(to: CGPoint(x: rightCenter.x, y: rightCenter.y + rightTapeR - 1))
            ctx.stroke(tapeStrand, with: .color(Color(red: 0.48, green: 0.34, blue: 0.26)), lineWidth: 1.8)

            // Draw spinning white/silver 6-tooth hubs (faster when smaller radius!)
            let leftSpeedFactor = Double(maxTapeR / max(hubR, leftTapeR))
            let rightSpeedFactor = Double(maxTapeR / max(hubR, rightTapeR))
            drawReelHub(ctx: ctx, center: leftCenter, hubRadius: hubR, angle: -spinRadians * leftSpeedFactor)
            drawReelHub(ctx: ctx, center: rightCenter, hubRadius: hubR, angle: -spinRadians * rightSpeedFactor)

            // Subtle progress gauge ticks in center window
            ctx.draw(
                Text("\(Int(progress * 100))%")
                    .font(.system(size: compact ? 8 : 9, weight: .bold, design: .monospaced))
                    .foregroundColor(Color(red: 0.95, green: 0.62, blue: 0.28).opacity(0.85)),
                at: CGPoint(x: winRect.midX, y: winRect.midY)
            )
        }
    }

    private func drawTapePack(ctx: GraphicsContext, center: CGPoint, radius: CGFloat) {
        let packRect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        ctx.fill(Path(ellipseIn: packRect), with: .radialGradient(
            Gradient(colors: [
                Color(red: 0.24, green: 0.16, blue: 0.12),
                Color(red: 0.14, green: 0.09, blue: 0.07),
                Color(red: 0.28, green: 0.19, blue: 0.14)
            ]),
            center: center,
            startRadius: 4,
            endRadius: radius
        ))
        ctx.stroke(Path(ellipseIn: packRect), with: .color(Color.white.opacity(0.12)), lineWidth: 0.7)
    }

    private func drawReelHub(ctx: GraphicsContext, center: CGPoint, hubRadius: CGFloat, angle: Double) {
        let outer = CGRect(x: center.x - hubRadius, y: center.y - hubRadius, width: hubRadius * 2, height: hubRadius * 2)
        ctx.fill(Path(ellipseIn: outer), with: .color(Color(red: 0.88, green: 0.86, blue: 0.82)))
        let innerR = hubRadius * 0.56
        let inner = CGRect(x: center.x - innerR, y: center.y - innerR, width: innerR * 2, height: innerR * 2)
        ctx.fill(Path(ellipseIn: inner), with: .color(Color(red: 0.12, green: 0.11, blue: 0.11)))

        // 6 rotating spindle teeth
        for i in 0..<6 {
            let a = angle + Double(i) * (.pi / 3.0)
            let p0 = CGPoint(x: center.x + CGFloat(cos(a)) * (innerR - 1), y: center.y + CGFloat(sin(a)) * (innerR - 1))
            let p1 = CGPoint(x: center.x + CGFloat(cos(a)) * (hubRadius - 1), y: center.y + CGFloat(sin(a)) * (hubRadius - 1))
            var spoke = Path()
            spoke.move(to: p0); spoke.addLine(to: p1)
            ctx.stroke(spoke, with: .color(Color(red: 0.22, green: 0.20, blue: 0.18)), lineWidth: 2.0)
        }
    }
}

private struct CassetteLEDMeterStrip: View {
    let left: Float
    let right: Float

    var body: some View {
        Canvas { ctx, size in
            let segments = 20
            let gap: CGFloat = 2
            let segW = (size.width - CGFloat(segments - 1) * gap) / CGFloat(segments)
            let halfH = (size.height - 2) / 2

            for row in 0..<2 {
                let level = row == 0 ? left : right
                let lit = Int((max(0, min(1, level)) * Float(segments)).rounded())
                let y = row == 0 ? 0 : (halfH + 2)
                for s in 0..<segments {
                    let x = CGFloat(s) * (segW + gap)
                    let active = s < lit
                    let color: Color
                    if s >= 16 {
                        color = active ? Color(red: 1.0, green: 0.26, blue: 0.20) : Color.red.opacity(0.16)
                    } else if s >= 12 {
                        color = active ? Color(red: 0.98, green: 0.74, blue: 0.18) : Color.orange.opacity(0.16)
                    } else {
                        color = active ? Color(red: 0.25, green: 0.88, blue: 0.72) : Color.teal.opacity(0.16)
                    }
                    ctx.fill(Path(roundedRect: CGRect(x: x, y: y, width: segW, height: halfH), cornerRadius: 1), with: .color(color))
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

// ============================================================================
// 4. Full-Window Authentic Winamp Classic 3-Module Stack (Main Deck + EQ + Playlist)
// ============================================================================

public struct WinampFullWindowView: View {
    @ObservedObject var store: TapeAmpStore
    public let palette: SkinPalette
    @State private var showEQModule: Bool = true
    @State private var playlistSearch: String = ""

    private var shownTracks: [TrackRecord] {
        let base = store.playQueue.isEmpty ? store.tracks : store.playQueue
        let q = playlistSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter {
            $0.title.lowercased().contains(q)
                || $0.artist.lowercased().contains(q)
                || $0.album.lowercased().contains(q)
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Top bar with in-window Skin Switcher (⌘⇧T) + Mini Shade button
            HStack(spacing: 10) {
                Text("TAPEAMP · WINAMP CLASSIC STACK")
                    .font(.system(size: 10.5, weight: .black, design: .monospaced))
                    .foregroundColor(Color(hex: "#fbbf24"))
                Spacer()
                Button(action: { store.onToggleMiniPlayer?() }) {
                    Text("SHADE 迷你条")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.08))
                        .foregroundColor(Color(hex: "#00ff66"))
                        .cornerRadius(4)
                }
                .buttonStyle(.plain)

                Button(action: { store.showSkinPopover.toggle() }) {
                    HStack(spacing: 4) {
                        Image(systemName: "paintpalette").font(.system(size: 11))
                        Text("SKIN (⌘⇧T)").font(.system(size: 10, weight: .bold, design: .monospaced))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(store.showSkinPopover ? Color(hex: "#00ff66").opacity(0.22) : Color.white.opacity(0.08))
                    .foregroundColor(Color(hex: "#00ff66"))
                    .cornerRadius(4)
                }
                .buttonStyle(.plain)
                .popover(isPresented: $store.showSkinPopover, arrowEdge: .bottom) {
                    SkinSwitcherPopoverView(store: store, palette: palette)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 10)

            HStack(alignment: .top, spacing: 14) {
                // Left Column: Module 1 (Main Deck) + Module 2 (Collapsible 10-Band EQ)
                VStack(spacing: 10) {
                    WinampDeckView(store: store, shadeMode: false)

                    // Module 2: Classic 10-Band Graphic Equalizer
                    VStack(spacing: 8) {
                        HStack {
                            Text("WINAMP EQUALIZER · 10-BAND")
                                .font(.system(size: 9.5, weight: .heavy, design: .monospaced))
                                .foregroundColor(Color(hex: "#fbbf24"))
                            Spacer()
                            Button(store.dspConfig.isPureDirectBypass ? "BYPASS" : "EQ ON") {
                                store.togglePureDirectBypass()
                            }
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(store.dspConfig.isPureDirectBypass ? Color.white.opacity(0.12) : Color(hex: "#00ff66").opacity(0.24))
                            .foregroundColor(store.dspConfig.isPureDirectBypass ? .secondary : Color(hex: "#00ff66"))
                            .cornerRadius(3)
                            .buttonStyle(.plain)

                            Button(showEQModule ? "收起" : "展开") {
                                showEQModule.toggle()
                            }
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundColor(.secondary)
                            .buttonStyle(.plain)
                        }

                        if showEQModule {
                            HStack(spacing: 6) {
                                ForEach(store.dspConfig.peqPreset.bands.indices, id: \.self) { idx in
                                    let band = store.dspConfig.peqPreset.bands[idx]
                                    VStack(spacing: 4) {
                                        Slider(
                                            value: Binding(
                                                get: { store.dspConfig.peqPreset.bands[idx].gainDB },
                                                set: { val in
                                                    store.dspConfig.peqPreset.bands[idx].gainDB = val
                                                    store.dspConfig.peqEnabled = true
                                                    store.dspConfig.isPureDirectBypass = false
                                                    store.applyDSPConfig()
                                                }
                                            ),
                                            in: -12...12
                                        )
                                        .rotationEffect(.degrees(-90))
                                        .frame(width: 34, height: 84)
                                        .tint(Color(hex: "#00ff66"))
                                        Text(band.frequency >= 1000 ? "\(Int(band.frequency/1000))K" : "\(Int(band.frequency))")
                                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                            .foregroundColor(Color(hex: "#8ca89a"))
                                    }
                                    .frame(maxWidth: .infinity)
                                }
                            }
                            .padding(.vertical, 6)
                            .padding(.horizontal, 4)
                            .background(Color.black.opacity(0.7))
                            .cornerRadius(4)
                        }
                    }
                    .padding(10)
                    .background(
                        LinearGradient(colors: [Color(red: 0.20, green: 0.22, blue: 0.28), Color(red: 0.11, green: 0.12, blue: 0.16)], startPoint: .top, endPoint: .bottom)
                    )
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color(red: 0.48, green: 0.52, blue: 0.64), lineWidth: 1.2))
                    .cornerRadius(4)

                    Spacer()
                }
                .frame(width: 468)

                // Right Column: Module 3 (Playlist Editor)
                VStack(spacing: 8) {
                    HStack {
                        Text("WINAMP PLAYLIST EDITOR（\(shownTracks.count)）")
                            .font(.system(size: 9.5, weight: .heavy, design: .monospaced))
                            .foregroundColor(Color(hex: "#fbbf24"))
                        Spacer()
                        TextField("搜索曲目…", text: $playlistSearch)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(Color(hex: "#00ff66"))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.black)
                            .overlay(Rectangle().stroke(Color(red: 0.34, green: 0.38, blue: 0.48), lineWidth: 1))
                            .frame(width: 170)
                    }

                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(Array(shownTracks.prefix(300).enumerated()), id: \.element.id) { idx, t in
                                let isCur = t.id == store.currentTrack?.id
                                HStack(spacing: 8) {
                                    Text("\(idx + 1).")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundColor(isCur ? .white : Color(hex: "#00ff66").opacity(0.65))
                                        .frame(width: 30, alignment: .trailing)
                                    Text("\(t.artist) - \(t.title)")
                                        .font(.system(size: 11.5, weight: isCur ? .bold : .regular, design: .monospaced))
                                        .foregroundColor(isCur ? .white : Color(hex: "#00ff66"))
                                        .lineLimit(1)
                                    Spacer()
                                    Text(formatClock(t.duration))
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundColor(isCur ? .white : Color(hex: "#00ff66").opacity(0.8))
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(isCur ? Color(hex: "#1d4ed8") : Color.clear)
                                .contentShape(Rectangle())
                                .onTapGesture(count: 2) {
                                    store.playTrack(t, inQueue: shownTracks)
                                }
                            }
                        }
                        .padding(6)
                    }
                    .background(Color.black)
                    .overlay(Rectangle().stroke(Color(red: 0.32, green: 0.36, blue: 0.46), lineWidth: 1))
                }
                .padding(10)
                .background(
                    LinearGradient(colors: [Color(red: 0.20, green: 0.22, blue: 0.28), Color(red: 0.11, green: 0.12, blue: 0.16)], startPoint: .top, endPoint: .bottom)
                )
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color(red: 0.48, green: 0.52, blue: 0.64), lineWidth: 1.2))
                .cornerRadius(4)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 16)
        }
        .background(Color(red: 0.08, green: 0.09, blue: 0.12).ignoresSafeArea())
    }
}
