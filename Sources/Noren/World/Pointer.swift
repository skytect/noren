// The pointer follows keyboard focus (NorenCore/PointerFollower): to the window focus moves to,
// or to the display of an empty workspace focus moves to.
import AppKit
import NorenCore

final class Pointer: Part {
  private let world: World
  private var follower = PointerFollower()

  init(world: World) {
    self.world = world
  }

  func start() {
    world.onRevision { [unowned self] model in follow(model) }
  }

  private func follow(_ model: Model) {
    guard let pointer = CGEvent(source: nil)?.location,
      let target = follower.target(for: model, pointer: pointer)
    else { return }
    CGWarpMouseCursorPosition(target)
  }
}
