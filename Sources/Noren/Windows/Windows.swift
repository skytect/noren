// Every app's windows, for the layout that places them without AeroSpace: one AppWindows per app
// on its own thread, made as apps start and dropped as they quit, and their events handed on in
// order on the main actor. The layout calls back in to size and focus windows.
//
// Regular apps are followed from the start. An accessory app (a menu bar app) is followed once
// it is activated, as only then does it show windows a person works in (AeroSpace does the same).
import AppKit
import NorenCore
import os

final class Windows {
  private let log = Logger(subsystem: "local.noren", category: "windows")
  private let rules: WindowRules
  private let handle: (AppWindowEvent) -> Void
  private var apps: [pid_t: AppWindows] = [:]
  /// Which app each window is of, for sizing and focusing it
  private var owners: [CGWindowID: pid_t] = [:]
  private var observers: [any NSObjectProtocol] = []
  private var mouseUp: Any?

  /// Follows every app's windows, handing each event to `handle` on the main actor in the order
  /// the app gave them.
  init(rules: WindowRules, handle: @escaping (AppWindowEvent) -> Void) {
    self.rules = rules
    self.handle = handle
  }

  func start() {
    guard AXIsProcessTrusted() else {
      log.error("no Accessibility permission: windows cannot be followed")
      return
    }
    let center = NSWorkspace.shared.notificationCenter
    observers = [
      center.addObserver(
        forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
      ) { [weak self] note in
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        MainActor.assumeIsolated { app.map { self?.follow($0) } }
      },
      center.addObserver(
        forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
      ) { [weak self] note in
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        MainActor.assumeIsolated { app.map { self?.follow($0, activated: true) } }
      },
      center.addObserver(
        forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
      ) { [weak self] note in
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        MainActor.assumeIsolated { app.map { self?.forget($0.processIdentifier) } }
      },
    ]
    // A window held back while the button was down (AppWindows.refresh) is taken on release,
    // from the app that had it: the frontmost
    mouseUp = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
        self?.apps[pid]?.rescan()
      }
    }
    for app in NSWorkspace.shared.runningApplications { follow(app) }
  }

  /// Gives `window` `size`, the latest asked winning; `generation` comes back with `.sized`.
  func setSize(_ size: CGSize, of window: CGWindowID, generation: UInt64) {
    guard let pid = owners[window] else { return }
    apps[pid]?.setSize(size, of: window, generation: generation)
  }

  /// Makes `window` the key window, its app frontmost and the window in front of the app's others.
  /// `current` is the key window now, if the layout knows it.
  func focus(_ window: CGWindowID, current: CGWindowID?) {
    guard let pid = owners[window], let app = apps[pid] else { return }
    let isFrontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
    let previous = current.flatMap { isFrontmost && owners[$0] == pid ? $0 : nil }
    app.focus(window, previous: previous)
  }

  private func follow(_ app: NSRunningApplication, activated: Bool = false) {
    let pid = app.processIdentifier
    guard apps[pid] == nil, pid != getpid(), !app.isTerminated,
      app.activationPolicy == .regular || activated && app.activationPolicy == .accessory
    else { return }
    apps[pid] = AppWindows(app, rules: rules) { [weak self] event in
      DispatchQueue.main.async {
        MainActor.assumeIsolated { self?.received(event) }
      }
    }
  }

  private func forget(_ pid: pid_t) {
    guard let app = apps.removeValue(forKey: pid) else { return }
    app.stop()
    owners = owners.filter { $0.value != pid }
    handle(.quit(pid: pid))
  }

  private func received(_ event: AppWindowEvent) {
    switch event {
    case .opened(let window):
      // An event from an app already forgotten is dropped
      guard apps[window.pid] != nil else { return }
      owners[window.id] = window.pid
      log.info(
        "opened \(window.id) of \(window.bundleID ?? "?", privacy: .public): \(String(describing: window.kind), privacy: .public)"
      )
    case .closed(let window):
      guard owners.removeValue(forKey: window) != nil else { return }
    case .minimized(let window, _), .sized(let window, _, _):
      guard owners[window] != nil else { return }
    case .quit:
      break
    }
    handle(event)
  }
}
