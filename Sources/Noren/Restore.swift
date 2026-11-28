// Brings the apps back after a restart or a logout as they were: the same apps running, each
// window on its workspace, and no window more. It is meant to replace macOS's own relaunch, which
// should be off: that reopens every app at once, each with a fresh window wherever it lands.
//
// While noren runs it keeps a snapshot (RestoreSnapshot) in
// ~/Library/Application Support/noren/snapshot.json: the regular apps from an Applications
// folder, windows or none, and each window's workspace (by name, or by display and place) and
// title, from the World's model. It is taken again shortly after any revision and any app launch
// or quit. When macOS announces a logout, restart or shutdown, one last snapshot is marked as the
// session's end and kept from then on, so the apps quitting one by one do not empty it.
//
// The snapshot is restored when noren starts after that mark, or in a new boot (a crash or power
// loss leaves no mark). Each app in it that is not running already is launched hidden and without
// activation. Its windows are left to open, then after `settle` without a new one (`launchWait`
// for the first) the app's windows are matched to the recorded ones by title (TitleMatching) and
// moved to their workspaces; a window left over is closed. Then the app is shown again. Apps not
// in the snapshot, or started before noren got to them, are never touched, nor is a window that
// opens after its app has settled.
import AppKit
import NorenCore
import os

final class Restore: Part {
  /// An app from the snapshot while it is brought back.
  private final class RestoringApp {
    let bundleId: String
    let windows: [RestoreSnapshot.Window]
    /// Once launched
    var running: NSRunningApplication?
    /// Which settle timer counts
    var generation = 0
    var settling = false

    init(_ app: RestoreSnapshot.App) {
      bundleId = app.bundleId
      windows = app.windows
    }
  }

  private let log = Logger(subsystem: "local.noren", category: "restore")
  private let world: World

  /// How long after an event the snapshot is taken, so a burst of events costs one
  private let snapshotDelay = Duration.seconds(1)
  /// How long a launched app has to open its first window, and then each next one
  private let launchWait = Duration.seconds(30)
  private let settle = Duration.seconds(3)
  /// A logout or shutdown that has not ended noren by then was cancelled: snapshots resume
  private let cancelledEnd: TimeInterval = 300

  /// The apps being brought back, by bundle id
  private var restoring: [String: RestoringApp] = [:]
  private var snapshotPending = false
  /// When macOS announced the session's end
  private var ending: Date?
  /// The windows seen at the last revision, to tell which opened since
  private var seen: Set<WindowID> = []

  private static let snapshotURL = URL.applicationSupportDirectory
    .appending(components: "noren", "snapshot.json")

  init(world: World) {
    self.world = world
  }

  func start() {
    plan()
    for app in restoring.values { launch(app) }
    world.onRevision { [unowned self] model in follow(model) }
    let center = NSWorkspace.shared.notificationCenter
    for name in [
      NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
    ] {
      _ = center.addObserver(forName: name, object: nil, queue: .main) { [unowned self] _ in
        MainActor.assumeIsolated { scheduleSnapshot() }
      }
    }
    _ = center.addObserver(
      forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main
    ) { [unowned self] _ in
      MainActor.assumeIsolated {
        ending = Date()
        save(apps: regularApps(), ending: true)
      }
    }
  }

  /// A window opening for an app being brought back waits for the app's next one; any change
  /// is snapshotted shortly.
  private func follow(_ model: Model) {
    let windows = Set(model.windows.keys)
    for id in windows.subtracting(seen) {
      guard let app = model.windows[id]?.bundleID.flatMap({ restoring[$0] }), !app.settling
      else { continue }
      scheduleSettle(app, after: settle)
    }
    seen = windows
    scheduleSnapshot()
  }

  // MARK: The snapshot

  /// This boot's id, new at each boot
  private static func bootSession() -> String {
    var uuid = [CChar](repeating: 0, count: 64)
    var size = uuid.count
    guard sysctlbyname("kern.bootsessionuuid", &uuid, &size, nil, 0) == 0 else { return "" }
    return String(decoding: uuid.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
  }

  /// The bundle ids of the regular apps from an Applications folder, noren aside
  private func regularApps() -> [String] {
    var apps: [String] = []
    for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
      guard let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier,
        app.bundleURL?.path.contains("/Applications/") == true, !apps.contains(id)
      else { continue }
      apps.append(id)
    }
    return apps
  }

  private var isEnding: Bool {
    guard let ending else { return false }
    return -ending.timeIntervalSinceNow < cancelledEnd
  }

  /// Takes a snapshot shortly, unless apps are being brought back or the session is ending
  private func scheduleSnapshot() {
    guard !snapshotPending, restoring.isEmpty, !isEnding else { return }
    snapshotPending = true
    Task {
      try? await Task.sleep(for: snapshotDelay)
      snapshotPending = false
      guard restoring.isEmpty, !isEnding else { return }
      save(apps: regularApps(), ending: false)
    }
  }

