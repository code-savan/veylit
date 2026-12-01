import Foundation
import CoreAudio

struct AudioSnapshot {
    var volume: Float = 0
    var supported = false
    var muted = false
    var muteSupported = false
    var name = "No output device"
    var effectiveVolume: Float { muted ? 0 : volume }
}

enum Audio {
    static func address(_ selector: AudioObjectPropertySelector, _ element: UInt32 = 0) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput, mElement: element)
    }
    static func writable(_ device: AudioDeviceID, _ address: AudioObjectPropertyAddress) -> Bool {
        var address = address; var flag: DarwinBoolean = false
        return AudioObjectHasProperty(device, &address) && AudioObjectIsPropertySettable(device, &address, &flag) == noErr && flag.boolValue
    }
    static func defaultOutputDevice() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        var id: AudioDeviceID = 0; var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr, id != 0 else { return nil }
        return id
    }
    static func snapshot(_ device: AudioDeviceID?) -> AudioSnapshot {
        guard let device else { return AudioSnapshot() }
        var result = AudioSnapshot()
        var nameAddress = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        var name: Unmanaged<CFString>?; var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        if AudioObjectGetPropertyData(device, &nameAddress, 0, nil, &size, &name) == noErr, let name { result.name = name.takeUnretainedValue() as String }
        var levels: [Float] = []
        for element: UInt32 in [0, 1, 2] {
            var property = address(kAudioDevicePropertyVolumeScalar, element)
            var value: Float = 0; size = UInt32(MemoryLayout<Float>.size)
            if AudioObjectHasProperty(device, &property), AudioObjectGetPropertyData(device, &property, 0, nil, &size, &value) == noErr {
                levels.append(max(0, min(1, value)))
                result.supported = result.supported || writable(device, property)
                if element == 0 && result.supported { break }
            }
        }
        result.volume = levels.isEmpty ? 0 : levels.reduce(0, +) / Float(levels.count)
        for element: UInt32 in [0, 1, 2] {
            var property = address(kAudioDevicePropertyMute, element)
            var value: UInt32 = 0; size = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectHasProperty(device, &property), AudioObjectGetPropertyData(device, &property, 0, nil, &size, &value) == noErr {
                result.muted = result.muted || value != 0
                result.muteSupported = result.muteSupported || writable(device, property)
                if element == 0 && result.muteSupported { break }
            }
        }
        return result
    }
    static func volume(of device: AudioDeviceID) -> Float { snapshot(device).effectiveVolume }
    @discardableResult static func setVolume(_ requested: Float, on device: AudioDeviceID) -> Bool {
        guard requested.isFinite else { return false }
        var value = max(0, min(1, requested)); var success = false
        for element: UInt32 in [0, 1, 2] {
            var property = address(kAudioDevicePropertyVolumeScalar, element)
            guard writable(device, property) else { continue }
            let written = AudioObjectSetPropertyData(device, &property, 0, nil, UInt32(MemoryLayout<Float>.size), &value) == noErr
            success = success || written
            if element == 0 && written { break }
        }
        return success
    }
    @discardableResult static func setMuted(_ muted: Bool, on device: AudioDeviceID) -> Bool {
        var value: UInt32 = muted ? 1 : 0; var success = false
        for element: UInt32 in [0, 1, 2] {
            var property = address(kAudioDevicePropertyMute, element)
            guard writable(device, property) else { continue }
            let written = AudioObjectSetPropertyData(device, &property, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
            success = success || written
            if element == 0 && written { break }
        }
        return success
    }
}

final class VolumeWatcher {
    private let queue = DispatchQueue(label: "veylit.audio")
    private var device: AudioDeviceID?
    private var listener: AudioObjectPropertyListenerBlock?
    private var defaultListener: AudioObjectPropertyListenerBlock?
    private var callback: (() -> Void)?
    private var addresses: [AudioObjectPropertyAddress] {
        [kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyMute].flatMap { selector in
            [UInt32(0), 1, 2].map { Audio.address(selector, $0) }
        }
    }
    func start(onChange: @escaping () -> Void) {
        callback = onChange
        queue.async {
            var property = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.watch() }
            self.defaultListener = block
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &property, self.queue, block)
            self.watch()
        }
    }
    private func watch() {
        if let device, let listener { for var property in addresses { AudioObjectRemovePropertyListenerBlock(device, &property, queue, listener) } }
        device = Audio.defaultOutputDevice()
        if let device {
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.callback?() }
            listener = block
            for var property in addresses where AudioObjectHasProperty(device, &property) {
                AudioObjectAddPropertyListenerBlock(device, &property, queue, block)
            }
        }
        callback?()
    }
}
