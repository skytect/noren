// The app window under a point, as a click there finds it.
import AppKit

nonisolated enum AppWindow {
  /// The app window a click at `point` (the window server's global coordinates) goes to, if it is
  /// another app's at the normal window level: not the menu bar, the Dock or an overlay. Asked of
  /// the window server's own hit test, which passes windows that let clicks through (noren's
  /// border, MenuBarAgent's screen-wide one) as a click does. Safe off the main thread.
  static func at(_ point: CGPoint, in skyLight: SkyLight) -> (
    id: CGWindowID, pid: pid_t, frame: CGRect
  )? {
    guard let number = skyLight.window(at: point),
      let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, number) as? [[String: Any]],
      let window = info.first, window[kCGWindowLayer as String] as? Int == 0,
      let pid = window[kCGWindowOwnerPID as String] as? pid_t,
      pid != ProcessInfo.processInfo.processIdentifier,
      let bounds = window[kCGWindowBounds as String] as? NSDictionary,
      let frame = CGRect(dictionaryRepresentation: bounds), frame.contains(point)
    else { return nil }
    return (number, pid, frame)
  }
}
