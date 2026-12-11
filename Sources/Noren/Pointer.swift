// The pointer following keyboard focus; PointerFollower (NorenCore) decides where it goes.
import CoreGraphics
import NorenCore
import os

final class Pointer: Part {
  private let log = Logger(subsystem: "local.noren", category: "pointer")
  private let aeroSpace: AeroSpaceClient
  private var follower = PointerFollower()
  /// The moves, in order, coalesced so only the latest target runs
  private let moves = SerialQueue()
  private var moveGeneration: UInt64 = 0

  init(aeroSpace: AeroSpaceClient) {
    self.aeroSpace = aeroSpace
  }

  /// Leaves the pointer where it is for the switch to `workspace` about to be made, as one picked
  /// with the pointer.
  func stay(forSwitchTo workspace: String) {
    follower.stay(forSwitchTo: workspace)
  }

  func handle(_ event: AeroSpaceEvent) {
    guard let target = follower.follow(event) else { return }
    moveGeneration &+= 1
    let gen = moveGeneration
    moves.enqueue { [self, aeroSpace, log] in
      guard gen == moveGeneration else { return }
      // Never yank the pointer while the user is holding the mouse button (dragging/resizing)
      guard !CGEventSource.buttonState(.hidSystemState, button: .left) else { return }
      do {
        _ = try await aeroSpace.run(["move-mouse", target.rawValue])
      } catch {
        // As on a workspace without windows, where there is nothing to move to
        log.debug("move-mouse \(target.rawValue, privacy: .public): \(error, privacy: .public)")
      }
    }
  }
}
