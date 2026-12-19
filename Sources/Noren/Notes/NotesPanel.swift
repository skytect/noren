// The notes panel's window: a frosted-glass panel floating over every app, on every Space and over
// full-screen apps, that takes keys without making noren the active app. Matches noren's dark glass
// theme (StripPanel) with Raycast-style compact vertical proportions.
import AppKit
import WebKit
import os

final class NotesPanel: NSPanel {
  static let minWidth: CGFloat = 260
  static let minHeight: CGFloat = 240
  private static let maxWidth: CGFloat = 1200
  private static let maxHeight: CGFloat = 2000
  private static let cornerRadius: CGFloat = 16
  private static let fadeDuration: TimeInterval = 0.1

  private let log = Logger(subsystem: "local.noren", category: "notes")
  private let web: WKWebView
  private let bridge: Bridge
  private let received: ([String: Any]) -> Void
  private var ready = false
  /// Messages sent before the page loaded, delivered once it has
  private var waiting: [[String: Any]] = []
  /// Last seen `NSPasteboard.general.changeCount` so we sync external copies without echoing our own
  private var lastPasteboardChangeCount = -1

  /// - Parameters:
  ///   - received: each message the page posts, as decoded JSON
  init(
    width: CGFloat, height: CGFloat, hideFromCapture: Bool,
    received: @escaping ([String: Any]) -> Void
  ) {
    self.received = received
    let bridge = Bridge(received: received)
    self.bridge = bridge
    let configuration = WKWebViewConfiguration()
    configuration.userContentController.add(bridge, name: "noren")
    web = WKWebView(frame: .zero, configuration: configuration)
    web.setValue(false, forKey: "drawsBackground")
    let initialFrame = NSRect(
      x: 0, y: 0, width: max(width, Self.minWidth), height: max(height, Self.minHeight))
    super.init(
      contentRect: initialFrame,
      styleMask: [.borderless, .nonactivatingPanel, .resizable],
      backing: .buffered, defer: false)
    level = .floating
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    isOpaque = false
    backgroundColor = .clear
    hasShadow = true
    isMovableByWindowBackground = false
    hidesOnDeactivate = false
    isReleasedWhenClosed = false
    minSize = NSSize(width: Self.minWidth, height: Self.minHeight)
    maxSize = NSSize(width: Self.maxWidth, height: Self.maxHeight)
    if hideFromCapture { sharingType = .none }

    let glass = NSVisualEffectView(frame: initialFrame)
    glass.autoresizingMask = [.width, .height]
    glass.material = .hudWindow
    glass.blendingMode = .behindWindow
    glass.state = .active
    glass.appearance = NSAppearance(named: .darkAqua)
    glass.wantsLayer = true
    glass.layer?.cornerRadius = Self.cornerRadius
    glass.layer?.cornerCurve = .continuous
    glass.layer?.masksToBounds = true
    glass.layer?.borderWidth = 1
    glass.layer?.borderColor = NSColor(white: 1, alpha: 0.14).cgColor
    contentView = glass

    web.autoresizingMask = [.width, .height]
    web.frame = glass.bounds
    glass.addSubview(web)

    let dragStrip = DragStripView(
      frame: NSRect(x: 0, y: glass.bounds.height - 20, width: glass.bounds.width, height: 20))
    dragStrip.autoresizingMask = [.width, .minYMargin]
    glass.addSubview(dragStrip)

    let resizeOverlay = ResizeOverlayView(frame: glass.bounds)
    resizeOverlay.autoresizingMask = [.width, .height]
    glass.addSubview(resizeOverlay)

    bridge.loaded = { [unowned self] in
      ready = true
      for message in waiting { deliver(message) }
      waiting = []
      syncClipboardIfNeeded()
    }
    guard let page = Bundle.main.resourceURL?.appending(path: "Notes") else { return }
    web.loadFileURL(page.appending(path: "index.html"), allowingReadAccessTo: page)
  }

  override var canBecomeKey: Bool { true }

