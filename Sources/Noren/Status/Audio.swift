// The output volume and whether a microphone is in use, from CoreAudio, read again whenever a
// property they depend on changes:
//
//   volume      the default output device's virtual main volume and mute, with a listener on each
//               and on which device is the default
//   microphone  an input device running somewhere. A device that also plays (a headset) runs for
//               its output alone, so it counts only while a process records from it
//               (kAudioProcessPropertyIsRunningInput). Not that property alone: the system's
//               speech recognition and virtual microphones record without the microphone running.
//   muted       every microphone with a mute muted (Microphones), with a listener on each mute
import AudioToolbox
import CoreAudio
import NorenCore

final class Audio {
  private let changed: (_ output: StatusReadings.Output?, _ microphone: Bool, _ muted: Bool) -> Void
  /// The properties already listened to, so each gets one listener.
  private var listening: Set<Listener> = []

  private struct Listener: Hashable {
    let object: AudioObjectID
    let selector: AudioObjectPropertySelector
    let scope: AudioObjectPropertyScope
  }

  /// Reads the output and the microphones now, and again on every change; `changed` gets the
  /// default output (nil when there is none), whether a microphone is in use, and whether the
  /// microphones are muted.
  init(
    changed: @escaping (_ output: StatusReadings.Output?, _ microphone: Bool, _ muted: Bool) -> Void
  ) {
    self.changed = changed
    let system = AudioObjects.system
    listen(system, kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
    listen(system, kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal)
    listen(system, kAudioHardwarePropertyProcessObjectList, kAudioObjectPropertyScopeGlobal)
    read()
  }

  private func read() {
    changed(output(), microphoneInUse(), microphonesMuted())
  }

  private func output() -> StatusReadings.Output? {
    guard
      let device: AudioObjectID = AudioObjects.value(
        AudioObjects.system, kAudioHardwarePropertyDefaultOutputDevice,
        kAudioObjectPropertyScopeGlobal),
      device != kAudioObjectUnknown
    else { return nil }
    listen(
      device, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput
    )
    listen(device, kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput)
    // A device without a volume control (HDMI, some interfaces) shows without a level
    let volume: Float32? = AudioObjects.value(
      device, kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
      kAudioObjectPropertyScopeOutput)
    let mute: UInt32? = AudioObjects.value(
      device, kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput)
    return StatusReadings.Output(
      volume: volume.map { Double(min(1, max(0, $0))) }, muted: (mute ?? 0) != 0)
  }

  private func microphoneInUse() -> Bool {
    for device in AudioObjects.devices
    where AudioObjects.hasStreams(device, kAudioObjectPropertyScopeInput) {
      listen(device, kAudioDevicePropertyDeviceIsRunningSomewhere, kAudioObjectPropertyScopeGlobal)
      let running: UInt32? = AudioObjects.value(
        device, kAudioDevicePropertyDeviceIsRunningSomewhere, kAudioObjectPropertyScopeGlobal)
      guard (running ?? 0) != 0 else { continue }
      if !AudioObjects.hasStreams(device, kAudioObjectPropertyScopeOutput) || isRecorded(device) {
        return true
      }
    }
    return false
  }

  private func microphonesMuted() -> Bool {
    for device in Microphones.mutable {
      listen(device, kAudioDevicePropertyMute, kAudioObjectPropertyScopeInput)
    }
    return Microphones.muted
  }

  /// Whether some process records from `device`.
  private func isRecorded(_ device: AudioObjectID) -> Bool {
    for process in AudioObjects.list(
      AudioObjects.system, kAudioHardwarePropertyProcessObjectList,
      kAudioObjectPropertyScopeGlobal)
    {
      listen(process, kAudioProcessPropertyIsRunningInput, kAudioObjectPropertyScopeGlobal)
      let running: UInt32? = AudioObjects.value(
        process, kAudioProcessPropertyIsRunningInput, kAudioObjectPropertyScopeGlobal)
      guard (running ?? 0) != 0 else { continue }
      if AudioObjects.list(process, kAudioProcessPropertyDevices, kAudioObjectPropertyScopeInput)
        .contains(device)
      {
        return true
      }
    }
    return false
  }

  /// Reads everything again whenever `selector` changes on `object`; once per property.
  private func listen(
    _ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
    _ scope: AudioObjectPropertyScope
  ) {
    let listener = Listener(object: object, selector: selector, scope: scope)
    guard !listening.contains(listener) else { return }
    var address = AudioObjects.address(selector, scope)
    guard AudioObjectHasProperty(object, &address) else { return }
    let status = AudioObjectAddPropertyListenerBlock(object, &address, .main) {
      [weak self] _, _ in
      MainActor.assumeIsolated { self?.read() }
    }
    if status == noErr { listening.insert(listener) }
  }
}
