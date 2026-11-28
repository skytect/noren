// What the window server's front window says of focus, before AeroSpace has seen focus move (the
// app's Focus). The window server knows within milliseconds of a click which process is frontmost
// and which of its windows is on top; whether that window is one noren marks, AeroSpace's listing
// of the app's windows tells.

/// The front process's topmost window, judged against AeroSpace's windows of its app.
public enum FrontWindow: Equatable, Sendable {
  /// Focus is on this window
  case focused(UInt32)
  /// Focus is on no window to mark: none, or one AeroSpace fills its monitor with
  case unmarked
  /// It tells nothing: not a window AeroSpace keeps (a popup, a panel, one just opened)
  case unknown

  /// `window`, judged by `listed`, AeroSpace's windows of the window's app.
  public init(_ window: UInt32, listed: [ListedWindow]) {
    guard let listing = listed.first(where: { $0.nativeId == window }) else {
      self = .unknown
      return
    }
    self = listing.isFullscreen ? .unmarked : .focused(window)
  }
}
