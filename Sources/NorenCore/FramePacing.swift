// How often something redrawn on notifications is redrawn: the first notification at once, the rest
// at most once a frame of the display, and the display's frames asked for only while notifications
// keep coming. The border is fitted this way to the window server's notifications, which come for
// every step of a window dragged or resized, often several to a frame.

/// Paces redraws asked for by notifications to the display's frames.
public struct FramePacing: Sendable {
  /// What to do on a frame of the display
  public enum Frame: Equatable, Sendable {
    /// Redraw now: a notification waited for this frame
    case redraw
    /// Nothing waits, but the last frame had a redraw: keep the frames coming one more
    case idle
    /// Two frames without a redraw: stop asking for frames
    case stop
  }

  /// Whether a redraw was done since the last frame
  private var redrawnThisFrame = false
  /// Whether a notification waits for the next frame
  private var waiting = false

  public init() {}

  /// Takes a notification, and returns whether to redraw now (and to ask for the display's
  /// frames); otherwise it waits for the next frame.
  public mutating func notified() -> Bool {
    if redrawnThisFrame {
      waiting = true
      return false
    }
    redrawnThisFrame = true
    return true
  }

  /// Takes a frame of the display, and returns what to do on it.
  public mutating func frame() -> Frame {
    if waiting {
      waiting = false
      redrawnThisFrame = true
      return .redraw
    }
    if redrawnThisFrame {
      redrawnThisFrame = false
      return .idle
    }
    return .stop
  }

  /// Drops any pending frame state, e.g. when the display link stops or the target hides.
  public mutating func reset() {
    redrawnThisFrame = false
    waiting = false
  }
}
