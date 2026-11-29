// Everything the World reduces: facts from the window server (via the Dock payload) and from apps
// (via Accessibility), the displays, and commands from keys, gestures, the bar and the `noren`
// CLI. Reducing is pure and synchronous; nothing in it waits on anyone.
import CoreGraphics

public enum Event: Equatable, Sendable {
  // From the windows part (Accessibility, one thread per app)
  /// An app window was found and classified
  case windowAppeared(WindowFacts)
  /// Its title changed
  case windowRetitled(WindowID, String)
  /// The app says its focused window is now this one (activation, Cmd-Tab, a click)
  case appFocused(WindowID)
  /// The app quit: every window of its pid is gone
  case appTerminated(pid: Int32)
  /// The app would not take a size smaller than this
  case sizeRefused(WindowID, minimum: CGSize)

  // From the Dock payload (window-server notifications)
  case observed(WindowFact)
  /// The payload is (again) in the Dock: everything it applied before is lost, re-commit all
  case dockReady
  case dockGone

  // From the displays part
  /// The displays now attached, in arrangement order
  case displays([DisplayFacts])

  /// Time has passed: `Model.heldFocus` is due
  case clock

  // From keys, gestures, the bar, the CLI
  case command(Command)
  case gesture(Gesture)
}

public struct WindowFacts: Equatable, Sendable {
  public var id: WindowID
  public var pid: Int32
  public var bundleID: String?
  public var appName: String
  public var title: String
  public var kind: WindowKind
  /// Where it is now, from Accessibility
  public var frame: CGRect
  /// A key was pressed or a button clicked just before it was found
  /// (`WindowFacts.personActedWithin`): the person opened it, not its app
  public var personOpened: Bool

  /// How recent a key press or click must be for the person to have opened a window, in seconds
  public static let personActedWithin = 1.5

  public init(
    id: WindowID, pid: Int32, bundleID: String?, appName: String, title: String,
    kind: WindowKind, frame: CGRect, personOpened: Bool = false
  ) {
    self.id = id
    self.pid = pid
    self.bundleID = bundleID
    self.appName = appName
    self.title = title
    self.kind = kind
    self.frame = frame
    self.personOpened = personOpened
  }
}

/// A window-server note, forwarded by the Dock payload.
public struct WindowFact: Equatable, Sendable {
  public enum Kind: UInt16, Equatable, Sendable {
    case created = 1
    case destroyed = 2
    case moved = 3
    case resized = 4
    /// Became the frontmost window
    case front = 5
  }

  public var window: WindowID
  public var kind: Kind
  /// The server's bounds at the time; zero for destroyed
  public var frame: CGRect
  /// A move the Dock made itself: it reports the origin the Dock was sent, a frame of noren's own
  /// motion, which tells the layout nothing
  public var echo: Bool

  public init(window: WindowID, kind: Kind, frame: CGRect, echo: Bool = false) {
    self.window = window
    self.kind = kind
    self.frame = frame
    self.echo = echo
  }
}

public struct DisplayFacts: Equatable, Sendable {
  /// Stable across reconnects: the display's name and serial
  public var id: DisplayID
  /// Core Graphics' number for it now (CGDirectDisplayID, NSScreen's "NSScreenNumber")
  public var number: UInt32
  public var frame: CGRect
  public var workArea: CGRect

  public init(id: DisplayID, number: UInt32, frame: CGRect, workArea: CGRect) {
    self.id = id
    self.number = number
    self.frame = frame
    self.workArea = workArea
  }
}

/// A held input the Layout follows as it goes: a trackpad swipe, in touchpad travel as niri counts
/// it (the Layout scales and snaps), or a window dragged with the pointer.
public enum Gesture: Equatable, Sendable {
  /// Three fingers sideways: the view follows, `delta` positive moving the view right
  case viewBegan
  case viewMoved(delta: Double, time: Double)
  case viewEnded
  /// Three fingers up and down: workspaces, `delta` positive toward the one below
  case workspaceBegan
  case workspaceMoved(delta: Double, time: Double)
  case workspaceEnded
  /// Four fingers up: the overview
  case overview
  /// A window held at `at` (global) and dragged: to a new place in the columns, or floating
  case moveBegan(WindowID, at: CGPoint)
  case moveTracked(to: CGPoint, time: Double)
  case moveEnded
  /// A window's edges dragged; `by` is the pointer's distance from where the drag began
  case resizeBegan(WindowID, edges: ResizeEdges)
  case resizeTracked(by: CGSize, time: Double)
  case resizeEnded
  /// The left button went down at a point, or a finger landed on a touchscreen (nil: macOS tells
  /// no app where), and passed on to the app: a window the window server then moves under it is
  /// dragged by its title bar, and moved as by `moveBegan`, until `released`
  case pressed(at: CGPoint?)
  case released
}
