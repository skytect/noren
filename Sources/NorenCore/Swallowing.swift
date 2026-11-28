// Swallowing, as Hyprland's: a window whose app was started from a terminal takes the terminal
// window's tile, and the terminal window waits hidden until that window closes (the World keeps
// it, Model's `swallowed`).
// Only apps the terminal started themselves count (their process descends from the terminal's);
// `open` hands the start to launchd, so an app opened that way swallows nothing.

public enum Swallowing {
  /// The AeroSpace workspace a swallowed terminal window waited on (HiddenWorkspaces); it goes with
  /// the parts still on AeroSpace
  public static let workspace = "swallowed"
  /// How many parent processes up a terminal is looked for
  private static let deepest = 64

  /// The terminal window the new tiled window `window` swallows: the tile just before it on its
  /// workspace (a window opens right of the focused one), when that is a window of one of
  /// `terminals` whose process `window`'s app descends from. nil when it swallows nothing.
  public static func swallowed(
    by window: WindowID, in model: Model, terminals: Set<String>, parent: (Int32) -> Int32?
  ) -> WindowID? {
    guard let new = model.windows[window],
      let tiles = model.layout.displays.lazy.flatMap(\.workspaces).map(\.windows)
        .first(where: { $0.contains(window) }),
      let index = tiles.firstIndex(of: window), index > 0,
      let before = model.windows[tiles[index - 1]],
      let terminal = before.bundleID, terminals.contains(terminal),
      descends(new.pid, from: before.pid, parent: parent)
    else { return nil }
    return before.id
  }

  /// Whether process `pid` descends from `ancestor`, by `parent`.
  private static func descends(_ pid: Int32, from ancestor: Int32, parent: (Int32) -> Int32?)
    -> Bool
  {
    guard pid != ancestor else { return false }
    var pid = pid
    for _ in 0..<deepest {
      guard let up = parent(pid), up > 1 else { return false }
      if up == ancestor { return true }
      pid = up
    }
    return false
  }
}
