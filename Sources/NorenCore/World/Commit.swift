// From the model to the Dock, once per display frame: where each window is seen and whether it
// shows (`shown`), then only what changed since the Dock last applied it (`Committer`). The Dock
// applies one Frame as one window-server transaction, so everything in it lands together.
import CoreGraphics

/// How one window is seen at a time.
public struct Shown: Equatable, Sendable {
  /// Where it is seen; nil for one left where it is (a pinned window)
  public var frame: CGRect?
  public var visible: Bool
  /// Where it is seen when not at its frame, through a transform (scale down only), the window
  /// staying where it is: the overview, open or on its way. nil: at its frame.
  public var presented: CGRect?

  public init(frame: CGRect?, visible: Bool, presented: CGRect? = nil) {
    self.frame = frame
    self.visible = visible
    self.presented = presented
  }
}

extension Model {
  /// Every window noren shows or hides, at `now`: tiled and floating ones where the Layout has
  /// them, pinned ones over whatever workspace their display shows, special ones centred on the
  /// display showing the special workspace, and the rest (a swallowed terminal, a special window
  /// put away) hidden. Windows classified `ignore` are shown where their app has them: the Dock
  /// holds every new document window hidden until it is shown, so even one noren does not place
  /// needs that once.
  public func shown(at now: Double) -> [WindowID: Shown] {
    if layout.overviewZoom(at: now) < 1 { return overview(at: now) }
    var result: [WindowID: Shown] = [:]
    for placement in layout.placements(at: now) {
      // A window the window server drags by its title bar is where the press has it: a move
      // from the Dock now would end that drag
      if windows[placement.window]?.sticky == true || press?.follows == placement.window {
        result[placement.window] = Shown(frame: nil, visible: true)
      } else {
        var frame = placement.frame
        // A window its app keeps smaller than its tile sits in the tile's middle, as niri's tile
        // centres a window smaller than itself (tile.rs `window_loc`)
        if let most = windows[placement.window]?.maximumSize, !placement.isFloating {
          let size = CGSize(
            width: min(frame.width, most.width), height: min(frame.height, most.height))
          frame = CGRect(
            x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width,
            height: size.height)
        }
        result[placement.window] = Shown(frame: frame, visible: placement.isVisible)
      }
    }
    let specialArea = layout.displays.first { specialShown.contains($0.id) }?.spec.workArea
    for window in windows.values where result[window.id] == nil {
      guard window.kind != .ignore else {
        result[window.id] = Shown(frame: nil, visible: true)
        continue
      }
      guard window.special, let area = specialArea, let size = window.actual?.size else {
        result[window.id] = Shown(frame: nil, visible: false)
        continue
      }
      let origin = CGPoint(x: area.midX - size.width / 2, y: area.midY - size.height / 2)
      result[window.id] = Shown(frame: CGRect(origin: origin, size: size), visible: true)
    }
    return result
  }

  /// The overview (OverviewZoom), as far open as it is at `now`: every placed window stays where
  /// it is, seen zoomed out with its display's workspace stack, and shown while that is on its
  /// display. The rest are hidden.
  private func overview(at now: Double) -> [WindowID: Shown] {
    var zooms: [DisplayID: OverviewZoom] = [:]
    for display in layout.displays {
      zooms[display.id] = layout.overview(of: display, at: now)
    }
    var result: [WindowID: Shown] = [:]
    for placement in layout.placements(at: now) {
      guard let zoom = zooms[placement.display] else { continue }
      let presented = zoom.presented(placement.frame)
      result[placement.window] = Shown(
        frame: nil, visible: zoom.shows(presented), presented: presented)
    }
    for window in windows.values where window.kind != .ignore && result[window.id] == nil {
      result[window.id] = Shown(frame: nil, visible: false)
    }
    return result
  }
}

/// What the Dock has applied to each window, and the ops that bring it to what is shown now.
public struct Committer: Equatable, Sendable {
  /// What the Dock last applied to one window
  public struct Applied: Equatable, Sendable {
    public var origin: CGPoint?
    public var visible: Bool?
    public var covered = false
    public var presented: CGRect?
  }

  /// A new window shows once its app has it at the size asked, or this long after it appeared
  public static let revealLimit = 0.3
  /// A cover comes down this long after it went up for a size, sized or not: an app may keep
  /// another size for good (a minimum it does not report)
  public static let coverLimit = 1.0
  /// Sizes this close count as equal: apps round to whole points, terminals to cells
  public static let sizeSlack = 2.0

  public private(set) var applied: [WindowID: Applied] = [:]
  /// The origins last sent per window, newest last: the window server reports a move a frame or
  /// two after the Dock made it, by when the next one may have gone
  private var sent: [WindowID: [CGPoint]] = [:]
  private static let sentKept = 4
  /// When each window not yet shown was first seen
  private var waiting: [WindowID: Double] = [:]
  /// Each window's cover for the size it went up for: up until the app has that size, or for
  /// `coverLimit`
  private var covering: [WindowID: Cover] = [:]
  private struct Cover: Equatable {
    var since: Double
    var size: CGSize
    var up: Bool
  }

