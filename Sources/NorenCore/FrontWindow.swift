// What says which window has focus, before and after AeroSpace has seen focus move (the app's
// Focus). The window server knows within milliseconds of a click which process is frontmost and
// which of its windows it raised; whether that window is one noren marks, AeroSpace's listing of
// the app's windows tells. AeroSpace's own answer lags the window server for an app slow to answer
// Accessibility, so it counts only while it agrees with the window server's frontmost process.

/// The front process's window, judged against AeroSpace's windows of its app.
public enum FrontWindow: Equatable, Sendable {
  /// Focus is on this window
  case focused(UInt32)
  /// Focus is on no window to mark: none, or one AeroSpace fills its monitor with
  case unmarked
  /// It tells nothing: not a window AeroSpace keeps (a popup, a panel, one just opened), or an
  /// answer the window server has moved on from
  case unknown

  /// `window`, judged by `listed`, AeroSpace's windows of the window's app.
  public init(_ window: UInt32, listed: [ListedWindow]) {
    guard let listing = listed.first(where: { $0.nativeId == window }),
      listing.isWorkspaceVisible
    else {
      self = .unknown
      return
    }
    self = listing.isFullscreen ? .unmarked : .focused(window)
  }

  /// AeroSpace's focused window (nil when none is), judged by `front`, the process the window
  /// server has frontmost (nil when it cannot tell). A window of another process is AeroSpace
  /// not having caught up with a click yet, or being ahead of the window server, which says so
  /// itself once that process comes front.
  public init(aeroSpace focused: ListedWindow?, front: Int32?) {
    guard let focused else {
      self = .unmarked
      return
    }
    guard let nativeId = focused.nativeId, front == nil || front == focused.pid else {
      self = .unknown
      return
    }
    self = focused.isFullscreen ? .unmarked : .focused(nativeId)
  }
}

/// The window a click went to, which has focus once its process is front, until AeroSpace says so
/// too. A click is the one sure sign of which window gets focus: the window server's notifications
/// come a few milliseconds before its window list shows the change (measured 3 to 10 ms after a
/// reorder), and an app coming front reorders all its windows, the clicked one not always last.
/// AeroSpace's answer about the clicked window's app may be from before the click until it names
/// the clicked window: a slow app (Chromium) tells it up to a second later.
public struct ClickedWindow: Sendable {
  private var clicked: (window: UInt32, owner: Int32)?

  /// Whether a click is waiting for AeroSpace to catch up.
  public var isPending: Bool { clicked != nil }

  public init() {}

  /// A press went to `window` of process `owner`, with `front` frontmost; nil when it went to no
  /// app window. Returns the window that has focus now: the clicked one if its process is front.
  public mutating func pressed(_ window: UInt32?, owner: Int32?, front: Int32?) -> UInt32? {
    guard let window, let owner else {
      clicked = nil
      return nil
    }
    clicked = (window, owner)
    return owner == front ? window : nil
  }

  /// Process `front` came front, with `top` its topmost window as the window list has it now.
  /// Returns the window that has focus: the clicked one if the click brought it, else `top`.
  public mutating func frontChanged(to front: Int32, top: UInt32?) -> UInt32? {
    if let clicked, clicked.owner == front { return clicked.window }
    clicked = nil
    return top
  }

  /// AeroSpace's focused window (nil when none is), judged by the window server's front process
  /// (see FrontWindow(aeroSpace:front:)) and, after a click in that process, by `top`, its topmost
  /// window as the window list has it now: an answer about the clicked window's app counts when it
  /// names the clicked window or the one on top (a key or the app moved focus on since), not an
  /// earlier window of the app, which is AeroSpace not having heard of the click yet.
  public mutating func judge(aeroSpace focused: ListedWindow?, front: Int32?, top: UInt32?)
    -> FrontWindow
  {
    if let clicked, clicked.owner == front {
      guard let window = focused?.nativeId, window == clicked.window || window == top else {
        return .unknown
      }
      // AeroSpace has caught up: its answers stand again
      self.clicked = nil
    }
    return FrontWindow(aeroSpace: focused, front: front)
  }

  /// The click says no more: focus moved by a key, or `window` (nil for any) was clicked but is
  /// not one AeroSpace keeps.
  public mutating func forget(_ window: UInt32? = nil) {
    if window == nil || window == clicked?.window { clicked = nil }
  }
}
