// DrySpeakers: copies eqMac's un-EQ'd "eqMac Export" stream to the MacBook speakers
// while eqMac (EQ'd) plays to another device. Idle whenever eqMac is off or is
// itself playing to the speakers.
import CoreAudio
import AVFoundation
import Foundation
import AudioToolbox
import AppKit

let exportUID = "EQMOutputExport", captureUID = "EQMOutputCapture", speakerUID = "BuiltInSpeakerDevice"
let sys = AudioObjectID(kAudioObjectSystemObject)

func addr(_ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: s, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}
func str(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String {
    var a = addr(sel); var v: Unmanaged<CFString>? = nil; var sz = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    return AudioObjectGetPropertyData(id, &a, 0, nil, &sz, &v) == noErr ? (v!.takeRetainedValue() as String) : ""
}
func devices() -> [AudioObjectID] {
    var a = addr(kAudioHardwarePropertyDevices); var sz: UInt32 = 0
    AudioObjectGetPropertyDataSize(sys, &a, 0, nil, &sz)
    var ids = [AudioObjectID](repeating: 0, count: Int(sz) / 4)
    AudioObjectGetPropertyData(sys, &a, 0, nil, &sz, &ids)
    return ids
}
func byUID(_ uid: String) -> AudioObjectID? { devices().first { str($0, kAudioDevicePropertyDeviceUID) == uid } }
func defaultOutput() -> AudioObjectID {
    var a = addr(kAudioHardwarePropertyDefaultOutputDevice); var id: AudioObjectID = 0; var sz: UInt32 = 4
    AudioObjectGetPropertyData(sys, &a, 0, nil, &sz, &id); return id
}
func rate(_ id: AudioObjectID) -> Double {
    var a = addr(kAudioDevicePropertyNominalSampleRate); var r = 0.0; var sz: UInt32 = 8
    AudioObjectGetPropertyData(id, &a, 0, nil, &sz, &r); return r
}
func setRate(_ id: AudioObjectID, _ r: Double) {
    var a = addr(kAudioDevicePropertyNominalSampleRate); var v = r
    AudioObjectSetPropertyData(id, &a, 0, nil, 8, &v)
}
func isRunning(_ id: AudioObjectID) -> Bool {
    var a = addr(kAudioDevicePropertyDeviceIsRunningSomewhere); var v: UInt32 = 0; var sz: UInt32 = 4
    AudioObjectGetPropertyData(id, &a, 0, nil, &sz, &v); return v != 0
}
var lastActive = Date.distantPast
func log(_ s: String) { FileHandle.standardError.write("\(Date()) \(s)\n".data(using: .utf8)!) }

// Stereo ring buffer (single writer = input callback, single reader = output callback).
final class Ring {
    let cap = 1 << 16
    var buf: UnsafeMutablePointer<Float>
    var w = 0                   // frames written (monotonic)
    var rpos = 0.0              // fractional read position (monotonic)
    var primed = false
    var smooth = 0.0            // smoothed buffer fill, frames
    init() { buf = .allocate(capacity: cap * 2); buf.initialize(repeating: 0, count: cap * 2) }
}

// Delay (ms) between eqMac Export and the speakers. Tune live with:
//   defaults write local.dryspeakers delayMs -float 40
var targetFrames = 0.0          // read by the output callback

// Speaker gain follows eqMac's volume and mute (i.e. the volume keys), so both outputs move together.
// The MacBook Pro Speakers slider in Audio MIDI Setup then acts as the balance between the two.
// Turn off with: defaults write local.dryspeakers followVolume -bool false
var gainTarget: Float = 1       // read by the output callback
func followedGain(_ capture: AudioObjectID) -> Float {
    if UserDefaults.standard.object(forKey: "followVolume") != nil, !UserDefaults.standard.bool(forKey: "followVolume") { return 1 }
    var m = addr(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput); var muted: UInt32 = 0; var sz: UInt32 = 4
    if AudioObjectGetPropertyData(capture, &m, 0, nil, &sz, &muted) == noErr, muted != 0 { return 0 }
    var a = addr(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput); var v: Float32 = 1; sz = 4
    if AudioObjectGetPropertyData(capture, &a, 0, nil, &sz, &v) != noErr { return 1 }
    return v * v                // square law: 50% on the slider is about -12 dB
}
func configuredDelayMs() -> Double {
    let v = UserDefaults.standard.double(forKey: "delayMs")
    return v > 0 ? min(max(v, 1), 500) : 10
}

final class Bridge {
    let ring = Ring()
    var inProc: AudioDeviceIOProcID?, outProc: AudioDeviceIOProcID?
    let inDev: AudioObjectID, outDev: AudioObjectID
    init?(inDev: AudioObjectID, outDev: AudioObjectID, sr: Double) {
        self.inDev = inDev; self.outDev = outDev
        let ring = self.ring, mask = ring.cap - 1
        // Small IO buffers on both sides: each buffer costs its length in delay (32 frames = 0.7 ms, 512 = 11 ms), and the
        // speakers must not lag the eqMac -> headphone path. (Per-process setting in CoreAudio.)
        for d in [inDev, outDev] {
            var a = addr(kAudioDevicePropertyBufferFrameSize); var n: UInt32 = 32
            AudioObjectSetPropertyData(d, &a, 0, nil, 4, &n)
        }
        var e = AudioDeviceCreateIOProcIDWithBlock(&inProc, inDev, nil) { _, inData, _, _, _ in
            let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inData))
            guard let b = abl.first, let d = b.mData else { return }
            let ch = Int(b.mNumberChannels); if ch == 0 { return }
            let n = Int(b.mDataByteSize) / 4 / ch, p = d.assumingMemoryBound(to: Float.self)
            var w = ring.w
            for i in 0..<n {
                let o = (w & mask) * 2
                ring.buf[o] = p[i * ch]; ring.buf[o + 1] = p[i * ch + (ch > 1 ? 1 : 0)]
                w += 1
            }
            ring.w = w
        }
        if e != noErr { return nil }
        var lastTarget = 0.0
        var gain: Float = gainTarget
        e = AudioDeviceCreateIOProcIDWithBlock(&outProc, outDev, nil) { _, _, _, outData, _ in
            let abl = UnsafeMutableAudioBufferListPointer(outData)
            var frames = 0
            for b in abl where b.mNumberChannels > 0 { frames = max(frames, Int(b.mDataByteSize) / 4 / Int(b.mNumberChannels)) }
            let target = targetFrames
            if target != lastTarget { lastTarget = target; ring.primed = false }       // delay changed: re-align
            var fill = Double(ring.w) - ring.rpos
            if !ring.primed, fill >= target + Double(frames) {
                // The writer delivers in chunks, so start one output buffer above the target.
                ring.rpos = Double(ring.w) - target - Double(frames); ring.primed = true
                ring.smooth = target; fill = target + Double(frames)
            }
            // Underrun, or far off target (device hiccup): drop out and re-align.
            if ring.primed, fill < Double(frames) * 1.01 + 4 || fill > target + sr * 0.2 { ring.primed = false }
            var ratio = 1.0
            if ring.primed {
                // Drift correction: fill measured at the start of each callback, smoothed, then the
                // read speed is nudged by at most 0.3% so the delay stays at the target.
                ring.smooth += 0.02 * ((fill - Double(frames)) - ring.smooth)
                ratio = 1 + min(max((ring.smooth - target) / sr * 0.5, -0.003), 0.003)
            }
            let ok = ring.primed, base = ring.rpos, buf = ring.buf
            var chBase = 0
            for b in abl {
                guard let d = b.mData else { continue }
                let ch = Int(b.mNumberChannels), n = ch == 0 ? 0 : Int(b.mDataByteSize) / 4 / ch
                let p = d.assumingMemoryBound(to: Float.self)
                if !ok { for i in 0..<(n * ch) { p[i] = 0 }; chBase += ch; continue }
                var g = gain
                let gt = gainTarget
                for i in 0..<n {
                    g += (gt - g) * 0.002                                   // ~10 ms ramp, no zipper noise
                    let pos = base + Double(i) * ratio
                    let i1 = Int(pos), t = Float(pos - Double(i1))
                    for c in 0..<ch {
                        let src = chBase + c
                        if src >= 2 { p[i * ch + c] = 0; continue }
                        // 4-point Hermite interpolation
                        let y0 = buf[((i1 - 1) & mask) * 2 + src], y1 = buf[(i1 & mask) * 2 + src]
                        let y2 = buf[((i1 + 1) & mask) * 2 + src], y3 = buf[((i1 + 2) & mask) * 2 + src]
                        let c1 = 0.5 * (y2 - y0), c2 = y0 - 2.5 * y1 + 2 * y2 - 0.5 * y3
                        let c3 = 0.5 * (y3 - y0) + 1.5 * (y1 - y2)
                        p[i * ch + c] = (((c3 * t + c2) * t + c1) * t + y1) * g
                    }
                }
                gain = g
                chBase += ch
            }
            if ok { ring.rpos = base + Double(frames) * ratio }
        }
        if e != noErr { AudioDeviceDestroyIOProcID(inDev, inProc!); return nil }
        if AudioDeviceStart(inDev, inProc) != noErr || AudioDeviceStart(outDev, outProc) != noErr { stop(); return nil }
    }
    func stop() {
        if let p = outProc { AudioDeviceStop(outDev, p); AudioDeviceDestroyIOProcID(outDev, p); outProc = nil }
        if let p = inProc { AudioDeviceStop(inDev, p); AudioDeviceDestroyIOProcID(inDev, p); inProc = nil }
    }
}

