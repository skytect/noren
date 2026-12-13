// The focused window, for the parts that mark it: the border rings it, the shade dims the windows
// under it. One reading for both, told to each as soon as it is known.
//
// AeroSpace says which window has focus (AeroSpaceClient's snapshot, from its focus-changed
// events), read after each of its events that may change it. But
// AeroSpace sees a click move focus only through Accessibility: the app's notification that its
// focused window changed, then asking the app which window that is. An app slow to answer (a
// Chromium app, measured at 0.7 to 1.1 s from the press to AeroSpace's event, against 40 to 75 ms
// for a native one) holds the mark on the old window that long. So clicks and the window server
// are followed too: the window a press lands on has focus as soon as the window server has its
// process front (WindowEvents), 10 to 60 ms after the press, if AeroSpace keeps that window
// (FrontWindow). A process brought front without a click (the Dock, Cmd-Tab) has its topmost
// window focused. Which window the window server raised does not say: an app coming front
// reorders all its windows, the clicked one not always last, and the window list shows a reorder
// a few milliseconds after its notification (ClickedWindow).
//
// The window server owns which process has focus. AeroSpace's answer counts when its window is
// the front process's and, after a click in that process, when it names the clicked window or the
// one the window server now has on top: an answer from before the click, late for a slow app,
// would take the mark back to the window clicked away from.
import AppKit
import NorenCore
import os

final class Focus: Part {
  private let log = Logger(subsystem: "local.noren", category: "focus")
  private let aeroSpace: AeroSpaceClient
  private var observers: [(CGWindowID?) -> Void] = []
  /// The focused window last told, nil when none is or it fills its monitor
  private(set) var window: CGWindowID?
  /// How many readings have started, and the number of the latest one told: a reading that ends
  /// after a newer one was told is from before it, and is dropped
  private var started = 0
  private var told = 0
  private var keptStarted = 0
  private var keptApplied = 0
  /// When AeroSpace last moved focus via `.focusChanged` (without a click), so a delayed
  /// `.frontChanged` from the previous app does not revert focus
  private var lastAeroSpaceFocusAt = Date.distantPast
  /// Whether the latest `read()` returned `.unknown` (e.g. macOS hadn't activated the new app yet)
  private var needsConfirm = false
  /// Follow-up read when `needsConfirm` is armed so focus & border always converge after slow app activation
  private var confirmTask: Task<Void, Never>?
  /// AeroSpace's windows by window server id and by AeroSpace id, from the snapshot read again
  /// after each of its events that may open one or change whether one fills its monitor: a click's
  /// or focus-changed event's window is judged by it at once, not after asking AeroSpace, which is
  /// busy with the same change then (measured 10 to 60 ms)
  private var kept: [CGWindowID: ListedWindow] = [:]
  private var keptById: [UInt32: ListedWindow] = [:]
  /// The window the latest reading from the window server is about, nil after AeroSpace is asked
  private var asked: CGWindowID?
  private var clicked = ClickedWindow()

  init(aeroSpace: AeroSpaceClient) {
    self.aeroSpace = aeroSpace
  }

  /// Calls `observer` with the focused window after each reading, changed or not: its level or
  /// frame may have.
  func observe(_ observer: @escaping (CGWindowID?) -> Void) {
    observers.append(observer)
  }

