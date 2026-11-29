// What a reduction asks of the outside, and what each display frame sends to the Dock.
import CoreGraphics

/// Asked of apps, over Accessibility, by the windows part: sizes and focus only. Positions,
/// visibility and motion never go this way (Frame does them).
public enum Effect: Equatable, Sendable {
  /// Latest wins per window: an answer for an older generation is dropped. `from` is where the
  /// window is put before it is sized: its tile's top-left, moved inside the tile's display. macOS
  /// keeps a window it sizes inside the display it is on, from where it stands, so one lower down
  /// (an app cascades its new windows), further right, or on another display would come out short
  /// or narrow. The next frame puts it where it is shown.
  case setSize(WindowID, CGSize, from: CGPoint, generation: UInt64)
  case focus(WindowID)
  /// Focus no app's window: the workspace shown is empty, so keys go to noren's own window rather
  /// than to the one hidden there before
  case unfocus
  case close(WindowID)
  /// Quits the app: its last window was asked to close and it is one of `[close] quit-apps`
  case quit(pid: Int32)
}

/// How a window out of view is hidden. One choice for every window, so a morning test flips it
/// (NIRI-PLAN.md 2.4 and section 8: off-screen parking is out, AppKit pulls titled windows back).
public enum HideMethod: String, Equatable, Codable, Sendable {
  /// System alpha 0 plus the ignore-events tag, left where it is. Alpha 0 alone drops it out of
  /// hit testing (spike S2), so an app clearing the tag changes nothing; the payload sets the tag
  /// again with every op that touches the window
  case transparent
  /// Ordered out of the window list as well
  case orderedOut
}

/// One change to one window, in one display frame's Dock transaction. Fields left nil are left as
/// they are.
public struct WindowOp: Equatable, Sendable {
  public var window: WindowID
  /// A server-side move of the real window: its top-left corner
  public var origin: CGPoint?
  /// Shown (true) or hidden by the HideMethod (false)
  public var visible: Bool?
  /// Where the window is seen when that differs from its real frame: a transform on the live
  /// window (scale down only), or its cover while one is up; `unpresented` clears the transform
  public var presented: CGRect?

  /// A presented frame that shows the window as it is, its transform cleared. Not its own frame:
  /// the Dock reads the window's real size, which its app may have kept from the size asked, and a
  /// transform onto the frame asked would scale it.
  public static let unpresented = CGRect.zero
  /// Put a still capture over the window, at its presented frame, while its app resizes it; false
  /// takes the cover away
  public var covered: Bool?
  /// Ordered just above this window (0: to the top of its level)
  public var above: WindowID?

  public init(
    window: WindowID, origin: CGPoint? = nil, visible: Bool? = nil, presented: CGRect? = nil,
    covered: Bool? = nil, above: WindowID? = nil
  ) {
    self.window = window
    self.origin = origin
    self.visible = visible
    self.presented = presented
    self.covered = covered
    self.above = above
  }
}

/// Everything one display frame changes, applied by the Dock payload as one SLS transaction.
public struct Frame: Equatable, Sendable {
  public var hideMethod: HideMethod
  public var ops: [WindowOp]

  public init(hideMethod: HideMethod, ops: [WindowOp]) {
    self.hideMethod = hideMethod
    self.ops = ops
  }

  public var isEmpty: Bool { ops.isEmpty }
}
