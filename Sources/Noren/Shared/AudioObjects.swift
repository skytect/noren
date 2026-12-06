// Reading and writing CoreAudio object properties: a device's volume and mute, the device list, a
// process's devices. Shared by the bar's audio reading (Status/Audio) and `noren mic`
// (Microphones).
import CoreAudio

enum AudioObjects {
  static let system = AudioObjectID(kAudioObjectSystemObject)

  static func address(
    _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope
  ) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(
      mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
  }

  /// The value of a fixed-size property, or nil when `object` does not have it.
  static func value<Value: BitwiseCopyable & ExpressibleByIntegerLiteral>(
    _ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
    _ scope: AudioObjectPropertyScope
  ) -> Value? {
    var address = address(selector, scope)
    guard AudioObjectHasProperty(object, &address) else { return nil }
    var value: Value = 0
    var size = UInt32(MemoryLayout<Value>.size)
    guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else {
      return nil
    }
    return value
  }

  /// Sets a fixed-size property; false when `object` does not have it or refuses the value.
  @discardableResult
  static func set<Value: BitwiseCopyable>(
    _ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
    _ scope: AudioObjectPropertyScope, to value: Value
  ) -> Bool {
    var address = address(selector, scope)
    var value = value
    return AudioObjectSetPropertyData(
      object, &address, 0, nil, UInt32(MemoryLayout<Value>.size), &value) == noErr
  }

  /// Whether `object` has the property and lets it be set.
  static func isSettable(
    _ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
    _ scope: AudioObjectPropertyScope
  ) -> Bool {
    var address = address(selector, scope)
    var settable: DarwinBoolean = false
    return AudioObjectHasProperty(object, &address)
      && AudioObjectIsPropertySettable(object, &address, &settable) == noErr
      && settable.boolValue
  }

  /// The objects a list property holds: devices, processes, a process's devices.
  static func list(
    _ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
    _ scope: AudioObjectPropertyScope
  ) -> [AudioObjectID] {
    var address = address(selector, scope)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0
    else { return [] }
    var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &ids) == noErr else {
      return []
    }
    return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
  }

  /// Whether `device` has streams in `scope`: input for a microphone, output for a speaker.
  static func hasStreams(_ device: AudioObjectID, _ scope: AudioObjectPropertyScope) -> Bool {
    !list(device, kAudioDevicePropertyStreams, scope).isEmpty
  }

  /// Every audio device.
  static var devices: [AudioObjectID] {
    list(system, kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal)
  }
}
