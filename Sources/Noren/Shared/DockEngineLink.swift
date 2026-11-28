// noren's engine's line to the Dock payload (Dock/engine.m, NorenPrivate/DockProtocol.h): it turns
// the payload's engine path on (NORMessageEngine) and hands it each display frame's changes
// (NORMessageCommit), in order, one message a frame. The payload keeps the engine's state only
// while it runs: when the Dock restarts, the line turns the engine on again and says so, and the
// engine sends every window's state anew (DockCommit.forget).
import CoreGraphics
import Foundation
import NorenCore
import NorenPrivate

/// Sends off the main thread, on `queue`, where alone `port` is touched.
nonisolated final class DockEngineLink: @unchecked Sendable {
  /// How long the payload may take to take one message, in seconds: a frame later is too late
  private static let timeout: CFTimeInterval = 0.1

  private let queue = DispatchQueue(label: "local.noren.dock-engine", qos: .userInteractive)
  private let reconnected: @MainActor @Sendable () -> Void
  private var port: CFMessagePort?
  private var everConnected = false

  /// Turns the engine path on in the payload, now and after each Dock restart, calling
  /// `reconnected` after a restart.
  init(reconnected: @escaping @MainActor @Sendable () -> Void) {
    self.reconnected = reconnected
    queue.async { [self] in _ = connect() }
  }

  /// Hands the payload one display frame's `ops`, after every frame handed before.
  func commit(_ ops: [WindowOp]) {
    guard !ops.isEmpty else { return }
    let data = ops.map(Self.encode).withUnsafeBytes { Data($0) }
    queue.async { [self] in
      guard let port = port ?? connect() else { return }
      if !send(.commit, data, through: port) { self.port = nil }
    }
  }

  /// The payload's port with the engine turned on; nil while the payload is not in the Dock
  private func connect() -> CFMessagePort? {
    guard let port = CFMessagePortCreateRemote(nil, NOR_DOCK_PORT as CFString) else { return nil }
    var pid = ProcessInfo.processInfo.processIdentifier
    guard send(.engine, Data(bytes: &pid, count: MemoryLayout<Int32>.size), through: port) else {
      return nil
    }
    self.port = port
    if everConnected { Task { @MainActor [reconnected] in reconnected() } }
    everConnected = true
    return port
  }

  private func send(_ message: NORMessage, _ data: Data, through port: CFMessagePort) -> Bool {
    CFMessagePortSendRequest(port, message.rawValue, data as CFData, Self.timeout, 0, nil, nil)
      == kCFMessagePortSuccess
  }

  private static func encode(_ op: WindowOp) -> NOROp {
    var changes: NOROpChange = []
    if op.changes.contains(.move) { changes.insert(.move) }
    if op.changes.contains(.visibility) { changes.formUnion([.alpha, .events]) }
    if op.changes.contains(.present) { changes.insert(.present) }
    if op.changes.contains(.cover) { changes.insert(.cover) }
    if op.changes.contains(.uncover) { changes.insert(.uncover) }
    return NOROp(
      window: op.window, changes: changes, order: 0, relative: 0, alpha: op.visible ? 1 : 0,
      passThrough: op.visible ? 0 : 1, origin: op.origin, presented: op.presented,
      reach: op.reach)
  }
}
