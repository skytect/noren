// Brings the apps back after a restart or a logout as they were: the same apps running, each
// window on its workspace, and no window more. It is meant to replace macOS's own relaunch, which
// should be off: that reopens every app at once, each with a fresh window wherever AeroSpace puts
// it.
//
// While noren runs it keeps a snapshot (RestoreSnapshot) in
// ~/Library/Application Support/noren/snapshot.json: the regular apps from an Applications
// folder that have windows, and each window's AeroSpace workspace and title. It is taken again
// shortly after each AeroSpace event that may change where windows are or which has focus, and
// each app launch or quit, from AeroSpaceClient's snapshot. AeroSpace reads a title from the
// window's app, which may be slow to answer, so the titles are read again only when a window
// without one is listed, and all of them as the session ends. A resize or reorder within a workspace changes its tiles, which
// AeroSpace tells (layout-changed, nix/aerospace/tile-sizes.patch). When macOS announces a logout,
// restart or shutdown, one last snapshot is marked as the session's end and kept from then on, so
// the apps quitting one by one do not empty it.
//
// The snapshot is restored when noren starts after that mark, or in a new boot (a crash or power
// loss leaves no mark). Once AeroSpace is connected, each app in it that is not running already
// is launched hidden and without activation. Its windows are left to open, then after `settle`
// without a new one (`launchWait` for the first) the app's windows are matched to the recorded
// ones by title (TitleMatching) and moved to their workspaces; a window left over is closed with
// its close button, through Accessibility. Then the app is shown again. Apps not in the snapshot,
// or started before noren got to them, are never touched, nor is a window that opens after its
// app has settled. Once every app is back and AeroSpace shows them, each workspace gets its tiling
// tree back (TilingTree), the windows taken for the recorded ones in their places, nested and
// sized as they were.
//
// AeroSpace restarting (an update) loses its workspaces too: the new process puts every window on
// the visible workspaces, often as an accordion, and shows each screen's first workspace. Each
// snapshot also records every window's workspace and layout by window server id, each workspace's
// tiling tree, and the workspace each screen showed and the focused window (WorkspacePlacements),
// with AeroSpace's process. When noren connects to a new AeroSpace process, before any part
// follows it (prepare), the windows go back to their workspaces, the tiled ones in their trees'
// order, nesting and sizes, and the screens and focus to what they were, all as one command:
// AeroSpace lays out once, so the screen changes in one step, and the other parts first read
// AeroSpace with the windows back. Until then, snapshots under the new
// process leave that record alone, except that a window AeroSpace has not found yet keeps its
// place in it and goes back once found (none are found while the screen is locked). It is saved
// with the snapshot, so a noren that started just before AeroSpace restarted (both updated at
// once) puts the windows back as well.
import AppKit
import NorenCore
import NorenPrivate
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
  private let aeroSpace: AeroSpaceClient

  /// How long after an event the snapshot is taken, so a burst of events costs one
  private let snapshotDelay = Duration.seconds(1)
  /// How long a launched app has to open its first window, and then each next one
  private let launchWait = Duration.seconds(30)
  private let settle = Duration.seconds(3)
  /// A logout or shutdown that has not ended noren by then was cancelled: snapshots resume
  private let cancelledEnd: TimeInterval = 300

  /// The snapshots saved and placements made, in the order they were asked for
  private let work = SerialQueue()
  /// The latest snapshot taken
  private var last: RestoreSnapshot?
  /// Each window's title for the snapshot, by AeroSpace's window id
  private var titles: [UInt32: String] = [:]
  /// The apps being brought back, by bundle id
  private var restoring: [String: RestoringApp] = [:]
  private var launched = false
  private var snapshotPending = false
  /// When macOS announced the session's end
  private var ending: Date?
  /// Every window's workspace and layout, and the AeroSpace process they were read from
  private var placements: WorkspacePlacements?
  /// While the apps come back after a restart or a logout: the record of the session before, whose
  /// tiling trees go back once every app is back, and the window server id of the window taken
  /// for each recorded window, by the recorded one's
  private var reopened: (record: WorkspacePlacements, ids: [UInt32: UInt32])?

  private static let snapshotURL = URL.applicationSupportDirectory
    .appending(components: "noren", "snapshot.json")

  init(aeroSpace: AeroSpaceClient) {
    self.aeroSpace = aeroSpace
  }

  func start() {
    plan()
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

  func prepare() async {
    await work.enqueue { [self] in await putBack() }.value
  }

  func handle(_ event: AeroSpaceEvent) {
    switch event {
    case .connected:
      if !launched {
        launched = true
        for app in restoring.values { launch(app) }
      }
    case .windowDetected(_, _, let appBundleId?, _):
      if launched, let app = restoring[appBundleId], !app.settling {
        scheduleSettle(app, after: settle)
      }
    // A key pressed or a mode entered moves nothing by itself: what it does comes as its own events
    case .bindingTriggered, .modeChanged:
      return
    default:
      break
    }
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

  /// Takes the snapshot of `apps` and saves it; `ending` marks it as the session's end, from the
  /// last one taken if AeroSpace no longer answers.
  private func save(apps: [String], ending: Bool) {
    work.enqueue { [self] in
      var listing: AeroSpaceSnapshot?
      do {
        listing = try await aeroSpace.snapshot()
      } catch {
        log.error("could not list the windows: \(error, privacy: .public)")
        listing = nil
      }
      if let found = listing, await rebuildTrees(found.windows) {
        listing = try? await aeroSpace.snapshot()
      }
      if let found = listing, let recorded = placements, recorded.aeroSpace == Self.aeroSpacePid() {
        // Windows the restarted AeroSpace has found since the rest went back go back too, and
        // the record is taken from where they are then
        let commands = recorded.putBackWaiting(found.windows)
        if !commands.isEmpty {
          do {
            try await aeroSpace.run(all: commands)
            log.notice("put back windows AeroSpace found late: \(commands.count) commands")
          } catch {
            log.error("could not put back windows found late: \(error, privacy: .public)")
          }
          listing = try? await aeroSpace.snapshot()
        }
      }
      if let listing, let pid = Self.aeroSpacePid(),
        placements == nil || placements?.aeroSpace == pid
      {
        let fresh = WorkspacePlacements(
          listing.windows, workspaces: listing.workspaces, focused: listing.focused,
          aeroSpace: pid)
        // Only windows still waiting to go back are looked for among the window server's
        let alive = placements?.waiting == nil ? [] : Self.windowServerIds()
        placements = placements?.carried(into: fresh, alive: alive) ?? fresh
      }
      if let listing {
        await readTitles(of: listing.windows, all: ending)
        last = RestoreSnapshot(
          boot: Self.bootSession(), apps: apps,
          windows: listing.windows.map {
            (
              appId: $0.bundleId,
              window: .init(workspace: $0.workspace, title: titles[$0.id] ?? "", id: $0.nativeId)
            )
          })
      }
      guard var snapshot = last, listing != nil || ending else { return }
      snapshot.ending = ending
      snapshot.placements = placements
      write(snapshot)
      if ending {
        log.info("the session is ending: snapshot of \(snapshot.apps.count) apps kept")
      }
    }
  }

  /// Once every app is back after a restart or a logout, gives each workspace the tiling tree it
  /// had, with the windows taken for the recorded ones, and says whether it ran any command. Not
  /// while AeroSpace still lists a window of an app shown again as hidden (`windows`): it builds a
  /// tree only of windows it lays out, and the next snapshot, after AeroSpace sees the app shown,
  /// tries again.
  private func rebuildTrees(_ windows: [ListedWindow]) async -> Bool {
    guard let reopened, restoring.isEmpty else { return false }
    let taken = Set(reopened.ids.values)
    let stale = windows.contains { window in
      window.nativeId.map(taken.contains) == true && window.layout == ListedWindow.hiddenAppLayout
        && NSRunningApplication(processIdentifier: window.pid)?.isHidden == false
    }
    guard !stale else { return false }
    self.reopened = nil
    let commands = reopened.record.restoringTrees(renamed: reopened.ids)
    guard !commands.isEmpty else { return false }
    do {
      try await aeroSpace.run(all: commands)
      log.notice("gave \(commands.count) workspaces their tiling trees back")
    } catch {
      log.error("could not give the workspaces their trees back: \(error, privacy: .public)")
    }
    return true
  }

  /// The window server ids of every open window, which the window server reports whatever
  /// Accessibility shows
  private static func windowServerIds() -> Set<UInt32> {
    let windows =
      CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[CFString: Any]] ?? []
    return Set(windows.compactMap { ($0[kCGWindowNumber] as? NSNumber)?.uint32Value })
  }

  /// The running AeroSpace's process
  private static func aeroSpacePid() -> pid_t? {
    NSRunningApplication.runningApplications(withBundleIdentifier: "bobko.aerospace").first?
      .processIdentifier
  }

  /// A window's title as `list-windows --json --format TitledWindow.format` lists it
  private nonisolated struct TitledWindow: Decodable {
    static let format = "%{window-id} %{window-title}"

    enum CodingKeys: String, CodingKey {
      case id = "window-id"
      case title = "window-title"
    }

    let id: UInt32
    let title: String
  }

  /// The titles of the windows AeroSpace lists with `filter` (`--all`, `--pid PID`), by AeroSpace's
  /// window id. AeroSpace asks each window's app, which may take its time, so titles are read only
  /// where they are needed.
  private func listTitles(_ filter: [String]) async throws -> [UInt32: String] {
    let read = try await aeroSpace.run(
      ["list-windows"] + filter + ["--json", "--format", TitledWindow.format],
      as: [TitledWindow].self)
    return Dictionary(read.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
  }

  /// Reads every window's title for the snapshot when `windows` has one not read yet, or when
  /// `all`, as the session ends; otherwise a window keeps the title it had when first listed
  private func readTitles(of windows: [ListedWindow], all: Bool) async {
    guard all || windows.contains(where: { titles[$0.id] == nil }) else { return }
    do {
      titles = try await listTitles(["--all"])
    } catch {
      log.error("could not read the windows' titles: \(error, privacy: .public)")
    }
  }

  /// Once AeroSpace is a new process, puts the windows, the screens' workspaces and focus back as
  /// they were in the last snapshot under the old one, in one step
  private func putBack() async {
    guard let recorded = placements, let pid = Self.aeroSpacePid(), recorded.aeroSpace != pid
    else { return }
    let started = ContinuousClock.now
    let listing: AeroSpaceSnapshot
    do {
      listing = try await aeroSpace.snapshot()
    } catch {
      // The record stays, tagged with the old process, so snapshots meanwhile leave it alone and
      // the next connection puts the windows back: dropped, the next snapshot would record the
      // restarted AeroSpace's few workspaces as where the windows belong
      log.error("could not list the windows to put back: \(error, privacy: .public)")
      return
    }
    let commands = recorded.putBack(listing.windows, workspaces: listing.workspaces)
    let listed = ContinuousClock.now
    if !commands.isEmpty {
      do {
        try await aeroSpace.run(all: commands)
      } catch .failed(_, let stderr) {
        log.error("some windows were not put back: \(stderr, privacy: .public)")
      } catch {
        log.error("could not put the windows back: \(error, privacy: .public)")
        return
      }
    }
    // Kept for the new process until a snapshot under it records afresh, with the windows
    // AeroSpace has not found yet (none while the screen is locked) waiting to go back
    var kept = recorded
    kept.aeroSpace = pid
    let missing = recorded.missing(from: listing.windows, alive: Self.windowServerIds())
    kept.waiting = missing.isEmpty ? nil : missing
    placements = kept
    if !missing.isEmpty {
      log.notice("\(missing.count) windows wait to go back until AeroSpace finds them")
    }
    log.notice(
      """
      AeroSpace restarted: \(listing.windows.count) windows put back in one step of \
      \(commands.count) commands; listed in \(started.duration(to: listed), privacy: .public), \
      put back in \(listed.duration(to: .now), privacy: .public)
      """)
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
    let boot = Self.bootSession()
    // Window server ids hold within a boot
    if snapshot.boot == boot { placements = snapshot.placements }
    guard snapshot.isRestored(inBoot: boot) else { return }
    for app in snapshot.apps { restoring[app.bundleId] = RestoringApp(app) }
    reopened = snapshot.placements.map { ($0, [:]) }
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
    work.enqueue { [self] in
      let all: [ListedWindow]
      let named: [UInt32: String]
      do {
        all = try await aeroSpace.snapshot().windows
        named = try await listTitles(["--pid", String(pid)])
      } catch {
        log.error("could not list the windows: \(error, privacy: .public)")
        app.settling = false
        scheduleSettle(app, after: settle)
        return
      }
      let windows = all.filter { $0.pid == pid }
      let title = { (window: ListedWindow) in named[window.id] ?? "" }
      let recorded = app.windows
      let matching = TitleMatching(windows: windows.map(title), recorded: recorded.map(\.title))
      var done: [String] = []
      var moves: [[String]] = []
      for pair in matching.pairs {
        let window = windows[pair.window]
        if let was = recorded[pair.recorded].id, let id = window.nativeId {
          reopened?.ids[was] = id
        }
        let workspace = recorded[pair.recorded].workspace
        if window.workspace == workspace {
          done.append("\"\(title(window))\" stays on \(workspace)")
          continue
        }
        moves.append(["move-node-to-workspace", "--window-id", String(window.id), "--", workspace])
        done.append("\"\(title(window))\" to \(workspace)")
      }
      // All at once, so the app's windows leave in one layout
      if !moves.isEmpty {
        do {
          try await aeroSpace.run(all: moves)
        } catch {
          done.append("not all moved: \(error)")
        }
      }
      for index in matching.unmatchedWindows {
        let window = windows[index]
        guard let nativeId = window.nativeId else {
          done.append("\"\(title(window))\" not closed: AeroSpace lost its id")
          continue
        }
        let closed = await Self.closeWindow(nativeId, of: pid)
        done.append("\"\(title(window))\"" + (closed ? " closed" : " not closed"))
      }
      if !matching.unmatchedRecorded.isEmpty {
        done.append("\(matching.unmatchedRecorded.count) recorded windows did not open")
      }
      finish(app, summary: done.isEmpty ? "no windows" : done.joined(separator: ", "))
    }
  }

  /// Presses the close button of the window `native` (a window server id) of the app `pid`. Off
  /// the main thread: Accessibility waits on the app, which may be slow to answer.
  @concurrent
  private nonisolated static func closeWindow(_ native: CGWindowID, of pid: pid_t) async -> Bool {
    guard let window = WindowElement.of(native, pid: pid) else { return false }
    var button: CFTypeRef?
    guard
      AXUIElementCopyAttributeValue(window, kAXCloseButtonAttribute as CFString, &button)
        == .success, let button, CFGetTypeID(button) == AXUIElementGetTypeID()
    else { return false }
    return AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString)
      == .success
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
