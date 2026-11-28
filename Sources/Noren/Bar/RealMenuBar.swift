// The macOS menu bar under the bar, whose items a click on the bar presses through
// Accessibility, so macOS opens its own popup (MenuExtraPlacement):
//
//   macOS's own   by identifier (com.apple.menuextra.wifi), among the items its menu bar's hosts
//                 show: MenuBarAgent, which from macOS 27 has a window of them on each screen, and
//                 Control Center and SystemUIServer before it
//   an app's      its own menu bar extra, which macOS shows on one screen at a time
//
// Only an item on the clicked screen is pressed, so the popup opens there, under the menu bar. An
// app's menu opens under its own item, where macOS puts it; it cannot be moved.
// Control Center's popups open under its real item, which sits elsewhere than the bar's: each is
// slid under the bar's item as Control Center makes its window, which Accessibility's
// window-created notification tells.
//
// An item of macOS's own that the screen's menu bar does not show (shown only when in use, hidden
// in Settings, or behind the notch) opens Control Center there instead, which holds its
// controls. Without Accessibility, or with neither on that screen, nothing is pressed and the
// caller does what the bar did before.
import AppKit
import NorenCore
import os

final class RealMenuBar {
  /// A menu bar item found, and its element to press.
  private typealias Found = (element: AXUIElement, item: MenuBarItem)

  /// The processes whose windows or extras menu bar show macOS's own items.
  private nonisolated static let hosts = [
    "com.apple.MenuBarAgent", "com.apple.controlcenter", "com.apple.systemuiserver",
  ]
  /// Makes the popups of macOS's own items.
  private static let popupMaker = "com.apple.controlcenter"
  /// An item is at most this deep under a host's window: a group and a hosting view.
  private nonisolated static let searchDepth = 3
  /// How long an Accessibility call may take before it is given up: a host that hangs must not
  /// hold the bar.
  private nonisolated static let messagingTimeout: Float = 0.25
  /// A window Control Center makes later than this after a press is not the press's popup.
  private static let popupWait: TimeInterval = 1
  /// Between a popup's content and the edge of the panel it draws.
  private static let popupPadding: CGFloat = 12

  private let log = Logger(subsystem: "local.noren", category: "bar")
  private var reportedUntrusted = false
  /// Control Center's process and the observer of its new windows.
  private var observer: (pid: pid_t, observer: AXObserver)?
  /// The popup a press is waiting for: how far to move it, on which screen (the window server's
  /// coordinates), until when.
  private var slide: (shift: CGFloat, screen: CGRect, until: Date)?

  /// Presses `extra` in `screen`'s menu bar, and slides a popup Control Center opens for it under
  /// `x`, in screen coordinates. Whether it was pressed. Finding and pressing the item wait on
  /// other processes, so they run off the main thread, which the event tap and the border share.
  func press(_ extra: MenuExtra, on screen: NSScreen, under x: CGFloat) async -> Bool {
    slide = nil
    guard AXIsProcessTrusted() else {
      if !reportedUntrusted {
        reportedUntrusted = true
        log.notice("without Accessibility, the bar opens settings, not the menu bar's popups")
      }
      return false
    }
    let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
    let frame = CGRect(
      x: screen.frame.minX, y: primaryHeight - screen.frame.maxY, width: screen.frame.width,
      height: screen.frame.height)
    var found = await Self.find(extra, on: frame)
    if found == nil, let standIn = extra.standIn {
      log.notice("no \(String(describing: extra), privacy: .public) shown; pressing its stand-in")
      found = await Self.find(standIn, on: frame)
    }
    guard let found else {
      log.notice("no menu bar item \(String(describing: extra), privacy: .public) on the screen")
      return false
    }
    // Waits for the popup before the press, so its window cannot be made before it is waited for
    if case .system = extra, followPopups() {
      slide = (x - found.item.frame.midX, frame, Date().addingTimeInterval(Self.popupWait))
    }
    switch (await Self.press(found.element), extra) {
    case (.success, _):
      return true
    case (.cannotComplete, .app):
      // An app's menu holds the press until it closes, so the call gives up while it is open
      return true
    case (let status, _):
      slide = nil
      log.notice("cannot press a menu bar item: AXError \(status.rawValue)")
      return false
    }
  }

  /// The item `extra` on the screen whose frame is `screen`, in the window server's coordinates.
  @concurrent private nonisolated static func find(_ extra: MenuExtra, on screen: CGRect) async
    -> Found?
  {
    let found: [Found]
    let identifier: String?
    switch extra {
    case .system(let id):
      found = hosts.flatMap { systemItems(of: $0, on: screen) }
      identifier = id
    case .app(let bundleId):
      found = appItems(of: bundleId)
      identifier = nil
    }
    return MenuExtraPlacement.item(identifier, among: found.map(\.item), onScreen: screen).map {
      found[$0]
    }
  }

  @concurrent private nonisolated static func press(_ element: AXUIElement) async -> AXError {
    AXUIElementPerformAction(element, kAXPressAction as CFString)
  }

  // MARK: Finding items

  /// The items of macOS's own in the windows and extras menu bar of host `bundleId`, the windows
  /// only those on the screen whose frame is `screen`.
  private nonisolated static func systemItems(of bundleId: String, on screen: CGRect) -> [Found] {
    guard let app = application(bundleId) else { return [] }
    var roots = (elements(app, kAXWindowsAttribute) ?? []).filter {
      frame($0).map { $0.intersects(screen) } ?? false
    }
    if let extras = element(app, kAXExtrasMenuBarAttribute) { roots.append(extras) }
    return roots.flatMap { items(under: $0, depth: searchDepth) }
  }

