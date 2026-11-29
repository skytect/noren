// The trackpads' fingers as the World's gestures (TouchSwipe has the map): read through
// MultitouchSupport (Trackpads), which needs Input Monitoring. macOS's own three- and four-finger
// swipes and its four-finger pinch should be off, or both follow the same fingers.
import IOKit.hid
import NorenCore

final class Gestures: Part {
  private let world: World
  private var swipe = TouchSwipe()
  private var trackpads: Trackpads?

  init(world: World) {
    self.world = world
  }

  func start() {
    if !IOHIDRequestAccess(kIOHIDRequestTypeListenEvent) {
      Problems.report(
        "noren has no Input Monitoring permission: swipes are off until it is granted and noren"
          + " restarts")
    }
    do {
      trackpads = try Trackpads(
        frames: { [unowned self] frame in deliver(swipe.follow(frame)) },
        attached: { [unowned self] in deliver(swipe.reset()) })
    } catch {
      Problems.report("noren cannot read the trackpads: \(error)")
    }
  }

  private func deliver(_ gestures: [Gesture]) {
    for gesture in gestures { world.handle(.gesture(gesture)) }
  }
}
