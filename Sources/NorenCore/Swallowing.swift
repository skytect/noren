// Swallowing, as Hyprland's: a window whose app was started from a terminal takes the terminal
// window's tile, and the terminal window waits on a hidden workspace until that window closes.
// Only apps the terminal started themselves count (their process descends from the terminal's);
// `open` hands the start to launchd, so an app opened that way swallows nothing.

public enum Swallowing {
  /// The hidden workspace a swallowed terminal window waits on
  public static let workspace = "swallowed"
  /// How many parent processes up a terminal is looked for
  private static let deepest = 64

  /// The terminal window the new window `window` swallows: the window just before it on its
  /// workspace (AeroSpace puts a new window right after the focused one), when that is a window
  /// of one of `terminals` (bundle ids) whose process `window`'s app descends from, by `parent`
  /// (a process's parent, nil when there is none). nil when `window` floats, or swallows nothing.
  public static func swallowed(
    by window: UInt32, among windows: [ListedWindow], terminals: Set<String>,
    parent: (Int32) -> Int32?
  ) -> ListedWindow? {
    guard let index = windows.firstIndex(where: { $0.id == window }) else { return nil }
    let new = windows[index]
    guard new.layout != "floating",
      let before = windows[..<index].last(where: { $0.workspace == new.workspace }),
      let terminal = before.bundleId, terminals.contains(terminal), before.pid != new.pid
    else { return nil }
    var pid = new.pid
    for _ in 0..<deepest {
      guard let up = parent(pid), up > 1 else { return nil }
      if up == before.pid { return before }
      pid = up
    }
    return nil
  }
}
