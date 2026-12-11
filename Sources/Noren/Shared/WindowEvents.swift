// The window server's notifications about other apps' windows, the numbers JankyBorders takes them
// by (src/events.h): a window moved (806), resized (807), raised or lowered (808), shown again
// (815), hidden (816, minimized or its app hidden) or closed (804); and another process frontmost
// (1508). They come from the window server itself, a few milliseconds after the change, with no
// call into the window's app: as fast for an app slow to answer Accessibility (Chromium's take up
// to a second to say which window has focus) as for any other.
//
// Every notification but 1508 is sent only for the windows the connection asked about, and each
// ask replaces the one before (SLSRequestNotificationsForWindows), so the ask is in one place:
// watchWindowsOnScreen, for every app window on screen. The handlers run on the main thread: the
// window server's messages come in on the main run loop.
import AppKit

/// What the window server says happened to the windows on screen.
enum WindowEvent {
  /// `window` moved, resized, was shown or hidden, or closed
  case changed(CGWindowID)
  /// `window` moved in the stacking order: raised, as a click on it does
  case reordered(CGWindowID)
  /// Another process is frontmost
  case frontChanged
}

enum WindowEvents {
  private static let changes: [UInt32] = [804, 806, 807, 815, 816]
  private static let reorder: UInt32 = 808
  private static let front: UInt32 = 1508
  private static var handlers: [(WindowEvent) -> Void] = []
  private static var watchScheduled = false
  private static var extraWatched: Set<CGWindowID> = []
  /// Kept in every `SLSRequestNotificationsForWindows` call (e.g. Border's current target), so a
  /// window temporarily at `systemAlpha = 0` during a glide is never unsubscribed.
  static var pinned: CGWindowID?

  /// Calls `handler` for each notification from now on.
  static func observe(_ handler: @escaping (WindowEvent) -> Void) {
    guard let skyLight = SkyLight.shared else { return }
    if handlers.isEmpty {
      for event in changes + [reorder, front] {
        skyLight.register(
          { event, data, length, _ in
            // The window's id leads the data of each notification about one window
            let window = length >= 4 ? data?.loadUnaligned(as: CGWindowID.self) : nil
            MainActor.assumeIsolated { WindowEvents.deliver(event, window: window) }
          }, for: event)
      }
    }
    handlers.append(handler)
    watchWindowsOnScreen()
  }

  /// Asks for the notifications about every app window on screen now (plus any `including` window
  /// that may not yet appear in `optionOnScreenOnly`), noren's own aside, coalesced to once per
  /// run loop turn so a focus/workspace burst runs it once after redraws.
  static func watchWindowsOnScreen(including extra: CGWindowID? = nil) {
    if let extra { extraWatched.insert(extra) }
    guard !watchScheduled else { return }
    watchScheduled = true
    DispatchQueue.main.async {
      watchScheduled = false
      let extras = extraWatched
      extraWatched.removeAll()
      guard let skyLight = SkyLight.shared,
        let windows = CGWindowListCopyWindowInfo(
          [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
      else { return }
      let own = ProcessInfo.processInfo.processIdentifier
      var ids = Set<CGWindowID>(extras)
      if let pinned { ids.insert(pinned) }
      for info in windows {
        guard info[kCGWindowLayer as String] as? Int == 0,
          info[kCGWindowOwnerPID as String] as? pid_t != own,
          let id = info[kCGWindowNumber as String] as? CGWindowID
        else { continue }
        ids.insert(id)
      }
      skyLight.requestNotifications(for: Array(ids))
    }
  }

  private static func deliver(_ number: UInt32, window: CGWindowID?) {
    let event: WindowEvent
    switch (number, window) {
    case (front, _): event = .frontChanged
    case (reorder, let window?): event = .reordered(window)
    case (_, let window?): event = .changed(window)
    default: return
    }
    for handler in handlers { handler(event) }
  }
}
