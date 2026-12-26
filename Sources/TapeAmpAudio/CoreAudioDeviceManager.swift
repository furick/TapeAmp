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
    /// Fired when the active device keeps the same UID but receives a new CoreAudio `AudioDeviceID`
    /// (e.g. Bluetooth A2DP / DisplayPort hotplug reset) so playback can rebind without pausing.
    public var onActiveDeviceReset: (@Sendable (AudioOutputDevice) -> Void)?
    /// Fired when `coreaudiod` restarts (`kAudioHardwarePropertyServiceRestarted`).
    public var onAudioServiceRestarted: (@Sendable () -> Void)?
    /// Fired whenever macOS system/hardware volume changes externally (keyboard F11/F12, Control Center, AirPods).
    public var onHardwareVolumeChanged: (@Sendable (Float) -> Void)?

    private var monitoredDeviceID: AudioDeviceID = kAudioObjectUnknown
    private var monitoredDeviceUID: String?
    private var lastKnownJackConnected: UInt32?
    private var systemListenersInstalled = false

    private struct RegisteredListener {
        var address: AudioObjectPropertyAddress
        let block: AudioObjectPropertyListenerBlock
    }
    private var deviceListeners: [AudioDeviceID: [RegisteredListener]] = [:]
    private let deviceMonitorQueue = DispatchQueue(label: "com.tapeamp.coreaudio.activewatch", qos: .userInteractive)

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

    /// Lightweight UID -> AudioDeviceID lookup without enumerating every device's physical formats.
    public func deviceID(forUID uid: String) -> AudioDeviceID? {
        guard !uid.isEmpty else { return nil }
        var cfUIDRef: Unmanaged<CFString>? = Unmanaged.passUnretained(uid as CFString)
        var devID: AudioDeviceID = kAudioObjectUnknown
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status: OSStatus = withUnsafeMutablePointer(to: &cfUIDRef) { uidPtr in
            withUnsafeMutablePointer(to: &devID) { devPtr in
                var translation = AudioValueTranslation(
                    mInputData: uidPtr,
                    mInputDataSize: UInt32(MemoryLayout<Unmanaged<CFString>?>.size),
                    mOutputData: devPtr,
                    mOutputDataSize: UInt32(MemoryLayout<AudioDeviceID>.size)
                )
                var size = UInt32(MemoryLayout<AudioValueTranslation>.size)
                return AudioObjectGetPropertyData(
                    AudioObjectID(kAudioObjectSystemObject),
                    &addr,
                    0,
                    nil,
                    &size,
                    &translation
                )
            }
        }
        guard status == noErr, devID != kAudioObjectUnknown, hasOutputStreams(devID) else {
            return nil
        }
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
        let resolvedUID = (devID != kAudioObjectUnknown)
            ? getStringProperty(devID, selector: kAudioDevicePropertyDeviceUID)
            : nil
        lock.lock()
        let prev = monitoredDeviceID
        if prev == devID {
            if let resolvedUID, monitoredDeviceUID == nil {
                monitoredDeviceUID = resolvedUID
            }
            lock.unlock()
            return
        }
        monitoredDeviceID = devID
        monitoredDeviceUID = resolvedUID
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
            let activeUID = self.monitoredDeviceUID
            self.lock.unlock()
            if active != kAudioObjectUnknown && !list.contains(where: { $0.id == active }) {
                // Only treat the active device as unplugged if NEITHER its AudioDeviceID NOR its UID remains.
                // A DisplayPort monitor hotplugging or Bluetooth re-enumerating under a new AudioDeviceID
                // must never falsely pause playback!
                if let uid = activeUID, let rebound = list.first(where: { $0.uid == uid }) {
                    self.setMonitoredActiveDevice(rebound.id)
                    self.onActiveDeviceReset?(rebound)
                } else {
                    self.onActiveDeviceUnplugged?("音频设备已断开，已自动暂停防止爆音")
                }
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

        var serviceRestartAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyServiceRestarted,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &serviceRestartAddr, queue) { [weak self] _, _ in
            guard let self else { return }
            let list = self.listOutputDevices()
            self.onDevicesChanged?(list)
            self.onAudioServiceRestarted?()
        }
    }

    private func isMonitoredDevice(_ devID: AudioDeviceID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return monitoredDeviceID == devID
    }

    private func addTrackedListener(
        for devID: AudioDeviceID,
        address: AudioObjectPropertyAddress,
        block: @escaping AudioObjectPropertyListenerBlock
    ) {
        var mutableAddr = address
        let status = AudioObjectAddPropertyListenerBlock(devID, &mutableAddr, deviceMonitorQueue, block)
        guard status == noErr else { return }
        lock.lock()
        deviceListeners[devID, default: []].append(RegisteredListener(address: mutableAddr, block: block))
        lock.unlock()
    }

    private func installDeviceListeners(for devID: AudioDeviceID) {
        removeDeviceListeners(for: devID)

        // Watch DeviceIsAlive (USB DAC unplug)
        var aliveAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsAlive,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(devID, &aliveAddr) {
            addTrackedListener(for: devID, address: aliveAddr) { [weak self] _, _ in
                guard let self, self.isMonitoredDevice(devID) else { return }
                var alive: UInt32 = 1
                var size = UInt32(MemoryLayout<UInt32>.size)
                var a = aliveAddr
                if AudioObjectGetPropertyData(devID, &a, 0, nil, &size, &alive) != noErr || alive == 0 {
                    // Verify the same UID didn't immediately re-enumerate under a fresh AudioDeviceID
                    self.lock.lock()
                    let uid = self.monitoredDeviceUID
                    self.lock.unlock()
                    if let uid, let rebound = self.device(withUID: uid), rebound.id != devID {
                        self.setMonitoredActiveDevice(rebound.id)
                        self.onActiveDeviceReset?(rebound)
                    } else {
                        self.onActiveDeviceUnplugged?("外置音频设备已拔出，已自动暂停")
                    }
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
            addTrackedListener(for: devID, address: jackAddr) { [weak self] _, _ in
                guard let self, self.isMonitoredDevice(devID) else { return }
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

        // Watch macOS system volume on VirtualMainVolume, VolumeScalar (main + stereo pair), and Mute.
        // Every callback guards `isMonitoredDevice(devID)` and reads canonical `getHardwareVolume(devID)` (VirtualMainVolume-first).
        var virtualVolAddr = AudioObjectPropertyAddress(
            mSelector: AudioObjectPropertySelector(kAudioHardwareServiceDeviceProperty_VirtualMainVolume),
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(devID, &virtualVolAddr) {
            addTrackedListener(for: devID, address: virtualVolAddr) { [weak self] _, _ in
                guard let self, self.isMonitoredDevice(devID), let v = self.getHardwareVolume(devID) else { return }
                self.onHardwareVolumeChanged?(v)
            }
        }

        let channelsToWatch = volumeCandidateChannels(for: devID)
        for ch in channelsToWatch {
            var volAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: ch
            )
            if AudioObjectHasProperty(devID, &volAddr) {
                addTrackedListener(for: devID, address: volAddr) { [weak self] _, _ in
                    guard let self, self.isMonitoredDevice(devID), let v = self.getHardwareVolume(devID) else { return }
                    self.onHardwareVolumeChanged?(v)
                }
            }

            var muteAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: ch
            )
            if AudioObjectHasProperty(devID, &muteAddr) {
                addTrackedListener(for: devID, address: muteAddr) { [weak self] _, _ in
                    guard let self, self.isMonitoredDevice(devID), let v = self.getHardwareVolume(devID) else { return }
                    self.onHardwareVolumeChanged?(v)
                }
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
            addTrackedListener(for: devID, address: srcAddr) { [weak self] _, _ in
                guard let self, self.isMonitoredDevice(devID) else { return }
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
        lock.lock()
        let entries = deviceListeners.removeValue(forKey: devID) ?? []
        lock.unlock()
        for entry in entries {
            var addr = entry.address
            _ = AudioObjectRemovePropertyListenerBlock(devID, &addr, deviceMonitorQueue, entry.block)
        }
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

    private func preferredStereoChannels(_ devID: AudioDeviceID) -> [UInt32] {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyPreferredChannelsForStereo,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var pair: [UInt32] = [1, 2]
        var size = UInt32(MemoryLayout<UInt32>.size * 2)
        if AudioObjectHasProperty(devID, &addr),
           AudioObjectGetPropertyData(devID, &addr, 0, nil, &size, &pair) == noErr,
           pair[0] > 0 || pair[1] > 0 {
            return pair[0] == pair[1] ? [pair[0]] : pair
        }
        return [1, 2]
    }

    private func volumeCandidateChannels(for devID: AudioDeviceID) -> [UInt32] {
        var result: [UInt32] = [kAudioObjectPropertyElementMain]
        for ch in preferredStereoChannels(devID) where !result.contains(ch) {
            result.append(ch)
        }
        return result
    }

    /// Lightweight check used during 60fps slider drags to avoid full device/format enumeration.
    public func isFixedVolumeBypass(for devID: AudioDeviceID) -> Bool {
        if let uid = getStringProperty(devID, selector: kAudioDevicePropertyDeviceUID) {
            lock.lock()
            let cached = profiles[uid]
            lock.unlock()
            if let cached {
                return cached.fixedVolumeBypass
            }
        }
        let name = getStringProperty(devID, selector: kAudioDevicePropertyDeviceNameCFString) ?? ""
        let transport = getTransportKind(devID, name: name)
        switch transport {
        case .hdmi: return true
        case .usb, .thunderbolt: return !checkHardwareVolumeSupport(devID)
        default: return false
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
        for ch in volumeCandidateChannels(for: devID) {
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

    public func isHardwareMuted(_ devID: AudioDeviceID) -> Bool {
        var mainMuteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(devID, &mainMuteAddr) {
            var muted: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(devID, &mainMuteAddr, 0, nil, &size, &muted) == noErr {
                return muted != 0
            }
        }

        let stereo = preferredStereoChannels(devID)
        var checkedAny = false
        var allMuted = true
        for ch in stereo {
            var chMuteAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: ch
            )
            guard AudioObjectHasProperty(devID, &chMuteAddr) else { continue }
            var muted: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(devID, &chMuteAddr, 0, nil, &size, &muted) == noErr {
                checkedAny = true
                if muted == 0 {
                    allMuted = false
                }
            }
        }
        return checkedAny && allMuted
    }

    /// Reads the device's canonical macOS volume scalar (0.0...1.0) ignoring the Mute flag.
    public func getUnmutedHardwareVolume(_ devID: AudioDeviceID) -> Float? {
        // 1. Canonical macOS system volume (VirtualMainVolume — 1:1 with Control Center, System Settings & F11/F12)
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

        // 2. Fallback: main-element VolumeScalar
        var mainAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(devID, &mainAddr) {
            var val: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(devID, &mainAddr, 0, nil, &size, &val) == noErr {
                return max(0.0, min(1.0, val))
            }
        }

        // 3. Fallback: average of preferred stereo output channels
        var readings: [Float] = []
        for ch in preferredStereoChannels(devID) {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: ch
            )
            guard AudioObjectHasProperty(devID, &addr) else { continue }
            var val: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(devID, &addr, 0, nil, &size, &val) == noErr {
                readings.append(max(0.0, min(1.0, val)))
            }
        }
        guard !readings.isEmpty else { return nil }
        return readings.reduce(0, +) / Float(readings.count)
    }

    public func getHardwareVolume(_ devID: AudioDeviceID) -> Float? {
        if isHardwareMuted(devID) {
            return 0.0
        }
        return getUnmutedHardwareVolume(devID)
    }

    @discardableResult
    public func setHardwareMute(_ devID: AudioDeviceID, muted: Bool) -> Bool {
        var muteVal: UInt32 = muted ? 1 : 0
        var mainMuteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(devID, &mainMuteAddr) {
            var settable: DarwinBoolean = false
            if AudioObjectIsPropertySettable(devID, &mainMuteAddr, &settable) == noErr && settable.boolValue {
                return AudioObjectSetPropertyData(devID, &mainMuteAddr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &muteVal) == noErr
            }
        }

        var anySet = false
        for ch in preferredStereoChannels(devID) {
            var chMuteAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: ch
            )
            guard AudioObjectHasProperty(devID, &chMuteAddr) else { continue }
            var settable: DarwinBoolean = false
            guard AudioObjectIsPropertySettable(devID, &chMuteAddr, &settable) == noErr, settable.boolValue else { continue }
            if AudioObjectSetPropertyData(devID, &chMuteAddr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &muteVal) == noErr {
                anySet = true
            }
        }
        return anySet
    }

    public func setHardwareVolume(_ devID: AudioDeviceID, scalar: Float) -> Bool {
        let clamped = max(0.0, min(1.0, scalar))
        var success = false

        // 1. Write volume FIRST before touching Mute so unmuting from 0% never triggers a
        //    Mute listener that reads a stale 0.0 VirtualMainVolume and snaps the UI back to 0%!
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

        // 2. Fallback: main-element or preferred stereo VolumeScalar when VirtualMainVolume is absent
        if !success {
            var mainAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            if AudioObjectHasProperty(devID, &mainAddr) {
                var settable: DarwinBoolean = false
                if AudioObjectIsPropertySettable(devID, &mainAddr, &settable) == noErr && settable.boolValue {
                    var val = Float32(clamped)
                    if AudioObjectSetPropertyData(devID, &mainAddr, 0, nil, UInt32(MemoryLayout<Float32>.size), &val) == noErr {
                        success = true
                    }
                }
            }
        }
        if !success {
            for ch in preferredStereoChannels(devID) {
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

        // 3. Sync Mute state AFTER writing volume, and only when transitioning across the mute threshold
        let shouldMute = (clamped <= 0.001)
        if isHardwareMuted(devID) != shouldMute {
            _ = setHardwareMute(devID, muted: shouldMute)
        }
        return success
    }
}
