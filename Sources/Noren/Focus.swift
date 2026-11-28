// The focused window, for the parts that mark it: the border rings it, the shade dims the windows
// under it. It is the World's model's focused window, told to each after every revision, changed
// or not: its level or frame may have changed.
import AppKit
import NorenCore

final class Focus: Part {
  private let world: World
  private var observers: [(CGWindowID?) -> Void] = []
  /// The focused window last told, nil when none is
  private(set) var window: CGWindowID?

  init(world: World) {
    self.world = world
  }

  /// Calls `observer` with the focused window after each revision.
  func observe(_ observer: @escaping (CGWindowID?) -> Void) {
    observers.append(observer)
  }

  func start() {
    world.onRevision { [unowned self] model in tell(model.focusedWindow) }
  }

  private func tell(_ window: CGWindowID?) {
    if window != self.window {
      // Its moves and its closing come only for a window asked about
      WindowEvents.watchWindowsOnScreen()
      self.window = window
    }
    for observer in observers { observer(window) }
  }
}
