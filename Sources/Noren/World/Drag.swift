// The mouse's left button, told to the World for moving windows (niri's interactive move).
//
// A press with the drag key (DragConfig's modifier, Alt unless set, and no other of Ctrl, Alt
// and Cmd) over a window the World places grabs it: the press and the drag after it are taken
// from the app, so it works the same in every app, AppKit or not (Chromium and Electron windows
// ignore macOS's own Ctrl+Cmd+drag, NSWindowShouldDragOnGesture), and the window follows the
// pointer until let go. The cost: a click with the key over a window no longer reaches the app
// (with Ctrl: no right-click).
//
// Every other press goes on to the app, and is told to the World too: a window the window server
// moves under it is being dragged by its title bar, which the World then follows (Reduce.swift).
//
// Needs Accessibility, to change events. An active tap whose process loses that grant can hold
// every click on the screen, so the tap runs only while the grant is there: it is looked at every
// grantCheckInterval, and the tap removed when it is gone and made again when it is back.
//
// The com.apple.accessibility.api distributed notification, posted when the Accessibility list
// changes, does not replace the timer: it is not posted when an app's row is removed, the case
// where a tap left running would hold the clicks, and on a first grant it can arrive before the
// grant is committed, so a check made on it reads the old answer.
import AppKit
import NorenCore
import os

final class Drag: Part {
  private static let grantCheckInterval: TimeInterval = 2

  private let log = Logger(subsystem: "local.noren", category: "drag")
  private let world: World
  /// The key held for a grab
  private let modifier: CGEventFlags
  /// Called for each move of a grabbed window: the border follows
  private let moved: () -> Void
  /// nil while there is no tap
  private var tap: (port: CFMachPort, source: CFRunLoopSource)?
  /// A window is grabbed: its press and drag are the World's, not the app's
  private var grabbing = false

  init(config: DragConfig, world: World, moved: @escaping () -> Void) {
    self.world = world
    self.moved = moved
    modifier =
      switch config.modifier {
      case .alt: .maskAlternate
      case .ctrl: .maskControl
      case .cmd: .maskCommand
      }
  }

  func start() {
    // Asks once (the system prompt); the later looks take no options: an empty dictionary there
    // crashed in AXIsProcessTrustedWithOptions. The key is kAXTrustedCheckOptionPrompt's value:
    // Swift 6 reads that C global as shared mutable state.
    let prompt = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
    if AXIsProcessTrustedWithOptions(prompt) {
      startTap()
    } else {
      log.info("no Accessibility permission yet: dragging windows starts once it is granted")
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
    let mask: CGEventMask =
      1 << CGEventType.leftMouseDown.rawValue | 1 << CGEventType.leftMouseDragged.rawValue
      | 1 << CGEventType.leftMouseUp.rawValue
    guard
      let port = CGEvent.tapCreate(
        tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
        eventsOfInterest: mask,
        callback: { _, type, event, drag in
          // The tap's source is on the main run loop
          let passed = MainActor.assumeIsolated {
            Unmanaged<Drag>.fromOpaque(drag!).takeUnretainedValue().handle(type, event)
          }
          return passed ? Unmanaged.passUnretained(event) : nil
        }, userInfo: Unmanaged.passUnretained(self).toOpaque())
    else {
      log.error("could not create the event tap; dragging windows is off")
      return
    }
    let source = CFMachPortCreateRunLoopSource(nil, port, 0)!
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    CGEvent.tapEnable(tap: port, enable: true)
    tap = (port, source)
    log.info("dragging windows on")
  }

  private func stopTap() {
    guard let tap else { return }
    CGEvent.tapEnable(tap: tap.port, enable: false)
    CFRunLoopRemoveSource(CFRunLoopGetMain(), tap.source, .commonModes)
    CFMachPortInvalidate(tap.port)
    self.tap = nil
    release()
    log.info("Accessibility permission gone: dragging windows off until it is back")
  }

  /// Follows `event`; false to take it from the app under the pointer.
  private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
    switch type {
    case .tapDisabledByTimeout, .tapDisabledByUserInput:
      if let tap { CGEvent.tapEnable(tap: tap.port, enable: true) }
      return true
    case .leftMouseDown:
      release()
      let point = event.location
      let held = event.flags.intersection([.maskControl, .maskAlternate, .maskCommand])
      guard held == modifier, let window = Self.window(at: point), world.model.isPlaced(window)
      else {
        world.handle(.pointer(.pressed(at: point)))
        return true
      }
      grabbing = true
      world.handle(.pointer(.grabbed(window, at: point)))
      return false
    case .leftMouseDragged:
      guard grabbing else { return true }
      world.handle(.pointer(.moved(event.location)))
      moved()
      return false
    case .leftMouseUp:
      let grabbed = grabbing
      release()
      return !grabbed
    default:
      return true
    }
  }

  /// Lets go of the press going on
  private func release() {
    grabbing = false
    if world.model.press != nil { world.handle(.pointer(.released)) }
  }

  /// The app window a click at `point` (the window server's global coordinates) goes to, if it is
  /// another app's at the normal window level: not the menu bar, the Dock or an overlay. Asked of
  /// the window server's own hit test, which passes windows that let clicks through (noren's
  /// border, MenuBarAgent's screen-wide one) as a click does.
  private static func window(at point: CGPoint) -> WindowID? {
    let number = NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0)
    guard number > 0,
      let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(number))
        as? [[String: Any]],
      let window = info.first, window[kCGWindowLayer as String] as? Int == 0,
      let pid = window[kCGWindowOwnerPID as String] as? pid_t,
      pid != ProcessInfo.processInfo.processIdentifier,
      let bounds = window[kCGWindowBounds as String] as? NSDictionary,
      let frame = CGRect(dictionaryRepresentation: bounds), frame.contains(point)
    else { return nil }
    return WindowID(number)
  }
}