  public init() {}

  /// Nothing waits on time: no window held back for its size
  public var isIdle: Bool { waiting.isEmpty && !covering.values.contains(where: \.up) }

  /// Forgets everything applied, as when the payload comes back into a new Dock: the next frame
  /// sends it all again.
  public mutating func reset() {
    applied = [:]
    covering = [:]
    sent = [:]
  }

  /// Follows a window-server fact about what the Dock set: a window someone else moved (its app,
  /// a title-bar drag) is moved again by the next frame to where it is shown. A move the Dock
  /// made itself reports the origin it was sent, changes nothing, and is answered true: an echo.
  /// A window reported created, even one known before (an app may order one in again), is
  /// held hidden by the Dock until an op shows or hides it, so nothing applied to it holds.
  @discardableResult
  public mutating func observe(_ fact: WindowFact) -> Bool {
    if fact.kind == .created {
      applied[fact.window] = nil
      covering[fact.window] = nil
      sent[fact.window] = nil
      return false
    }
    guard fact.kind == .moved, applied[fact.window]?.origin != nil else { return false }
    // The Dock sends a frame of motion in fractions of a point; the window server keeps whole ones
    let seen = fact.frame.origin
    if sent[fact.window]?.contains(where: { abs($0.x - seen.x) < 1 && abs($0.y - seen.y) < 1 })
      == true
    {
      return true
    }
    applied[fact.window]?.origin = nil
    return false
  }

  /// The ops that bring the Dock from what it applied to `shown`, given each window's `actual`
  /// frame in `model`.
  public mutating func ops(for shown: [WindowID: Shown], in model: Model, at now: Double)
    -> [WindowOp]
  {
    var ops: [WindowOp] = []
    for (id, want) in shown.sorted(by: { $0.key < $1.key }) {
      var had = applied[id] ?? Applied()
      var op = WindowOp(window: id)
      if !want.visible {
        if had.visible != false { op.visible = false }
        if had.covered { op.covered = false }
        // A zoom comes off a window hidden too (the overview closing on a column scrolled away,
        // or another workspace's), or it shows zoomed when it is next seen
        if had.presented != nil && !had.covered { op.presented = WindowOp.unpresented }
        had.presented = nil
        had.visible = false
        had.covered = false
        covering[id] = nil
      } else {
        let actual = model.windows[id]?.actual
        let sized = want.frame.map { frame in
          actual.map { Self.sameSize($0.size, frame.size) } ?? false
        }
        // The live window itself is zoomed (a presented frame with no cover up), and is no longer
        let unzooms = had.presented != nil && !had.covered && want.presented == nil
        var covers = false
        if let frame = want.frame {
          if had.origin != frame.origin {
            op.origin = frame.origin
            had.origin = frame.origin
            sent[id, default: []].append(frame.origin)
            if sent[id]!.count > Self.sentKept { sent[id]!.removeFirst() }
          }
          // Shown through a cover while its app resizes it, but only once it has been shown, and
          // not while its zoom comes off: the cover would go up over the window still zoomed, and
          // the zoom stay on once it came down
          if sized == false && had.visible == true && !unzooms {
            let since = covering[id].flatMap { $0.size == frame.size ? $0.since : nil } ?? now
            covers = now - since < Self.coverLimit
            covering[id] = Cover(since: since, size: frame.size, up: covers)
          } else {
            covering[id] = nil
          }
        }
        if covers != had.covered { op.covered = covers }
        had.covered = covers
        // Seen elsewhere than where it is (zoomed, or its cover's frame). A zoom comes off by
        // clearing the transform (WindowOp.unpresented), whatever size its app gave the window; a
        // cover's frame goes with the cover
        let seen = want.presented ?? (covers ? want.frame : nil)
        if unzooms {
          op.presented = WindowOp.unpresented
        } else if let at = seen, at != had.presented {
          op.presented = at
        }
        had.presented = seen
        if had.visible != true {
          let since = waiting[id] ?? now
          waiting[id] = since
          if sized != false || now - since >= Self.revealLimit {
            op.visible = true
            had.visible = true
            waiting[id] = nil
          }
        }
      }
      applied[id] = had
      if op != WindowOp(window: id) { ops.append(op) }
    }
    for id in applied.keys where shown[id] == nil {
      applied[id] = nil
      waiting[id] = nil
      covering[id] = nil
      sent[id] = nil
    }
    return ops
  }

  private static func sameSize(_ a: CGSize, _ b: CGSize) -> Bool {
    abs(a.width - b.width) <= sizeSlack && abs(a.height - b.height) <= sizeSlack
  }
}
