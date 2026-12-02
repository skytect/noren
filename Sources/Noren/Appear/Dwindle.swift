// New windows nest like a dwindle layout (DwindleNesting says where). The Dock payload keeps each
// new window hidden meanwhile (Appear); it is shown once nested or left, faded in, or at once when
// it floats. One to be nested shows at once in the tile AeroSpace first gave it, as soon as it is
// there, and glides on as it is nested: nesting waits for AeroSpace's whole refresh of the new
// window, the most of the wait.
//
// With terminals to swallow (Swallowing), a window whose app the terminal window before it
// started takes that window's tile instead of nesting, the terminal window waiting out of sight
// until it closes (Swallow).
//
// With placement on (UsualWorkspace), a window its app opened by itself, no key pressed or button
// clicked just before, goes first to the workspace holding most of the app's other windows,
// unnested, and the focused workspace stays. A window `noren expect` said a key asked for
// (ExpectedWindows) is the person's however late it comes, and takes focus once nested: the key
// asked the app for it without bringing the app to the front, which would focus its old window,
// on another workspace, as the new one appears.
//
// A window `noren special open` asked for is Special's to place and show, not nested.
//
// One new window at a time: windows that open together (an app restoring several) each see the
// layout the one before left.
//
// AeroSpace's floating rules must have taken their windows first, or a window about to float
// would be joined. AeroSpace broadcasts window-detected before it runs those rules
// (onWindowDetected in Sources/AppBundle/tree/MacWindow.swift), but the broadcast is a task queued
// on AeroSpace's main actor, and the rules float a window there without yielding it (an app-id
// match and `layout floating` never wait), so the event goes out and the list-windows below is
// answered only after they ran. A rule that matches on the window title would wait for the title
// and break this.
//
// The join cannot be one of those rules itself, which would place the window in one move: an
// on-window-detected `if` tests one window's, workspace's, app's or monitor's variables, and none
// of them counts the workspace's windows. So it costs two aerospace calls, list-windows and
// join-with; join-with answers only once AeroSpace has set the windows' new frames (runLightSession
// in Sources/AppBundle/layout/refresh.swift).
import CoreGraphics
import Foundation
import NorenCore
import os

final class Dwindle: Part {
  private let log = Logger(subsystem: "local.noren", category: "dwindle")
  private let aeroSpace: AeroSpaceClient
  /// Has the payload show a new window (a window server id), faded in or at once
  private let show: (CGWindowID, Bool) -> Void
  /// Has the payload show a new window at once, as soon as it is where AeroSpace put it
  private let place: (CGWindowID) -> Void
  /// The latest new window being nested; each waits for the one before
  private var following: Task<Void, Never>?
  /// The window server ids of the app windows there when AeroSpace last connected
  private var existing: Set<CGWindowID> = []
  /// Whether a window an app opens by itself goes to the app's usual workspace
  private let places: Bool
  /// The terminals whose windows a window their process started swallows (bundle ids)
  private let terminals: Set<String>
  private let swallow: Swallow
  /// The apps a key just asked for a window
  private var expected = ExpectedWindows()
  /// Whether the app's next window is the special workspace's (Special), left to it unnested
  private let isSpecial: (String) -> Bool

  init(
    aeroSpace: AeroSpaceClient, places: Bool, terminals: Set<String>,
    isSpecial: @escaping (String) -> Bool,
    show: @escaping (CGWindowID, Bool) -> Void, place: @escaping (CGWindowID) -> Void
  ) {
    self.aeroSpace = aeroSpace
    self.places = places
    self.terminals = terminals
    self.isSpecial = isSpecial
    self.show = show
    self.place = place
    swallow = Swallow(
      aeroSpace: aeroSpace, log: Logger(subsystem: "local.noren", category: "swallow"))
  }