  /// Takes the snapshot of `apps` and saves it; `ending` marks it as the session's end.
  private func save(apps: [String], ending: Bool) {
    let model = world.model
    var snapshot = RestoreSnapshot(
      boot: Self.bootSession(), apps: apps,
      windows: model.windows.values.compactMap { window in
        RestoreSnapshot.workspace(of: window.id, in: model).map {
          (appId: window.bundleID, window: .init(workspace: $0, title: window.title))
        }
      })
    snapshot.ending = ending
    write(snapshot)
    if ending {
      log.info("the session is ending: snapshot of \(snapshot.apps.count) apps kept")
    }
  }

  private func write(_ snapshot: RestoreSnapshot) {
    do {
      try FileManager.default.createDirectory(
        at: Self.snapshotURL.deletingLastPathComponent(), withIntermediateDirectories: true)
      try snapshot.json().write(to: Self.snapshotURL, options: .atomic)
    } catch {
      log.error("could not save the snapshot: \(error.localizedDescription, privacy: .public)")
    }
  }

  // MARK: Bringing the apps back

  /// The apps to bring back from the saved snapshot, if it ended a session or an earlier boot
  private func plan() {
    guard let data = try? Data(contentsOf: Self.snapshotURL) else { return }
    let snapshot: RestoreSnapshot
    do {
      snapshot = try RestoreSnapshot(json: data)
    } catch {
      log.error("could not read the snapshot: \(error, privacy: .public)")
      return
    }
    guard snapshot.isRestored(inBoot: Self.bootSession()) else { return }
    for app in snapshot.apps { restoring[app.bundleId] = RestoringApp(app) }
    let from = snapshot.ending ? "session's end" : "last boot"
    log.info("restoring \(self.restoring.count) apps from the \(from, privacy: .public)")
  }

  private func launch(_ app: RestoringApp) {
    guard NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleId).isEmpty
    else {
      restoring[app.bundleId] = nil
      log.info("not restoring \(app.bundleId, privacy: .public): already running")
      return
    }
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleId) else {
      restoring[app.bundleId] = nil
      log.info("not restoring \(app.bundleId, privacy: .public): not installed")
      return
    }
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = false
    configuration.hides = true
    configuration.addsToRecentItems = false
    Task {
      do {
        app.running = try await NSWorkspace.shared.openApplication(
          at: url, configuration: configuration)
      } catch {
        log.error(
          "could not launch \(app.bundleId, privacy: .public): \(error.localizedDescription, privacy: .public)"
        )
        if restoring[app.bundleId] === app { restoring[app.bundleId] = nil }
        if restoring.isEmpty { scheduleSnapshot() }
      }
    }
    scheduleSettle(app, after: launchWait)
  }

  /// Places the app's windows once `delay` passes without a new one
  private func scheduleSettle(_ app: RestoringApp, after delay: Duration) {
    app.generation += 1
    let generation = app.generation
    Task {
      try? await Task.sleep(for: delay)
      guard app.generation == generation, !app.settling, restoring[app.bundleId] === app else {
        return
      }
      guard let running = app.running else {  // still launching
        scheduleSettle(app, after: settle)
        return
      }
      app.settling = true
      place(app, pid: running.processIdentifier)
    }
  }

  /// Puts the app's windows on their recorded workspaces and closes the ones left over
  private func place(_ app: RestoringApp, pid: pid_t) {
    let model = world.model
    let windows = model.windows.values.filter {
      $0.pid == pid && ($0.kind == .tile || $0.kind == .float)
    }
    .sorted { $0.id < $1.id }
    let recorded = app.windows
    let matching = TitleMatching(windows: windows.map(\.title), recorded: recorded.map(\.title))
    var done: [String] = []
    for pair in matching.pairs {
      let window = windows[pair.window]
      let name = recorded[pair.recorded].workspace
      guard let workspace = RestoreSnapshot.workspace(named: name, in: model) else {
        done.append("\"\(window.title)\" stays: no \(name)")
        continue
      }
      world.send(.moveWindowToWorkspace(window.id, workspace))
      done.append("\"\(window.title)\" to \(name)")
    }
    for index in matching.unmatchedWindows {
      world.send(.closeWindow(windows[index].id))
      done.append("\"\(windows[index].title)\" closed")
    }
    if !matching.unmatchedRecorded.isEmpty {
      done.append("\(matching.unmatchedRecorded.count) recorded windows did not open")
    }
    finish(app, summary: done.isEmpty ? "no windows" : done.joined(separator: ", "))
  }

  /// The app is done: shown again, and once the last is, snapshots resume
  private func finish(_ app: RestoringApp, summary: String) {
    guard restoring[app.bundleId] === app else { return }
    restoring[app.bundleId] = nil
    app.running?.unhide()
    // The summary holds window titles, which may be personal: redacted unless the log is told
    // otherwise
    log.info("restored \(app.bundleId, privacy: .public): \(summary, privacy: .private)")
    guard restoring.isEmpty else { return }
    log.info("restore done")
    scheduleSnapshot()
  }
}
