// The one model of everything on screen that noren decides (docs/niri-architecture.md): the
// engine's Layout (displays, each with its vertical stack of workspaces, each a strip of columns of
// tiles, and floating windows, and their motion), plus what noren knows of each window and the
// special, sticky and swallowed windows. A value: the World holds one, reduces each Event
// into the next, and every part reads it. Nothing else holds screen state.
//
// Coordinates are the window server's: points, global, the main display's top-left corner at 0,0
// and y down, as SLSGetWindowBounds, AX positions and the Dock payload's messages use.
import CoreGraphics

public struct Model: Equatable, Sendable {
  /// Goes up by one with every reduction that changes anything but where a window was last seen
  /// (`Window.actual`, which the window server reports with every frame a window moves, and only
  /// the frame step reads); parts redraw once per revision
  public var revision: UInt64 = 0
  /// The tiled windows, the workspaces and the displays, with their motion
  public var layout: Layout
  /// Every window noren knows of, placed or not
  public var windows: [WindowID: Window] = [:]
  /// The displays the special workspace is shown over
  public var specialShown: Set<DisplayID> = []
  /// The window with keyboard focus: the Layout's focused window, or a special one
  public var focusedWindow: WindowID?
  /// The key binding mode, "main" unless a binding switched it
  public var mode = "main"
  /// Windows the window server reported created that are not known yet: a window's created fact
  /// may come before Accessibility finds it
  var createdUnseen: Set<WindowID> = []
  /// Windows opened on their app's usual workspace while another was shown: until it is, the
  /// app's own focus on them is given back
  var placedQuietly: Set<WindowID> = []
  /// Focus an app moved, by itself, to its window on a workspace not shown, while its focused
  /// window was still there: what macOS does when that window closes. Held for `FocusHold.lasts`;
  /// if the focused window is gone by then it was a close, and focus stays on this workspace
  public var heldFocus: FocusHold?
  /// The window an app's own report took focus from, to another of its windows: if it closes
  /// within `FocusHold.lasts`, that report was macOS falling back, and focus goes where niri sends
  /// it from the closed window
  public var leftFocus: FocusHold?
  /// Focus noren asked an app for, until the app reports it: activating an app brings its last key
  /// window forward first, and that report is not followed meanwhile
  public var askedFocus: FocusHold?
  /// Apps a key just asked for a window: the next one each opens is the person's
  public var expected = ExpectedWindows()
  /// When each window last held focus
  public var recent = RecentWindows()
  /// The recent windows switcher, while it is open
  public var switcher: Switcher?
  /// The size each window was last asked to take, and that ask's generation, so each is asked
  /// once per change and an answer is known for the latest ask
  public var requestedSizes: [WindowID: SizeRequest] = [:]
  /// Numbers size requests, so an app's answer to an older one is dropped
  public var sizeGeneration: UInt64 = 0
  /// The button or a finger is down
  public var press: Press?
  /// What windows not seen yet carried when noren last ran (WindowMarks), given back as each
  /// appears
  var pendingMarks: [WindowID: WindowMarks] = [:]
  /// The last edge drag begun on a tile, for a second within `ResizeStart.doubleClick` to make a
  /// double click on the edge
  var lastResize: ResizeStart?

  public init(layout: Layout) {
    self.layout = layout
  }

  /// The overview is open, or opening (the Layout's)
  public var overviewShown: Bool { layout.overviewOpen }

  /// When the model next changes with time alone, for a `.clock` then: held focus is followed, or
  /// a window held still over a workspace in the overview shows it
  public var due: Double? {
    [heldFocus?.until, layout.dragHoldDue].compactMap { $0 }.min()
  }
}

/// A size asked of a window's app.
public struct SizeRequest: Equatable, Sendable {
  public var size: CGSize
  public var generation: UInt64
}

/// Focus not settled yet: reported to a window on a workspace not shown and not followed yet, or
/// asked of an app and not reported yet.
public struct FocusHold: Equatable, Sendable {
  /// How long either waits: macOS reports the app's next window about 150 ms after a close, and the
  /// window server the close itself about 250 ms after that; an asked focus lands within that
  public static let lasts = 0.5
  public var window: WindowID
  /// When it is followed, unless the focused window closes first
  public var until: Double
}

/// What a window carries besides its place in the Layout, kept across a restart of noren as the
/// Layout is: a special window stays special, a pinned one pinned, a swallowed terminal hidden.
public struct WindowMarks: Codable, Equatable, Sendable {
  public var special = false
  public var sticky = false
  public var swallowed: WindowID?

  public init(special: Bool = false, sticky: Bool = false, swallowed: WindowID? = nil) {
    self.special = special
    self.sticky = sticky
    self.swallowed = swallowed
  }

  init(_ window: Window) {
    self.init(special: window.special, sticky: window.sticky, swallowed: window.swallowed)
  }

  var isEmpty: Bool { self == WindowMarks() }
}

extension Model {
  /// Every window's marks, and those of windows not seen yet since noren started: what is kept
  /// across a restart.
  public var marks: [WindowID: WindowMarks] {
    pendingMarks.merging(windows.mapValues(WindowMarks.init)) { $1 }.filter { !$0.value.isEmpty }
  }
}

/// An edge drag begun on a tile.
struct ResizeStart: Equatable, Sendable {
  /// How soon a second drag on the same edges must begin to make a double click (niri
  /// `DOUBLE_CLICK_TIME`, src/input/mod.rs:81)
  static let doubleClick = 0.4
  var window: WindowID
  var edges: ResizeEdges
  var time: Double
}

/// The mouse's left button or a finger, held down.
public struct Press: Equatable, Sendable {
  /// Where it went down; nil for a finger, whose place macOS tells no app
  public var point: CGPoint?
  /// A window the window server moves under the press, by its title bar: the Layout moves it as
  /// a drag
  public var follows: WindowID?
  /// Where the press holds `follows`, from its top-left corner
  public var grip = CGVector.zero

  public init(point: CGPoint?) {
    self.point = point
  }
}

public struct Window: Equatable, Sendable, Identifiable {
  public var id: WindowID
  public var pid: Int32
  /// Some apps have none; then the app is known by its pid
  public var bundleID: String?
  public var appName: String
  public var title: String
  /// nil until classified: the window is held hidden meanwhile
  public var kind: WindowKind?
  /// Where the window server last said it is: written only from the Dock's facts
  public var actual: CGRect?
  /// Floats over every workspace of its display (`noren pin`)
  public var sticky = false
  /// The window server reported it created while noren ran: opened now, not found already open
  /// (sticky apps, swallowing and learned placement act only on these)
  public var opened = false
  /// In the special workspace rather than any other
  public var special = false
  /// The largest its app keeps it, learned when it stayed smaller than the tile it was asked to
  /// fill: it is shown centred in its tile
  public var maximumSize: CGSize?
  /// A terminal hidden while this window, opened from it, is open (swallowing); it comes back
  /// where this window is when this one closes
  public var swallowed: WindowID?

  public init(
    id: WindowID, pid: Int32, bundleID: String?, appName: String, title: String,
    kind: WindowKind? = nil
  ) {
    self.id = id
    self.pid = pid
    self.bundleID = bundleID
    self.appName = appName
    self.title = title
    self.kind = kind
  }
}