var bridge: Bridge?
var captureDev: AudioObjectID = 0
func tick() {
    // Run only when eqMac is the system output AND is feeding the headphone jack (not AirPods etc.).
    var want = false
    var exp: AudioObjectID = 0, spk: AudioObjectID = 0
    // "Pause speakers" in the menu: no bridge, so nothing is read from eqMac Export.
    if !UserDefaults.standard.bool(forKey: "paused"),
       let e = byUID(exportUID), let c = byUID(captureUID), let s = byUID(speakerUID),
       defaultOutput() == c, str(c, kAudioObjectPropertyName).hasPrefix("External Headphones") {
        // Only bridge while some app is actually playing into eqMac (plus 5 s tail),
        // so the helper never keeps audio devices (or the Mac) awake on its own.
        if isRunning(c) { lastActive = Date() }
        if Date().timeIntervalSince(lastActive) < 5 { want = true; exp = e; spk = s; captureDev = c }
    }
    if let b = bridge, !want || b.inDev != exp || b.outDev != spk || rate(exp) != rate(spk) {
        b.stop(); bridge = nil; log("stopped")
    }
    if want {
        let t = configuredDelayMs() * rate(exp) / 1000
        if t != targetFrames { targetFrames = t; log("delay = \(configuredDelayMs()) ms") }
    }
    if want { gainTarget = followedGain(captureDev) }
    if want && bridge == nil {
        if rate(spk) != rate(exp) { setRate(spk, rate(exp)); return }
        bridge = Bridge(inDev: exp, outDev: spk, sr: rate(exp))
        log(bridge == nil ? "failed to start" : "started: eqMac Export -> MacBook Pro Speakers @ \(rate(exp)) Hz")
    }
}

