import SwiftUI
import AppKit
import TapeAmpLibrary

// ============================================================================
// Desktop-Native Horizontal A–Z # Jump Bar, Letter Section Headers &
// Direct Keyboard Type-to-Jump (Roon / MusicBee / QQ Music Desktop Pattern)
//
// Zero scrollbar collision, mouse-friendly Fitts's-Law hit targets, and 0 Hz
// idle footprint (no polling timers; HUD auto-fades via a single Task.sleep).
// ============================================================================

public enum AlphabetScrollAnchor {
    public static func sectionID(_ letter: String) -> String {
        "az-section-\(letter)"
    }

    /// Resolves exact letter if populated, otherwise finds the nearest populated letter forward (or backward).
    public static func resolveTargetLetter(
        requested: String,
        availableLetters: Set<String>
    ) -> String? {
        guard !availableLetters.isEmpty else { return nil }
        if availableLetters.contains(requested) {
            return requested
        }
        let all = ChinesePinyinIndexer.allBuckets
        guard let idx = all.firstIndex(of: requested) else {
            return all.first(where: { availableLetters.contains($0) })
        }
        for i in (idx + 1)..<all.count {
            if availableLetters.contains(all[i]) { return all[i] }
        }
        for i in stride(from: idx - 1, through: 0, by: -1) {
            if availableLetters.contains(all[i]) { return all[i] }
        }
        return nil
    }
}

/// Top single-row horizontal `A B C … Z #` (or `Z … A #` when descending) jump bar positioned cleanly below the genre strip.
public struct HorizontalAlphabetJumpBar: View {
    public let availableLetters: Set<String>
    public let countsByLetter: [String: Int]
    public let activeLetter: String?
    public let fieldBadge: String
    public let palette: SkinPalette
    public var compact: Bool = false
    public var descending: Bool = false
    public let onSelectLetter: (String) -> Void

    public init(
        availableLetters: Set<String>,
        countsByLetter: [String: Int],
        activeLetter: String?,
        fieldBadge: String,
        palette: SkinPalette,
        compact: Bool = false,
        descending: Bool = false,
        onSelectLetter: @escaping (String) -> Void
    ) {
        self.availableLetters = availableLetters
        self.countsByLetter = countsByLetter
        self.activeLetter = activeLetter
        self.fieldBadge = fieldBadge
        self.palette = palette
        self.compact = compact
        self.descending = descending
        self.onSelectLetter = onSelectLetter
    }

    private var orderedBuckets: [String] {
        if descending {
            return Array(ChinesePinyinIndexer.allBuckets.dropLast().reversed()) + ["#"]
        }
        return ChinesePinyinIndexer.allBuckets
    }

    public var body: some View {
        let buckets = orderedBuckets
        HStack(spacing: compact ? 6 : 8) {
            Text(fieldBadge)
                .font(.system(size: compact ? 9.5 : 10, weight: .bold))
                .foregroundColor(palette.secondaryText)
                .padding(.horizontal, 6)
                .padding(.vertical, 2.5)
                .background(palette.cardSurface)
                .cornerRadius(5)
                .fixedSize()

            if compact {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) {
                        ForEach(buckets, id: \.self) { letter in
                            let count = countsByLetter[letter] ?? 0
                            AlphabetLetterPillButton(
                                letter: letter,
                                count: count,
                                isActive: activeLetter == letter,
                                expandToFill: false,
                                palette: palette,
                                onTap: { onSelectLetter(letter) }
                            )
                        }
                    }
                    .padding(.vertical, 2)
                }
            } else {
                HStack(spacing: 1) {
                    ForEach(buckets, id: \.self) { letter in
                        let count = countsByLetter[letter] ?? 0
                        AlphabetLetterPillButton(
                            letter: letter,
                            count: count,
                            isActive: activeLetter == letter,
                            expandToFill: true,
                            palette: palette,
                            onTap: { onSelectLetter(letter) }
                        )
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, compact ? 12 : 24)
        .padding(.vertical, compact ? 4 : 5)
        .overlay(
            Rectangle()
                .fill(palette.border.opacity(0.55))
                .frame(height: 1),
            alignment: .bottom
        )
    }
}

/// Isolated letter button owning its own hover state so hovering across 27 letters is strictly O(1).
private struct AlphabetLetterPillButton: View {
    let letter: String
    let count: Int
    let isActive: Bool
    let expandToFill: Bool
    let palette: SkinPalette
    let onTap: () -> Void