  /// Prevents NSPanel from intercepting Escape or Ctrl-[ before WKWebView/Vim sees it.
  override func cancelOperation(_ sender: Any?) {}

  override func becomeKey() {
    super.becomeKey()
    syncClipboardIfNeeded()
  }

  /// Bridges standard macOS Cmd shortcuts in an LSUIElement app (which has no Edit menu) so
  /// Cmd+C/X/V/A/Z/Shift+Z and panel shortcuts work inside WKWebView.
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    guard flags.contains(.command), !flags.contains(.control), !flags.contains(.option),
      let key = event.charactersIgnoringModifiers?.lowercased()
    else {
      return super.performKeyEquivalent(with: event)
    }
    let shift = flags.contains(.shift)
    switch (key, shift) {
    case ("c", false):
      return NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: self)
    case ("x", false):
      return NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: self)
    case ("v", false):
      syncClipboardIfNeeded()
      return NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: self)
    case ("a", false):
      return NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: self)
    case ("z", false):
      call("undo")
      return true
    case ("z", true):
      call("redo")
      return true
    case ("w", false):
      received(["type": "hide"])
      return true
    case ("n", false):
      received(["type": "new"])
      return true
    case ("k", false), ("o", false):
      received(["type": "list"])
      return true
    default:
      return super.performKeyEquivalent(with: event)
    }
  }

  /// Syncs macOS pasteboard text into Vim's `+`/`*`/unnamed registers when an external app copied.
  func syncClipboardIfNeeded() {
    let pasteboard = NSPasteboard.general
    let count = pasteboard.changeCount
    guard count != lastPasteboardChangeCount else { return }
    lastPasteboardChangeCount = count
    let text = pasteboard.string(forType: .string) ?? ""
    send(["type": "clipboard", "text": text])
  }

  /// Writes yanked/deleted Vim text to macOS pasteboard without echoing it back.
  func writeClipboard(_ text: String) {
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    pasteboard.setString(text, forType: .string)
    lastPasteboardChangeCount = pasteboard.changeCount
  }

  /// Whether the page is there to show: noren runs from its app bundle.
  static var available: Bool {
    Bundle.main.resourceURL.map {
      FileManager.default.fileExists(atPath: $0.appending(path: "Notes/index.html").path)
    } ?? false
  }

  /// Hands `message` to the page (`noren.receive`), once it has loaded.
  func send(_ message: [String: Any]) {
    if ready { deliver(message) } else { waiting.append(message) }
  }

  /// Runs the page's `noren.NAME()`, then `done`; a message the page posts while it runs arrives
  /// before `done`.
  func call(_ name: String, then done: @escaping () -> Void = {}) {
    guard ready else { return done() }
    web.evaluateJavaScript("noren.\(name)()") { _, _ in done() }
  }

  /// Brings the panel up at `targetFrame`, taking the keys.
  func present(frame targetFrame: NSRect) {
    setFrame(targetFrame, display: true)
    alphaValue = 0
    orderFrontRegardless()
    makeKey()
    makeFirstResponder(web)
    syncClipboardIfNeeded()
    call("focus")
    NSAnimationContext.runAnimationGroup { context in
      context.duration = Self.fadeDuration
      context.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
      animator().alphaValue = 1
    }
  }

  private func deliver(_ message: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: message),
      let json = String(data: data, encoding: .utf8)
    else {
      log.error("a message for the notes page is not JSON")
      return
    }
    web.evaluateJavaScript("noren.receive(\(json))") { [log] _, error in
      if let error { log.error("the notes page refused a message: \(error, privacy: .public)") }
    }
  }
}

/// Transparent drag handle over the top grip bar so the panel moves when grabbed there while
/// dragging inside the editor selects text normally.
private final class DragStripView: NSView {
  override func mouseDown(with event: NSEvent) {
    window?.performDrag(with: event)
  }
}

/// Transparent edge/corner resize overlay above the WKWebView so any edge or corner of the
/// borderless notes panel can be grabbed effortlessly without WKWebView swallowing the drag.
private final class ResizeOverlayView: NSView {
  private static let edgeWidth: CGFloat = 7
  private static let cornerSize: CGFloat = 14

