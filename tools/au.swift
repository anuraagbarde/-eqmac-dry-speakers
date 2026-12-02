import CoreAudio
import Foundation
import AudioToolbox

func addr(_ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: s, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}
func str(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String {
    var a = addr(sel); var v: Unmanaged<CFString>? = nil; var sz = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    let e = AudioObjectGetPropertyData(id, &a, 0, nil, &sz, &v)
    return e == noErr ? (v!.takeRetainedValue() as String) : "?"
}
func devices() -> [AudioObjectID] {
    var a = addr(kAudioHardwarePropertyDevices); var sz: UInt32 = 0
    AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &sz)
    var ids = [AudioObjectID](repeating: 0, count: Int(sz) / 4)
    AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &sz, &ids)
    return ids
}
func def(_ sel: AudioObjectPropertySelector) -> AudioObjectID {
    var a = addr(sel); var id: AudioObjectID = 0; var sz: UInt32 = 4
    AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &sz, &id); return id
}
func rate(_ id: AudioObjectID) -> Double {
    var a = addr(kAudioDevicePropertyNominalSampleRate); var r: Double = 0; var sz: UInt32 = 8
    AudioObjectGetPropertyData(id, &a, 0, nil, &sz, &r); return r
}
func byUID(_ uid: String) -> AudioObjectID? { devices().first { str($0, kAudioDevicePropertyDeviceUID) == uid } }
func vol(_ id: AudioObjectID) -> String {
    var a = addr(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
    var v: Float32 = 0; var sz: UInt32 = 4
    return AudioObjectGetPropertyData(id, &a, 0, nil, &sz, &v) == noErr ? String(format: "%.2f", v) : "-"
}
let args = CommandLine.arguments
switch args.count > 1 ? args[1] : "list" {
case "list":
    let d = def(kAudioHardwarePropertyDefaultOutputDevice), s = def(kAudioHardwarePropertyDefaultSystemOutputDevice)
    for id in devices() {
        var a = addr(kAudioAggregateDevicePropertyFullSubDeviceList); var l: CFArray? = nil; var sz = UInt32(MemoryLayout<CFArray?>.size)
        let sub = AudioObjectGetPropertyData(id, &a, 0, nil, &sz, &l) == noErr ? " subs=\(l as! [String])" : ""
        print("\(id)\t\(str(id, kAudioObjectPropertyName))\tuid=\(str(id, kAudioDevicePropertyDeviceUID))\trate=\(rate(id))\tvol=\(vol(id))\(id == d ? " [DEFAULT]" : "")\(id == s ? " [SYSTEM]" : "")\(sub)")
    }
case "setrate":
    guard let id = byUID(args[2]) else { print("no device"); exit(1) }
    var a = addr(kAudioDevicePropertyNominalSampleRate); var r = Double(args[3])!
    print("setrate err=\(AudioObjectSetPropertyData(id, &a, 0, nil, 8, &r))")
case "setdefault":
    guard var id = byUID(args[2]) else { print("no device"); exit(1) }
    var a = addr(kAudioHardwarePropertyDefaultOutputDevice)
    print("setdefault err=\(AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, 4, &id))")
case "setvol":
    guard let id = byUID(args[2]) else { print("no device"); exit(1) }
    var a = addr(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput); var v = Float32(args[3])!
    print("setvol err=\(AudioObjectSetPropertyData(id, &a, 0, nil, 4, &v))")
case "create": // create <uid> <name> <masterUID> <otherUID...>
    let subs = Array(args[4...])
    let desc: [String: Any] = [
        kAudioAggregateDeviceUIDKey: args[2], kAudioAggregateDeviceNameKey: args[3],
        kAudioAggregateDeviceIsStackedKey: 1, kAudioAggregateDeviceIsPrivateKey: 0,
        kAudioAggregateDeviceMainSubDeviceKey: subs[0],
        kAudioAggregateDeviceSubDeviceListKey: subs.enumerated().map { [kAudioSubDeviceUIDKey: $1, kAudioSubDeviceDriftCompensationKey: $0 == 0 ? 0 : 1] as [String: Any] },
    ]
    var out: AudioObjectID = 0
    print("create err=\(AudioHardwareCreateAggregateDevice(desc as CFDictionary, &out)) id=\(out)")
case "destroy":
    guard let id = byUID(args[2]) else { print("no device"); exit(1) }
    print("destroy err=\(AudioHardwareDestroyAggregateDevice(id))")
default: print("?")
}
