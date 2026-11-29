// noren's one active event tap: the mouse's buttons for Drag, the wheel for HotKeys' wheel
// bindings. Each part says which events it follows and whether each goes on to the app.
//
// Needs Accessibility, to change events. An active tap whose process loses that grant can hold
// every click on the screen, so the tap runs only while the grant is there: it is looked at every
// grantCheckInterval, and the tap removed when it is gone and made again when it is back. The
// com.apple.accessibility.api notification does not replace the timer: it is not posted when an
// app's row is removed, and on a first grant it can arrive before the grant is committed.
import AppKit
import os

final class EventTap: Part {
  private static let grantCheckInterval: TimeInterval = 2

  /// One part's events: `follow` answers false to take an event from the app; `stopped` is told
  /// when the tap goes, so a drag under way ends
  private struct Follower {
    let types: [CGEventType]
    let follow: (CGEventType, CGEvent) -> Bool
    let stopped: () -> Void
  }

  private let log = Logger(subsystem: "local.noren", category: "tap")
  private var followers: [Follower] = []
  /// nil while there is no tap
  private var tap: (port: CFMachPort, source: CFRunLoopSource)?

  /// Gives `follow` the events of `types`, from when the tap starts. One part follows each type.
  func add(
    _ types: [CGEventType], stopped: @escaping () -> Void = {},
    follow: @escaping (CGEventType, CGEvent) -> Bool
  ) {
    followers.append(Follower(types: types, follow: follow, stopped: stopped))
  }

  func start() {
    guard !followers.isEmpty else { return }
    // Asks once (the system prompt); the later looks take no options: an empty dictionary there
    // crashed in AXIsProcessTrustedWithOptions. The key is kAXTrustedCheckOptionPrompt's value:
    // Swift 6 reads that C global as shared mutable state.
    let prompt = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
    if AXIsProcessTrustedWithOptions(prompt) {
      startTap()
    } else {
      log.info("no Accessibility permission yet: the pointer's bindings start once it is granted")
    }
    let timer = Timer(timeInterval: Self.grantCheckInterval, repeats: true) { [unowned self] _ in
      MainActor.assumeIsolated { grantMayHaveChanged() }
    }
    RunLoop.main.add(timer, forMode: .common)
  }

  private func grantMayHaveChanged() {
    let granted = AXIsProcessTrusted()
    if granted, tap == nil { startTap() }
    if !granted, tap != nil { stopTap() }
  }

  private func startTap() {
    let mask = followers.flatMap(\.types).reduce(CGEventMask(0)) { $0 | 1 << $1.rawValue }
    guard
      let port = CGEvent.tapCreate(
        tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
        eventsOfInterest: mask,
        callback: { _, type, event, tap in
          // The tap's source is on the main run loop
          let passed = MainActor.assumeIsolated {
            Unmanaged<EventTap>.fromOpaque(tap!).takeUnretainedValue().handle(type, event)
          }
          return passed ? Unmanaged.passUnretained(event) : nil
        }, userInfo: Unmanaged.passUnretained(self).toOpaque())
    else {
      log.error("could not create the event tap; the pointer's bindings are off")
      return
    }
    let source = CFMachPortCreateRunLoopSource(nil, port, 0)!
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    CGEvent.tapEnable(tap: port, enable: true)
    tap = (port, source)
    log.info("event tap on")
  }

  private func stopTap() {
    guard let tap else { return }
    CGEvent.tapEnable(tap: tap.port, enable: false)
    CFRunLoopRemoveSource(CFRunLoopGetMain(), tap.source, .commonModes)
    CFMachPortInvalidate(tap.port)
    self.tap = nil
    for follower in followers { follower.stopped() }
    log.info("Accessibility permission gone: the pointer's bindings are off until it is back")
  }

  /// Hands `event` to the part following its type; false to take it from the app.
  private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
      if let tap { CGEvent.tapEnable(tap: tap.port, enable: true) }
      return true
    }
    return followers.first { $0.types.contains(type) }?.follow(type, event) ?? true
  }
}
