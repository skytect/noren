// Swallowing (NorenCore/Swallowing): a window opened from a terminal takes the terminal window's
// tile, and the terminal window waits hidden until that window closes, then comes back where it
// was. The World keeps which terminal each window swallowed (Model's `swallowed`) and brings it
// back; this part looks at each tiled window as it opens, once, and tells the World what it swallows.
import Darwin
import NorenCore
import os

final class Swallow: Part {
  private let log = Logger(subsystem: "local.noren", category: "swallow")
  private let world: World
  /// The bundle ids of the terminals whose windows are swallowed
  private let terminals: Set<String>
  private var opened = OpenedWindows()

  init(config: SwallowConfig, world: World) {
    self.world = world
    terminals = Set(config.terminals)
  }

  func start() {
    world.onRevision { [unowned self] model in swallowOpened(in: model) }
  }

  /// Has each tiled window opened since the last revision swallow the terminal window before it,
  /// if its app was started there.
  private func swallowOpened(in model: Model) {
    // Taken before sending: a command sent here may come back as a revision at once
    for window in opened.take(from: model) where model.windows[window]?.kind == .tile {
      guard
        let terminal = Swallowing.swallowed(
          by: window, in: model, terminals: terminals, parent: Self.parent)
      else { continue }
      log.info("window \(window) swallows terminal window \(terminal)")
      world.send(.setSwallowed(child: window, terminal: terminal))
    }
  }

  /// The process that started `pid`, nil when it cannot be read
  private static func parent(_ pid: Int32) -> Int32? {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    guard sysctl(&name, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
    return info.kp_eproc.e_ppid
  }
}
