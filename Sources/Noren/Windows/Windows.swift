// Every app's windows, for the World that places them: one AppWindows per app on its own thread,
// made as apps start and dropped as they quit, their events handed to the World in order on the
// main actor, and the World's effects (sizes, focus, closing) handed to the app that has the
// window.
//
// Regular apps are followed from the start. An accessory app (a menu bar app) is followed once
// it is activated, as only then does it show windows a person works in (AeroSpace does the same).
import AppKit
import NorenCore
import os

final class Windows: Part {
  private let log = Logger(subsystem: "local.noren", category: "windows")
  private let rules: WindowRules
  private let close: CloseConfig
  private let world: World
  private var apps: [pid_t: AppWindows] = [:]
  /// Which app each window is of, for its effects
  private var owners: [WindowID: pid_t] = [:]
  private var observers: [any NSObjectProtocol] = []
  private var mouseUp: Any?

  init(rules: WindowRules, close: CloseConfig, world: World) {
    self.rules = rules
    self.close = close
    self.world = world
  }

  func start() {
    world.perform = { [unowned self] effect in perform(effect) }
    // A window the World no longer has (closed, or never placed) takes no more effects
    world.onRevision { [unowned self] model in
      owners = owners.filter { model.windows[$0.key] != nil }
    }
    guard AXIsProcessTrusted() else {
      Problems.report("noren has no Accessibility permission, so it cannot place windows")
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
        MainActor.assumeIsolated { app.map { self?.activated($0) } }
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

  private func perform(_ effect: Effect) {
    switch effect {
    case .setSize(let window, let size, let generation):
      app(of: window)?.setSize(size, of: window, generation: generation)
    case .focus(let window):
      guard let pid = owners[window], let app = apps[pid] else { return }
      // The app's key window, when the app is frontmost already, is let go of first
      let isFrontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
      let previous = world.model.focusedWindow.flatMap {
        isFrontmost && owners[$0] == pid ? $0 : nil
      }
      app.focus(window, previous: previous)
    case .close(let window):
      // An app that runs on with no windows, or refuses to close its last one, quits instead
      guard let facts = world.model.windows[window], close.quitsWithLastWindow(facts.bundleID),
        !world.model.windows.values.contains(where: { $0.pid == facts.pid && $0.id != window })
      else {
        app(of: window)?.close(window)
        return
      }
      NSRunningApplication(processIdentifier: facts.pid)?.terminate()
    }
  }

  private func app(of window: WindowID) -> AppWindows? {
    owners[window].flatMap { apps[$0] }
  }

  private func activated(_ app: NSRunningApplication) {
    follow(app, activated: true)
    apps[app.processIdentifier]?.reportFocus()
  }

  private func follow(_ app: NSRunningApplication, activated: Bool = false) {
    let pid = app.processIdentifier
    guard apps[pid] == nil, pid != getpid(), !app.isTerminated,
      app.activationPolicy == .regular || activated && app.activationPolicy == .accessory
    else { return }
    apps[pid] = AppWindows(app, rules: rules) { [weak self] event in
      DispatchQueue.main.async {
        MainActor.assumeIsolated { self?.received(event, from: pid) }
      }
    }
  }

  private func forget(_ pid: pid_t) {
    guard let app = apps.removeValue(forKey: pid) else { return }
    app.stop()
    owners = owners.filter { $0.value != pid }
    world.handle(.appTerminated(pid: pid))
  }

  private func received(_ event: Event, from pid: pid_t) {
    // An app already forgotten has nothing more to say
    guard apps[pid] != nil else { return }
    if case .windowAppeared(let facts) = event {
      owners[facts.id] = pid
      log.info(
        "appeared \(facts.id) of \(facts.bundleID ?? "?", privacy: .public): \(String(describing: facts.kind), privacy: .public)"
      )
    }
    world.handle(event)
  }
}
