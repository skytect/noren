// Where the World puts each window, logged at debug level for each revision of the model
// (category `trace`), so a probe can hold what the window server shows against it
// (tools/flash-count). Nothing is worked out unless something streams the debug messages. One
// line per revision: the time since 1970, the revision, then each placed window's id, where it
// settles and whether it is on screen there, then what made the revision.
import Foundation
import NorenCore
import os

final class Trace: Part {
  private static let category = OSLog(subsystem: "local.noren", category: "trace")
  private let log = Logger(category)
  private let world: World

  init(world: World) {
    self.world = world
  }

  func start() {
    world.onRevision { [unowned self] model in
      guard Self.category.isEnabled(type: .debug) else { return }
      let now = Date().timeIntervalSince1970
      let windows = model.layout.placements(at: 0).map { placement in
        let target = placement.target
        return
          "\(placement.window):\(Int(target.minX)),\(Int(target.minY)),\(Int(target.width))x\(Int(target.height)):\(placement.isTargetVisible ? 1 : 0)"
      }
      let cause = world.cause.map { String(String(describing: $0).prefix(120)) } ?? ""
      log.debug(
        "rev \(now, format: .fixed(precision: 4)) \(model.revision) \(windows.joined(separator: " "), privacy: .public) by \(cause, privacy: .public)"
      )
    }
  }
}
