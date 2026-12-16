// The special workspace (NorenCore/SpecialWorkspace), Hyprland's scratchpad: `noren special`
// brings the windows of the AeroSpace workspace "special" over the focused workspace, floating,
// centred on its screen, the first focused, with the rest of the screen dimmed; again, the
// workspace they show on leaving its screen, focusing a tiled window behind them, or closing the
// last of them puts them back; focusing another screen leaves them showing. A key AeroSpace's
// config binds to move the focused window to another screen (AeroSpaceConfigFacts.screenMoves),
// pressed on one of them, takes them all and the dimming to the screen that way (CardinalDirection,
// as AeroSpace picks it), over its workspace; AeroSpace's own `move` fails on a floating window, so
// the two never both move it. `noren special send` puts the focused window in it and shows the
// special workspace with it, or, for one of the special windows showing, takes it back out, tiled
// where it is.
//
// `noren special open` (Commands/SpecialOpen.swift) says which app it asks to open something
// first (expectSpecialWindow): that app's next window comes here, floated and placed while the Dock
// payload still holds it hidden (Appear), so it is first seen where it goes, never tiled; Dwindle
// leaves it alone. An app that shows the thing in a window it has instead focuses that window: one
// in the hidden special workspace is taken at once, any other once no new window came within
// reuseWait. Either shows over the workspace focused when asked, not the one the app's focus went to.
//
// The windows show at once: it is a key pressed many times a day. Only the dimming fades, briefly,
// so the change reads as one; it sits at the normal level, one sublevel under the floating windows
// and over the tiled ones Layers sinks (without the Dock payload the tiled windows are not sunk,
// and the dimming goes unseen behind them). The windows showing are kept in user defaults by native
// CGWindowID (scoped to the current boot session), so a noren or AeroSpace restart meanwhile can
// still reconcile and restore or put them back.
import AppKit
import NorenCore
import os

final class Special: Part {
  private static let shownKey = "special.shown"
  /// How long an app asked to open something has to open a new window before the window of its own
  /// it focused is taken as the one showing it
  private static let reuseWait = Duration.milliseconds(1500)
  /// How often after that the app's focused window is looked at
  private static let reuseLook = Duration.milliseconds(250)

  private let log = Logger(subsystem: "local.noren", category: "special")
  private let aeroSpace: AeroSpaceClient
  private let dim = Dim()
  /// Has the Dock payload show a new window it holds hidden (a window server id), faded in or at once
  private let reveal: (CGWindowID, Bool) -> Void
  /// Asks Layers to sink tiled windows below floating windows and `dim`
  private let relayer: () -> Void
  /// The app `noren special open` asked, until its window comes or the request lapses
  private var expected = ExpectedWindows()
  /// That app, until its window comes or the request lapses
  private var asked: String?
  /// The workspace focused when it was asked, which its window shows over
  private var askedOver: String?
  /// Takes the app's focused window once reuseWait passes without a new one
  private var reuse: Task<Void, Never>?
  /// Suppresses the hidden-`special` hijack guard briefly while `noren special open` is taking a
  /// window out of `"special"`, so a trailing `.focusedWorkspaceChanged("special", _)` in the same
  /// event batch never races `workspace <prev>` against `take()`/`show()`.
  private var suppressSpecialReturnUntil = ContinuousClock.now
  /// The special windows showing (native CGWindowIDs) and the workspace they show on
  private var shown: (windows: [CGWindowID], workspace: String)? {
    didSet { save() }
  }
  /// The screen frame `dim` was last placed on, to detect monitor moves of `shown.workspace`
  private var dimScreenFrame: NSRect?
  /// Last user-positioned frame (in window-server coordinates) per special window so dragging or
  /// resizing a special window persists across hide/show instead of snapping back to center
  private var savedFrames: [CGWindowID: CGRect] = [:]
  /// Pending coalesced `toggleSpecial` presses
  private var pendingToggles = 0
  private var firstToggleAt: ContinuousClock.Instant?
  /// Follow-up reconcile after `.focusChanged` in case AeroSpace removes a closed window slightly
  /// after emitting focus-changed
  private var reconcileFollowUp: Task<Void, Never>?
  /// The requests and events worked on, one at a time
  private let work = SerialQueue()
  /// The way each binding sends the focused window to another screen, by mode (AeroSpace's config)
  private var screenMoves: [String: [String: CardinalDirection]] = [:]