    @State private var isHovered = false

    private var isAvailable: Bool { count > 0 }

    var body: some View {
        let useLCDInvert = isActive && palette.isLCDMonochrome
        let bgColor: Color = {
            if useLCDInvert { return palette.invertedHighlightBg }
            if isActive { return palette.accent }
            if isHovered && isAvailable { return palette.cardSurface }
            return Color.clear
        }()
        let fgColor: Color = {
            if useLCDInvert { return palette.invertedHighlightText }
            if isActive { return .white }
            if !isAvailable { return palette.secondaryText.opacity(0.24) }
            if isHovered { return palette.accent }
            return palette.primaryText.opacity(0.84)
        }()

        Button(action: onTap) {
            Text(letter)
                .font(.system(size: expandToFill ? 11 : 10.5, weight: (isActive || isHovered) ? .bold : .semibold, design: .rounded))
                .foregroundColor(fgColor)
                .frame(minWidth: expandToFill ? 18 : 22, maxWidth: expandToFill ? .infinity : nil, minHeight: 22)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(bgColor)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isAvailable)
        .onHover { isHovered = $0 }
        .help(isAvailable ? "跳转到 \(letter)（\(count) 项）· 也可直接按键盘 \(letter)" : "\(letter) 组暂无项目")
    }
}

/// Lightweight typographic section divider (`C   128 ───────────────`) for Tracks, Albums & Artists.
public struct AlphabetSectionHeaderView: View {
    public let letter: String
    public let count: Int
    public let palette: SkinPalette
    public var compact: Bool = false

    public init(letter: String, count: Int, palette: SkinPalette, compact: Bool = false) {
        self.letter = letter
        self.count = count
        self.palette = palette
        self.compact = compact
    }

    public var body: some View {
        HStack(spacing: 8) {
            Text(letter)
                .font(.system(size: compact ? 12.5 : 13.5, weight: .bold, design: .rounded))
                .foregroundColor(palette.accent)
                .frame(minWidth: 16, alignment: .leading)

            Text("\(count)")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(palette.secondaryText.opacity(0.75))

            Rectangle()
                .fill(palette.border.opacity(0.7))
                .frame(height: 0.75)
        }
        .padding(.top, compact ? 8 : 10)
        .padding(.bottom, compact ? 3 : 4)
        .padding(.horizontal, compact ? 4 : 6)
    }
}

/// Brief translucent floating letter indicator shown on keyboard direct-jump (zero polling timer).
public struct AlphabetJumpHUDView: View {
    public let letter: String
    public let count: Int
    public let palette: SkinPalette

    public init(letter: String, count: Int, palette: SkinPalette) {
        self.letter = letter
        self.count = count
        self.palette = palette
    }

    public var body: some View {
        VStack(spacing: 3) {
            Text(letter)
                .font(.system(size: 32, weight: .bold, design: .rounded))
                .foregroundColor(palette.isLCDMonochrome ? palette.invertedHighlightText : .white)
            Text("\(count) 项")
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundColor((palette.isLCDMonochrome ? palette.invertedHighlightText : Color.white).opacity(0.8))
        }
        .frame(width: 74, height: 74)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(palette.isLCDMonochrome ? palette.invertedHighlightBg.opacity(0.95) : Color.black.opacity(0.74))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(palette.accent.opacity(0.55), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.32), radius: 14, y: 6)
        .allowsHitTesting(false)
    }
}

/// Captures unmodified `A–Z` / `#` keystrokes in the owning window to trigger instant Roon/Finder-style type-to-jump
/// without ever interfering with text fields, sheets, or `⌘`/`⌥`/`⌃` shortcuts.
public struct KeyboardAlphabetJumpMonitor: NSViewRepresentable {
    public let isEnabled: Bool
    public let onKeyLetter: (String) -> Bool