  func start() {
    // A copy of each press, which goes on to its app without waiting for it. Ignore Command-clicks
    // (macOS passes them to background windows without activating or focusing them).
    NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [unowned self] event in
      guard !event.modifierFlags.contains(.command),
        let skyLight = SkyLight.shared, let point = event.cgEvent?.location
      else { return }
      let window = AppWindow.at(point, in: skyLight)
      pressed(window?.id, pid: window?.pid)
    }
    WindowEvents.observe { [unowned self] event in
      guard case .frontChanged = event, let front = SkyLight.shared?.frontProcess() else { return }
      let wasClick = clicked.isPending
      if !wasClick {
        // If AeroSpace already marked a window of `front`, or just moved focus via key/workspace
        // switch within 250 ms (delayed `.frontChanged` from the previous app), don't overwrite
        // focus with a `topWindow` guess; confirm with `read()` if needed.
        if let current = self.window, kept[current]?.pid == front {
          if needsConfirm { read() }
          return
        }
        if Date().timeIntervalSince(lastAeroSpaceFocusAt) < 0.25 {
          read()
          return
        }
        consider(clicked.frontChanged(to: front, top: topWindow(of: front)), allowAsync: false)
        read()
      } else {
        consider(clicked.frontChanged(to: front, top: topWindow(of: front)), allowAsync: true)
      }
    }
  }

  /// A press went to `window` of process `pid`, nil when to no app window
  func pressed(_ window: CGWindowID?, pid: pid_t?) {
    let front = SkyLight.shared?.frontProcess()
    // Clicking inside the already-focused window of the front app emits neither `.frontChanged`
    // nor AeroSpace `.focusChanged`; don't arm a pending `clicked` that would stay stuck forever.
    if let window, window == self.window, pid == front {
      clicked.forget()
      return
    }
    consider(clicked.pressed(window, owner: pid, front: front))
    if let window, clicked.isPending {
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
        self?.clicked.forget(window)
      }
    }
  }

  func handle(_ event: AeroSpaceEvent) {
    switch event {
    // A key moves focus after the click, or may: what it does comes as its own events
    case .bindingTriggered:
      clicked.forget()
    case .focusChanged(let windowId, _):
      // When no click is in flight, AeroSpace moved focus (e.g. a key binding): mark its known
      // window at once instead of waiting for list-windows --all or for a slow app to become front
      if !clicked.isPending {
        lastAeroSpaceFocusAt = Date()
        if let windowId, let listed = keptById[windowId], let nativeId = listed.nativeId {
          let reading: FrontWindow = listed.isFullscreen ? .unmarked : .focused(nativeId)
          log.debug(
            "AeroSpace focus event \(windowId): \(String(describing: reading), privacy: .public)")
          asked = nil
          apply(reading, number: next())
        } else if windowId == nil {
          asked = nil
          apply(.unmarked, number: next())
        }
      }
      listKept()
      WindowEvents.watchWindowsOnScreen(including: self.window)
      read()
    // The tiles changing may have made the window fill its monitor, or float it
    case .connected, .focusedWorkspaceChanged, .layoutChanged:
      if case .focusedWorkspaceChanged = event { clicked.forget() }
      listKept()
      // Other windows may be on screen now
      WindowEvents.watchWindowsOnScreen(including: self.window)
      read()
    case .windowDetected:
      listKept()
      WindowEvents.watchWindowsOnScreen(including: self.window)
    default: break
    }
  }

  /// Asks AeroSpace for the focused window and tells the observers, if the window server agrees.
  func read() {
    asked = nil
    enqueue { [self, aeroSpace, log] in
      let focused: ListedWindow?
      do {
        focused = try await aeroSpace.snapshot().focused
      } catch {
        log.error("could not read the focused window: \(error, privacy: .public)")
        return .unknown
      }
      // Asked once AeroSpace has answered: the window server may have moved on while it did
      let front = SkyLight.shared?.frontProcess()
      let judged = clicked.judge(
        aeroSpace: focused, front: front, top: front.flatMap { topWindow(of: $0) })
      log.debug("AeroSpace focused window: \(String(describing: judged), privacy: .public)")
      return judged
    }
  }

  /// Takes `window`, from the window server, as focused, if it is one AeroSpace keeps. Nil says
  /// nothing of focus.
  private func consider(_ window: CGWindowID?, allowAsync: Bool = true) {
    guard let window, window != (asked ?? self.window) else { return }
    asked = window
    if let listed = kept[window], listed.isWorkspaceVisible {
      apply(judge(window, listed: [listed]), number: next())
      return
    }
    guard allowAsync else { return }
    // Not listed yet, or not one AeroSpace keeps
    enqueue { [self] in
      await listKept().value
      return judge(window, listed: kept[window].map { [$0] } ?? [])
    }
  }

  private func judge(_ window: CGWindowID, listed: [ListedWindow]) -> FrontWindow {
    let judged = FrontWindow(window, listed: listed)
    log.debug(
      "window server front window \(window): \(String(describing: judged), privacy: .public)")
    if judged == .unknown { clicked.forget(window) }
    return judged
  }

  /// Reads AeroSpace's windows again into `kept`, dropping stale out-of-order snapshots.
  @discardableResult private func listKept() -> Task<Void, Never> {
    keptStarted += 1
    let number = keptStarted
    return Task { [self, aeroSpace, log] in
      do {
        let windows = try await aeroSpace.snapshot().windows
        guard number > keptApplied else { return }
        keptApplied = number
        kept = Dictionary(
          windows.compactMap { window in window.nativeId.map { ($0, window) } },
          uniquingKeysWith: { first, _ in first })
        keptById = Dictionary(
          windows.map { ($0.id, $0) },
          uniquingKeysWith: { first, _ in first })
      } catch {
        log.error("could not list the windows: \(error, privacy: .public)")
      }
    }
  }

  /// Tells the observers what `reading` finds, unless a newer reading was told first.
  private func enqueue(_ reading: @escaping () async -> FrontWindow) {
    let number = next()
    Task { apply(await reading(), number: number) }
  }

  private func next() -> Int {
    started += 1
    return started
  }

  private func apply(_ reading: FrontWindow, number: Int) {
    guard number > told else { return }
    switch reading {
    case .focused(let window):
      needsConfirm = false
      confirmTask?.cancel()
      confirmTask = nil
      told = number
      tell(window)
    case .unmarked:
      needsConfirm = false
      confirmTask?.cancel()
      confirmTask = nil
      told = number
      tell(nil)
    case .unknown:
      needsConfirm = true
      scheduleConfirm()
    }
  }

  /// Retries `read()` shortly after `.unknown` (e.g. macOS hadn't finished activating the newly
  /// focused app yet) so the border never stays missing or stranded on the old monitor.
  private func scheduleConfirm() {
    confirmTask?.cancel()
    confirmTask = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(120))
      guard !Task.isCancelled, let self, self.needsConfirm else { return }
      self.read()
    }
  }

  private func tell(_ window: CGWindowID?) {
    if window != self.window {
      // Its moves and its closing come only for a window asked about
      WindowEvents.watchWindowsOnScreen()
      self.window = window
    }
    for observer in observers { observer(window) }
  }

  /// `pid`'s topmost visible window on screen at the normal level, skipping windows AeroSpace
  /// parked in a screen corner on an inactive workspace. When a click is pending for `pid`, prefer
  /// windows at the clicked window's sublevel so a floating window on another monitor does not
  /// beat a clicked tiled window.
  private func topWindow(of pid: pid_t) -> CGWindowID? {
    guard
      let windows = CGWindowListCopyWindowInfo(
        [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
    else { return nil }
    let preferredBelow: Bool? =
      clicked.isPending ? asked.flatMap { SkyLight.shared?.isBelow($0) } : nil
    var fallback: CGWindowID?
    for info in windows {
      guard info[kCGWindowOwnerPID as String] as? pid_t == pid,
        info[kCGWindowLayer as String] as? Int == 0,
        let id = info[kCGWindowNumber as String] as? CGWindowID
      else { continue }
      if let bounds = info[kCGWindowBounds as String] as? NSDictionary,
        let rect = CGRect(dictionaryRepresentation: bounds), !Self.isMostlyOnScreen(rect)
      {
        continue
      }
      if let preferredBelow, let skyLight = SkyLight.shared, skyLight.isBelow(id) != preferredBelow
      {
        if fallback == nil { fallback = id }
        continue
      }
      return id
    }
    return fallback
  }

  /// Whether at least half of `frame` (in Quartz display coordinates) lies on active displays,
  /// distinguishing visible windows from those AeroSpace parked in a display corner.
  private static func isMostlyOnScreen(_ frame: CGRect) -> Bool {
    let area = frame.width * frame.height
    guard area > 0 else { return false }
    var displays = [CGDirectDisplayID](repeating: 0, count: 16)
    var count: UInt32 = 0
    guard CGGetActiveDisplayList(UInt32(displays.count), &displays, &count) == .success else {
      return true
    }
    var shown: CGFloat = 0
    for display in displays.prefix(Int(count)) {
      let overlap = frame.intersection(CGDisplayBounds(display))
      if !overlap.isNull { shown += overlap.width * overlap.height }
    }
    return shown >= area / 2
  }
}
