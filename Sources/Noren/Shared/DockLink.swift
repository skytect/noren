// The niri mode's Dock part (docs/niri-architecture.md): it hands the Dock payload each display
// frame's window changes and decorations (NORMessageCommit, applied by Dock/engine.m in one window
// server transaction), and turns what the window server says about windows into the World's facts.
//
// Windows made and gone come from the payload (NORMessageFacts), which hides each new document
// window before saying so. Moves, sizes and the frontmost window come from noren's own connection
// (WindowEvents): the window server sends those only to the connection that asked for the window,
// and a connection's ask replaces its last, so the Dock's own connection is not asked.
//
// The payload keeps the engine's state only while it runs. The line turns its engine path on
// (NORMessageEngine) as it first reaches it, and again when the payload says it is loaded into a
// restarted Dock (NORMessageHello) or a message fails; each time the World hears `dockReady` and
// sends every window anew, and `dockGone` while the payload is not there. Without the hello, a
// noren with nothing to send would never learn of the new Dock, which would then not know which
// windows it is to show again when noren quits.
//
// Only one part may hold noren's port for the payload's messages: this one in the niri mode, Appear
// in the AeroSpace mode. This one opens it as it is made.
import AppKit
import NorenCore
import NorenPrivate
import os

final class DockLink {
  private let deliver: @MainActor (Event) -> Void
  private let sender: FrameSender
  private var factsPort: CFMessagePort?
  /// Each window's frame as the window server last said, to tell a move from a resize
  private var frames: [WindowID: CGRect] = [:]
  private let log = Logger(subsystem: "local.noren", category: "dock")

  /// Starts hearing facts and reaching the payload; `deliver` gets every event, on the main actor.
  init(deliver: @escaping @MainActor (Event) -> Void) {
    self.deliver = deliver
    sender = FrameSender { ready in
      Task { @MainActor in deliver(ready ? .dockReady : .dockGone) }
    }
    openFactsPort()
    WindowEvents.observe { [unowned self] event in heard(event) }
    sender.connect()
  }

  /// Turns the payload's engine path off, after every frame handed before, and returns once it
  /// has: every window it hid shows as it is. Before noren starts afresh in its own process,
  /// whose end the payload would otherwise never see.
  func stop() {
    sender.stop()
  }

  /// Hands the payload one display frame, after every frame handed before; `applied`, if given,
  /// runs on the main actor once the payload has applied it.
  func send(_ frame: Frame, applied: (@MainActor @Sendable () -> Void)? = nil) {
    var commit = NORCommit(
      ops: UInt32(frame.ops.count), decorations: UInt32(frame.decorations.count))
    var data = Data(bytes: &commit, count: MemoryLayout<NORCommit>.size)
    frame.ops.map { Self.encode($0, hiding: frame.hideMethod) }.withUnsafeBytes {
      data.append(contentsOf: $0)
    }
    frame.decorations.map(Self.encode).withUnsafeBytes { data.append(contentsOf: $0) }
    sender.send(data, applied: applied)
  }

  // MARK: - Facts

  private func openFactsPort() {
    var context = CFMessagePortContext(
      version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil,
      copyDescription: nil)
    let port = CFMessagePortCreateLocal(
      nil, NOR_APP_PORT as CFString,
      { _, message, data, info in
        guard let info else { return nil }
        let link = Unmanaged<DockLink>.fromOpaque(info).takeUnretainedValue()
        switch (message, data) {
        case (NORMessage.hello.rawValue, _): link.sender.reconnect()
        case (NORMessage.facts.rawValue, let data?):
          MainActor.assumeIsolated { link.received(data as Data) }
        default: break
        }
        return nil
      }, &context, nil)
    guard let port, let source = CFMessagePortCreateRunLoopSource(nil, port, 0) else {
      log.error("could not open \(NOR_APP_PORT, privacy: .public); no window is heard of")
      return
    }
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    factsPort = port
  }

  /// The payload's NORMessageFacts: an array of NORFact
  private func received(_ data: Data) {
    let size = MemoryLayout<NORFact>.stride
    let facts = data.withUnsafeBytes { bytes in
      (0..<bytes.count / size).map {
        bytes.loadUnaligned(fromByteOffset: $0 * size, as: NORFact.self)
      }
    }
    for fact in facts {
      switch fact.kind {
      case .created:
        frames[fact.window] = fact.frame
        deliver(.observed(WindowFact(window: fact.window, kind: .created, frame: fact.frame)))
      case .destroyed:
        // The window server also says so of a window that only went to another space (a move
        // onto another display); one still there has bounds
        if SkyLight.shared?.bounds(of: fact.window) != nil { continue }
        frames[fact.window] = nil
        deliver(.observed(WindowFact(window: fact.window, kind: .destroyed, frame: .zero)))
      default:
        continue
      }
    }
    // The new windows' moves and sizes, from now on
    if facts.contains(where: { $0.kind == .created }) { WindowEvents.watchWindowsOnScreen() }
  }

  private func heard(_ event: WindowEvent) {
    guard let skyLight = SkyLight.shared else { return }
    switch event {
    case .changed(let window):
      guard let frame = skyLight.bounds(of: window), frame != frames[window] else { return }
      let resized = frames[window].map { $0.size != frame.size } ?? true
      frames[window] = frame
      deliver(
        .observed(WindowFact(window: window, kind: resized ? .resized : .moved, frame: frame)))
    case .frontChanged:
      guard let pid = skyLight.frontProcess(), let window = Self.frontWindow(of: pid),
        let frame = skyLight.bounds(of: window)
      else { return }
      deliver(.observed(WindowFact(window: window, kind: .front, frame: frame)))
    case .reordered:
      break
    }
  }

