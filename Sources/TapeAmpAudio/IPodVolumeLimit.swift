import Foundation

// ============================================================================
// IPodVolumeLimit
// Simple, zero-damping safe volume cap for iPod skins (`60% / 70% / 80% / 关闭`).
// - Scrolling / adjusting volume UP within the limit is 100% linear & untouched.
// - Reaching the cap stops cleanly at the configured ceiling and signals UI.
// - Lowering volume is NEVER restricted.
// ============================================================================

public enum IPodVolumeLimitOption: String, CaseIterable, Codable, Sendable {
    case limit60 = "60%"
    case limit70 = "70%"
    case limit80 = "80%"
    case off = "关闭"

    public var maxVolume: Float? {
        switch self {
        case .limit60: return 0.60
        case .limit70: return 0.70
        case .limit80: return 0.80
        case .off: return nil
        }
    }

    public var limitPercent: Int? {
        switch self {
        case .limit60: return 60
        case .limit70: return 70
        case .limit80: return 80
        case .off: return nil
        }
    }

    public var menuTitle: String {
        switch self {
        case .limit60: return "60%"
        case .limit70: return "70%（默认）"
        case .limit80: return "80%"
        case .off: return "关闭"
        }
    }

    public var shortStatusLabel: String {
        switch self {
        case .off: return "关"
        default: return rawValue
        }
    }

    /// Cycles cleanly inside iPod on-screen menus: 70% -> 80% -> 关闭 -> 60% -> 70%.
    public var nextOption: IPodVolumeLimitOption {
        switch self {
        case .limit70: return .limit80
        case .limit80: return .off
        case .off: return .limit60
        case .limit60: return .limit70
        }
    }
}

public struct IPodVolumeLimitResult: Equatable, Sendable {
    public let targetVolume: Float
    public let hitLimit: Bool
    public let limitPercent: Int?

    public init(targetVolume: Float, hitLimit: Bool, limitPercent: Int?) {
        self.targetVolume = targetVolume
        self.hitLimit = hitLimit
        self.limitPercent = limitPercent
    }
}

/// Applies the configured safe volume cap without any artificial damping or rate limiting.
/// - Lowering volume (`delta <= 0`) is always unrestricted.
/// - Raising volume (`delta > 0`) stops cleanly at `option.maxVolume` when enabled.
/// - If external hardware volume was already above the cap, scrolling up holds steady
///   (never increases louder and never yanks volume backward).
public func applyIPodVolumeLimit(
    currentVolume: Float,
    delta: Float,
    option: IPodVolumeLimitOption
) -> IPodVolumeLimitResult {
    let current = max(0.0, min(1.0, currentVolume))
    let proposed = max(0.0, min(1.0, current + delta))

    guard delta > 0, let cap = option.maxVolume, let pct = option.limitPercent else {
        return IPodVolumeLimitResult(targetVolume: proposed, hitLimit: false, limitPercent: nil)
    }

    if current > cap + 0.001 {
        return IPodVolumeLimitResult(targetVolume: current, hitLimit: true, limitPercent: pct)
    }

    if proposed > cap + 0.0005 {
        return IPodVolumeLimitResult(targetVolume: cap, hitLimit: true, limitPercent: pct)
    }

    return IPodVolumeLimitResult(targetVolume: proposed, hitLimit: false, limitPercent: nil)
}
