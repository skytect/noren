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
  /// staying where it is: the overview, open or on its way, or a window growing in. nil: at its
  /// frame.
  public var presented: CGRect?
  /// Where it comes to rest; a size that differs from its frame's is a resize under way
  public var target: CGRect?
  /// How opaque it is seen while shown: less while it fades in
  public var alpha: Double

  public init(
    frame: CGRect?, visible: Bool, presented: CGRect? = nil, target: CGRect? = nil,
    alpha: Double = 1
  ) {
    self.frame = frame
    self.visible = visible
    self.presented = presented
    self.target = target
    self.alpha = alpha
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
    let resizing = layout.resizing
    for placement in layout.placements(at: now) {
      let window = placement.window
      // A window the window server drags by its title bar is where the press has it: a move
      // from the Dock now would end that drag
      if windows[window]?.sticky == true || press?.follows == window {
        result[window] = Shown(frame: nil, visible: true)
        continue
      }
      var shown = Shown(
        frame: placement.frame, visible: placement.isVisible, target: placement.target)
      let size = windows[window]?.actual?.size
      if let opening = placement.opening {
        // niri's open animation (Transaction.swift) on the window at its app's size, so one its
        // app has not sized yet is scaled about its own centre, never stretched; held hidden
        // until it starts
        let own = CGRect(origin: placement.frame.origin, size: size ?? placement.frame.size)
        let scale = 0.5 + opening / 2
        shown.visible = shown.visible && opening > 0
        shown.alpha = opening
        shown.presented = own.insetBy(
          dx: own.width * (1 - scale) / 2, dy: own.height * (1 - scale) / 2)
      } else if let resizing, resizing.window == window, !placement.isFloating, let size {
        // An edge dragged with the mouse: the tile is shown at the size its app has drawn, its
        // other edges where the drag keeps them, so it follows the app with no cover
        var frame = CGRect(origin: placement.frame.origin, size: size)
        if resizing.edges.contains(.left) { frame.origin.x = placement.frame.maxX - size.width }
        if resizing.edges.contains(.top) { frame.origin.y = placement.frame.maxY - size.height }
        shown.frame = frame
        shown.target = frame
      }
      result[window] = shown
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
      let frame = CGRect(origin: origin, size: size)
      result[window.id] = Shown(frame: frame, visible: true, target: frame)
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
    public var alpha = 1.0
    /// How much of its cover shows, while one is up
    public var coverAlpha: Double?
    /// Where it was when the Dock was last asked to keep a capture of it
    public var kept: CGRect?
  }

  /// Sizes this close count as equal: apps round to whole points, terminals to cells
  public static let sizeSlack = 2.0

  public private(set) var applied: [WindowID: Applied] = [:]
  /// The origins last sent per window, newest last: the window server reports a move a frame or
  /// two after the Dock made it, by when the next one may have gone
  private var sent: [WindowID: [CGPoint]] = [:]
  private static let sentKept = 4
  /// The size each covered window was shown at as its cover went up
  private var covering: [WindowID: CGSize] = [:]

  public init() {}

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
  ///
  /// A window whose shown size differs from the one it comes to rest at is being resized by the
  /// Layout, which set the motion off once its app had the new size (Transaction.swift). It is
  /// seen through a cover, a still of how it looked as the resize began, taken before its app was
  /// asked: whole while the app has not yet taken another size, then crossfading into the live
  /// window as the shown size nears the app's, as niri's resize crossfades its snapshot into the
  /// window (`ResizeRenderElement`, tile.rs:1125-1180). At rest a window is seen as its app has
  /// it, never through a still.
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
        had = Applied(origin: had.origin, visible: false)
        covering[id] = nil
      } else {
        let actual = model.windows[id]?.actual?.size
        // The live window itself is zoomed (a presented frame with no cover up), and is no longer
        let unzooms = had.presented != nil && !had.covered && want.presented == nil
        var coverAlpha: Double?
        if let frame = want.frame {
          if had.origin != frame.origin {
            op.origin = frame.origin
            had.origin = frame.origin
            sent[id, default: []].append(frame.origin)
            if sent[id]!.count > Self.sentKept { sent[id]!.removeFirst() }
          }
          // Only for a window already shown, whose still is of it, and not while its zoom comes
          // off: the cover would go up over the window still zoomed
          if let target = want.target, !Self.sameSize(frame.size, target.size),
            had.visible == true, !unzooms
          {
            let from = covering[id] ?? frame.size
            covering[id] = from
            coverAlpha = Self.coverAlpha(shown: frame.size, from: from, actual: actual)
          } else {
            covering[id] = nil
          }
        }
        let covers = coverAlpha != nil
        if covers != had.covered { op.covered = covers }
        if let coverAlpha, coverAlpha != had.coverAlpha { op.coverAlpha = coverAlpha }
        had.covered = covers
        had.coverAlpha = coverAlpha
        // Seen elsewhere than where it is (zoomed, growing in, or its cover's frame). A zoom comes
        // off by clearing the transform (WindowOp.unpresented), whatever size its app gave the
        // window; a cover's frame goes with the cover
        let seen = want.presented ?? (covers ? want.frame : nil)
        if unzooms {
          op.presented = WindowOp.unpresented
        } else if let at = seen, at != had.presented {
          op.presented = at
        }
        // The Dock shows the window through a partial cover where the cover is presented
        if op.coverAlpha != nil, op.presented == nil, let at = seen { op.presented = at }
        had.presented = seen
        if had.visible != true {
          op.visible = true
          had.visible = true
        }
        if want.alpha != had.alpha {
          op.alpha = want.alpha
          had.alpha = want.alpha
        }
        // A capture to close with, of the window at rest as it is seen: the Dock keeps one per
        // shown window and drops it when the window moves, is covered or hidden
        if let frame = want.frame, frame == (want.target ?? frame), seen == nil, !covers,
          want.alpha == 1, actual.map({ Self.sameSize($0, frame.size) }) == true,
          had.kept != frame
        {
          op.keep = true
          had.kept = frame
        } else if covers || had.kept != want.frame {
          had.kept = nil
        }
      }
      applied[id] = had
      if op != WindowOp(window: id) { ops.append(op) }
    }
    for id in applied.keys where shown[id] == nil {
      applied[id] = nil
      covering[id] = nil
      sent[id] = nil
    }
    return ops
  }

  /// How much of a cover shows over its window shown at `shown`: all of it until the app has a
  /// size other than `from`, the one shown as the cover went up, then the share of the way from
  /// `from` to the app's size still to go, so the cover is gone as the shown size reaches it.
  static func coverAlpha(shown: CGSize, from: CGSize, actual: CGSize?) -> Double {
    guard let actual, !sameSize(actual, from) else { return 1 }
    func distance(_ a: CGSize, _ b: CGSize) -> Double {
      max(abs(a.width - b.width), abs(a.height - b.height))
    }
    return min(distance(shown, actual) / distance(from, actual), 1)
  }

  static func sameSize(_ a: CGSize, _ b: CGSize) -> Bool {
    abs(a.width - b.width) <= sizeSlack && abs(a.height - b.height) <= sizeSlack
  }
}
