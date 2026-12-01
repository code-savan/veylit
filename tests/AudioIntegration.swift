import Foundation
import CoreAudio

guard let device = Audio.defaultOutputDevice() else { fatalError("No output device") }
let original = Audio.snapshot(device)
guard original.supported && original.muteSupported else {
    print("SKIP: output does not support both hardware volume and mute")
    exit(0)
}
// Keep output silent throughout the probe; restore the exact original state.
func checkAudio() {
    defer {
        _ = Audio.setMuted(true, on: device)
        _ = Audio.setVolume(original.volume, on: device)
        _ = Audio.setMuted(original.muted, on: device)
    }
    precondition(Audio.setMuted(true, on: device))
    precondition(Audio.snapshot(device).effectiveVolume == 0)
    let lock = NSLock()
    var updates = 0
    let listener = VolumeWatcher()
    listener.start { lock.lock(); updates += 1; lock.unlock() }
    Thread.sleep(forTimeInterval: 0.1)
    precondition(Audio.setVolume(0.23, on: device))
    Thread.sleep(forTimeInterval: 0.1)
    let low = Audio.snapshot(device)
    precondition(abs(low.volume - 0.23) < 0.025 && low.effectiveVolume == 0)
    precondition(Audio.setVolume(0.61, on: device))
    Thread.sleep(forTimeInterval: 0.1)
    precondition(abs(Audio.snapshot(device).volume - 0.61) < 0.025)
    // Verify unmute without producing audio.
    precondition(Audio.setVolume(0, on: device))
    precondition(Audio.setMuted(false, on: device))
    Thread.sleep(forTimeInterval: 0.1)
    precondition(!Audio.snapshot(device).muted && Audio.snapshot(device).effectiveVolume == 0)
    lock.lock(); let count = updates; lock.unlock()
    precondition(count >= 3, "CoreAudio listeners must observe external writes")
    print("PASS: real-device volume read/write, mute/unmute, effective zero and live property notifications")
}
checkAudio()
let restored = Audio.snapshot(device)
precondition(abs(restored.volume - original.volume) < 0.025 && restored.muted == original.muted)
print("PASS: original hardware volume and mute restored")
