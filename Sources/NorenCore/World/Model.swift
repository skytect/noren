// The one model of everything on screen that noren decides (docs/niri-architecture.md): the
// engine's Layout (displays, each with its vertical stack of workspaces, each a strip of columns of
// tiles, and their motion), plus what noren knows of each window and the floating, special, sticky
// and swallowed windows the Layout does not place. A value: the World holds one, reduces each Event
// into the next, and every part reads it. Nothing else holds screen state.
//
// Coordinates are the window server's: points, global, the main display's top-left corner at 0,0
// and y down, as SLSGetWindowBounds, AX positions and the Dock payload's messages use.
import CoreGraphics

public struct Model: Equatable, Sendable {
  /// Goes up by one with every reduction that changes anything; parts redraw once per revision
  public var revision: UInt64 = 0
  /// The tiled windows, the workspaces and the displays, with their motion
  public var layout: Layout
  /// Every window noren knows of, placed or not
  public var windows: [WindowID: Window] = [:]
  /// Floating windows and the workspace each floats over, bottom to top per workspace
  public var floating: [Floating] = []
  /// The displays the special workspace is shown over
  public var specialShown: Set<DisplayID> = []
  /// The window with keyboard focus: the layout's focused tile, or a floating window over it
  public var focusedWindow: WindowID?
  /// The key binding mode, "main" unless a binding switched it
  public var mode = "main"
  /// The overview is open
  public var overviewShown = false
  /// The size each window was last asked to take, so each is asked once per change
  public var requestedSizes: [WindowID: CGSize] = [:]
  /// Numbers size requests, so an app's answer to an older one is dropped
  public var sizeGeneration: UInt64 = 0

  public init(layout: Layout) {
    self.layout = layout
  }
}

/// A floating window and the workspace it floats over.
public struct Floating: Equatable, Sendable {
  public var window: WindowID
  public var workspace: WorkspaceID

  public init(window: WindowID, workspace: WorkspaceID) {
    self.window = window
    self.workspace = workspace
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
  /// The smallest size its app takes, once seen refusing a smaller one
  public var minimumSize: CGSize?
  /// Kept on every workspace of its display, floating (`noren` sticky)
  public var sticky = false
  /// In the special workspace rather than any other
  public var special = false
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

/// What the classifier makes of a window (NorenCore/Windows).
public enum WindowKind: Equatable, Sendable {
  /// Goes into the strip as a column
  case tile
  /// Floats over the strip: dialogs, panels, fixed-size windows
  case float
  /// Left alone: not noren's to place (popups, menus, other apps' overlays)
  case ignore
}
