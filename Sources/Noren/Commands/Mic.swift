// `noren mic [mute|unmute]`: mutes every microphone in the device itself, or unmutes them; with
// no argument, flips them (Microphones). The bar shows a slashed microphone while they are muted.
import Foundation

enum Mic {
  static let usage = "usage: noren mic [mute|unmute]"

  static func run(_ arguments: [String]) -> Int32 {
    let muted: Bool
    switch arguments {
    case []: muted = !Microphones.muted
    case ["mute"]: muted = true
    case ["unmute"]: muted = false
    default: return Commands.fail(usage, status: 2)
    }
    guard Microphones.set(muted: muted) else {
      return Commands.fail(
        Microphones.mutable.isEmpty
          ? "mic: no microphone has a mute" : "mic: a microphone refused to change")
    }
    print(muted ? "muted" : "unmuted")
    return 0
  }
}
