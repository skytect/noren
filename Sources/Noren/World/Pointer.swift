// The pointer follows keyboard focus: when focus moves to a window the pointer is not over, and
// the pointer is in a display's work area (not on the bar, where a click picked the workspace), it
// goes to the middle of where that window settles.
import AppKit
import NorenCore

final class Pointer: Part {
  private let world: World
  private var focused: WindowID?

  init(world: World) {
    self.world = world
  }

  func start() {
    world.onRevision { [unowned self] model in follow(model) }
  }

  private func follow(_ model: Model) {
    guard model.focusedWindow != focused else { return }
    focused = model.focusedWindow
    guard let window = focused,
      let target = model.layout.placements(at: 0).first(where: { $0.window == window })?.target,
      let pointer = CGEvent(source: nil)?.location, !target.contains(pointer),
      model.layout.displays.contains(where: { $0.spec.workArea.contains(pointer) })
    else { return }
    CGWarpMouseCursorPosition(CGPoint(x: target.midX, y: target.midY))
  }
}
