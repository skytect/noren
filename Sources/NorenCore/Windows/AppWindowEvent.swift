// What apps tell the layout about their windows through Accessibility, one event at a time:
// windows opening, closing and minimizing, and each app's answer to a size the layout asked for.
// Frames and the key window come from the window server instead (the Dock payload and Focus).
import CoreGraphics

/// A window an app has open, as the layout first learns of it.
public struct OpenedWindow: Equatable, Sendable {
  public let id: CGWindowID
  public let pid: Int32
  public let bundleID: String?
  public let kind: WindowKind
  /// Where it is, in the window server's coordinates (y down)
  public let frame: CGRect
  public let title: String?

  public init(
    id: CGWindowID, pid: Int32, bundleID: String?, kind: WindowKind, frame: CGRect, title: String?
  ) {
    self.id = id
    self.pid = pid
    self.bundleID = bundleID
    self.kind = kind
    self.frame = frame
    self.title = title
  }
}

/// One thing an app's Accessibility said about its windows.
public enum AppWindowEvent: Equatable, Sendable {
  /// A window is open: at noren's start, or newly
  case opened(OpenedWindow)
  /// A window is closed
  case closed(CGWindowID)
  /// A window went into the Dock, or came back out
  case minimized(CGWindowID, Bool)
  /// The size a window has after the layout asked for one, tagged with the generation the layout
  /// gave that request; an app that will not go smaller reports its least size here
  case sized(CGWindowID, generation: UInt64, size: CGSize)
  /// The app quit, and with it every window it had
  case quit(pid: Int32)
}
