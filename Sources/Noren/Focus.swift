// The focused window, for the parts that mark it: the border rings it, the shade dims the windows
// under it. One reading for both, told to each as soon as it is known.
//
// AeroSpace says which window has focus, asked after each of its events that may change it. But
// AeroSpace sees a click move focus only through Accessibility: the app's notification that its
// focused window changed, then asking the app which window that is. An app slow to answer (a
// Chromium app, measured at 0.7 to 1.1 s from the press to AeroSpace's event, against 40 to 75 ms
// for a native one) holds the mark on the old window that long. So the window server is followed
// too (WindowEvents): 10 to 35 ms after the press it has brought the app front and raised the
// window. When another process comes front, or a window of the front process is raised over its
// others, that window has focus, if AeroSpace keeps it (FrontWindow). AeroSpace's own answer, when
// it comes, stands over it.
import AppKit
import NorenCore
import os

final class Focus: Part {
  private let log = Logger(subsystem: "local.noren", category: "focus")
  private let aeroSpace: AeroSpaceClient
  private var observers: [(CGWindowID?) -> Void] = []
  /// The focused window last told, nil when none is or it fills its monitor
  private(set) var window: CGWindowID?
  /// The latest reading; each waits for the one before, so the last one told is the latest
  private var reading: Task<Void, Never>?

  init(aeroSpace: AeroSpaceClient) {
    self.aeroSpace = aeroSpace
  }

  /// Calls `observer` with the focused window after each reading, changed or not: its level or
  /// frame may have.
  func observe(_ observer: @escaping (CGWindowID?) -> Void) {
    observers.append(observer)
  }

  func start() {
    WindowEvents.observe { [unowned self] event in
      switch event {
      case .frontChanged: windowServerMoved(raised: nil)
      case .reordered(let window): windowServerMoved(raised: window)
      case .changed: break
      }
    }
  }

  func handle(_ event: AeroSpaceEvent) {
    switch event {
    // A binding may have made the window fill its monitor, or float it
    case .connected, .focusChanged, .focusedWorkspaceChanged, .bindingTriggered:
      // Other windows may be on screen now
      WindowEvents.watchWindowsOnScreen()
      read()
    default: break
    }
  }

  /// Asks AeroSpace for the focused window and tells the observers.
  func read() {
    enqueue { [aeroSpace, log] in
      await aeroSpace.focusedWindow(log: log).map(FrontWindow.focused) ?? .unmarked
    }
  }

  /// Takes the front process's topmost window as focused, if it is one AeroSpace keeps. `raised`
  /// is the window the window server raised, nil when another process came front: a window raised
  /// under another of the front process's says nothing of focus.
  private func windowServerMoved(raised: CGWindowID?) {
    guard let pid = SkyLight.shared?.frontProcess(), let front = Self.topWindow(of: pid),
      raised == nil || raised == front, front != window
    else { return }
    enqueue { [aeroSpace, log] in
      do {
        let listed = try await aeroSpace.run(
          [
            "list-windows", "--monitor", "all", "--pid", String(pid), "--json", "--format",
            ListedWindow.format,
          ], as: [ListedWindow].self)
        let judged = FrontWindow(front, listed: listed)
        log.debug(
          "window server front window \(front): \(String(describing: judged), privacy: .public)")
        return judged
      } catch {
        log.error("could not list the windows of process \(pid): \(error, privacy: .public)")
        return .unknown
      }
    }
  }

  /// Tells the observers what `reading` finds, after the readings before it.
  private func enqueue(_ reading: @escaping () async -> FrontWindow) {
    self.reading = Task { [previous = self.reading] in
      await previous?.value
      switch await reading() {
      case .focused(let window): tell(window)
      case .unmarked: tell(nil)
      case .unknown: break
      }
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
