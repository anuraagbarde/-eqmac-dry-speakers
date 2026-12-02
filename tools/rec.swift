import CoreAudio
import Foundation
// rec <deviceUID> <seconds> <freq...> : records input, prints level (dB) at each freq
func devByUID(_ uid: String) -> AudioObjectID? {
    var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var sz: UInt32 = 0
    AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &sz)
    var ids = [AudioObjectID](repeating: 0, count: Int(sz) / 4)
    AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &sz, &ids)
    for id in ids {
        var u = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceUID, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var v: Unmanaged<CFString>? = nil; var s = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        if AudioObjectGetPropertyData(id, &u, 0, nil, &s, &v) == noErr, (v!.takeRetainedValue() as String) == uid { return id }
    }
    return nil
}
let args = CommandLine.arguments
guard let dev = devByUID(args[1]) else { print("no device"); exit(1) }
let secs = Double(args[2])!
var ra = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
var sr: Double = 0; var rs: UInt32 = 8
AudioObjectGetPropertyData(dev, &ra, 0, nil, &rs, &sr)
var samples = [Float](); samples.reserveCapacity(Int(sr * secs) + 4096)
let lock = NSLock()
var procID: AudioDeviceIOProcID?
let e1 = AudioDeviceCreateIOProcIDWithBlock(&procID, dev, nil) { _, inData, _, _, _ in
    let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inData))
    guard let b = abl.first, let d = b.mData else { return }
    let ch = Int(b.mNumberChannels), n = Int(b.mDataByteSize) / 4 / max(ch, 1)
    let p = d.assumingMemoryBound(to: Float.self)
    lock.lock(); for i in 0..<n { samples.append(p[i * ch]) }; lock.unlock()
}
let e2 = AudioDeviceStart(dev, procID)
print("create=\(e1) start=\(e2) sr=\(sr)")
Thread.sleep(forTimeInterval: secs)
AudioDeviceStop(dev, procID)
lock.lock(); let s = samples; lock.unlock()
let rms = sqrt(s.reduce(0) { $0 + Double($1 * $1) } / Double(max(s.count, 1)))
print("frames=\(s.count) rms=\(String(format: "%.1f", 20 * log10(rms + 1e-12))) dB")
for f in args.dropFirst(3).compactMap({ Double($0) }) {
    var re = 0.0, im = 0.0
    for (i, x) in s.enumerated() { let ph = 2 * Double.pi * f * Double(i) / sr; re += Double(x) * cos(ph); im += Double(x) * sin(ph) }
    let amp = 2 * sqrt(re * re + im * im) / Double(max(s.count, 1))
    print("\(Int(f)) Hz: \(String(format: "%.1f", 20 * log10(amp + 1e-12))) dB")
}
