// The focused window's title changes without an AeroSpace event: a browser's tab, a terminal's
// command. This follows it through Accessibility's title-changed notification on that window,
// so the bar reads AeroSpace afresh only when the title has changed.
//
// Accessibility is the permission noren's border and drag already need. Without it, the title is
// read only as AeroSpace's events come.
import ApplicationServices
import Dispatch
import Synchronization
import os

private struct UncheckedBox<T>: @unchecked Sendable {
  let value: T
}

final class TitleWatch {
  /// How long an Accessibility call to an app may take before it is given up: an app that hangs
  /// must not hold the bar.
  private nonisolated static let messagingTimeout: Float = 0.25
  private static let axQueue = DispatchQueue(label: "local.noren.titlewatch")

  private let log = Logger(subsystem: "local.noren", category: "bar")
  private let changed: () -> Void
  /// The followed process's observer, owned on the main actor for run-loop registration.
  private var observer: (pid: pid_t, observer: AXObserver)?
  /// The currently registered `(observer, window)` notification pair, touched only on `axQueue`.
  private nonisolated(unsafe) var watched: (observer: AXObserver, window: AXUIElement)?
  private var reportedUntrusted = false
  /// Incremented on each `follow(pid:)` so a slow AX reply from a previous target is ignored.
  private let generation = OSAllocatedUnfairLock(initialState: 0)

  /// Calls `changed` whenever the followed window's title changes.
  init(changed: @escaping () -> Void) {
    self.changed = changed
  }

  /// Follows the title of process `pid`'s focused window; nil follows none.
  func follow(pid: pid_t?) {
    let current = generation.withLock { value -> Int in
      value += 1
      return value
    }
    guard let pid else {
      stop()
      return
    }
    guard AXIsProcessTrusted() else {
      if !reportedUntrusted {
        reportedUntrusted = true
        log.notice(
          "without Accessibility, the bar sees a window's new title only when AeroSpace has news")
      }
      return
    }
    if observer?.pid != pid {
      stop()
      guard let made = makeObserver(pid) else { return }
      observer = (pid, made)
    }
    let observerBox = UncheckedBox(value: observer!.observer)
    let selfAddr = UInt(bitPattern: Unmanaged.passUnretained(self).toOpaque())
    // Look up the app's focused AX window and swap AXObserver notifications off the main actor:
    // Chromium/Electron apps can block AXUIElementCopyAttributeValue, AXObserverRemoveNotification,
    // and AXObserverAddNotification for hundreds of milliseconds each.
    Self.axQueue.async { [weak self] in
      guard let self, self.generation.withLock({ $0 }) == current else { return }
      let focused = Self.focusedWindow(pid)
      guard self.generation.withLock({ $0 }) == current else { return }
      if let focused, let watched = self.watched,
        watched.observer === observerBox.value, CFEqual(focused, watched.window)
      {
        return
      }
      if let prev = self.watched {
        AXUIElementSetMessagingTimeout(prev.window, Self.messagingTimeout)
        AXObserverRemoveNotification(
          prev.observer, prev.window, kAXTitleChangedNotification as CFString)
        self.watched = nil
      }
      guard let focused, self.generation.withLock({ $0 }) == current else { return }
      AXUIElementSetMessagingTimeout(focused, Self.messagingTimeout)
      let status = AXObserverAddNotification(
        observerBox.value, focused, kAXTitleChangedNotification as CFString,
        UnsafeMutableRawPointer(bitPattern: selfAddr))
      if status == .success {
        self.watched = (observerBox.value, focused)
      } else {
        self.log.debug("cannot follow process \(pid)'s window title: AXError \(status.rawValue)")
      }
    }
  }

  private nonisolated static func focusedWindow(_ pid: pid_t) -> AXUIElement? {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, messagingTimeout)
    var value: CFTypeRef?
    guard
      AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &value)
        == .success,
      let value, CFGetTypeID(value) == AXUIElementGetTypeID()
    else { return nil }
    return (value as! AXUIElement)
  }

  private func makeObserver(_ pid: pid_t) -> AXObserver? {
    var observer: AXObserver?
    let status = AXObserverCreate(
      pid,
      { _, _, _, context in
        MainActor.assumeIsolated {
          Unmanaged<TitleWatch>.fromOpaque(context!).takeUnretainedValue().changed()
        }
      }, &observer)
    guard status == .success, let observer else {
      log.debug("cannot observe process \(pid): AXError \(status.rawValue)")
      return nil
    }
    CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
    return observer
  }

  private func unwatchWindow() {
    Self.axQueue.async { [weak self] in
      guard let self, let prev = self.watched else { return }
      AXUIElementSetMessagingTimeout(prev.window, Self.messagingTimeout)
      AXObserverRemoveNotification(
        prev.observer, prev.window, kAXTitleChangedNotification as CFString)
      self.watched = nil
    }
  }

  private func stop() {
    unwatchWindow()
    if let observer {
      CFRunLoopRemoveSource(
        CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer.observer), .defaultMode)
    }
    observer = nil
  }
}
