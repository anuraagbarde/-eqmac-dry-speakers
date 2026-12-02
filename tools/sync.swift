// sync <refInputUID> <micUID> <seconds>
// Records a digital reference (e.g. eqMac Export) and a microphone at the same time and prints how
// many ms later the sound reaches the mic than it appears in the reference (cross-correlation,
// aligned on CoreAudio host timestamps). Also prints a confidence figure (peak / typical level).
import CoreAudio
import Foundation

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
func rate(_ id: AudioObjectID) -> Double {
    var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var r = 0.0; var sz: UInt32 = 8
    AudioObjectGetPropertyData(id, &a, 0, nil, &sz, &r); return r
}
var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb)
func secs(_ host: UInt64) -> Double { Double(host) * Double(tb.numer) / Double(tb.denom) / 1e9 }

final class Rec {
    var samples = [Float](); var t0 = 0.0; var proc: AudioDeviceIOProcID?; let dev: AudioObjectID; let sr: Double
    let lock = NSLock()
    init(_ dev: AudioObjectID) {
        self.dev = dev; sr = rate(dev)
        AudioDeviceCreateIOProcIDWithBlock(&proc, dev, nil) { [unowned self] _, inData, inTime, _, _ in
            let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inData))
            guard let b = abl.first, let d = b.mData else { return }
            let ch = Int(b.mNumberChannels); if ch == 0 { return }
            let n = Int(b.mDataByteSize) / 4 / ch, p = d.assumingMemoryBound(to: Float.self)
            self.lock.lock()
            if self.samples.isEmpty { self.t0 = secs(inTime.pointee.mHostTime) }
            for i in 0..<n { var s: Float = 0; for c in 0..<ch { s += p[i * ch + c] }; self.samples.append(s) }
            self.lock.unlock()
        }
        AudioDeviceStart(dev, proc)
    }
    func stop() { AudioDeviceStop(dev, proc); AudioDeviceDestroyIOProcID(dev, proc!) }
}
let a = CommandLine.arguments
guard let rd = devByUID(a[1]), let md = devByUID(a[2]) else { print("device missing"); exit(1) }
let ref = Rec(rd), mic = Rec(md)
Thread.sleep(forTimeInterval: Double(a[3])!)
ref.stop(); mic.stop()
guard ref.sr == mic.sr, ref.samples.count > 20000, mic.samples.count > 20000 else { print("bad capture ref=\(ref.samples.count)@\(ref.sr) mic=\(mic.samples.count)@\(mic.sr)"); exit(1) }
// decimate by 4, remove DC
func dec(_ x: [Float]) -> [Float] {
    var o = [Float](); o.reserveCapacity(x.count / 4)
    var i = 0; while i + 4 <= x.count { o.append((x[i] + x[i+1] + x[i+2] + x[i+3]) / 4); i += 4 }
    let m = o.reduce(0, +) / Float(o.count); return o.map { $0 - m }
}
let r = dec(ref.samples), m = dec(mic.samples), fs = ref.sr / 4
let startOffset = mic.t0 - ref.t0                    // mic sample 0 is this many seconds after ref sample 0
let lo = Int(-0.10 * fs), hi = Int(0.60 * fs)
var corr = [Float](repeating: 0, count: hi - lo + 1)
r.withUnsafeBufferPointer { rp in m.withUnsafeBufferPointer { mp in
    for lag in lo...hi {            // mic[n + lag] vs ref[n]
        var s: Float = 0
        let n0 = max(0, -lag), n1 = min(r.count, m.count - lag)
        if n1 > n0 { for n in n0..<n1 { s += rp[n] * mp[n + lag] } }
        corr[lag - lo] = abs(s)
    }
} }
let peak = corr.max()!, idx = corr.firstIndex(of: peak)!
let med = corr.sorted()[corr.count / 2]
let delay = (Double(idx + lo) / fs + startOffset) * 1000
func rmsdb(_ x: [Float]) -> String { String(format: "%.0f", 20 * log10(sqrt(x.reduce(0) { $0 + $1 * $1 } / Float(x.count)) + 1e-9)) }
print(String(format: "delay=%.1f ms  confidence=%.1f  (ref %@ dB, mic %@ dB)", delay, peak / max(med, 1e-12), rmsdb(r), rmsdb(m)))
