// Swallowing (NorenCore/Swallowing): a window opened from a terminal takes the terminal window's
// tile, and the terminal window waits hidden until that window closes, then comes back where it
// was. The World keeps which terminal each window swallowed (Model's `swallowed`) and brings it
// back; this part only sees each new tiled window once and tells the World what it swallows.
import Darwin
import NorenCore
import os

final class Swallow: Part {
  private let log = Logger(subsystem: "local.noren", category: "swallow")
  private let world: World
  /// The bundle ids of the terminals whose windows are swallowed
  private let terminals: Set<String>
  /// The windows already seen, so each is looked at once, as it opens; nil before the first
  /// revision, whose windows were open before noren and swallow nothing
  private var seen: Set<WindowID>?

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
    let windows = Set(model.windows.keys)
    // Seen before sending: a command sent here may come back as a revision at once
    let opened = seen.map { windows.subtracting($0) } ?? []
    seen = windows
    for window in opened where model.windows[window]?.kind == .tile {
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
