// The Dock payload's port (Dock/payload.m, NorenPrivate/DockProtocol.h): noren's messages about
// windows, most an array of window server ids. Drag sends its moves itself, on its own queue.
import CoreGraphics
import Foundation
import NorenPrivate
import Synchronization

enum DockPayload {
  /// How long noren waits to hand the payload a message, in seconds
  private nonisolated static let timeout: CFTimeInterval = 0.25
  private nonisolated struct PortBox: @unchecked Sendable {
    var port: CFMessagePort?
  }
  private nonisolated static let cached = Mutex(PortBox())

  /// Hands the payload `message` about `windows`; false when the payload is not in the Dock or
  /// did not take it. Off the main thread: sending may wait up to `timeout`.
  @concurrent
  nonisolated static func send(_ message: NORMessage, _ windows: [CGWindowID]) async -> Bool {
    guard !windows.isEmpty else { return true }
    return await send(message, windows.withUnsafeBytes { Data($0) })
  }

  /// Hands the payload `message` with `value`'s bytes as its data, as `send(_:_:)` does windows.
  @concurrent
  nonisolated static func send<Value: BitwiseCopyable>(_ message: NORMessage, value: Value) async
    -> Bool
  {
    await send(message, withUnsafeBytes(of: value) { Data($0) })
  }

  private nonisolated static func remotePort() -> CFMessagePort? {
    cached.withLock { box in
      if let port = box.port, CFMessagePortIsValid(port) { return port }
      let fresh = CFMessagePortCreateRemote(nil, NOR_DOCK_PORT as CFString)
      box.port = fresh
      return fresh
    }
  }

  @concurrent
  private nonisolated static func send(_ message: NORMessage, _ data: Data) async -> Bool {
    guard let port = remotePort() else { return false }
    // Wait for a reply on layer changes so `Layers.look()` wakes `Border` only after the Dock
    // payload has committed `SLSSetWindowSubLevel` in WindowServer.
    let waitReply = message == .below || message == .normal
    let replyMode: CFString? = waitReply ? CFRunLoopMode.defaultMode.rawValue : nil
    let rcvTimeout: CFTimeInterval = waitReply ? timeout : 0
    if CFMessagePortSendRequest(
      port, message.rawValue, data as CFData, timeout, rcvTimeout, replyMode, nil)
      == kCFMessagePortSuccess
    {
      return true
    }
    // Dock may have restarted: drop cached port and retry once
    cached.withLock { $0.port = nil }
    guard let retry = remotePort() else { return false }
    return CFMessagePortSendRequest(
      retry, message.rawValue, data as CFData, timeout, rcvTimeout, replyMode, nil)
      == kCFMessagePortSuccess
  }
}