  private var trackingArea: NSTrackingArea?

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let trackingArea { removeTrackingArea(trackingArea) }
    let area = NSTrackingArea(
      rect: bounds,
      options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
      owner: self)
    addTrackingArea(area)
    trackingArea = area
  }

  private func edge(at point: NSPoint) -> NSCursor.FrameResizePosition? {
    let left = point.x <= Self.edgeWidth
    let right = point.x >= bounds.maxX - Self.edgeWidth
    let bottom = point.y <= Self.edgeWidth
    let top = point.y >= bounds.maxY - Self.edgeWidth
    let cornerLeft = point.x <= Self.cornerSize
    let cornerRight = point.x >= bounds.maxX - Self.cornerSize
    let cornerBottom = point.y <= Self.cornerSize
    let cornerTop = point.y >= bounds.maxY - Self.cornerSize

    if cornerLeft && cornerTop { return .topLeft }
    if cornerRight && cornerTop { return .topRight }
    if cornerLeft && cornerBottom { return .bottomLeft }
    if cornerRight && cornerBottom { return .bottomRight }
    if left { return .left }
    if right { return .right }
    if top { return .top }
    if bottom { return .bottom }
    return nil
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    let local = convert(point, from: superview)
    return edge(at: local) != nil ? self : nil
  }

  override func mouseMoved(with event: NSEvent) {
    let local = convert(event.locationInWindow, from: nil)
    if let pos = edge(at: local) {
      NSCursor.frameResize(position: pos, directions: .all).set()
    } else {
      NSCursor.arrow.set()
    }
  }

  override func mouseExited(with event: NSEvent) {
    NSCursor.arrow.set()
  }

  override func mouseDown(with event: NSEvent) {
    guard let window else { return }
    let local = convert(event.locationInWindow, from: nil)
    guard let pos = edge(at: local) else { return }
    let startMouse = NSEvent.mouseLocation
    let startFrame = window.frame
    let minSize = window.minSize
    let maxSize = window.maxSize

    window.trackEvents(matching: [.leftMouseDragged, .leftMouseUp], timeout: .infinity, mode: .eventTracking) {
      dragEvent, stop in
      guard let dragEvent else { return }
      if dragEvent.type == .leftMouseUp {
        stop.pointee = true
        return
      }
      let current = NSEvent.mouseLocation
      let dx = current.x - startMouse.x
      let dy = current.y - startMouse.y
      var frame = startFrame

      switch pos {
      case .left, .topLeft, .bottomLeft:
        let newWidth = min(max(startFrame.width - dx, minSize.width), maxSize.width)
        frame.origin.x = startFrame.maxX - newWidth
        frame.size.width = newWidth
      case .right, .topRight, .bottomRight:
        frame.size.width = min(max(startFrame.width + dx, minSize.width), maxSize.width)
      case .top, .bottom:
        break
      @unknown default:
        break
      }

      switch pos {
      case .bottom, .bottomLeft, .bottomRight:
        let newHeight = min(max(startFrame.height - dy, minSize.height), maxSize.height)
        frame.origin.y = startFrame.maxY - newHeight
        frame.size.height = newHeight
      case .top, .topLeft, .topRight:
        frame.size.height = min(max(startFrame.height + dy, minSize.height), maxSize.height)
      case .left, .right:
        break
      @unknown default:
        break
      }

      window.setFrame(frame, display: true)
    }
  }
}

/// Takes the page's messages, apart from the panel so the web view does not keep it alive
private final class Bridge: NSObject, WKScriptMessageHandler {
  let received: ([String: Any]) -> Void
  var loaded: () -> Void = {}

  init(received: @escaping ([String: Any]) -> Void) {
    self.received = received
  }

  func userContentController(
    _ controller: WKUserContentController, didReceive message: WKScriptMessage
  ) {
    guard let body = message.body as? [String: Any] else { return }
    if body["type"] as? String == "ready" {
      loaded()
    } else {
      received(body)
    }
  }
}
