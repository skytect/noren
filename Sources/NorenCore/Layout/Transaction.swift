// What waits on apps, after niri's transactions (niri 0e0d706c src/utils/transaction.rs) and its
// open animation (src/layout/opening_window.rs). niri shows a window at a new size only once its
// client has committed that size: a tile opening joins the layout as it maps, and a resize animates
// from the commit (`Tile::update_window`, src/layout/tile.rs:272-395), its neighbours with it. Here
// the Layout changes at once, so a change that asks tiles for new sizes, or brings in a new one,
// holds the motion it starts, and the open animation of a window it opens, where it starts until
// those tiles' apps have the sizes, or the transaction's limit passes. Then the neighbours make
// room, the sizes glide, and the new window grows in, all from the same frame.

import CoreGraphics

/// Tiles asked for new sizes, and the motion waiting on them.
public struct Transaction: Equatable, Sendable {
  /// The size each tile is asked for, by window
  public internal(set) var sizes: [WindowID: CGSize]
  /// When the held motion sets off whether the apps have the sizes or not
  public let deadline: Double

  /// niri's `TIME_LIMIT` (transaction.rs:18): an app slow to answer holds nothing up for longer
  public static let limit = 0.3
  /// A tile whose size changes by less than this in both directions waits for nothing, as niri
  /// animates no resize under 10 points (`RESIZE_ANIMATION_THRESHOLD`, tile.rs)
  static let threshold = 10.0
}

/// niri's open animation: the window grows from half its size about its centre and fades in,
/// over 150 ms eased out exponentially (opening_window.rs:125-132, niri-config/src/animations.rs:
/// 220-230).
enum Opening {
  static let duration = 0.15

  /// How far an open animation starting at `start` is at `time`, from 0 (not yet started) towards
  /// 1, eased; nil once it is over. With motion off it is over as it starts.
  static func progress(from start: Double, at time: Double, instant: Bool) -> Double? {
    let elapsed = time - start
    if elapsed >= (instant ? 0 : duration) { return nil }
    let linear = max(elapsed, 0) / duration
    return 1 - pow(2, -10 * linear)
  }
}

extension Layout {
  /// Ends the transaction once its deadline has passed: what it held has set off by then.
  public mutating func expireTransaction(at now: Double) {
    if let pending = transaction, now >= pending.deadline { transaction = nil }
  }

  /// Sets off the held motion and open animations at `now`, ending the transaction: its tiles'
  /// apps have the sizes asked.
  public mutating func release(at now: Double) {
    transaction = nil
    for d in displays.indices {
      for w in displays[d].workspaces.indices { displays[d].workspaces[w].release(at: now) }
    }
  }

  /// Adds the tiles `change` gave a new size, or brought in, on a shown workspace to the
  /// transaction, opening one if none is, and while one is, holds everything set moving `now`
  /// until its deadline. `before` is each window's laid-out size before the change.
  mutating func awaitSizes(from before: [WindowID: CGSize], at now: Double) {
    expireTransaction(at: now)
    var asked: [WindowID: CGSize] = [:]
    forEachWindow(at: now, settled: false) { d, w, placed in
      guard !placed.isFloating, !placed.isMoving, w == displays[d].activeWorkspace else { return }
      let size = placed.frame.size
      let resized = before[placed.window].map {
        max(abs($0.width - size.width), abs($0.height - size.height)) >= Transaction.threshold
      }
      if resized ?? true || transaction?.sizes[placed.window] != nil {
        asked[placed.window] = size
      }
    }
    if !asked.isEmpty {
      var pending = transaction ?? Transaction(sizes: [:], deadline: now + Transaction.limit)
      pending.sizes.merge(asked) { $1 }
      transaction = pending
    }
    guard let deadline = transaction?.deadline else { return }
    for d in displays.indices {
      for w in displays[d].workspaces.indices {
        displays[d].workspaces[w].hold(from: now, until: deadline)
      }
    }
  }
}

extension Workspace {
  /// Holds the view's motion, the windows' and their open animations, where begun at `now` or
  /// later, until `deadline`.
  mutating func hold(from now: Double, until deadline: Double) {
    if case .moving(var spring) = view {
      spring.hold(from: now, until: deadline)
      view = .moving(spring)
    }
    func held(_ start: Double?) -> Double? { start.map { $0 >= now ? max($0, deadline) : $0 } }
    for c in columns.indices {
      for t in columns[c].tiles.indices {
        columns[c].tiles[t].motion?.hold(from: now, until: deadline)
        columns[c].tiles[t].opening = held(columns[c].tiles[t].opening)
      }
    }
    for f in floating.indices {
      floating[f].motion?.hold(from: now, until: deadline)
      floating[f].opening = held(floating[f].opening)
    }
  }

  /// Sets off at `now` whatever is held.
  mutating func release(at now: Double) {
    if case .moving(var spring) = view {
      spring.release(at: now)
      view = .moving(spring)
    }
    for c in columns.indices {
      for t in columns[c].tiles.indices {
        columns[c].tiles[t].motion?.release(at: now)
        columns[c].tiles[t].opening = columns[c].tiles[t].opening.map { min($0, now) }
      }
    }
    for f in floating.indices {
      floating[f].motion?.release(at: now)
      floating[f].opening = floating[f].opening.map { min($0, now) }
    }
  }
}
