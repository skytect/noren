// The workspace strip. A three-finger horizontal swipe on a trackpad drags a strip of the focused
// screen's workspaces along with the fingers and, on lift-off, switches to the one it was dragged
// to (SwipeGesture in NorenCore has the gesture, StripWorkspaces which workspaces are in it). Any
// other workspace change, such as a key or a click in the bar, flashes the same strip, but not
// focus merely moving to another screen.
//
// Swipes may follow one another quickly. A swipe needs the strip before it can take its direction,
// and asking AeroSpace for it waits for the switch the last swipe asked for, which takes as long as
// the slowest app on either workspace; so after a swipe the next strip is the same one with the
// workspace swiped to focused, until AeroSpace's own answer comes.
//
// `noren workspace next|prev` steps through the same strip from the keyboard: the workspaces with
// windows and the focused one, so empty ones are skipped. With `move`, the focused window goes
// along, and the strip ends with its spare empty workspace, to carry a window to a fresh one.
//
// The same three fingers swiping up open the overview, and swiping down take it away
// (Noren/Overview); the strip hands those swipes on.
//
// macOS's own three-finger swipes, between Spaces and full-screen apps and up to Mission Control,
// should be off, or both follow the same swipe.
import AppKit
import IOKit.hid
import NorenCore
import os

final class Strip: Part {
  private static let holdAfterSwipe = Duration.milliseconds(450)
  private static let holdAfterFlash = Duration.milliseconds(800)

  private let log = Logger(subsystem: "local.noren", category: "strip")
  private let aeroSpace: AeroSpaceClient
  /// AeroSpace main-mode bindings handled directly on `binding-triggered` without spawning the CLI
  private let bindings: [String: (forward: Bool, carrying: Bool)]
  /// Hands on a vertical swipe: true for up
  private let swipedVertically: (Bool) -> Void
  private let panel = StripPanel()
  private var gesture = SwipeGesture()
  private var prefetch = SwipeGesture.Prefetch.unavailable
  /// The strip after the last swipe's switch, until AeroSpace answers with its own
  private var afterSwipe: StripWorkspaces?
  /// Counts the touches the strip was asked for, so an answer for an older one is dropped
  private var prefetchGeneration = 0
  private var trackpads: Trackpads?
  /// The AeroSpace calls, in order, as the prefetch for a touch before the switch it ends in
  private let calls = SerialQueue()
  /// Latest strip overlay flash task, decoupled from `calls` so UI flashes never block keypresses
  private var flashing: Task<Void, Never>?

  init(
    config: StripConfig, aeroSpace: AeroSpaceClient, swipedVertically: @escaping (Bool) -> Void
  ) {
    self.aeroSpace = aeroSpace
    self.swipedVertically = swipedVertically
    var map: [String: (forward: Bool, carrying: Bool)] = [:]
    if let prev = config.prev { map[prev] = (false, false) }
    if let next = config.next { map[next] = (true, false) }
    if let prevMove = config.prevMove { map[prevMove] = (false, true) }
    if let nextMove = config.nextMove { map[nextMove] = (true, true) }
    self.bindings = map
  }

  func start() {
    if !IOHIDRequestAccess(kIOHIDRequestTypeListenEvent) {
      Problems.report(
        "noren has no Input Monitoring permission: swipes are off until it is granted and noren"
          + " restarts")
    }
    do {
      trackpads = try Trackpads(
        frames: { [unowned self] frame in follow(frame) },
        attached: { [unowned self] in gesture.reset() })
    } catch {
      Problems.report("swipes between workspaces are off: \(error)")
    }
  }

  func handle(_ event: AeroSpaceEvent) {
    switch event {
    case .bindingTriggered(let mode, let binding) where mode == "main":
      if let action = bindings[binding] {
        // Use a fresh snapshot so rapid consecutive keyboard steps never read the pre-switch
        // cached workspace before the async `.focusedWorkspaceChanged` subscribe event arrives.
        calls.enqueue { [self] in
          await step(forward: action.forward, carrying: action.carrying, fresh: true)
        }
      }
    case .focusedWorkspaceChanged(let workspace, let left):
      afterSwipe = nil
      flashing?.cancel()
      flashing = Task { [self] in
        // Focus moving to another screen changes the focused workspace too, but the one left is
        // still on screen
        let snapshot: AeroSpaceSnapshot
        do {
          snapshot = try await aeroSpace.snapshot()
        } catch {
          log.error("could not read the workspaces: \(error, privacy: .public)")
          return
        }
        guard !Task.isCancelled else { return }
        if snapshot.visible.contains(where: { $0.name == left }) { return }
        guard snapshot.focusedWorkspace?.name == workspace else { return }
        flash(Self.strip(of: snapshot, withSpare: false))
      }
    default: break
    }
  }

