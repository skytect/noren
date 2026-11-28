// Where a window an app opened by itself goes: to the workspace holding most of the app's other
// windows, quietly, the focused workspace staying as it is. A window the person opened (a key or a
// click just before it appeared) stays where it opened. The app's windows now are the record of
// where it lives, so nothing is kept: move them, and its next windows follow.

/// The workspace a new window of an app goes to when the app opened it by itself.
public enum UsualWorkspace {
  /// How recent a key press or click must be for the person to have opened a new window, in
  /// seconds
  public static let userOpenedWithin = 1.5

  /// The workspace most of the other windows of `window`'s app are on, when that is not the one
  /// `window` opened on; nil when the app has no other window, or as many on two workspaces. A
  /// hidden workspace is no app's home.
  public static func of(_ window: UInt32, among windows: [ListedWindow]) -> String? {
    guard let new = windows.first(where: { $0.id == window }) else { return nil }
    let others = windows.filter {
      $0.id != window && $0.pid == new.pid && !HiddenWorkspaces.names.contains($0.workspace)
    }
    let counts = Dictionary(grouping: others, by: \.workspace).mapValues(\.count)
    guard let most = counts.values.max() else { return nil }
    let usual = counts.filter { $0.value == most }.map(\.key)
    guard usual.count == 1, usual[0] != new.workspace else { return nil }
    return usual[0]
  }
}