  /// The front app window of process `pid`: the window list runs front to back
  private static func frontWindow(of pid: pid_t) -> WindowID? {
    let windows =
      CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
      as? [[String: Any]] ?? []
    return windows.first {
      $0[kCGWindowOwnerPID as String] as? pid_t == pid && $0[kCGWindowLayer as String] as? Int == 0
    }?[kCGWindowNumber as String] as? WindowID
  }

  // MARK: - Frames

  private static func encode(_ op: WindowOp, hiding: HideMethod) -> NOROp {
    var changes: NOROpChange = []
    var order: Int16 = 0
    var relative: WindowID = 0
    if op.origin != nil { changes.insert(.move) }
    if let visible = op.visible {
      changes.formUnion([.alpha, .events])
      if hiding == .orderedOut {
        changes.insert(.order)
        order = visible ? 1 : 0
      }
    }
    if let above = op.above {
      changes.insert(.order)
      order = 1
      relative = above
    }
    if op.alpha != nil { changes.insert(.alpha) }
    if op.presented != nil { changes.insert(.present) }
    if let covered = op.covered { changes.insert(covered ? .cover : .uncover) }
    if op.coverAlpha != nil { changes.insert(.coverAlpha) }
    if op.keep { changes.insert(.keep) }
    let visible = op.visible ?? true
    return NOROp(
      window: op.window, changes: changes, order: order, relative: relative,
      alpha: visible ? Float(op.alpha ?? 1) : 0, coverAlpha: Float(op.coverAlpha ?? 1),
      passThrough: visible ? 0 : 1, origin: op.origin ?? .zero,
      presented: op.presented ?? .zero, reach: .zero)
  }

  private static func encode(_ decoration: Decoration) -> NORDecoration {
    func components(_ color: RGBA) -> (Float, Float, Float, Float) {
      (Float(color.red), Float(color.green), Float(color.blue), Float(color.alpha))
    }
    let corners = decoration.corners
    let width: Double =
      switch decoration.shape {
      case .ring(let width): width
      case .filled: 0
      }
    return NORDecoration(
      frame: decoration.frame, gradient: decoration.gradient, start: components(decoration.start),
      end: components(decoration.end),
      radii: (
        Float(corners.topLeft), Float(corners.topRight), Float(corners.bottomLeft),
        Float(corners.bottomRight)
      ), width: Float(width), relative: decoration.window, order: decoration.above ? 1 : -1)
  }
}

/// Hands the payload its messages off the main thread, in order, on `queue`, where alone `port` is
/// touched. A message the payload does not take loses the port, and the next one reaches the
/// payload anew.
nonisolated private final class FrameSender: @unchecked Sendable {
  /// How long the payload may take to take one message, in seconds: a frame later is too late
  private static let timeout: CFTimeInterval = 0.1
  /// How long a commit waited on may take to apply: a cover's capture of a large window takes
  /// tens of milliseconds
  private static let applyTimeout: CFTimeInterval = 0.25

  private let queue = DispatchQueue(label: "local.noren.dock-link", qos: .userInteractive)
  private let reached: @Sendable (Bool) -> Void
  private var port: CFMessagePort?
  /// Whether the payload was last reached; nil before the first try
  private var ready: Bool?

  /// `reached` hears true each time the payload's engine path is turned on, and false each time
  /// the payload is lost.
  init(reached: @escaping @Sendable (Bool) -> Void) {
    self.reached = reached
  }

  func connect() {
    queue.async { [self] in _ = engine() }
  }

  func stop() {
    queue.sync {
      var pid: Int32 = 0
      if let port {
        _ = send(.engine, Data(bytes: &pid, count: MemoryLayout<Int32>.size), through: port)
      }
      port = nil
      ready = nil
    }
  }

  /// Turns the engine path on afresh, in a payload that has just loaded: `reached` hears true
  /// even if the last payload was reached.
  func reconnect() {
    queue.async { [self] in
      port = nil
      ready = nil
      _ = engine()
    }
  }

  /// Sends a NORMessageCommit's `data`, and runs `applied` on the main actor once the payload has
  /// applied it, or could not be reached.
  func send(_ data: Data, applied: (@MainActor @Sendable () -> Void)?) {
    queue.async { [self] in
      defer { if let applied { Task { @MainActor in applied() } } }
      guard let port = port ?? engine() else { return }
      if !send(.commit, data, through: port, waiting: applied != nil) { lost() }
    }
  }

  /// The payload's port with its engine path turned on; nil while the payload is not in the Dock
  private func engine() -> CFMessagePort? {
    var pid = ProcessInfo.processInfo.processIdentifier
    guard let port = CFMessagePortCreateRemote(nil, NOR_DOCK_PORT as CFString),
      send(.engine, Data(bytes: &pid, count: MemoryLayout<Int32>.size), through: port)
    else {
      lost()
      return nil
    }
    self.port = port
    if ready != true { reached(true) }
    ready = true
    return port
  }

  private func lost() {
    port = nil
    if ready != false { reached(false) }
    ready = false
  }

  /// Sends `message`; `waiting`, returns once the payload has handled it.
  private func send(
    _ message: NORMessage, _ data: Data, through port: CFMessagePort, waiting: Bool = false
  ) -> Bool {
    CFMessagePortSendRequest(
      port, message.rawValue, data as CFData, Self.timeout, waiting ? Self.applyTimeout : 0,
      waiting ? CFRunLoopMode.defaultMode.rawValue : nil, nil) == kCFMessagePortSuccess
  }
}
