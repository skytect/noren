// The recent windows, after niri's (niri 0e0d706c docs/wiki/Configuration:-Recent-Windows.md):
// when each window last held focus, which `focus-window-previous` and the switcher (Alt-Tab) go
// by. Focus counts once it has stayed on a window for `debounce`, so the windows a key steps
// through on its way to another do not reorder the list (src/niri.rs:1480-1515); a window never
// focused before counts at once. A key that reads the list counts focus at once, wherever it is
// (`mru_apply_keyboard_commit`, src/niri.rs:7842-7856).
//
// The switcher (src/ui/mru.rs) lists every window most recent first, and holds a pick that the
// keys step through. Focus does not move until the pick is confirmed.

/// When each window last took focus, as far as it counts.
public struct RecentWindows: Equatable, Sendable {
  /// How long focus stays on a window before it counts (niri's `debounce-ms`)
  public static let debounce = 0.75

  private struct Pending: Equatable, Sendable {
    var window: WindowID
    var since: Double
  }

  /// When each window took focus, in the World's clock
  private var focusedAt: [WindowID: Double] = [:]
  /// Focus that does not count yet
  private var pending: Pending?

  public init() {}

  /// Focus went to `window` at `now`.
  mutating func focused(_ window: WindowID, at now: Double) {
    if let pending, now >= pending.since + Self.debounce { commit() }
    if focusedAt[window] == nil {
      focusedAt[window] = now
    } else {
      pending = Pending(window: window, since: now)
    }
  }

  /// Counts the focus that does not count yet, from when it went there.
  mutating func commit() {
    guard let pending else { return }
    focusedAt[pending.window] = pending.since
    self.pending = nil
  }

  mutating func remove(_ window: WindowID) {
    focusedAt[window] = nil
    if pending?.window == window { pending = nil }
  }

  /// `windows`, most recently focused first; those never focused after the rest, in the order
  /// given
  func ordered(_ windows: [WindowID]) -> [WindowID] {
    let focused = windows.filter { focusedAt[$0] != nil }.sorted { focusedAt[$0]! > focusedAt[$1]! }
    return focused + windows.filter { focusedAt[$0] == nil }
  }
}

/// The recent windows switcher, open: the windows to pick from and the pick.
public struct Switcher: Equatable, Sendable {
  /// How long after opening it shows (niri's `open-delay-ms`): a quick tap switches with nothing
  /// coming up on screen
  public static let openDelay = 0.15

  /// Most recent first
  public internal(set) var windows: [WindowID]
  public internal(set) var selected: Int
  /// When it opened, in the World's clock
  public let opened: Double

  public var pick: WindowID { windows[selected] }

  /// Steps the pick on (forward) or back, wrapping round at either end (niri `forward` and
  /// `backward`, src/ui/mru.rs:658-684).
  mutating func step(forward: Bool) {
    selected = (selected + (forward ? 1 : windows.count - 1)) % windows.count
  }

  /// Keeps only `windows` that `keep` says, the pick among them; nil when none are left.
  func filtered(_ keep: (WindowID) -> Bool) -> Switcher? {
    var switcher = self
    switcher.windows = windows.filter(keep)
    guard !switcher.windows.isEmpty else { return nil }
    let before = windows[..<selected].filter(keep).count
    switcher.selected = min(before, switcher.windows.count - 1)
    return switcher
  }
}

/// What the switcher's keys do.
public enum SwitcherAction: Equatable, Sendable {
  /// Opens the switcher with the window before the focused one picked (forward) or the oldest,
  /// or steps the pick on or back once open; given `sameApp`, only the windows of the app of the
  /// focused window, or of the pick once open (niri's `filter="app-id"`)
  case step(forward: Bool, sameApp: Bool)
  /// Focuses the pick and closes (the held modifier let go, or Return)
  case confirm
  /// Closes, focus where it was (Escape)
  case cancel
}
