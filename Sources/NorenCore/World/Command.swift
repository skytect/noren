// What a key, the bar, a gesture's end or the `noren` CLI asks: the engine's layout commands
// (niri's actions), plus what noren adds around the layout (floating, special, sticky, swallowing,
// the overview, modes). Applied in the same reduction as it arrives: an intent is simply the next
// revision. noren.toml's [keys] and `noren action` name these by niri's action names.

public enum Command: Equatable, Sendable {
  case layout(LayoutCommand)
  /// Focus a window wherever it is, floating or tiled
  case focusWindow(WindowID)
  case focusWorkspace(WorkspaceID)
  /// Move a window to a workspace; quietly, the workspaces shown and the focus stay, else focus
  /// follows it there
  case moveWindowToWorkspace(WindowID, WorkspaceID, follow: Bool = false)
  /// nil: the focused window
  case toggleFloating(WindowID?)
  case setFloating(WindowID, Bool)
  case toggleSticky(WindowID?)
  /// Shows or hides the special workspace over the focused display
  case toggleSpecial
  /// Sends a window to the special workspace, or back out of it
  case moveToSpecial(WindowID?)
  /// `terminal` hidden while `child`, opened from it, is open; nil ends it
  case setSwallowed(child: WindowID, terminal: WindowID?)
  case toggleOverview
  case setMode(String)
  case closeWindow(WindowID?)
  /// The app's next window is the person's (`noren expect APP-ID`, Request.expectWindow)
  case expectWindow(app: String)
}
