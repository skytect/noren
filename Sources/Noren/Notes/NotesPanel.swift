// The notes panel's window: a panel floating over every app, on every Space and over full-screen
// apps, that takes the keys without making noren the active app, so the app in front stays in
// front. It holds the notes page (Resources/Notes, nix/notes.nix) in a web view and passes
// messages both ways; Notes decides what they mean. Its width is set, its height follows the page
// with the top edge kept still, and it stays where it is dragged.
import AppKit
import WebKit
import os

final class NotesPanel: NSPanel {
  /// The shortest the panel gets, in points, so an empty note still has room to type in
  private static let minHeight: CGFloat = 64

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
    self.maxHeight = maxHeight
    let bridge = Bridge(received: received)
    self.bridge = bridge
    let configuration = WKWebViewConfiguration()
    configuration.userContentController.add(bridge, name: "noren")
    web = WKWebView(frame: .zero, configuration: configuration)
    super.init(
      contentRect: NSRect(x: 0, y: 0, width: width, height: Self.minHeight),
      styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
      backing: .buffered, defer: false)
    level = .floating
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    titleVisibility = .hidden
    titlebarAppearsTransparent = true
    isMovableByWindowBackground = true
    hidesOnDeactivate = false
    isReleasedWhenClosed = false
    for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
      standardWindowButton(button)?.isHidden = true
    }
    if hideFromCapture { sharingType = .none }
    web.autoresizingMask = [.width, .height]
    web.frame = contentView?.bounds ?? .zero
    contentView?.addSubview(web)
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
    orderFrontRegardless()
    makeKey()
    makeFirstResponder(web)
    call("focus")
  }

  /// Fits the panel to `height` points of page, within its shortest and tallest, keeping the top
  /// edge still.
  func fit(height: CGFloat) {
    let height = min(max(height, Self.minHeight), maxHeight)
    guard abs(frame.height - height) >= 1 else { return }
    let top = frame.maxY
    setFrame(
      NSRect(x: frame.minX, y: top - height, width: frame.width, height: height), display: true)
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