// Menu bar control: a slider for the speaker delay. Writes the same delayMs default as
//   defaults write local.dryspeakers delayMs -float 40
// and applies it at once (the audio drops out for a moment while it re-aligns).
@MainActor final class MenuControl: NSObject {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let label = NSTextField(labelWithString: "")
    let status = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let pause = NSMenuItem(title: "Pause speakers", action: #selector(togglePause), keyEquivalent: "")
    let slider = NSSlider(value: 10, minValue: 1, maxValue: 200, target: nil, action: nil)
    override init() {
        super.init()
        item.button?.image = NSImage(systemSymbolName: "hifispeaker.2", accessibilityDescription: "DrySpeakers")
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 60))
        label.frame = NSRect(x: 16, y: 34, width: 250, height: 18)
        let minus = NSButton(title: "\u{2212}", target: self, action: #selector(step(_:))); minus.tag = -1
        let plus = NSButton(title: "+", target: self, action: #selector(step(_:))); plus.tag = 1
        minus.frame = NSRect(x: 10, y: 4, width: 32, height: 26); plus.frame = NSRect(x: 238, y: 4, width: 32, height: 26)
        slider.frame = NSRect(x: 46, y: 6, width: 188, height: 22)
        slider.target = self; slider.action = #selector(slid); slider.isContinuous = true
        for s in [label, minus, slider, plus] { v.addSubview(s) }
        let menu = NSMenu()
        let row = NSMenuItem(); row.view = v
        menu.addItem(row); menu.addItem(.separator()); menu.addItem(status)
        let reset = NSMenuItem(title: "Reset to 10 ms", action: #selector(resetDelay), keyEquivalent: ""); reset.target = self
        menu.addItem(reset)
        pause.target = self; menu.addItem(pause)
        item.menu = menu
        refresh()
    }
    func set(_ ms: Double) {
        let v = min(max(ms.rounded(), 1), 200)
        UserDefaults.standard.set(v, forKey: "delayMs")
        if let b = bridge { targetFrames = v * rate(b.inDev) / 1000 }      // apply now, not on the next tick
        refresh()
    }
    @objc func slid() { set(slider.doubleValue) }
    @objc func step(_ b: NSButton) { set(configuredDelayMs().rounded() + Double(b.tag)) }
    @objc func resetDelay() { set(10) }
    @objc func togglePause() {
        UserDefaults.standard.set(!UserDefaults.standard.bool(forKey: "paused"), forKey: "paused")
        tick(); refresh()
    }
    func refresh() {
        let ms = configuredDelayMs()
        label.stringValue = String(format: "Speaker delay: %.0f ms  (higher = later)", ms)
        slider.doubleValue = ms
        let paused = UserDefaults.standard.bool(forKey: "paused")
        pause.state = paused ? .on : .off
        item.button?.image = NSImage(systemSymbolName: paused ? "speaker.slash" : "hifispeaker.2", accessibilityDescription: "DrySpeakers")
        if paused { status.title = "Paused (not reading any audio)" } else if let b = bridge {
            // Smoothed buffer level: sits at the set delay when drift correction is holding.
            status.title = String(format: "Running, buffer at %.1f ms", b.ring.smooth / rate(b.inDev) * 1000)
        } else { status.title = "Idle (eqMac is not playing to the headphone jack)" }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let menuControl = MainActor.assumeIsolated { MenuControl() }
func every(_ s: Double, _ f: @escaping () -> Void) {
    // Common modes, so the timers keep firing while the menu is open.
    RunLoop.main.add(Timer(timeInterval: s, repeats: true) { _ in f() }, forMode: .common)
}
AVCaptureDevice.requestAccess(for: .audio) { ok in
    log("audio input access: \(ok)")
    DispatchQueue.main.async {
        tick()
        every(1.0) { tick() }
        every(0.1) { if bridge != nil, captureDev != 0 { gainTarget = followedGain(captureDev) } }
        every(0.5) { MainActor.assumeIsolated { menuControl.refresh() } }
    }
}
signal(SIGTERM) { _ in exit(0) }
app.run()