  func handle(_ event: AeroSpaceEvent) {
    switch event {
    case .connected:
      existing = Self.appWindows()
      releaseSwallowed()
    // A window closing moves focus
    case .focusChanged: releaseSwallowed()
    default: break
    }
    guard case .windowDetected(let window, _, let app, _) = event else { return }
    // Special floats it and shows it where it goes
    if let app, isSpecial(app) { return }
    // Asked now: the window opened a moment ago, and the windows before it may take a while
    let asked = app.map { expected.take($0, at: Self.now()) } ?? false
    let appOpened = places && !asked && !Self.personActed()
    let detected = ContinuousClock.now
    following = Task { [previous = following] in
      await previous?.value
      await nest(window, appOpened: appOpened)
      if asked { await focus(window) }
      log.notice(
        "window \(window) placed \(detected.duration(to: .now), privacy: .public) after detected")
    }
  }

  func handle(_ request: Request) {
    guard case .expectWindow(let app) = request else { return }
    expected.expect(app, at: Self.now())
  }

  /// Focuses `window` (an AeroSpace window id), bringing its app to the front
  private func focus(_ window: UInt32) async {
    do {
      _ = try await aeroSpace.run(["focus", "--window-id", String(window)])
    } catch {
      log.error("could not focus window \(window): \(error, privacy: .public)")
    }
  }

  /// Seconds since boot, for ExpectedWindows
  private static func now() -> Double {
    ProcessInfo.processInfo.systemUptime
  }

  private func releaseSwallowed() {
    following = Task { [previous = following, swallow] in
      await previous?.value
      await swallow.release()
    }
  }

  /// Whether a key was pressed or a button clicked within UsualWorkspace.userOpenedWithin
  private static func personActed() -> Bool {
    let kinds: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
    return kinds.contains {
      CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0)
        < UsualWorkspace.userOpenedWithin
    }
  }

  /// Joins the new window `window` (an AeroSpace window id) with the one it opened next to, when
  /// that nests it, then has the payload show it. One `appOpened` goes to its app's usual
  /// workspace instead, if it has another.
  private func nest(_ window: UInt32, appOpened: Bool) async {
    let windows: [ListedWindow]
    let listing = ContinuousClock.now
    do {
      windows = try await aeroSpace.run(
        ["list-windows", "--all", "--json", "--format", ListedWindow.format],
        as: [ListedWindow].self)
    } catch {
      log.error("could not list the windows: \(error, privacy: .public)")
      return
    }
    log.notice("window \(window) listed in \(listing.duration(to: .now), privacy: .public)")
    if !terminals.isEmpty,
      let terminal = Swallowing.swallowed(
        by: window, among: windows, terminals: terminals, parent: Self.parent),
      let nativeId = windows.first(where: { $0.id == window })?.nativeId
    {
      await swallow.swallow(terminal, by: nativeId)
      show(nativeId, true)
      return
    }
    if appOpened, let workspace = UsualWorkspace.of(window, among: windows),
      let nativeId = windows.first(where: { $0.id == window })?.nativeId
    {
      do {
        _ = try await aeroSpace.run(
          ["move-node-to-workspace", "--window-id", String(window), workspace])
      } catch {
        log.error("could not move window \(window): \(error, privacy: .public)")
      }
      show(nativeId, false)
      return
    }
    switch DwindleNesting(of: window, among: windows, existing: existing) {
    case .join(let nativeId, let direction):
      // Shown in its first tile as soon as it is there; the join then glides it on. Joined before
      // it got there, it shows where the join put it.
      place(nativeId)
      let joining = ContinuousClock.now
      defer {
        log.notice("window \(window) joined in \(joining.duration(to: .now), privacy: .public)")
      }
      do {
        _ = try await aeroSpace.run(
          ["join-with", "--window-id", String(window), direction.rawValue])
      } catch {
        log.error("could not nest window \(window): \(error, privacy: .public)")
      }
      show(nativeId, true)
    case .leave(let nativeId, let fade):
      show(nativeId, fade)
    case .gone:
      break
    }
  }

  /// The process that started `pid`, nil when it cannot be read
  private static func parent(_ pid: Int32) -> Int32? {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    guard sysctl(&name, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
    return info.kp_eproc.e_ppid
  }

  /// The window server ids of every app window, on screen or not
  private static func appWindows() -> Set<CGWindowID> {
    let infos = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []
    return Set(
      infos.compactMap { info in
        info[kCGWindowLayer as String] as? Int == 0
          ? info[kCGWindowNumber as String] as? CGWindowID : nil
      })
  }
}