  /// The items in app `bundleId`'s extras menu bar.
  private nonisolated static func appItems(of bundleId: String) -> [Found] {
    guard let app = application(bundleId), let extras = element(app, kAXExtrasMenuBarAttribute)
    else { return [] }
    return items(under: extras, depth: 1)
  }

  /// The menu bar items under `root`, down to `depth` levels, each read in one call.
  private nonisolated static func items(under root: AXUIElement, depth: Int) -> [Found] {
    guard depth > 0 else { return [] }
    let names = [
      kAXRoleAttribute, kAXIdentifierAttribute, kAXPositionAttribute, kAXSizeAttribute,
    ]
    return (elements(root, kAXChildrenAttribute) ?? []).flatMap { child -> [Found] in
      var values: CFArray?
      guard
        AXUIElementCopyMultipleAttributeValues(child, names as CFArray, [], &values) == .success,
        let values = values as? [AnyObject], values.count == names.count
      else { return [] }
      guard values[0] as? String == kAXMenuBarItemRole else {
        return items(under: child, depth: depth - 1)
      }
      var origin = CGPoint.zero
      var size = CGSize.zero
      guard read(values[2], .cgPoint, &origin), read(values[3], .cgSize, &size) else {
        return []
      }
      let item = MenuBarItem(
        identifier: values[1] as? String, frame: CGRect(origin: origin, size: size))
      return [(child, item)]
    }
  }

  // MARK: Sliding popups

  /// Follows the windows Control Center makes; whether it can.
  private func followPopups() -> Bool {
    guard
      let pid = NSRunningApplication.runningApplications(withBundleIdentifier: Self.popupMaker)
        .first?.processIdentifier
    else { return false }
    if observer?.pid == pid { return true }
    stopFollowing()
    var made: AXObserver?
    let status = AXObserverCreate(
      pid,
      { _, window, _, context in
        MainActor.assumeIsolated {
          Unmanaged<RealMenuBar>.fromOpaque(context!).takeUnretainedValue().made(window)
        }
      }, &made)
    guard status == .success, let made,
      AXObserverAddNotification(
        made, AXUIElementCreateApplication(pid), kAXWindowCreatedNotification as CFString,
        Unmanaged.passUnretained(self).toOpaque()) == .success
    else {
      log.notice("cannot follow Control Center's windows: AXError \(status.rawValue)")
      return false
    }
    CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(made), .defaultMode)
    observer = (pid, made)
    return true
  }

  private func stopFollowing() {
    if let observer {
      CFRunLoopRemoveSource(
        CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer.observer), .defaultMode)
    }
    observer = nil
  }

  /// Slides `window`, which Control Center has made, if it is the popup a press waits for. Control
  /// Center tells of an element without a frame first, then of the popup.
  private func made(_ window: AXUIElement) {
    guard let slide, Date() < slide.until, let frame = Self.frame(window), !frame.isEmpty
    else { return }
    self.slide = nil
    // The window is wider than the panel it shows, reaching past the screen; the panel is its
    // content's frame and the padding around it
    let content = (Self.elements(window, kAXChildrenAttribute) ?? [])
      .flatMap { Self.elements($0, kAXChildrenAttribute) ?? [] }
      .compactMap(Self.frame).reduce(CGRect.null) { $0.union($1) }
    let visible =
      content.isNull ? frame : content.insetBy(dx: -Self.popupPadding, dy: -Self.popupPadding)
    let shift = MenuExtraPlacement.popupShift(slide.shift, visible: visible, within: slide.screen)
    guard shift != 0 else { return }
    WindowElement.move(window, to: CGPoint(x: frame.minX + shift, y: frame.minY))
  }

  // MARK: Accessibility

  private nonisolated static func application(_ bundleId: String) -> AXUIElement? {
    guard
      let pid = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first?
        .processIdentifier
    else { return nil }
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, messagingTimeout)
    return app
  }

  private nonisolated static func element(_ element: AXUIElement, _ attribute: String)
    -> AXUIElement?
  {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
      let value, CFGetTypeID(value) == AXUIElementGetTypeID()
    else { return nil }
    return (value as! AXUIElement)
  }

  private nonisolated static func elements(_ element: AXUIElement, _ attribute: String)
    -> [AXUIElement]?
  {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success
    else { return nil }
    return value as? [AXUIElement]
  }

  /// `element`'s frame, in the window server's coordinates.
  private nonisolated static func frame(_ element: AXUIElement) -> CGRect? {
    var position: CFTypeRef?
    var size: CFTypeRef?
    var origin = CGPoint.zero
    var extent = CGSize.zero
    guard
      AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &position)
        == .success,
      AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size) == .success,
      read(position, .cgPoint, &origin), read(size, .cgSize, &extent)
    else { return nil }
    return CGRect(origin: origin, size: extent)
  }

  /// Reads `value`, an AXValue of `type`, into `result`; whether it was one.
  private nonisolated static func read<T: BitwiseCopyable>(
    _ value: AnyObject?, _ type: AXValueType, _ result: inout T
  ) -> Bool {
    guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return false }
    return AXValueGetValue(value as! AXValue, type, &result)
  }
}
