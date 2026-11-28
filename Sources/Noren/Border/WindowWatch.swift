// Accessibility's notifications about one window, so the border moves when the window does
// instead of polling for it: the window moved, resized, minimized or closed, or its app hidden or
// shown again.
//
// The window is found by its window server id (WindowElement), as AeroSpace finds it, so every
// window AeroSpace can focus has an element to watch.
//
// Finding the window and registering for its notifications are calls into the window's app, which
// block for as long as the app takes to answer (up to Accessibility's 6 seconds when it hangs).
// They run off the main thread; the notifications arrive on the main run loop.
import AppKit
import os

final class WindowWatch {
  private let onChange: () -> Void
  private var observer: AXObserver?
  private var stopped = false

  /// Starts watching `window`, of the app with process id `pid`; `onChange` runs on the main
  /// thread for each notification.
  init(window: CGWindowID, pid: pid_t, onChange: @escaping () -> Void) {
    self.onChange = onChange
    let watch = UInt(bitPattern: Unmanaged.passUnretained(self).toOpaque())
    Task {
      guard let observer = await Self.observe(window, pid: pid, watch: watch), !stopped else {
        return
      }
      self.observer = observer
      CFRunLoopAddSource(
        CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }
  }

  /// Stops the notifications; none arrives after this.
  func stop() {
    stopped = true
    guard let observer else { return }
    CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    self.observer = nil
  }

  /// An observer of `window`'s notifications, with `watch` (this WindowWatch's address) as each
  /// one's context, or nil when Accessibility cannot reach the window, which is logged.
  @concurrent
  private nonisolated static func observe(_ window: CGWindowID, pid: pid_t, watch: UInt) async
    -> sending AXObserver?
  {
    let log = Logger(subsystem: "local.noren", category: "border")
    let app = AXUIElementCreateApplication(pid)
    guard let element = WindowElement.of(window, pid: pid) else {
      log.error("window \(window) is not among its app's Accessibility windows")
      return nil
    }
    var created: AXObserver?
    let made = AXObserverCreate(
      pid,
      { _, _, _, context in
        // The observer's source is on the main run loop. The context goes in as its address,
        // a plain number, since a pointer may not be sent there.
        let watch = UInt(bitPattern: context)
        MainActor.assumeIsolated {
          guard let context = UnsafeRawPointer(bitPattern: watch) else { return }
          Unmanaged<WindowWatch>.fromOpaque(context).takeUnretainedValue().onChange()
        }
      }, &created)
    guard made == .success, let observer = created else {
      log.error("cannot observe process \(pid): AXError \(made.rawValue)")
      return nil
    }
    let context = UnsafeMutableRawPointer(bitPattern: watch)
    let notifications = [
      (element, kAXMovedNotification), (element, kAXResizedNotification),
      (element, kAXUIElementDestroyedNotification), (element, kAXWindowMiniaturizedNotification),
      (app, kAXApplicationHiddenNotification), (app, kAXApplicationShownNotification),
    ]
    for (target, name) in notifications {
      let added = AXObserverAddNotification(observer, target, name as CFString, context)
      guard added == .success else {
        log.error(
          "cannot follow \(name, privacy: .public) of window \(window): AXError \(added.rawValue)")
        return nil
      }
    }
    return observer
  }
}