    public init(isEnabled: Bool, onKeyLetter: @escaping (String) -> Bool) {
        self.isEnabled = isEnabled
        self.onKeyLetter = onKeyLetter
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(isEnabled: isEnabled, onKeyLetter: onKeyLetter)
    }

    public func makeNSView(context: Context) -> NSView {
        let v = NSView(frame: .zero)
        context.coordinator.hostView = v
        context.coordinator.update(isEnabled: isEnabled, onKeyLetter: onKeyLetter)
        return v
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.hostView = nsView
        context.coordinator.update(isEnabled: isEnabled, onKeyLetter: onKeyLetter)
    }

    public static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    public final class Coordinator {
        weak var hostView: NSView?
        private var isEnabled: Bool
        private var onKeyLetter: (String) -> Bool
        private var monitor: Any?

        init(isEnabled: Bool, onKeyLetter: @escaping (String) -> Bool) {
            self.isEnabled = isEnabled
            self.onKeyLetter = onKeyLetter
        }

        func update(isEnabled: Bool, onKeyLetter: @escaping (String) -> Bool) {
            self.isEnabled = isEnabled
            self.onKeyLetter = onKeyLetter
            if isEnabled {
                installIfNeeded()
            } else {
                teardown()
            }
        }

        private func installIfNeeded() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, self.isEnabled else { return event }
                guard let hostWin = self.hostView?.window,
                      event.window === hostWin,
                      hostWin.isKeyWindow else {
                    return event
                }
                // Never intercept when typing inside Search TextField, Rename dialog, Tag Studio, etc.
                if let responder = hostWin.firstResponder,
                   (responder is NSTextView || responder is NSText || responder is NSTextField) {
                    return event
                }
                // Never intercept Cmd / Ctrl / Option shortcuts
                let forbidden: NSEvent.ModifierFlags = [.command, .control, .option]
                if !event.modifierFlags.intersection(forbidden).isEmpty {
                    return event
                }
                guard let chars = event.charactersIgnoringModifiers, chars.count == 1 else {
                    return event
                }
                let upper = chars.uppercased()
                if upper == "#" || (upper.utf8.count == 1 && upper.utf8.first! >= 65 && upper.utf8.first! <= 90) {
                    if self.onKeyLetter(upper) {
                        return nil // Consumed cleanly — no system beep
                    }
                }
                return event
            }
        }

        func teardown() {
            if let m = monitor {
                NSEvent.removeMonitor(m)
                monitor = nil
            }
        }

        deinit {
            teardown()
        }
    }
}

/// Captures hardware mouse side-buttons (Back = button 3, Forward = button 4) for Safari/Roon-style history navigation
/// strictly inside the owning window (0 Hz idle footprint).
public struct MouseBackForwardNavigationMonitor: NSViewRepresentable {
    public let onBack: () -> Void
    public let onForward: () -> Void

    public init(onBack: @escaping () -> Void, onForward: @escaping () -> Void) {
        self.onBack = onBack
        self.onForward = onForward
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(onBack: onBack, onForward: onForward)
    }

    public func makeNSView(context: Context) -> NSView {
        let v = NSView(frame: .zero)
        context.coordinator.hostView = v
        context.coordinator.installIfNeeded()
        return v
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.hostView = nsView
        context.coordinator.onBack = onBack
        context.coordinator.onForward = onForward
    }

    public static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    public final class Coordinator {
        weak var hostView: NSView?
        var onBack: () -> Void
        var onForward: () -> Void
        private var monitor: Any?

        init(onBack: @escaping () -> Void, onForward: @escaping () -> Void) {
            self.onBack = onBack
            self.onForward = onForward
        }

        func installIfNeeded() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .otherMouseUp) { [weak self] event in
                guard let self,
                      let hostWin = self.hostView?.window,
                      event.window === hostWin else {
                    return event
                }
                if event.buttonNumber == 3 {
                    self.onBack()
                    return nil
                } else if event.buttonNumber == 4 {
                    self.onForward()
                    return nil
                }
                return event
            }
        }

        func teardown() {
            if let m = monitor {
                NSEvent.removeMonitor(m)
                monitor = nil
            }
        }

        deinit {
            teardown()
        }
    }
}
