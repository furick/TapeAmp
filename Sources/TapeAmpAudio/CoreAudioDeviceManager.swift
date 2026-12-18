import Foundation
import CoreAudio
import AudioToolbox

/// Enumerates macOS CoreAudio HAL output devices, manages per-device Bit-Perfect profiles,
/// synchronizes system/hardware volume bidirectionally (`VirtualMainVolume` + `VolumeScalar` + `Mute`),
/// and monitors device disconnect / 3.5mm headphone unplug for instant anti-blast auto-pause.
public final class CoreAudioDeviceManager: @unchecked Sendable {
    public static let shared = CoreAudioDeviceManager()

    private let lock = NSLock()
    private var profiles: [String: DeviceAudioProfile] = [:]
    private let profileStorageKey = "com.tapeamp.deviceAudioProfiles.v1"

    public var onDevicesChanged: (@Sendable ([AudioOutputDevice]) -> Void)?
    /// Fired immediately when active USB DAC disconnects or 3.5mm headphones are unplugged.
    public var onActiveDeviceUnplugged: (@Sendable (String) -> Void)?
    /// Fired whenever macOS system/hardware volume changes externally (keyboard F11/F12, Control Center, AirPods).
    public var onHardwareVolumeChanged: (@Sendable (Float) -> Void)?

    private var monitoredDeviceID: AudioDeviceID = kAudioObjectUnknown
    private var lastKnownJackConnected: UInt32?
    private var systemListenersInstalled = false

    public init() {
        loadProfiles()
    }

    // MARK: - Device Enumeration

