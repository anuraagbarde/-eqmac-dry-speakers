import CoreAudio
import Foundation
func running(_ id: AudioObjectID) -> UInt32 {
    var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var v: UInt32 = 0; var sz: UInt32 = 4
    AudioObjectGetPropertyData(id, &a, 0, nil, &sz, &v); return v
}
print(CommandLine.arguments.dropFirst().map { "\($0)=\(running(AudioObjectID($0)!))" }.joined(separator: " "))
