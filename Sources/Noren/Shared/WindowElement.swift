// A window's Accessibility element, found among its app's windows by its window server id with the
// private _AXUIElementGetWindow, the call AeroSpace itself uses to give windows their
// %{window-id-native}; and the frame changes noren makes through it. Each is a call into the
// window's app, which blocks for as long as the app takes to answer: callers keep them off the
// main thread.
import AppKit
import NorenPrivate

nonisolated enum WindowElement {
  /// `window`'s element, of the app with process id `pid`, or nil when Accessibility cannot reach
  /// it. With `timeout`, in seconds, a slow app is given up on sooner than Accessibility's 6.
  static func of(_ window: CGWindowID, pid: pid_t, timeout: Float? = nil) -> AXUIElement? {
    let app = AXUIElementCreateApplication(pid)
    if let timeout { AXUIElementSetMessagingTimeout(app, timeout) }
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
      let windows = value as? [AXUIElement]
    else { return nil }
    guard let element = windows.first(where: { element in
      var found: CGWindowID = 0
      return _AXUIElementGetWindow(element, &found) == .success && found == window
    }) else { return nil }
    if let timeout { AXUIElementSetMessagingTimeout(element, timeout) }
    return element
  }

  /// The window server id of the focused window of the app with process id `pid`, as the app
  /// itself says: also when AeroSpace has not followed the focus there (a window on a workspace
  /// not shown)
  static func focused(of pid: pid_t, timeout: Float? = nil) -> CGWindowID? {
    let app = AXUIElementCreateApplication(pid)
    if let timeout { AXUIElementSetMessagingTimeout(app, timeout) }
    var value: CFTypeRef?
    var window: CGWindowID = 0
    guard
      AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &value) == .success,
      let value, CFGetTypeID(value) == AXUIElementGetTypeID(),
      _AXUIElementGetWindow(value as! AXUIElement, &window) == .success
    else { return nil }
    return window
  }

  /// Moves `element` to `point`, its top-left in the window server's coordinates (y down)
  static func move(_ element: AXUIElement, to point: CGPoint) {
    var position = point
    guard let value = AXValueCreate(.cgPoint, &position) else { return }
    AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value)
  }

  /// Gives `element` `frame`, in the window server's coordinates (y down): size, then position,
  /// then size again, as an app may refuse a size that does not fit where the window still is
  static func setFrame(_ element: AXUIElement, _ frame: CGRect) {
    var size = frame.size
    guard let sizeValue = AXValueCreate(.cgSize, &size) else { return }
    AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, sizeValue)
    move(element, to: frame.origin)
    AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, sizeValue)
  }
}
