// One app's windows through Accessibility, on a thread of the app's own: every call into an app
// blocks until the app answers, so a slow or hung app holds up only its own thread, never the
// main one nor another app's. The thread runs the app's AXObserver and does every call the World
// makes into the app: reading new windows and their titles, setting sizes, focusing and closing.
//
// The thread per app, the notifications it follows and the order sizes are set in are
// AeroSpace's (Sources/AppBundle/tree/MacApp.swift at 4dd2692, MIT, Copyright (c) 2023 Nikita
// Bobko).
import AppKit
import NorenCore
import NorenPrivate
import Synchronization
import os

/// One app's windows, read and changed on the app's own thread. Everything but the Mutex is
/// touched only on that thread.
nonisolated final class AppWindows: @unchecked Sendable {
  /// Each call into an app that changes a window is logged here, so a path that should make
  /// none (a workspace switch) can be checked to make none
  private static let log = Logger(subsystem: "local.noren", category: "windows-ax")
  let pid: pid_t
  private let bundleID: String?
  private let appName: String
  private let policy: WindowTraits.Policy
  private let rules: WindowRules
  /// Where the events go, from the app's thread
  private let sink: @Sendable (Event) -> Void

  private struct Shared {
    /// The thread's run loop, once it runs
    var runLoop: RunLoopRef?
    /// Work handed over before the run loop ran
    var queued: [@Sendable () -> Void] = []
    var stopped = false
    /// The latest size asked for each window, with its generation: a later ask replaces an
    /// earlier one not yet set, so a slow app skips sizes instead of trailing behind
    var sizes: [CGWindowID: (size: CGSize, from: CGPoint, generation: UInt64)] = [:]
  }

  private let shared = Mutex(Shared())

  // Only on the app's thread
  private var app: AXUIElement?
  private var observer: AXObserver?
  private var elements: [CGWindowID: AXUIElement] = [:]
  /// How often a window just sized is read, and how many reads it gets to hold still
  private static let settleStep = 0.1
  private static let settleReads = 10

  /// The notifications on the app that mean it may have a window noren has not seen
  private static let appNotifications = [
    kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification,
    kAXMainWindowChangedNotification,
  ]
  /// The notifications on each window
  private static let windowNotifications = [
    kAXUIElementDestroyedNotification, kAXTitleChangedNotification,
  ]
  private static let enhancedUserInterface = "AXEnhancedUserInterface"

  /// Starts following `app`'s windows; each one it has open now is reported as it appears.
  init(
    _ app: NSRunningApplication, rules: WindowRules, sink: @escaping @Sendable (Event) -> Void
  ) {
    pid = app.processIdentifier
    bundleID = app.bundleIdentifier
    appName = app.localizedName ?? app.bundleIdentifier ?? "\(app.processIdentifier)"
    policy =
      switch app.activationPolicy {
      case .regular: .regular
      case .accessory: .accessory
      default: .prohibited
      }
    self.rules = rules
    self.sink = sink
    let thread = Thread { [self] in run() }
    thread.name = "noren windows \(pid) \(bundleID ?? "")"
    thread.start()
  }

  /// Stops following the app and ends its thread.
  func stop() {
    let runLoop = shared.withLock { shared in
      shared.stopped = true
      shared.queued = []
      return shared.runLoop
    }
    if let runLoop { CFRunLoopStop(runLoop.value) }
  }

  /// Reads the app's windows again, reporting the ones not seen yet. For a window opened while the
  /// left button was down, held back then (see `refresh`).
  func rescan() {
    perform { [self] in refresh() }
  }

  /// Calls `done` on the app's thread once the windows the app has open now are reported. An app
  /// that cannot be followed never calls it.
  func whenScanned(_ done: @escaping @Sendable () -> Void) {
    perform(done)
  }

  /// Reports the app's focused window as focused: the app was just activated.
  func reportFocus() {
    perform { [self] in focusChanged() }
  }

  /// Gives `window` `size`, sized from `from` (Effect.setSize), unless a later size for it comes
  /// first; the size the window then holds is reported (`sizeSettled`).
  func setSize(_ size: CGSize, from: CGPoint, of window: CGWindowID, generation: UInt64) {
    let drains = shared.withLock { shared in
      let idle = shared.sizes.isEmpty
      shared.sizes[window] = (size, from, generation)
      return idle
    }
    if drains { perform { [self] in applySizes() } }
  }

  /// Makes `window` the key window and brings it to the front of its app. `previous` is the app's
  /// key window when the app is already frontmost, else nil.
  func focus(_ window: CGWindowID, previous: CGWindowID?) {
    perform { [self] in
      guard let element = elements[window] else { return }
      Self.log.debug("focus \(window)")
      let handoff = previous.flatMap { $0 == window ? nil : $0 }
      // Raised first when the app is frontmost: raised after the key events, the app snaps back
      // to its previous window; not raised at all, that window stays in front (AeroSpace #101)
      if handoff != nil { raise(element) }
      KeyWindow.make(window, of: pid, releasing: handoff)
      if handoff == nil { raise(element) }
    }
  }

  /// Closes `window` as its close button does.
  func close(_ window: CGWindowID) {
    perform { [self] in
      guard let element = elements[window],
        let button = Self.element(element, kAXCloseButtonAttribute)
      else { return }
      Self.log.debug("close \(window)")
      AXUIElementPerformAction(button, kAXPressAction as CFString)
    }
  }

  // MARK: On the app's thread

  private func run() {
    // However it ends, nothing more is taken for this thread
    defer {
      shared.withLock { shared in
        shared.stopped = true
        shared.runLoop = nil
        shared.queued = []
      }
    }
    let app = AXUIElementCreateApplication(pid)
    self.app = app
    var made: AXObserver?
    guard
      AXObserverCreate(
        pid,
        { _, element, notification, context in
          Unmanaged<AppWindows>.fromOpaque(context!).takeUnretainedValue()
            .notified(notification as String, element)
        }, &made) == .success, let observer = made
    else { return }
    self.observer = observer
    let context = Unmanaged.passUnretained(self).toOpaque()
    // An app that has just launched takes no notification until its Accessibility is up, which
    // comes a moment after the launch; it is asked again, less often each time, until it takes
    // them or quits. Given up on, an app opened after noren would never have its windows seen.
    var wait = 0.05
    while Self.appNotifications.filter({
      AXObserverAddNotification(observer, app, $0 as CFString, context) == .success
    }).isEmpty {
      if shared.withLock({ $0.stopped }) { return }
      if NSRunningApplication(processIdentifier: pid) == nil { return }
      Thread.sleep(forTimeInterval: wait)
      wait = min(wait * 2, 1)
    }
    CFRunLoopAddSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), .defaultMode)
    let queued = shared.withLock { shared -> [@Sendable () -> Void]? in
      guard !shared.stopped else { return nil }
      shared.runLoop = RunLoopRef(value: CFRunLoopGetCurrent())
      defer { shared.queued = [] }
      return shared.queued
    }
    guard let queued else { return }
    refresh()
    for work in queued { work() }
    CFRunLoopRun()
    // Stopped: the observer goes before the elements it watches
    CFRunLoopRemoveSource(
      CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), .defaultMode)
    self.observer = nil
    elements = [:]
    self.app = nil
  }

  /// Runs `work` on the app's thread.
  private func perform(_ work: @escaping @Sendable () -> Void) {
    let runLoop = shared.withLock { shared -> RunLoopRef? in
      guard !shared.stopped else { return nil }
      if shared.runLoop == nil { shared.queued.append(work) }
      return shared.runLoop
    }
    guard let runLoop else { return }
    CFRunLoopPerformBlock(runLoop.value, CFRunLoopMode.defaultMode.rawValue, work)
    CFRunLoopWakeUp(runLoop.value)
  }

  /// Runs `work` on the app's thread `delay` seconds from now.
  private func perform(after delay: Double, _ work: @escaping @Sendable () -> Void) {
    DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [self] in perform(work) }
  }

  /// The window server tells the World of a window closing; Accessibility only lets go of it.
  private func notified(_ notification: String, _ element: AXUIElement) {
    switch notification {
    case kAXUIElementDestroyedNotification:
      guard let window = id(of: element) else { return }
      elements[window] = nil
    case kAXTitleChangedNotification:
      guard let window = id(of: element), let title: String = Self.value(element, kAXTitleAttribute)
      else { return }
      sink(.windowRetitled(window, title))
    case kAXFocusedWindowChangedNotification:
      refresh()
      // Only the frontmost app's focus is the person's; a background app changing its own focused
      // window must not move the view
      if NSRunningApplication(processIdentifier: pid)?.isActive == true { focusChanged() }
    default:
      refresh()
    }
  }

  /// Reports the app's focused window, if noren follows it.
  private func focusChanged() {
    guard let app, let window = Self.windowID(Self.element(app, kAXFocusedWindowAttribute)),
      elements[window] != nil
    else { return }
    sink(.appFocused(window))
  }

  /// The window `element` is, among those seen; a destroyed window's element can no longer say
  private func id(of element: AXUIElement) -> CGWindowID? {
    elements.first { CFEqual($0.value, element) }?.key
  }

  /// Reports each of the app's windows not seen yet. While the left button is down none is taken:
  /// a tab being dragged out of a window is a window already, and becomes a real one only once
  /// dropped (AeroSpace #1001); the button's release rescans.
  private func refresh() {
    guard let app, let observer,
      !CGEventSource.buttonState(.combinedSessionState, button: .left)
    else { return }
    let focused = Self.windowID(Self.element(app, kAXFocusedWindowAttribute))
    for element in Self.elements(app, kAXWindowsAttribute) {
      guard let window = Self.windowID(element), elements[window] == nil else { continue }
      let context = Unmanaged.passUnretained(self).toOpaque()
      let watched = Self.windowNotifications.filter {
        AXObserverAddNotification(observer, element, $0 as CFString, context) == .success
      }
      // A window that cannot say it closed could never leave the layout
      guard !watched.isEmpty else { continue }
      elements[window] = element
      let traits = traits(of: element, window, isAppFocusedWindow: window == focused)
      sink(
        .windowAppeared(
          WindowFacts(
            id: window, pid: pid, bundleID: bundleID, appName: appName, title: traits.title ?? "",
            kind: traits.kind(rules: rules), frame: Self.frame(of: element),
            personOpened: Self.personActed())))
      classifyAgain(window)
    }
  }

  /// Reads `window`'s traits again once it has settled and reports its kind: an app still
  /// launching shows its first window before that window can go fullscreen, which reads as a
  /// dialog.
  private func classifyAgain(_ window: CGWindowID) {
    perform(after: WindowFacts.settle) { [self] in
      guard let app, let element = elements[window] else { return }
      let focused = Self.windowID(Self.element(app, kAXFocusedWindowAttribute))
      let traits = traits(of: element, window, isAppFocusedWindow: window == focused)
      sink(.windowClassified(window, traits.kind(rules: rules)))
    }
  }

  /// Whether a key was pressed or a button clicked within WindowFacts.personActedWithin
  private static func personActed() -> Bool {
    let kinds: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
    return kinds.contains {
      CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0)
        < WindowFacts.personActedWithin
    }
  }

  private func traits(of element: AXUIElement, _ window: CGWindowID, isAppFocusedWindow: Bool)
    -> WindowTraits
  {
    func button(_ attribute: String) -> WindowTraits.Button {
      guard let button = Self.element(element, attribute) else { return .absent }
      return Self.value(button, kAXEnabledAttribute) as Bool? == true ? .enabled : .disabled
    }
    return WindowTraits(
      bundleID: bundleID, policy: policy, level: Self.level(of: window),
      subrole: Self.value(element, kAXSubroleAttribute),
      identifier: Self.value(element, kAXIdentifierAttribute),
      title: Self.value(element, kAXTitleAttribute),
      close: button(kAXCloseButtonAttribute), fullscreen: button(kAXFullScreenButtonAttribute),
      zoom: button(kAXZoomButtonAttribute), minimize: button(kAXMinimizeButtonAttribute),
      isFocused: Self.value(element, kAXFocusedAttribute),
      isMain: Self.value(element, kAXMainAttribute), isAppFocusedWindow: isAppFocusedWindow)
  }

  /// Sets every size waiting, the latest asked for each window, then follows each until it holds
  /// still. Chromium, Firefox and Electron animate each frame change while their
  /// AXEnhancedUserInterface is on, so it is off meanwhile (yabai 3fe4c77).
  private func applySizes() {
    guard let app else { return }
    let enhanced = Self.value(app, Self.enhancedUserInterface) as Bool? == true
    if enhanced {
      AXUIElementSetAttributeValue(app, Self.enhancedUserInterface as CFString, kCFBooleanFalse)
    }
    while let (window, ask) = shared.withLock({ $0.sizes.popFirst() }) {
      guard let element = elements[window] else { continue }
      var size = ask.size
      guard let value = AXValueCreate(.cgSize, &size) else { continue }
      Self.log.debug("size \(window) \(ask.size.width)x\(ask.size.height) #\(ask.generation)")
      // macOS keeps a window it sizes inside its display from where it stands (Effect.setSize)
      let at = Self.frame(of: element).origin
      if abs(at.x - ask.from.x) > 1 || abs(at.y - ask.from.y) > 1,
        var from = Optional(ask.from), let position = AXValueCreate(.cgPoint, &from)
      {
        AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, position)
      }
      AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, value)
      settle(window, generation: ask.generation, last: nil, reads: 0)
    }
    if enhanced {
      AXUIElementSetAttributeValue(app, Self.enhancedUserInterface as CFString, kCFBooleanTrue)
    }
  }

  /// Reads `window`'s size `settleStep` from now, and reports it once two reads in a row agree:
  /// many apps (Chromium, Electron, Firefox) take an AX size and resize a moment later, so a size
  /// read at once is still the old one. A window still changing after `settleReads` is not
  /// reported; the World drops a report for an ask a later one replaced.
  private func settle(_ window: CGWindowID, generation: UInt64, last: CGSize?, reads: Int) {
    perform(after: Self.settleStep) { [self] in
      guard let element = elements[window] else { return }
      let size = Self.frame(of: element).size
      if size == last {
        sink(.sizeSettled(window, size, generation: generation))
      } else if reads + 1 < Self.settleReads {
        settle(window, generation: generation, last: size, reads: reads + 1)
      }
    }
  }

  private func raise(_ element: AXUIElement) {
    AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
    AXUIElementPerformAction(element, kAXRaiseAction as CFString)
  }

  // MARK: Reading Accessibility

  private static func value<T>(_ element: AXUIElement, _ attribute: String) -> T? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success
    else { return nil }
    return value as? T
  }

  private static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
      let value, CFGetTypeID(value) == AXUIElementGetTypeID()
    else { return nil }
    return (value as! AXUIElement)
  }

  private static func elements(_ element: AXUIElement, _ attribute: String) -> [AXUIElement] {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success
    else { return [] }
    return value as? [AXUIElement] ?? []
  }

  private static func windowID(_ element: AXUIElement?) -> CGWindowID? {
    var window: CGWindowID = 0
    guard let element, _AXUIElementGetWindow(element, &window) == .success, window != 0
    else { return nil }
    return window
  }

  /// The window's frame in the window server's coordinates (y down), or .zero if it will not say
  private static func frame(of element: AXUIElement) -> CGRect {
    var origin = CGPoint.zero
    var size = CGSize.zero
    var value: CFTypeRef?
    if AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &value)
      == .success, let value, CFGetTypeID(value) == AXValueGetTypeID()
    {
      AXValueGetValue(value as! AXValue, .cgPoint, &origin)
    }
    if AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &value) == .success,
      let value, CFGetTypeID(value) == AXValueGetTypeID()
    {
      AXValueGetValue(value as! AXValue, .cgSize, &size)
    }
    return CGRect(origin: origin, size: size)
  }

  /// The window server's level for `window`, nil when it does not list it
  private static func level(of window: CGWindowID) -> Int? {
    let list = CGWindowListCopyWindowInfo(.optionIncludingWindow, window) as? [[String: Any]]
    return list?.first?[kCGWindowLayer as String] as? Int
  }
}

/// A run loop handed between threads; CFRunLoopPerformBlock and CFRunLoopStop are safe from any.
nonisolated private struct RunLoopRef: @unchecked Sendable {
  let value: CFRunLoop
}