    public func listOutputDevices() -> [AudioOutputDevice] {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &dataSize) == noErr,
              dataSize > 0 else {
            return []
        }

        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &dataSize, &deviceIDs) == noErr else {
            return []
        }

        let defaultID = defaultOutputDeviceID()
        var results: [AudioOutputDevice] = []

        for devID in deviceIDs {
            guard hasOutputStreams(devID) else { continue }
            let uid = getStringProperty(devID, selector: kAudioDevicePropertyDeviceUID) ?? "dev-\(devID)"
            let name = getStringProperty(devID, selector: kAudioDevicePropertyDeviceNameCFString) ?? "Unknown Audio Device"
            let transport = getTransportKind(devID, name: name)
            let rates = getSupportedSampleRates(devID)
            let intMode = checkIntegerModeSupport(devID)
            let hwVol = checkHardwareVolumeSupport(devID)

            results.append(AudioOutputDevice(
                id: devID,
                uid: uid,
                name: name,
                transport: transport,
                supportedSampleRates: rates,
                supportsIntegerMode: intMode,
                supportsHardwareVolume: hwVol,
                isDefault: devID == defaultID
            ))
        }
        return results
    }

    public func defaultOutputDeviceID() -> AudioDeviceID {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var devID: AudioDeviceID = kAudioObjectUnknown
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        _ = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &devID)
        return devID
    }

    public func device(withID id: AudioDeviceID) -> AudioOutputDevice? {
        listOutputDevices().first { $0.id == id }
    }

    public func device(withUID uid: String) -> AudioOutputDevice? {
        listOutputDevices().first { $0.uid == uid }
    }

    // MARK: - Per-Device Profiles

    public func profile(for device: AudioOutputDevice) -> DeviceAudioProfile {
        lock.lock()
        defer { lock.unlock() }
        if let existing = profiles[device.uid] {
            return existing
        }
        let smart = DeviceAudioProfile.smartDefault(for: device)
        profiles[device.uid] = smart
        return smart
    }

    public func saveProfile(_ profile: DeviceAudioProfile) {
        lock.lock()
        profiles[profile.deviceUID] = profile
        let copy = profiles
        lock.unlock()
        if let data = try? JSONEncoder().encode(copy) {
            UserDefaults.standard.set(data, forKey: profileStorageKey)
        }
    }

    private func loadProfiles() {
        guard let data = UserDefaults.standard.data(forKey: profileStorageKey),
              let decoded = try? JSONDecoder().decode([String: DeviceAudioProfile].self, from: data) else {
            return
        }
        lock.lock()
        profiles = decoded
        lock.unlock()
    }

    // MARK: - Monitoring, Anti-Blast Safety & Bidirectional Volume Sync

    public func startMonitoring(activeDeviceID: AudioDeviceID) {
        installSystemListenersIfNeeded()
        setMonitoredActiveDevice(activeDeviceID)
    }

    public func setMonitoredActiveDevice(_ devID: AudioDeviceID) {
        lock.lock()
        let prev = monitoredDeviceID
        if prev == devID {
            lock.unlock()
            return
        }
        monitoredDeviceID = devID
        lock.unlock()

        if prev != kAudioObjectUnknown {
            removeDeviceListeners(for: prev)
        }
        if devID != kAudioObjectUnknown {
            installDeviceListeners(for: devID)
        }
    }

    private func installSystemListenersIfNeeded() {
        lock.lock()
        if systemListenersInstalled {
            lock.unlock()
            return
        }
        systemListenersInstalled = true
        lock.unlock()

        let queue = DispatchQueue(label: "com.tapeamp.coreaudio.devicemonitor", qos: .userInteractive)

        var devicesAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &devicesAddr, queue) { [weak self] _, _ in
            guard let self else { return }
            let list = self.listOutputDevices()
            self.lock.lock()
            let active = self.monitoredDeviceID
            self.lock.unlock()
            if active != kAudioObjectUnknown && !list.contains(where: { $0.id == active }) {
                self.onActiveDeviceUnplugged?("音频设备已断开，已自动暂停防止爆音")
            }
            self.onDevicesChanged?(list)
        }

        var defaultAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &defaultAddr, queue) { [weak self] _, _ in
            guard let self else { return }
            let list = self.listOutputDevices()
            self.onDevicesChanged?(list)
        }
    }

    private func installDeviceListeners(for devID: AudioDeviceID) {
        let queue = DispatchQueue(label: "com.tapeamp.coreaudio.activewatch", qos: .userInteractive)

        // Watch DeviceIsAlive (USB DAC unplug)
        var aliveAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsAlive,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(devID, &aliveAddr) {
            AudioObjectAddPropertyListenerBlock(devID, &aliveAddr, queue) { [weak self] _, _ in
                guard let self else { return }
                var alive: UInt32 = 1
                var size = UInt32(MemoryLayout<UInt32>.size)
                var a = aliveAddr
                if AudioObjectGetPropertyData(devID, &a, 0, nil, &size, &alive) != noErr || alive == 0 {
                    self.onActiveDeviceUnplugged?("外置音频设备已拔出，已自动暂停")
                }
            }
        }

        // Watch 3.5mm headphone jack unplug
        var jackAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyJackIsConnected,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(devID, &jackAddr) {
            var connected: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(devID, &jackAddr, 0, nil, &size, &connected) == noErr {
                lock.lock()
                lastKnownJackConnected = connected
                lock.unlock()
            }
            AudioObjectAddPropertyListenerBlock(devID, &jackAddr, queue) { [weak self] _, _ in
                guard let self else { return }
                var nowConnected: UInt32 = 0
                var size = UInt32(MemoryLayout<UInt32>.size)
                var a = jackAddr
                if AudioObjectGetPropertyData(devID, &a, 0, nil, &size, &nowConnected) == noErr {
                    self.lock.lock()
                    let prev = self.lastKnownJackConnected
                    self.lastKnownJackConnected = nowConnected
                    self.lock.unlock()
                    if prev == 1 && nowConnected == 0 {
                        self.onActiveDeviceUnplugged?("耳机已拔出，已自动暂停防止外放")
                    }
                }
            }
        }

        // Watch macOS system volume on BOTH VirtualMainVolume AND VolumeScalar (ch 0/1/2) AND Mute!
        // On Apple Silicon MacBooks, F11/F12 may notify VolumeScalar while VirtualMainVolume holds the exact HUD fraction.
        var virtualVolAddr = AudioObjectPropertyAddress(
            mSelector: AudioObjectPropertySelector(kAudioHardwareServiceDeviceProperty_VirtualMainVolume),
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(devID, &virtualVolAddr) {
            AudioObjectAddPropertyListenerBlock(devID, &virtualVolAddr, queue) { [weak self] _, _ in
                guard let self, let v = self.getHardwareVolume(devID) else { return }
                self.onHardwareVolumeChanged?(v)
            }
        }
        for ch: UInt32 in [0, 1, 2] {
            var volAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: ch
            )
            if AudioObjectHasProperty(devID, &volAddr) {
                AudioObjectAddPropertyListenerBlock(devID, &volAddr, queue) { [weak self] _, _ in
                    guard let self, let v = self.getHardwareVolume(devID) else { return }
                    self.onHardwareVolumeChanged?(v)
                }
            }
        }

        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(devID, &muteAddr) {
            AudioObjectAddPropertyListenerBlock(devID, &muteAddr, queue) { [weak self] _, _ in
                guard let self, let v = self.getHardwareVolume(devID) else { return }
                self.onHardwareVolumeChanged?(v)
            }
        }

        // Watch DataSource change (MacBook switching from Headphones -> Internal Speakers)
        var srcAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDataSource,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(devID, &srcAddr) {
            var initialSrc: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            _ = AudioObjectGetPropertyData(devID, &srcAddr, 0, nil, &size, &initialSrc)
            AudioObjectAddPropertyListenerBlock(devID, &srcAddr, queue) { [weak self] _, _ in
                guard let self else { return }
                var newSrc: UInt32 = 0
                var s = UInt32(MemoryLayout<UInt32>.size)
                var a = srcAddr
                if AudioObjectGetPropertyData(devID, &a, 0, nil, &s, &newSrc) == noErr {
                    let ispk: UInt32 = 0x6973706B
                    if initialSrc != ispk && newSrc == ispk {
                        self.onActiveDeviceUnplugged?("音频输出切换回内置扬声器，已自动暂停防炸耳")
                    }
                    initialSrc = newSrc
                }
            }
        }
    }

    private func removeDeviceListeners(for devID: AudioDeviceID) {
        _ = devID
    }

    // MARK: - CoreAudio Property Helpers

    private func hasOutputStreams(_ devID: AudioDeviceID) -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(devID, &addr, 0, nil, &size) == noErr else { return false }
        return size > 0
    }

    private func getStringProperty(_ devID: AudioDeviceID, selector: AudioObjectPropertySelector) -> String? {
        var addr = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfStr: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(devID, &addr, 0, nil, &size, &cfStr) == noErr,
              let str = cfStr?.takeRetainedValue() else {
            return nil
        }
        return str as String
    }

    private func getTransportKind(_ devID: AudioDeviceID, name: String) -> DeviceTransportKind {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        if AudioObjectGetPropertyData(devID, &addr, 0, nil, &size, &transport) == noErr {
            switch transport {
            case kAudioDeviceTransportTypeUSB: return .usb
            case kAudioDeviceTransportTypeThunderbolt, kAudioDeviceTransportTypeFireWire: return .thunderbolt
            case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return .hdmi
            case kAudioDeviceTransportTypeBuiltIn: return .builtIn
            case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return .bluetooth
            case kAudioDeviceTransportTypeAirPlay: return .airPlay
            case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate: return .virtual
            default: break
            }
        }
        let lower = name.lowercased()
        if lower.contains("airpods") || lower.contains("bluetooth") { return .bluetooth }
        if lower.contains("dac") || lower.contains("usb") { return .usb }
        return .unknown
    }

    public func getSupportedSampleRates(_ devID: AudioDeviceID) -> [Double] {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyAvailableNominalSampleRates,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(devID, &addr, 0, nil, &size) == noErr, size > 0 else {
            return [44100, 48000]
        }
        let count = Int(size) / MemoryLayout<AudioValueRange>.size
        var ranges = [AudioValueRange](repeating: AudioValueRange(mMinimum: 0, mMaximum: 0), count: count)
        guard AudioObjectGetPropertyData(devID, &addr, 0, nil, &size, &ranges) == noErr else {
            return [44100, 48000]
        }

        let standardRates: [Double] = [44100, 48000, 88200, 96000, 176400, 192000, 352800, 384000, 705600, 768000]
        var supported: Set<Double> = []
        for r in ranges {
            if r.mMinimum == r.mMaximum {
                supported.insert(r.mMinimum)
            } else {
                for std in standardRates where std >= r.mMinimum && std <= r.mMaximum {
                    supported.insert(std)
                }
            }
        }
        return supported.sorted()
    }

    public func currentNominalSampleRate(_ devID: AudioDeviceID) -> Double {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var rate: Float64 = 44100
        var size = UInt32(MemoryLayout<Float64>.size)
        _ = AudioObjectGetPropertyData(devID, &addr, 0, nil, &size, &rate)
        return rate
    }

    public func outputStreamIDs(_ devID: AudioDeviceID) -> [AudioStreamID] {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(devID, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        let count = Int(size) / MemoryLayout<AudioStreamID>.size
        var streams = [AudioStreamID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(devID, &addr, 0, nil, &size, &streams) == noErr else { return [] }
        return streams
    }

    public func availablePhysicalFormats(for streamID: AudioStreamID) -> [AudioStreamRangedDescription] {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioStreamPropertyAvailablePhysicalFormats,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(streamID, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        let count = Int(size) / MemoryLayout<AudioStreamRangedDescription>.size
        var formats = [AudioStreamRangedDescription](repeating: AudioStreamRangedDescription(), count: count)
        guard AudioObjectGetPropertyData(streamID, &addr, 0, nil, &size, &formats) == noErr else { return [] }
        return formats
    }

    private func checkIntegerModeSupport(_ devID: AudioDeviceID) -> Bool {
        guard let streamID = outputStreamIDs(devID).first else { return false }
        let formats = availablePhysicalFormats(for: streamID)
        return formats.contains { desc in
            let f = desc.mFormat
            return f.mFormatID == kAudioFormatLinearPCM &&
                (f.mFormatFlags & kAudioFormatFlagIsSignedInteger) != 0 &&
                (f.mFormatFlags & kAudioFormatFlagIsFloat) == 0 &&
                (f.mFormatFlags & kAudioFormatFlagIsNonMixable) != 0
        }
    }

    private func checkHardwareVolumeSupport(_ devID: AudioDeviceID) -> Bool {
        var virtualAddr = AudioObjectPropertyAddress(
            mSelector: AudioObjectPropertySelector(kAudioHardwareServiceDeviceProperty_VirtualMainVolume),
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(devID, &virtualAddr) {
            var settable: DarwinBoolean = false
            if AudioObjectIsPropertySettable(devID, &virtualAddr, &settable) == noErr && settable.boolValue {
                return true
            }
        }
        for ch: UInt32 in [0, 1, 2] {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: ch
            )
            if AudioObjectHasProperty(devID, &addr) {
                var settable: DarwinBoolean = false
                if AudioObjectIsPropertySettable(devID, &addr, &settable) == noErr && settable.boolValue {
                    return true
                }
            }
        }
        return false
    }

    public func getHardwareVolume(_ devID: AudioDeviceID) -> Float? {
        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(devID, &muteAddr) {
            var muted: UInt32 = 0
            var mSize = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(devID, &muteAddr, 0, nil, &mSize, &muted) == noErr && muted != 0 {
                return 0.0
            }
        }

        // 1. Canonical macOS system volume (VirtualMainVolume — synced with Control Center, F11/F12 & AirPods!)
        var virtualAddr = AudioObjectPropertyAddress(
            mSelector: AudioObjectPropertySelector(kAudioHardwareServiceDeviceProperty_VirtualMainVolume),
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(devID, &virtualAddr) {
            var val: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(devID, &virtualAddr, 0, nil, &size, &val) == noErr {
                return max(0.0, min(1.0, val))
            }
        }

        // 2. Fallback to per-channel VolumeScalar
        for ch: UInt32 in [0, 1, 2] {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: ch
            )
            guard AudioObjectHasProperty(devID, &addr) else { continue }
            var val: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(devID, &addr, 0, nil, &size, &val) == noErr {
                return max(0.0, min(1.0, val))
            }
        }
        return nil
    }

    public func setHardwareVolume(_ devID: AudioDeviceID, scalar: Float) -> Bool {
        let clamped = max(0.0, min(1.0, scalar))
        var success = false

        // Sync mute state cleanly when dragging to/from 0%
        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(devID, &muteAddr) {
            var settable: DarwinBoolean = false
            if AudioObjectIsPropertySettable(devID, &muteAddr, &settable) == noErr && settable.boolValue {
                var muteVal: UInt32 = (clamped <= 0.001) ? 1 : 0
                _ = AudioObjectSetPropertyData(devID, &muteAddr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &muteVal)
            }
        }

        // 1. Primary: VirtualMainVolume (directly moves macOS Control Center / Menu Bar / AirPods / Built-In / UAC2 system volume!)
        var virtualAddr = AudioObjectPropertyAddress(
            mSelector: AudioObjectPropertySelector(kAudioHardwareServiceDeviceProperty_VirtualMainVolume),
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(devID, &virtualAddr) {
            var settable: DarwinBoolean = false
            if AudioObjectIsPropertySettable(devID, &virtualAddr, &settable) == noErr && settable.boolValue {
                var val = Float32(clamped)
                if AudioObjectSetPropertyData(devID, &virtualAddr, 0, nil, UInt32(MemoryLayout<Float32>.size), &val) == noErr {
                    success = true
                }
            }
        }

        // 2. Fallback: per-channel VolumeScalar when VirtualMainVolume is absent
        if !success {
            for ch: UInt32 in [0, 1, 2] {
                var addr = AudioObjectPropertyAddress(
                    mSelector: kAudioDevicePropertyVolumeScalar,
                    mScope: kAudioObjectPropertyScopeOutput,
                    mElement: ch
                )
                guard AudioObjectHasProperty(devID, &addr) else { continue }
                var settable: DarwinBoolean = false
                guard AudioObjectIsPropertySettable(devID, &addr, &settable) == noErr, settable.boolValue else { continue }
                var val = Float32(clamped)
                let status = AudioObjectSetPropertyData(devID, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &val)
                if status == noErr { success = true }
            }
        }
        return success
    }
}
