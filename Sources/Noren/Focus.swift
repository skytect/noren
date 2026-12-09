// The focused window, for the parts that mark it: the border rings it, the shade dims the windows
// under it. One reading for both, told to each as soon as it is known.
//
// AeroSpace says which window has focus, asked after each of its events that may change it. But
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
  /// AeroSpace's windows by window server id, listed again after each of its events that may open
  /// one or change whether one fills its monitor: a click's window is judged by it at once, not
  /// after asking AeroSpace, which is busy with the same click then (measured 10 to 60 ms)
  private var kept: [CGWindowID: ListedWindow] = [:]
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
    // A copy of each press, which goes on to its app without waiting for it
    NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [unowned self] event in
      guard let skyLight = SkyLight.shared, let point = event.cgEvent?.location else { return }
      let window = AppWindow.at(point, in: skyLight)
      pressed(window?.id, pid: window?.pid)
    }
    WindowEvents.observe { [unowned self] event in
      guard case .frontChanged = event, let front = SkyLight.shared?.frontProcess() else { return }
      consider(clicked.frontChanged(to: front, top: Self.topWindow(of: front)))
    }
  }

  /// A press went to `window` of process `pid`, nil when to no app window
  func pressed(_ window: CGWindowID?, pid: pid_t?) {
    consider(clicked.pressed(window, owner: pid, front: SkyLight.shared?.frontProcess()))
  }

  func handle(_ event: AeroSpaceEvent) {
    switch event {
    // A binding may have made the window fill its monitor, or float it
    case .connected, .focusChanged, .focusedWorkspaceChanged, .bindingTriggered:
      switch event {
      // A key moved focus after the click, or may have
      case .bindingTriggered:
        clicked.forget()
        listKept()
      case .connected: listKept()
      default: break
      }
      // Other windows may be on screen now
      WindowEvents.watchWindowsOnScreen()
      read()
    case .windowDetected, .layoutChanged: listKept()
    default: break
    }
  }

  /// Asks AeroSpace for the focused window and tells the observers, if the window server agrees.
  func read() {
    asked = nil
    enqueue { [self, aeroSpace, log] in
      let focused: ListedWindow?
      do {
        focused = try await aeroSpace.focusedWindow()
      } catch {
        log.error("could not read the focused window: \(error, privacy: .public)")
        return .unknown
      }
      // Asked once AeroSpace has answered: the window server may have moved on while it did
      let front = SkyLight.shared?.frontProcess()
      let judged = clicked.judge(
        aeroSpace: focused, front: front, top: front.flatMap(Self.topWindow(of:)))
      log.debug("AeroSpace focused window: \(String(describing: judged), privacy: .public)")
      return judged
    }
  }

  /// Takes `window`, from the window server, as focused, if it is one AeroSpace keeps. Nil says
  /// nothing of focus.
  private func consider(_ window: CGWindowID?) {
    guard let window, window != (asked ?? self.window) else { return }
    asked = window
    if let listed = kept[window] {
      apply(judge(window, listed: [listed]), number: next())
      return
    }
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

  /// Lists AeroSpace's windows again into `kept`.
  @discardableResult private func listKept() -> Task<Void, Never> {
    Task { [self, aeroSpace, log] in
      do {
        let windows = try await aeroSpace.run(
          ["list-windows", "--all", "--json", "--format", ListedWindow.format],
          as: [ListedWindow].self)
        kept = Dictionary(
          windows.compactMap { window in window.nativeId.map { ($0, window) } },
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
      told = number
      tell(window)
    case .unmarked:
      told = number
      tell(nil)
    case .unknown: break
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

  /// `pid`'s topmost window on screen at the normal level.
  private static func topWindow(of pid: pid_t) -> CGWindowID? {
    guard
      let windows = CGWindowListCopyWindowInfo(
        [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
      let top = windows.first(where: {
        $0[kCGWindowOwnerPID as String] as? pid_t == pid
          && $0[kCGWindowLayer as String] as? Int == 0
      })
    else { return nil }
    return top[kCGWindowNumber as String] as? CGWindowID
  }
}
