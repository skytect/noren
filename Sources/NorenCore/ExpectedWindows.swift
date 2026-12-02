// The apps just asked for a new window by a key that opens one (`noren expect APP-ID`). A window
// counts as the person's when a key or click came just before it (UsualWorkspace), but an app may
// take longer than that to open it (a browser making a window over AppleScript, over a second): the
// key's request says so instead, whatever the wait. Each request is taken by the app's next window,
// or lapses unused.

/// The apps whose next window the person asked for, each until it opens or the request lapses.
public struct ExpectedWindows: Sendable {
  /// How long a request waits for its window, in seconds: far longer than any app takes to open
  /// one, short enough that a window the app opens by itself later is not taken for it
  public static let lapsesAfter = 10.0

  /// Each app's request, as the time it was made (seconds on any one clock)
  private var asked: [String: Double] = [:]

  public init() {}

  /// Notes that `app` was asked for a window at `time`.
  public mutating func expect(_ app: String, at time: Double) {
    asked[app] = time
  }

  /// Whether a window of `app` opening at `time` would be the one asked for; the request stays.
  public func expects(_ app: String, at time: Double) -> Bool {
    asked[app].map { time - $0 <= Self.lapsesAfter } ?? false
  }

  /// Whether a window of `app` opening at `time` is the one asked for; the request is used up.
  public mutating func take(_ app: String, at time: Double) -> Bool {
    guard let made = asked.removeValue(forKey: app) else { return false }
    return time - made <= Self.lapsesAfter
  }
}
