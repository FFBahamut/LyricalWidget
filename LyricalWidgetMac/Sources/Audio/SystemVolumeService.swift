import Foundation
import CoreAudio
import AudioToolbox

/// Controls macOS default output master volume and mute state via CoreAudio,
/// with AppleScript volume-settings fallback for devices without virtual main volume.
final class SystemVolumeService {
    private let lock = NSLock()
    private var defaultDeviceID: AudioDeviceID = kAudioObjectUnknown
    private var isDisposed = false

    private var defaultDeviceListener: AudioObjectPropertyListenerBlock?
    private var volumeListener: AudioObjectPropertyListenerBlock?
    private var muteListener: AudioObjectPropertyListenerBlock?

    var onVolumeChanged: ((Float, Bool) -> Void)?

    init() {
        initializeDevice()
        installDefaultDeviceListener()
    }

    deinit {
        dispose()
    }

    var volume: Float {
        get {
            lock.lock()
            let dev = defaultDeviceID
            lock.unlock()
            if let v = readCoreAudioVolume(deviceID: dev) {
                return v
            }
            return readAppleScriptVolume().volume
        }
        set {
            let clamped = max(0.0, min(1.0, newValue))
            lock.lock()
            let dev = defaultDeviceID
            lock.unlock()
            if !writeCoreAudioVolume(deviceID: dev, value: clamped) {
                writeAppleScriptVolume(clamped)
            }
        }
    }

    var isMuted: Bool {
        get {
            lock.lock()
            let dev = defaultDeviceID
            lock.unlock()
            if let m = readCoreAudioMute(deviceID: dev) {
                return m
            }
            return readAppleScriptVolume().muted
        }
        set {
            lock.lock()
            let dev = defaultDeviceID
            lock.unlock()
            if !writeCoreAudioMute(deviceID: dev, muted: newValue) {
                writeAppleScriptMute(newValue)
            }
        }
    }

    func toggleMute() {
        isMuted = !isMuted
    }

    func stepVolume(_ delta: Float) {
        let cur = volume
        let next = max(0.0, min(1.0, cur + delta))
        volume = next
        if delta > 0 && isMuted {
            isMuted = false
        }
    }

