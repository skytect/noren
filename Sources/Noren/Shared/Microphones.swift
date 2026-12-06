// Muting every microphone at once, in the device itself (its input mute), so every app records
// silence whatever level it sets: Slack, Zoom and browsers adjust the input volume themselves, but
// none unmutes a device. The apps' own mute buttons are left as they are.
//
// All the microphones with a mute go together, so a virtual microphone that records from the
// built-in one (a noise filter) is silenced through it. One without a mute of its own and with no
// source among them stays live; the microphones count as muted only while every one with a mute
// is, so one plugged in while muted shows as live.
import CoreAudio

enum Microphones {
  /// The input devices whose mute can be set.
  static var mutable: [AudioObjectID] {
    AudioObjects.devices.filter {
      AudioObjects.hasStreams($0, kAudioObjectPropertyScopeInput)
        && AudioObjects.isSettable($0, kAudioDevicePropertyMute, kAudioObjectPropertyScopeInput)
    }
  }

  /// Whether every microphone with a mute is muted; false when there is none.
  static var muted: Bool {
    let devices = mutable
    return !devices.isEmpty
      && devices.allSatisfy {
        (AudioObjects.value($0, kAudioDevicePropertyMute, kAudioObjectPropertyScopeInput)
          as UInt32?) == 1
      }
  }

  /// Mutes or unmutes every microphone with a mute; false when there is none, or one refused.
  static func set(muted: Bool) -> Bool {
    let devices = mutable
    let value: UInt32 = muted ? 1 : 0
    return !devices.isEmpty
      && devices.map {
        AudioObjects.set($0, kAudioDevicePropertyMute, kAudioObjectPropertyScopeInput, to: value)
      }.allSatisfy { $0 }
  }
}
