// The notes panel's window: a frosted-glass panel floating over every app, on every Space and over
// full-screen apps, that takes keys without making noren the active app. Matches noren's dark glass
// theme (StripPanel) with Raycast-style compact vertical proportions.
import AppKit
import WebKit
import os

final class NotesPanel: NSPanel {
  /// Compact notepad card height even when empty, like Raycast Notes
  private static let minHeight: CGFloat = 280
  private static let cornerRadius: CGFloat = 16
  private static let fadeDuration: TimeInterval = 0.1

  private let log = Logger(subsystem: "local.noren", category: "notes")
  private let web: WKWebView
  private let bridge: Bridge
  private let maxHeight: CGFloat
  private var ready = false
  /// Messages sent before the page loaded, delivered once it has
  private var waiting: [[String: Any]] = []

  /// - Parameters:
  ///   - received: each message the page posts, as decoded JSON
  init(
    width: CGFloat, maxHeight: CGFloat, hideFromCapture: Bool,
    received: @escaping ([String: Any]) -> Void
  ) {
    self.maxHeight = max(maxHeight, Self.minHeight)
    let bridge = Bridge(received: received)
    self.bridge = bridge
    let configuration = WKWebViewConfiguration()
    configuration.userContentController.add(bridge, name: "noren")
    web = WKWebView(frame: .zero, configuration: configuration)
    web.setValue(false, forKey: "drawsBackground")
    let initialFrame = NSRect(x: 0, y: 0, width: width, height: Self.minHeight)
    super.init(
      contentRect: initialFrame,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered, defer: false)
    level = .floating
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    isOpaque = false
    backgroundColor = .clear
    hasShadow = true
    isMovableByWindowBackground = true
    hidesOnDeactivate = false
    isReleasedWhenClosed = false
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

    bridge.loaded = { [unowned self] in
      ready = true
      for message in waiting { deliver(message) }
      waiting = []
    }
    guard let page = Bundle.main.resourceURL?.appending(path: "Notes") else { return }
    web.loadFileURL(page.appending(path: "index.html"), allowingReadAccessTo: page)
  }

  override var canBecomeKey: Bool { true }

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

  /// Brings the panel up with its top-left corner at `topLeft`, taking the keys.
  func present(topLeft: NSPoint) {
    setFrameTopLeftPoint(topLeft)
    alphaValue = 0
    orderFrontRegardless()
    makeKey()
    makeFirstResponder(web)
    call("focus")
    NSAnimationContext.runAnimationGroup { context in
      context.duration = Self.fadeDuration
      context.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
      animator().alphaValue = 1
    }
  }

  /// Fits the panel to `height` points of page, within its shortest and tallest, keeping the top
  /// edge still and clamping inside the screen's visible bottom edge so the bar never clips.
  func fit(height: CGFloat) {
    let screenArea =
      NSScreen.screens.first { $0.frame.intersects(frame) }?.visibleFrame
      ?? NSScreen.main?.visibleFrame
    let top = frame.maxY
    var targetHeight = min(max(height, Self.minHeight), maxHeight)
    var targetY = top - targetHeight
    if let area = screenArea, targetY < area.minY + 12 {
      let available = max(area.height - 24, Self.minHeight)
      targetHeight = min(targetHeight, available)
      targetY = max(area.minY + 12, top - targetHeight)
    }
    guard abs(frame.height - targetHeight) >= 1 || abs(frame.minY - targetY) >= 1 else { return }
    setFrame(
      NSRect(x: frame.minX, y: targetY, width: frame.width, height: targetHeight), display: true)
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
