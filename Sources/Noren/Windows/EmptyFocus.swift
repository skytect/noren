// Keyboard focus on an empty workspace. niri gives no window focus there; macOS always keys some
// window, and would keep keying the one noren just hid, so typing or Cmd-W would act on a window
// out of sight. Instead noren itself comes to the front with a window of its own that shows
// nothing and takes every key, until another app is brought forward.
import AppKit

final class EmptyFocus {
  private let window = KeyCatcher()

  init() {
    NotificationCenter.default.addObserver(
      forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
    ) { [window] _ in
      MainActor.assumeIsolated { window.orderOut(nil) }
    }
  }

  /// Takes keyboard focus from every app's window.
  func take() {
    window.orderFrontRegardless()
    KeyWindow.make(CGWindowID(window.windowNumber), of: getpid(), releasing: nil)
    window.makeKey()
  }
}

/// A window that shows nothing, is never clicked, and swallows every key it is sent.
private final class KeyCatcher: NSWindow {
  init() {
    super.init(
      contentRect: NSRect(x: 0, y: 0, width: 1, height: 1), styleMask: .borderless,
      backing: .buffered, defer: false)
    isReleasedWhenClosed = false
    backgroundColor = .clear
    isOpaque = false
    hasShadow = false
    alphaValue = 0
    ignoresMouseEvents = true
    collectionBehavior = [.canJoinAllSpaces, .ignoresCycle, .transient]
  }

  override var canBecomeKey: Bool { true }

  override func keyDown(with event: NSEvent) {}

  override func performKeyEquivalent(with event: NSEvent) -> Bool { true }
}
