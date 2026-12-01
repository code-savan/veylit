// vol_probe.swift — prints default-output volume 3x per second for 6s
import CoreAudio
import Foundation

func defaultOutputDevice() -> AudioDeviceID? {
    var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                          mScope: kAudioObjectPropertyScopeGlobal,
                                          mElement: kAudioObjectPropertyElementMain)
    var id: AudioDeviceID = 0
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr else { return nil }
    return id
}

func volume(of device: AudioDeviceID) -> Float {
    var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar,
                                          mScope: kAudioDevicePropertyScopeOutput,
                                          mElement: 0)
    var out: Float = 0
    var size = UInt32(MemoryLayout<Float32>.size)
    if AudioObjectHasProperty(device, &addr), AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &out) == noErr {
        return out
    }
    var best: Float = 0
    for ch: UInt32 in [1, 2] {
        addr.mElement = ch
        var v: Float = 0
        if AudioObjectHasProperty(device, &addr), AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &v) == noErr {
            best = max(best, v)
        }
    }
    return best
}

guard let dev = defaultOutputDevice() else { print("no device"); exit(1) }
print("device:", dev)
let start = Date()
while Date().timeIntervalSince(start) < 6 {
    print(String(format: "t=%.1f vol=%.3f", -start.timeIntervalSinceNow, volume(of: dev)))
    Thread.sleep(forTimeInterval: 0.33)
}