  func handle(_ request: Request) {
    guard case .stepWorkspace(let forward, let carrying) = request else { return }
    calls.enqueue { [self] in
      // CLI step requests arrive via distributed notification and can beat subscribe events
      await step(forward: forward, carrying: carrying, fresh: true)
    }
  }

  private func step(forward: Bool, carrying: Bool, fresh: Bool) async {
    afterSwipe = nil
    guard let strip = await workspaces(withSpare: carrying, fresh: fresh) else { return }
    let index = strip.focused + (forward ? 1 : -1)
    guard strip.names.indices.contains(index) else { return }
    let workspace = strip.names[index]
    log.notice(
      "step from \(strip.names[strip.focused], privacy: .public) among \(strip.names, privacy: .public) on monitor \(strip.monitorId) to \(workspace, privacy: .public)"
    )
    do {
      if carrying {
        try await aeroSpace.run(all: [
          ["move-node-to-workspace", workspace], ["workspace", workspace],
        ])
      } else {
        _ = try await aeroSpace.run(["workspace", workspace])
      }
    } catch {
      log.error(
        "could not step to workspace \(workspace, privacy: .public): \(error, privacy: .public)")
    }
  }

  private func follow(_ frame: TouchFrame) {
    for step in gesture.follow(frame, prefetch: prefetch) {
      switch step {
      case .armed:
        prefetchGeneration += 1
        let generation = prefetchGeneration
        prefetch = afterSwipe.map { .ready($0) } ?? .pending
        calls.enqueue { [self] in
          let strip = await workspaces(withSpare: true)
          afterSwipe = nil
          guard generation == prefetchGeneration, !gesture.isTracking else { return }
          prefetch = strip.map { .ready($0) } ?? .unavailable
        }
      case .began(let strip):
        guard let screen = screen(strip) else { continue }
        panel.layOut(strip.names, on: screen)
        panel.place(Double(strip.focused), animated: false)
        panel.show()
      case .moved(let position):
        panel.place(position, animated: false)
      case .vertical(let up):
        swipedVertically(up)
      case .ended(let target, let workspace):
        panel.place(Double(target), animated: true)
        panel.hide(after: Self.holdAfterSwipe)
        if workspace != nil, case .ready(let strip) = prefetch {
          afterSwipe = StripWorkspaces(
            names: strip.names, focused: target, monitorId: strip.monitorId)
        }
        if let workspace {
          calls.enqueue { [self] in
            do {
              _ = try await aeroSpace.run(["workspace", workspace])
            } catch {
              log.error(
                "could not switch to workspace \(workspace, privacy: .public): \(error, privacy: .public)"
              )
            }
          }
        }
      }
    }
  }

  private func flash(_ strip: StripWorkspaces?) {
    guard let strip, !gesture.isTracking, let screen = screen(strip) else { return }
    let name = strip.names[strip.focused]
    // While the strip is up on this screen, slide within it, so it does not change shape under
    // the selection (a workspace just left empty stays in it until it fades)
    if panel.isShown, panel.isLaidOut(on: screen), let index = panel.names.firstIndex(of: name) {
      panel.place(Double(index), animated: true)
    } else {
      panel.layOut(strip.names, on: screen)
      panel.place(Double(strip.focused), animated: false)
    }
    panel.show()
    panel.hide(after: Self.holdAfterFlash)
  }

  /// The screen `strip` is on, or the main screen when that one is gone.
  private func screen(_ strip: StripWorkspaces) -> NSScreen? {
    NSScreen.aeroSpaceMonitor(strip.monitorId) ?? NSScreen.main
  }

  /// The focused screen's strip, nil when AeroSpace does not answer.
  private func workspaces(withSpare: Bool, fresh: Bool = false) async -> StripWorkspaces? {
    do {
      return Self.strip(of: try await aeroSpace.snapshot(fresh: fresh), withSpare: withSpare)
    } catch {
      log.error("could not read the workspaces: \(error, privacy: .public)")
      return nil
    }
  }

  /// The focused screen's strip in `snapshot`
  private static func strip(of snapshot: AeroSpaceSnapshot, withSpare: Bool) -> StripWorkspaces? {
    let screen = snapshot.focusedWorkspace?.monitorId
    return StripWorkspaces(
      listed: snapshot.workspaces.filter { $0.monitorId == screen }, used: snapshot.used,
      withSpare: withSpare)
  }
}
