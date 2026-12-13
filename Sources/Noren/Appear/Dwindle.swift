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
// Every new window stays on the workspace AeroSpace opened it on, the focused one. A window `noren
// expect` said a key asked for (ExpectedWindows) takes focus once nested, however late it comes:
// the key asked the app for it without bringing the app to the front, which would focus its old
// window, on another workspace, as the new one appears.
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
// match and `layout floating` never wait), so the event goes out and the listing below
// (AeroSpaceClient's snapshot, listed after the event) is answered only after they ran. A rule that matches on the window title would wait for the title
// and break this.
//
// The join cannot be one of those rules itself, which would place the window in one move: an
// on-window-detected `if` tests one window's, workspace's, app's or monitor's variables, and none
// of them counts the workspace's windows. So it costs the listing, which the other parts share,
// and join-with, with the focus for a window a key asked for in the same step; join-with answers
// only once AeroSpace has set the windows' new frames (runLightSession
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
  /// The new windows being nested, one at a time, and the swallowed windows released between
  private let windows = SerialQueue()
  /// The window server ids of the app windows there when AeroSpace last connected
  private var existing: Set<CGWindowID> = []
  /// The terminals whose windows a window their process started swallows (bundle ids)
  private let terminals: Set<String>
  private let swallow: Swallow
  /// The apps a key just asked for a window
  private var expected = ExpectedWindows()
  /// Whether the app's next window is the special workspace's (Special), left to it unnested
  private let isSpecial: (String) -> Bool

  init(
    aeroSpace: AeroSpaceClient, terminals: Set<String>,
    isSpecial: @escaping (String) -> Bool,
    show: @escaping (CGWindowID, Bool) -> Void, place: @escaping (CGWindowID) -> Void
  ) {
    self.aeroSpace = aeroSpace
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
    let detected = ContinuousClock.now
    windows.enqueue { [self] in
      await nest(window, focusing: asked)
      log.notice(
        "window \(window) placed \(detected.duration(to: .now), privacy: .public) after detected")
    }
  }

  func handle(_ request: Request) {
    guard case .expectWindow(let app) = request else { return }
    expected.expect(app, at: Self.now())
  }

  /// Seconds since boot, for ExpectedWindows
  private static func now() -> Double {
    ProcessInfo.processInfo.systemUptime
  }

  private func releaseSwallowed() {
    windows.enqueue { [swallow] in await swallow.release() }
  }

  /// Joins the new window `window` (an AeroSpace window id) with the one it opened next to, when
  /// that nests it, then has the payload show it. With `focusing`, it is focused too, bringing its
  /// app to the front, in the same step as the join.
  private func nest(_ window: UInt32, focusing: Bool) async {
    let focus = focusing ? [["focus", "--window-id", String(window)]] : []
    let windows: [ListedWindow]
    let listing = ContinuousClock.now
    do {
      windows = try await aeroSpace.snapshot().windows
    } catch {
      log.error("could not list the windows: \(error, privacy: .public)")
      await run(focus, for: window)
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
      await run(focus, for: window)
      return
    }
    switch DwindleNesting(of: window, among: windows, existing: existing) {
    case .join(let nativeId, let direction):
      // Keep the window held in `place()` until its real window-server frame reaches AeroSpace's
      // tile (both before and after `join-with`) so a slow app opening on another monitor (e.g.
      // Yab opening on ws 6 while ws 1 is focused) never leaks visibly on the wrong monitor.
      place(nativeId)
      let joining = ContinuousClock.now
      await run(
        [["join-with", "--window-id", String(window), direction.rawValue]] + focus, for: window)
      log.notice("window \(window) joined in \(joining.duration(to: .now), privacy: .public)")
      place(nativeId)
      scheduleRefit(window)
    case .leave(let nativeId, let fade):
      // Tiled windows (`fade == true`) wait in `place()` until their real window-server frame
      // reaches AeroSpace's tile so an app that opens on another monitor (e.g. Yab opening on
      // ws 6 while ws 1 is focused) never flashes on the wrong workspace first.
      if fade {
        place(nativeId)
        await run(focus, for: window)
        scheduleRefit(window)
      } else {
        show(nativeId, false)
        await run(focus, for: window)
      }
    case .gone:
      break
    }
  }

  /// Re-checks a newly tiled window after 400 ms (and retries once at 900 ms if still drifted or
  /// the app's AX thread timed out) and re-applies AeroSpace's assigned tile frame so a slow app
  /// crossing monitors never overlaps its neighbours.
  private func scheduleRefit(_ window: UInt32) {
    Task { [self] in
      for delay in [400, 500] {
        try? await Task.sleep(for: .milliseconds(delay))
        guard let listed = try? await aeroSpace.snapshot(fresh: true).windows.first(where: {
          $0.id == window
        }),
          !listed.isFloating, !listed.isFullscreen, listed.isWorkspaceVisible,
          let native = listed.nativeId,
          let step = listed.treePath.last, step.layout == "window",
          let actual = Self.frame(of: native)
        else { return }
        let tile = step.rect
        let drifted =
          abs(actual.minX - tile.minX) > 4 || abs(actual.minY - tile.minY) > 4
          || abs(actual.width - tile.width) > 4 || abs(actual.height - tile.height) > 4
        if !drifted { return }
        _ = await Self.applyFrame(tile, to: native, pid: listed.pid)
      }
    }
  }

  private static func frame(of window: CGWindowID) -> CGRect? {
    guard
      let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, window) as? [[String: Any]],
      let first = info.first,
      let bounds = first[kCGWindowBounds as String] as? NSDictionary
    else { return nil }
    return CGRect(dictionaryRepresentation: bounds)
  }

  @concurrent
  private nonisolated static func applyFrame(_ frame: CGRect, to window: CGWindowID, pid: pid_t)
    async -> Bool
  {
    guard let element = WindowElement.of(window, pid: pid, timeout: 1.0) else { return false }
    WindowElement.setFrame(element, frame)
    return true
  }

  /// Runs `commands` about the new window `window` in one step, logging a failure
  private func run(_ commands: [[String]], for window: UInt32) async {
    do {
      try await aeroSpace.run(all: commands)
    } catch {
      log.error("could not nest or focus window \(window): \(error, privacy: .public)")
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
