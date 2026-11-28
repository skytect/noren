// What noren's engine has the Dock show of each window, and the changes that get it there. The
// Dock payload (Dock/engine.m) keeps no layout: it applies one display frame's changes per message,
// in one window server transaction. So noren remembers what the Dock shows and sends only what
// changed since. Coordinates are the window server's: points from the main display's top-left
// corner, y down, as SLSGetWindowBounds gives them.

import CoreGraphics

/// How the Dock shows one window.
public struct WindowShowing: Equatable, Sendable {
  /// Where the window server has the window's top-left.
  public var origin: CGPoint
  /// Where the window is seen: through its transform, or through its cover while it has one. The
  /// window's own frame shows it as it is; a transform only scales down.
  public var presented: CGRect
  /// Seen and taking clicks. A hidden window is at alpha 0, and clicks go through it.
  public var visible: Bool
  /// While the window is covered by a still capture of itself (its app is resizing it), the
  /// largest size the cover is presented at; nil while uncovered. A covered window's alpha and
  /// presented frame are its cover's.
  public var cover: CGSize?

  public init(origin: CGPoint, presented: CGRect, visible: Bool, cover: CGSize? = nil) {
    self.origin = origin
    self.presented = presented
    self.visible = visible
    self.cover = cover
  }
}

/// One window's changes in a display frame, as the Dock's NOROp carries them.
public struct WindowOp: Equatable, Sendable {
  /// What changes; each reads only its own fields of the op.
  public struct Changes: OptionSet, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    /// The window server moves the window to `origin`.
    public static let move = Changes(rawValue: 1 << 0)
    /// The window goes to alpha 1 and takes clicks when `visible`, else alpha 0 and clicks go
    /// through it.
    public static let visibility = Changes(rawValue: 1 << 1)
    /// The window, or its cover, is seen at `presented`.
    public static let present = Changes(rawValue: 1 << 2)
    /// A cover goes up, presented up to `reach` without stretching.
    public static let cover = Changes(rawValue: 1 << 3)
    /// The cover comes down.
    public static let uncover = Changes(rawValue: 1 << 4)
  }

  public let window: WindowID
  public let changes: Changes
  public let origin: CGPoint
  public let presented: CGRect
  public let visible: Bool
  public let reach: CGSize
}

/// What the Dock shows of each window, as far as noren has told it.
public struct DockCommit: Sendable {
  private var shown: [WindowID: WindowShowing] = [:]

  public init() {}

  /// The changes that take the Dock from what it shows to `wanted`, in window order; `wanted` is
  /// then what it shows. A window noren has not shown before gets every change, as the Dock's
  /// state of it is unknown. A window left out of `wanted` is left as it is and forgotten.
  public mutating func ops(to wanted: [WindowID: WindowShowing]) -> [WindowOp] {
    defer { shown = wanted }
    return wanted.keys.sorted().compactMap { window in
      let next = wanted[window]!
      let changes = Self.changes(from: shown[window], to: next)
      guard !changes.isEmpty else { return nil }
      return WindowOp(
        window: window, changes: changes, origin: next.origin, presented: next.presented,
        visible: next.visible, reach: next.cover ?? .zero)
    }
  }

  /// Forgets what the Dock shows, so the next `ops(to:)` sends every change again: after the Dock
  /// restarted, or the engine was turned on again.
  public mutating func forget() {
    shown = [:]
  }

  private static func changes(from shown: WindowShowing?, to next: WindowShowing)
    -> WindowOp.Changes
  {
    guard let shown else {
      return [.move, .visibility, .present, next.cover == nil ? [] : .cover]
    }
    var changes: WindowOp.Changes = []
    if shown.origin != next.origin { changes.insert(.move) }
    if shown.visible != next.visible { changes.insert(.visibility) }
    // A cover takes the window's alpha and presented frame, and gives them back as it comes down
    if (shown.cover == nil) != (next.cover == nil) {
      changes.formUnion([next.cover == nil ? .uncover : .cover, .visibility, .present])
    }
    if shown.presented != next.presented { changes.insert(.present) }
    return changes
  }
}