    private func initializeDevice() {
        lock.lock()
        removeDeviceListenersLocked()
        var devID: AudioDeviceID = kAudioObjectUnknown
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &devID)
        if status == noErr && devID != kAudioObjectUnknown {
            defaultDeviceID = devID
            installDeviceListenersLocked(deviceID: devID)
        } else {
            defaultDeviceID = kAudioObjectUnknown
        }
        lock.unlock()
    }

    private func installDefaultDeviceListener() {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self = self else { return }
            self.initializeDevice()
            self.onVolumeChanged?(self.volume, self.isMuted)
        }
        defaultDeviceListener = block
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, DispatchQueue.main, block)
    }

    private func installDeviceListenersLocked(deviceID: AudioDeviceID) {
        var vAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        let vBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self = self else { return }
            self.onVolumeChanged?(self.volume, self.isMuted)
        }
        volumeListener = vBlock
        if AudioObjectHasProperty(deviceID, &vAddr) {
            AudioObjectAddPropertyListenerBlock(deviceID, &vAddr, DispatchQueue.main, vBlock)
        }

        var mAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        let mBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self = self else { return }
            self.onVolumeChanged?(self.volume, self.isMuted)
        }
        muteListener = mBlock
        if AudioObjectHasProperty(deviceID, &mAddr) {
            AudioObjectAddPropertyListenerBlock(deviceID, &mAddr, DispatchQueue.main, mBlock)
        }
    }

    private func removeDeviceListenersLocked() {
        let dev = defaultDeviceID
        guard dev != kAudioObjectUnknown else { return }
        if let vBlock = volumeListener {
            var vAddr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(dev, &vAddr, DispatchQueue.main, vBlock)
            volumeListener = nil
        }
        if let mBlock = muteListener {
            var mAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(dev, &mAddr, DispatchQueue.main, mBlock)
            muteListener = nil
        }
    }

    private func readCoreAudioVolume(deviceID: AudioDeviceID) -> Float? {
        guard deviceID != kAudioObjectUnknown else { return nil }
        var vol: Float32 = 0.5
        var size = UInt32(MemoryLayout<Float32>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &addr),
           AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &vol) == noErr {
            return vol
        }
        addr.mSelector = kAudioDevicePropertyVolumeScalar
        addr.mElement = 1
        if AudioObjectHasProperty(deviceID, &addr),
           AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &vol) == noErr {
            return vol
        }
        return nil
    }

    private func writeCoreAudioVolume(deviceID: AudioDeviceID, value: Float) -> Bool {
        guard deviceID != kAudioObjectUnknown else { return false }
        var vol: Float32 = value
        let size = UInt32(MemoryLayout<Float32>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &addr) {
            var settable: DarwinBoolean = false
            AudioObjectIsPropertySettable(deviceID, &addr, &settable)
            if settable.boolValue {
                return AudioObjectSetPropertyData(deviceID, &addr, 0, nil, size, &vol) == noErr
            }
        }
        addr.mSelector = kAudioDevicePropertyVolumeScalar
        var anySet = false
        for ch: UInt32 in [1, 2] {
            addr.mElement = ch
            if AudioObjectHasProperty(deviceID, &addr) {
                var settable: DarwinBoolean = false
                AudioObjectIsPropertySettable(deviceID, &addr, &settable)
                if settable.boolValue {
                    if AudioObjectSetPropertyData(deviceID, &addr, 0, nil, size, &vol) == noErr {
                        anySet = true
                    }
                }
            }
        }
        return anySet
    }

    private func readCoreAudioMute(deviceID: AudioDeviceID) -> Bool? {
        guard deviceID != kAudioObjectUnknown else { return nil }
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &addr),
           AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &muted) == noErr {
            return muted != 0
        }
        return nil
    }

    private func writeCoreAudioMute(deviceID: AudioDeviceID, muted: Bool) -> Bool {
        guard deviceID != kAudioObjectUnknown else { return false }
        var val: UInt32 = muted ? 1 : 0
        let size = UInt32(MemoryLayout<UInt32>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &addr) {
            var settable: DarwinBoolean = false
            AudioObjectIsPropertySettable(deviceID, &addr, &settable)
            if settable.boolValue {
                return AudioObjectSetPropertyData(deviceID, &addr, 0, nil, size, &val) == noErr
            }
        }
        return false
    }

    private func readAppleScriptVolume() -> (volume: Float, muted: Bool) {
        guard let script = NSAppleScript(source: "get volume settings") else { return (0.5, false) }
        var err: NSDictionary?
        let desc = script.executeAndReturnError(&err)
        if err != nil { return (0.5, false) }
        let volInt = desc.forKeyword(FourCharCode(0x6F766F6C))?.int32Value ?? 50 // 'ovol'
        let mutedBool = desc.forKeyword(FourCharCode(0x6F6D7574))?.booleanValue ?? false // 'omut'
        return (Float(max(0, min(100, volInt))) / 100.0, mutedBool)
    }

    private func writeAppleScriptVolume(_ val: Float) {
        let pct = Int(round(val * 100))
        if let script = NSAppleScript(source: "set volume output volume \(pct)") {
            var err: NSDictionary?
            script.executeAndReturnError(&err)
        }
    }

    private func writeAppleScriptMute(_ muted: Bool) {
        let src = muted ? "set volume with output muted" : "set volume without output muted"
        if let script = NSAppleScript(source: src) {
            var err: NSDictionary?
            script.executeAndReturnError(&err)
        }
    }

    func dispose() {
        lock.lock()
        if isDisposed {
            lock.unlock()
            return
        }
        isDisposed = true
        removeDeviceListenersLocked()
        if let dBlock = defaultDeviceListener {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, DispatchQueue.main, dBlock)
            defaultDeviceListener = nil
        }
        defaultDeviceID = kAudioObjectUnknown
        lock.unlock()
    }
}