  init(
    aeroSpace: AeroSpaceClient, show: @escaping (CGWindowID, Bool) -> Void,
    relayer: @escaping () -> Void = {}
  ) {
    self.aeroSpace = aeroSpace
    reveal = show
    self.relayer = relayer
  }

  /// Whether `app`'s next window is the special workspace's (Dwindle leaves it be)
  func expects(_ app: String) -> Bool {
    expected.expects(app, at: Self.now())
  }

  func start() {
    if let saved = UserDefaults.standard.dictionary(forKey: Self.shownKey),
      saved["boot"] as? String == Self.bootSessionUUID(),
      let windows = saved["windows"] as? [Int], let workspace = saved["workspace"] as? String
    {
      shown = (windows.map { CGWindowID($0) }, workspace)
    } else if UserDefaults.standard.object(forKey: Self.shownKey) != nil {
      UserDefaults.standard.removeObject(forKey: Self.shownKey)
    }
    NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
    ) { [unowned self] _ in
      MainActor.assumeIsolated {
        if shown == nil {
          if dim.isVisible {
            dim.hide()
            dimScreenFrame = nil
          }
          return
        }
        work.enqueue { [self] in await reconcile(restoreDim: true) }
      }
    }
    NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didHideApplicationNotification, object: nil, queue: .main
    ) { [unowned self] _ in
      MainActor.assumeIsolated {
        guard shown != nil else {
      if dim.isVisible {
        dim.hide()
        dimScreenFrame = nil
      }
      return
    }
        work.enqueue { [self] in await reconcile() }
      }
    }
  }

  func handle(_ request: Request) {
    switch request {
    case .toggleSpecial:
      pendingToggles += 1
      if pendingToggles == 1 {
        firstToggleAt = .now
        work.enqueue { [self] in
          let count = pendingToggles
          let asked = firstToggleAt ?? .now
          pendingToggles = 0
          firstToggleAt = nil
          guard count % 2 == 1 else { return }
          let waited = Self.ms(since: asked)
          shown == nil ? await show(waited: waited) : await hide(waited: waited)
        }
      }
    case .sendToSpecial: work.enqueue { [self] in await send() }
    case .expectSpecialWindow(let app): expect(app)
    case .togglePin, .toggleHints, .toggleOverview, .stepWorkspace, .expectWindow, .notes: break
    }
  }

  func handle(_ event: AeroSpaceEvent) {
    if event == .connected {
      if let facts = aeroSpace.configFacts {
        screenMoves = facts.screenMoves
      }
      if shown != nil {
        work.enqueue { [self] in await reconcile(restoreDim: true) }
      } else if dim.isVisible {
        dim.hide()
        dimScreenFrame = nil
      }
    }
    if let asked {
      switch event {
      case .windowDetected(let window, _, let app, _)
      where app == asked && expected.take(asked, at: Self.now()):
        suppressSpecialReturnUntil = ContinuousClock.now + .milliseconds(1500)
        settle()
        work.enqueue { [self] in
          if let taken = await listed(matching: { $0.id == window }) {
            await take(taken, new: true, over: askedOver)
          }
        }
        return
      case .focusChanged(let window?, let workspace)
      where workspace == SpecialWorkspace.name && expected.take(asked, at: Self.now()):
        // A hidden special window focused while the app is asked: it shows the thing there
        suppressSpecialReturnUntil = ContinuousClock.now + .milliseconds(1500)
        let targetApp = asked
        settle()
        work.enqueue { [self] in
          var taken = await listed(matching: { $0.id == window && $0.bundleId == targetApp })
          if taken == nil { taken = await listed(matching: { $0.id == window }) }
          if let taken {
            await take(taken, new: false, over: askedOver)
          }
        }
        return
      default: break
      }
    }
    // Hidden scratchpad windows (e.g. a floating browser window on `special`) or an explicit
    // `workspace special` must never strand a monitor onto `special` when `noren special open` did
    // not ask for it.
    if asked == nil, ContinuousClock.now >= suppressSpecialReturnUntil,
      case .focusedWorkspaceChanged(SpecialWorkspace.name, let previous) = event,
      !HiddenWorkspaces.names.contains(previous)
    {
      log.notice("returning from hidden special workspace to \(previous, privacy: .public)")
      work.enqueue { [self] in
        guard asked == nil, ContinuousClock.now >= suppressSpecialReturnUntil else {
          return
        }
        do {
          let snapshot = try await aeroSpace.snapshot(fresh: true)
          guard snapshot.focusedWorkspace?.name == SpecialWorkspace.name else { return }
          _ = try await aeroSpace.run(["workspace", previous])
        } catch {
          log.error("could not leave special workspace: \(error, privacy: .public)")
        }
      }
      return
    }
    guard shown != nil else {
      if dim.isVisible {
        dim.hide()
        dimScreenFrame = nil
      }
      return
    }
    switch event {
    case .focusedWorkspaceChanged(let workspace, _):
      if workspace != shown?.workspace {
        // Another screen focused keeps them; their workspace gone from its screen puts them back
        work.enqueue { [self] in
          if await !isVisible(shown?.workspace) {
            await hide()
          } else {
            await reconcile()
          }
        }
      } else {
        work.enqueue { [self] in await reconcile() }
      }
    case .focusChanged:
      work.enqueue { [self] in await reconcile(focusChanged: true) }
      scheduleReconcileFollowUp()
    case .layoutChanged:
      work.enqueue { [self] in await reconcile() }
    case .bindingTriggered(let mode, let binding):
      if let direction = screenMoves[mode]?[binding] {
        work.enqueue { [self] in await moveShowing(toward: direction) }
      }
    default: break
    }
  }

  private func scheduleReconcileFollowUp() {
    reconcileFollowUp?.cancel()
    reconcileFollowUp = Task { [self] in
      try? await Task.sleep(for: .milliseconds(200))
      guard !Task.isCancelled, shown != nil else { return }
      work.enqueue { [self] in await reconcile(focusChanged: true) }
    }
  }

  /// Takes the special windows showing and the dimming to the screen `direction` of theirs, over
  /// its workspace, when one of them is focused; that one stays focused. With no screen that way
  /// they stay.
  private func moveShowing(toward direction: CardinalDirection) async {
    guard let showing = shown else { return }
    do {
      let snapshot = try await aeroSpace.snapshot(fresh: true)
      guard let focused = snapshot.focused, let focusedNative = focused.nativeId,
        showing.windows.contains(focusedNative)
      else { return }
      let workspaces = snapshot.workspaces
      guard let here = workspaces.first(where: { $0.name == showing.workspace }),
        let hereScreen = NSScreen.aeroSpaceMonitor(here.monitorId)
      else { return }
      let monitorIds = Array(Set(workspaces.map(\.monitorId))).sorted()
      let monitorScreens: [(id: Int, rect: CGRect)] = monitorIds.compactMap { id in
        NSScreen.aeroSpaceMonitor(id).map { (id, Self.windowServerRect($0.frame)) }
      }
      let hereRect = Self.windowServerRect(hereScreen.frame)
      guard let there = direction.screen(from: hereRect, among: monitorScreens.map(\.rect)),
        let targetMonitor = monitorScreens.first(where: { $0.rect == there })?.id,
        let workspace = workspaces.first(where: {
          $0.isVisible && $0.monitorId == targetMonitor && !HiddenWorkspaces.names.contains($0.name)
        })
      else {
        log.info("no screen \(direction.rawValue, privacy: .public) of the special workspace's")
        return
      }
      let windows = showing.windows.compactMap { native in
        snapshot.windows.first { $0.nativeId == native }
      }
      guard !windows.isEmpty else {
        shown = nil
        dim.hide()
        dimScreenFrame = nil
        return
      }
      // One step, so AeroSpace lays out once
      do {
        try await aeroSpace.run(
          all: windows.map { Self.move($0.id, to: workspace.name) } + [Self.focus(focused.id)])
      } catch {
        log.error("partial failure moving special workspace: \(error, privacy: .public)")
      }
      let after = try await aeroSpace.snapshot(fresh: true)
      let moved = showing.windows.compactMap { native in
        after.windows.first { $0.nativeId == native && $0.workspace == workspace.name }
      }
      guard !moved.isEmpty else {
        await reconcile(restoreDim: true)
        return
      }
      shown = (moved.compactMap(\.nativeId), workspace.name)
      let display = NSScreen.aeroSpaceMonitor(workspace.monitorId)
      if let display {
        dim.show(on: display)
        dimScreenFrame = display.frame
      }
      relayer()
      await place(moved, on: display)
      log.notice("moved the special workspace over \(workspace.name, privacy: .public)")
    } catch {
      log.error("could not move the special workspace: \(error, privacy: .public)")
    }
  }

  /// Notes that `app` was just asked to open something, and the workspace in use then
  private func expect(_ app: String) {
    expected.expect(app, at: Self.now())
    asked = app
    suppressSpecialReturnUntil = ContinuousClock.now + .milliseconds(1500)
    reuse?.cancel()
    work.enqueue { [self] in
      // Asked before the app was, so read ahead of the work on any window it opens
      let ws = try? await aeroSpace.snapshot().focusedWorkspace?.name
      askedOver = ws.flatMap { HiddenWorkspaces.names.contains($0) ? nil : $0 }
    }
    reuse = Task { [self] in
      try? await Task.sleep(for: Self.reuseWait)
      // An app still starting has no window yet: looked at again until the request lapses
      while !Task.isCancelled, let asked, expects(asked) {
        if let window = await focusedWindow(of: asked) {
          guard expected.take(asked, at: Self.now()) else { break }
          suppressSpecialReturnUntil = ContinuousClock.now + .milliseconds(1500)
          settle()
          work.enqueue { [self] in await take(window, new: false, over: askedOver) }
          return
        }
        try? await Task.sleep(for: Self.reuseLook)
      }
      if !Task.isCancelled { settle() }
    }
  }

  /// Ends the request: its window came
  private func settle() {
    asked = nil
    reuse?.cancel()
    reuse = nil
  }

  /// `app`'s focused window as the app says, among AeroSpace's: AeroSpace does not follow focus to
  /// a window on a workspace not shown
  private func focusedWindow(of app: String) async -> ListedWindow? {
    guard
      let pid = NSRunningApplication.runningApplications(withBundleIdentifier: app).first?
        .processIdentifier,
      let native = await Self.focusedWindow(of: pid)
    else { return nil }
    return await listed { $0.nativeId == native }
  }

  /// Off the main thread: a call into the app
  @concurrent
  private nonisolated static func focusedWindow(of pid: pid_t) async -> CGWindowID? {
    WindowElement.focused(of: pid, timeout: 0.5)
  }

  /// The window AeroSpace lists that `matching` picks
  private func listed(matching: (ListedWindow) -> Bool) async -> ListedWindow? {
    do {
      return try await aeroSpace.snapshot(fresh: true).windows.first(where: matching)
    } catch {
      log.error("could not list the windows: \(error, privacy: .public)")
      return nil
    }
  }

  /// Puts `taken` among the special windows showing, focused, showing them over `workspace` (the
  /// focused one when nil) if they are hidden. A `new` window the Dock payload holds hidden is
  /// shown once there.
  private func take(_ taken: ListedWindow, new: Bool, over workspace: String?) async {
    let window = taken.id
    defer { if new, let native = taken.nativeId { reveal(native, false) } }
    guard let native = taken.nativeId else { return }
    guard var showing = shown else {
      // Hidden in the special workspace, it shows with the others; anywhere else, it joins them
      await show(
        adding: taken.workspace == SpecialWorkspace.name ? nil : taken, focusing: window,
        over: workspace)
      return
    }
    let joins = !showing.windows.contains(native)
    var commands: [[String]] = []
    if joins {
      if !taken.isFloating { commands.append(Self.float(window)) }
      if taken.workspace != showing.workspace {
        commands.append(Self.move(window, to: showing.workspace))
      }
    }
    do {
      // One step, so AeroSpace lays out once
      try await aeroSpace.run(all: commands + [Self.focus(window)])
      if joins {
        showing.windows.append(native)
        shown = showing
        relayer()
        await place(
          [taken], from: showing.windows.count - 1, on: await screen(of: showing.workspace))
      }
    } catch {
      log.error(
        "could not show window \(window) in the special workspace: \(error, privacy: .public)")
      await reconcile(restoreDim: true)
    }
  }

  /// Seconds since boot, for ExpectedWindows
  private static func now() -> Double {
    ProcessInfo.processInfo.systemUptime
  }

  /// Brings the special windows over `target` (the focused workspace when nil), with `adding`
  /// joining them last, and `focusing` (else `adding`, else the first) focused
  private func show(
    adding: ListedWindow? = nil, focusing: UInt32? = nil, over target: String? = nil,
    waited: Int = 0
  ) async {
    var steps = Steps(waited: waited)
    do {
      let snapshot = try await aeroSpace.snapshot(fresh: true)
      var windows = snapshot.windows(on: SpecialWorkspace.name)
      if let adding, !windows.contains(where: { $0.id == adding.id }) {
        windows.append(adding)
      }
      steps.mark("list")
      guard let focus = focusing ?? adding?.id ?? windows.first?.id,
        let workspace = Self.targetWorkspace(requested: target, in: snapshot)
      else { return }
      // Float before moving so a newly added tiled window never transiently enters the tiling tree.
      // If focus transiently landed on a hidden workspace (e.g. `special`), switch back to
      // `workspace` explicitly so the monitor is never left on `special`.
      var commands =
        windows.filter { !$0.isFloating }.map { Self.float($0.id) }
        + windows.filter { $0.workspace != workspace }.map { Self.move($0.id, to: workspace) }
      if snapshot.focusedWorkspace?.name != workspace {
        commands.append(["workspace", workspace])
      }
      commands.append(Self.focus(focus))
      do {
        try await aeroSpace.run(all: commands)
      } catch {
        log.debug("partial failure showing special workspace: \(error, privacy: .public)")
      }
      steps.mark("move, float and focus \(windows.count)")
      let after = try await aeroSpace.snapshot(fresh: true)
      let wantedNatives = Set(windows.compactMap(\.nativeId))
      let present = after.windows.filter {
        guard let native = $0.nativeId else { return false }
        return wantedNatives.contains(native) && $0.workspace == workspace
      }
      guard !present.isEmpty else { return }
      shown = (present.compactMap(\.nativeId), workspace)
      let display = Self.screen(of: workspace, in: after)
      dim.show(on: display)
      dimScreenFrame = display?.frame
      relayer()
      await place(present, on: display, preserveSaved: true)
      steps.mark("place")
      log.notice("showed the special workspace: \(steps.text, privacy: .public)")
    } catch {
      log.error("could not show the special workspace: \(error, privacy: .public)")
    }
  }

  /// Resolves the visible non-hidden workspace to show special windows over.
  private static func targetWorkspace(
    requested target: String?, in snapshot: AeroSpaceSnapshot
  ) -> String? {
    if let target, !HiddenWorkspaces.names.contains(target) { return target }
    if let focused = snapshot.focusedWorkspace?.name, !HiddenWorkspaces.names.contains(focused) {
      return focused
    }
    return snapshot.visible.first(where: { !HiddenWorkspaces.names.contains($0.name) })?.name
  }

  /// Whether `workspace` is on a screen; true when AeroSpace cannot say, so nothing is put back on
  /// a guess
  private func isVisible(_ workspace: String?) async -> Bool {
    guard let workspace else { return false }
    do {
      return try await aeroSpace.snapshot(fresh: true).visible.contains { $0.name == workspace }
    } catch {
      log.error("could not read the workspaces on screen: \(error, privacy: .public)")
      return true
    }
  }

  /// Reconciles `shown` against AeroSpace's live window state: forgets closed/minimized/hidden/
  /// tiled/moved-away windows, hides `dim` when none remain, restores `dim` after restart or screen
  /// change, and auto-hides special when focus intentionally moves to a tiled window behind it.
  private func reconcile(restoreDim: Bool = false, focusChanged: Bool = false) async {
    guard var showing = shown else {
      if dim.isVisible {
        dim.hide()
        dimScreenFrame = nil
      }
      return
    }
    let snapshot: AeroSpaceSnapshot
    do {
      snapshot = try await aeroSpace.snapshot(fresh: true)
    } catch {
      log.error("could not read the windows open: \(error, privacy: .public)")
      return
    }
    if !snapshot.visible.contains(where: { $0.name == showing.workspace }) {
      if snapshot.focusedWorkspace?.name == SpecialWorkspace.name,
        asked == nil, ContinuousClock.now >= suppressSpecialReturnUntil
      {
        _ = try? await aeroSpace.run(["workspace", showing.workspace])
        return
      }
      await hide()
      return
    }
    let liveWindows = showing.windows.compactMap { native in
      snapshot.windows.first {
        $0.nativeId == native && $0.workspace == showing.workspace && $0.isFloating
      }
    }
    // If the user click-dragged a special window onto another monitor, AeroSpace rebinds it to
    // that monitor's visible workspace; follow it there with `dim` and any sibling special windows
    // instead of dropping it from `shown`.
    let visibleNames = Set(snapshot.visible.map(\.name))
    let draggedToOtherMonitor = showing.windows.compactMap { native in
      snapshot.windows.first {
        $0.nativeId == native && $0.workspace != showing.workspace && $0.isFloating
          && visibleNames.contains($0.workspace)
          && !HiddenWorkspaces.names.contains($0.workspace)
      }
    }
    if let moved = draggedToOtherMonitor.first {
      let targetWs = moved.workspace
      let siblingsToMove = liveWindows.map { Self.move($0.id, to: targetWs) }
      if !siblingsToMove.isEmpty {
        try? await aeroSpace.run(all: siblingsToMove)
      }
      let allNatives = (liveWindows + draggedToOtherMonitor).compactMap(\.nativeId)
      shown = (allNatives, targetWs)
      let display = Self.screen(of: targetWs, in: snapshot)
      if let display {
        dim.show(on: display)
        dimScreenFrame = display.frame
        if !liveWindows.isEmpty {
          await place(liveWindows, on: display)
        }
      }
      relayer()
      return
    }
    if liveWindows.isEmpty {
      for native in showing.windows { savedFrames.removeValue(forKey: native) }
      shown = nil
      dim.hide()
      dimScreenFrame = nil
      return
    }
    let removedSome = liveWindows.count != showing.windows.count
    if removedSome {
      let liveSet = Set(liveWindows.compactMap(\.nativeId))
      for native in showing.windows where !liveSet.contains(native) {
        savedFrames.removeValue(forKey: native)
      }
      showing.windows = liveWindows.compactMap(\.nativeId)
      shown = showing
    }
    let display = Self.screen(of: showing.workspace, in: snapshot)
    if restoreDim || (display != nil && display?.frame != dimScreenFrame) {
      dim.show(on: display)
      dimScreenFrame = display?.frame
      relayer()
      if !restoreDim {
        await place(liveWindows, on: display)
      }
    }
    if focusChanged, let focused = snapshot.focused, focused.workspace == showing.workspace,
      !liveWindows.contains(where: { $0.id == focused.id })
    {
      if removedSome {
        // A special window just closed and macOS fell back to a tiled window of the same app:
        // keep focus on the remaining special windows.
        _ = try? await aeroSpace.run(Self.focus(liveWindows[0].id))
      } else {
        // Focus intentionally moved to a tiled window behind special: auto-hide special so the
        // focused window and its border are not trapped behind the dim overlay.
        await hide()
      }
    }
  }

  private func hide(waited: Int = 0) async {
    guard let showing = shown else { return }
    var steps = Steps(waited: waited)
    reconcileFollowUp?.cancel()
    reconcileFollowUp = nil
    for native in showing.windows {
      if let frame = Self.currentFrame(of: native) {
        savedFrames[native] = frame
      }
    }
    shown = nil
    dim.hide()
    dimScreenFrame = nil
    do {
      let snapshot = try await aeroSpace.snapshot(fresh: true)
      let ids = showing.windows.compactMap { native in
        snapshot.windows.first {
          $0.nativeId == native && $0.workspace == showing.workspace && $0.isFloating
        }?.id
      }
      if !ids.isEmpty {
        // In one step, each move tried: a window closed meanwhile is gone, the rest still go back
        try await aeroSpace.run(all: ids.map { Self.move($0, to: SpecialWorkspace.name) })
      }
      steps.mark("move \(ids.count)")
    } catch {
      log.debug("not every special window went back: \(error, privacy: .public)")
      steps.mark("move \(showing.windows.count)")
    }
    log.notice("hid the special workspace: \(steps.text, privacy: .public)")
  }

  /// Milliseconds since `start`
  private static func ms(since start: ContinuousClock.Instant) -> Int {
    Int((ContinuousClock.now - start) / .milliseconds(1))
  }

  /// How long each step of a showing or hiding took, for the log
  private struct Steps {
    private var last = ContinuousClock.now
    private(set) var text: String

    init(waited: Int) { text = "queued \(waited) ms" }

    mutating func mark(_ step: String) {
      text += ", \(step) \(Special.ms(since: last)) ms"
      last = .now
    }
  }

  private func send() async {
    do {
      let snapshot = try await aeroSpace.snapshot(fresh: true)
      guard let focused = snapshot.focused, let focusedNative = focused.nativeId else { return }
      let id = String(focused.id)
      if var showing = shown {
        if let index = showing.windows.firstIndex(of: focusedNative) {
          // Out of the special workspace: tiled where it shows
          var remaining = showing.windows
          remaining.remove(at: index)
          var commands: [[String]] = [["layout", "--window-id", id, "tiling"]]
          if let nextNative = remaining.first,
            let nextWindow = snapshot.windows.first(where: { $0.nativeId == nextNative })
          {
            commands.append(Self.focus(nextWindow.id))
          }
          try await aeroSpace.run(all: commands)
          savedFrames.removeValue(forKey: focusedNative)
          showing.windows = remaining
          shown = showing.windows.isEmpty ? nil : showing
          if shown == nil {
            dim.hide()
            dimScreenFrame = nil
          }
          relayer()
        } else {
          // Into it, among the others showing
          var commands: [[String]] = []
          if !focused.isFloating { commands.append(Self.float(focused.id)) }
          if focused.workspace != showing.workspace {
            commands.append(Self.move(focused.id, to: showing.workspace))
          }
          commands.append(Self.focus(focused.id))
          try await aeroSpace.run(all: commands)
          showing.windows.append(focusedNative)
          shown = showing
          relayer()
          await place(
            [focused], from: showing.windows.count - 1, on: await screen(of: showing.workspace))
        }
      } else {
        // Into it, and the special workspace shows with it
        await show(adding: focused)
      }
    } catch {
      log.error("could not send the window to the special workspace: \(error, privacy: .public)")
    }
  }

  /// The command that moves `window` to `workspace`
  private static func move(_ window: UInt32, to workspace: String) -> [String] {
    ["move-node-to-workspace", "--window-id", String(window), "--", workspace]
  }

  private static func float(_ window: UInt32) -> [String] {
    ["layout", "--window-id", String(window), "floating"]
  }

  private static func focus(_ window: UInt32) -> [String] {
    ["focus", "--window-id", String(window)]
  }

  /// The screen `workspace` is on, or is assigned to while hidden
  private func screen(of workspace: String) async -> NSScreen? {
    do {
      return Self.screen(of: workspace, in: try await aeroSpace.snapshot())
    } catch {
      log.error("could not read the workspaces' screens: \(error, privacy: .public)")
      return nil
    }
  }

  /// The screen `workspace` is on in `snapshot`, or is assigned to while hidden
  private static func screen(of workspace: String, in snapshot: AeroSpaceSnapshot) -> NSScreen? {
    snapshot.workspaces.first { $0.name == workspace }.flatMap {
      NSScreen.aeroSpaceMonitor($0.monitorId)
    }
  }

  /// Gives `windows` their frames on `screen`, the first as the `from`th. When `preserveSaved` is
  /// true, any window previously dragged/resized by the user keeps its saved frame (clamped to
  /// `screen`'s visible area) instead of snapping back to center.
  private func place(
    _ windows: [ListedWindow], from first: Int = 0, on screen: NSScreen?,
    preserveSaved: Bool = false
  ) async {
    guard let screen else { return }
    let visible = Self.windowServerRect(screen.visibleFrame)
    let frames = windows.enumerated().map { offset, window -> (ListedWindow, CGRect) in
      if preserveSaved, let native = window.nativeId, let saved = savedFrames[native] {
        return (window, Self.clamp(saved, inside: visible))
      }
      return (window, SpecialWorkspace.frame(index: first + offset, in: visible))
    }
    await Self.setFrames(frames)
  }

  /// Current window-server frame of `window`, if mostly on-screen (skips corner-parked windows so
  /// a workspace switch never overwrites `savedFrames` with AeroSpace's hide corner).
  private static func currentFrame(of window: CGWindowID) -> CGRect? {
    guard
      let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, window) as? [[String: Any]],
      let first = info.first,
      let bounds = first[kCGWindowBounds as String] as? NSDictionary,
      let rect = CGRect(dictionaryRepresentation: bounds),
      rect.width > 50, rect.height > 50, Self.isMostlyOnScreen(rect)
    else { return nil }
    return rect
  }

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

  /// Clamps `frame` so it stays comfortably inside `visible` (in window-server coordinates).
  private static func clamp(_ frame: CGRect, inside visible: CGRect) -> CGRect {
    let width = min(frame.width, visible.width)
    let height = min(frame.height, visible.height)
    let x = min(max(frame.minX, visible.minX), max(visible.minX, visible.maxX - width))
    let y = min(max(frame.minY, visible.minY), max(visible.minY, visible.maxY - height))
    return CGRect(x: x, y: y, width: width, height: height)
  }

  /// Off the main thread: each frame is a call into the window's app
  @concurrent
  private nonisolated static func setFrames(_ frames: [(ListedWindow, CGRect)]) async {
    for (window, frame) in frames {
      guard let native = window.nativeId,
        let element = WindowElement.of(native, pid: window.pid, timeout: 0.5)
      else { continue }
      WindowElement.setFrame(element, frame)
    }
  }

  /// `rect`, in AppKit's screen coordinates, in the window server's (y down from the primary
  /// screen's top)
  private static func windowServerRect(_ rect: NSRect) -> CGRect {
    let primaryHeight = CGDisplayBounds(CGMainDisplayID()).height
    return CGRect(
      x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
  }

  private static func bootSessionUUID() -> String {
    var size = 0
    guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 0 else { return "" }
    var uuid = [CChar](repeating: 0, count: size)
    guard sysctlbyname("kern.bootsessionuuid", &uuid, &size, nil, 0) == 0 else { return "" }
    return String(decoding: uuid.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
  }

  private func save() {
    if let shown {
      UserDefaults.standard.set(
        [
          "boot": Self.bootSessionUUID(),
          "windows": shown.windows.map { Int($0) },
          "workspace": shown.workspace,
        ],
        forKey: Self.shownKey)
    } else {
      UserDefaults.standard.removeObject(forKey: Self.shownKey)
    }
  }
}

/// The dimming behind the special windows: one borderless window over a screen, between the tiled
/// windows and the floating ones, fading in and out quickly with a strong ease-out
private final class Dim {
  private static let opacity = 0.35
  private static let fade: TimeInterval = 0.1
  private static let easeOut = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)

  private var window: NSWindow?
  /// Monotonic counter so a cancelled fade-out's completion never orders out a newer `show()`.
  private var generation = 0
  var isVisible: Bool { window?.isVisible == true }

  func show(on screen: NSScreen?) {
    guard let screen else { return }
    generation += 1
    let window = self.window ?? Self.make()
    self.window = window
    window.setFrame(screen.frame, display: false)
    let wasVisible = window.isVisible && window.alphaValue > 0.5
    if !wasVisible { window.alphaValue = 0 }
    window.orderFrontRegardless()
    // Under the floating windows (sublevel 0), over the tiled ones Layers sinks
    SkyLight.shared?.setSubLevel(-1, of: CGWindowID(window.windowNumber))
    NSAnimationContext.runAnimationGroup { context in
      context.duration = Self.fade
      context.timingFunction = Self.easeOut
      window.animator().alphaValue = 1
    }
  }

  func hide() {
    guard let window else { return }
    generation += 1
    let gen = generation
    NSAnimationContext.runAnimationGroup { context in
      context.duration = Self.fade
      context.timingFunction = Self.easeOut
      window.animator().alphaValue = 0
    } completionHandler: { [weak self] in
      // Called on the main thread. Shown again meanwhile: the new fade-in owns it
      MainActor.assumeIsolated {
        guard let self, self.generation == gen else { return }
        window.orderOut(nil)
      }
    }
    // Safety net: AppKit can drop completionHandler across display sleep/reconfigure, leaving the
    // full-screen dim stranded over the desktop under the bar.
    Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(250))
      guard let self, self.generation == gen, window.isVisible else { return }
      window.alphaValue = 0
      window.orderOut(nil)
    }
  }

  private static func make() -> NSWindow {
    let window = NSWindow(
      contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
    window.isOpaque = false
    window.hasShadow = false
    window.ignoresMouseEvents = true
    window.backgroundColor = NSColor.black.withAlphaComponent(opacity)
    window.level = .normal
    window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
    window.isReleasedWhenClosed = false
    return window
  }
}
