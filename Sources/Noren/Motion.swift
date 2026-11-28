// Windows moving with motion: the Dock payload glides each window AeroSpace moves to its new frame
// and grows each new window in as it fades in (Dock/glide.m). The payload reads whether it should
// from noren's user defaults (NOR_MOTION_KEY in NorenPrivate/DockProtocol.h), told when the value
// may have changed; Reduce Motion it reads itself.
import Foundation
import NorenCore
import NorenPrivate

final class Motion: Part {
  private let enable: Bool

  init(config: PartConfig) {
    enable = config.enable
  }

  func start() {
    UserDefaults.standard.set(enable, forKey: NOR_MOTION_KEY)
    DistributedNotificationCenter.default().postNotificationName(
      .init(NOR_MOTION_CHANGED), object: nil, deliverImmediately: true)
  }
}
