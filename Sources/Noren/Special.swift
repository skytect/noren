// The special workspace (NorenCore/SpecialWorkspace), Hyprland's scratchpad: `noren special`
// brings the windows of the AeroSpace workspace "special" over the focused workspace, floating,
// centred on its screen, the first focused, with the rest of the screen dimmed; again, the
// workspace they show on leaving its screen, or closing the last of them puts them back; focusing
// another screen leaves them showing. A key AeroSpace's config binds to move the focused window to
// another screen (AeroSpaceConfigFacts.screenMoves), pressed on one of them, takes them all and
// the dimming to the screen that way (CardinalDirection, as AeroSpace picks it), over its
// workspace; AeroSpace's own `move` fails on a floating window, so the two never both move it.
// `noren special send` puts the focused window in it and shows the special workspace with it, or,
// for one of the special windows showing, takes it back out, tiled where it is.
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
// and the dimming goes unseen behind them). The windows showing are kept in the user defaults, so a
// noren that restarts meanwhile can still put them back.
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
  /// The app `noren special open` asked, until its window comes or the request lapses
  private var expected = ExpectedWindows()
  /// That app, until its window comes or the request lapses
  private var asked: String?
  /// The workspace focused when it was asked, which its window shows over
  private var askedOver: String?
  /// Takes the app's focused window once reuseWait passes without a new one
  private var reuse: Task<Void, Never>?
  /// The special windows showing (AeroSpace's ids) and the workspace they show on
  private var shown: (windows: [UInt32], workspace: String)? {
    didSet { save() }
  }
  /// The latest request or event worked on; each waits for the one before
  private var working: Task<Void, Never>?
  /// The way each binding sends the focused window to another screen, by mode (AeroSpace's config)
  private var screenMoves: [String: [String: CardinalDirection]] = [:]

  init(aeroSpace: AeroSpaceClient, show: @escaping (CGWindowID, Bool) -> Void) {
    self.aeroSpace = aeroSpace
    reveal = show
  }

  /// Whether `app`'s next window is the special workspace's (Dwindle leaves it be)
  func expects(_ app: String) -> Bool {
    expected.expects(app, at: Self.now())
  }

  func start() {
    if let saved = UserDefaults.standard.dictionary(forKey: Self.shownKey),
      let windows = saved["windows"] as? [Int], let workspace = saved["workspace"] as? String
    {
      shown = (windows.map { UInt32($0) }, workspace)
    }
  }

  func handle(_ request: Request) {
    switch request {
    case .toggleSpecial:
      let asked = ContinuousClock.now
      next { [self] in
        let waited = Self.ms(since: asked)
        shown == nil ? await show(waited: waited) : await hide(waited: waited)
      }
    case .sendToSpecial: next { [self] in await send() }
    case .expectSpecialWindow(let app): expect(app)
    case .togglePin, .toggleHints, .toggleOverview, .stepWorkspace, .expectWindow, .notes: break
    }
  }

  func handle(_ event: AeroSpaceEvent) {
    if event == .connected {
      // AeroSpace's config may have changed while it was away
      next { [self] in await readScreenMoves() }
    }
    if let asked {
      switch event {
      case .windowDetected(let window, _, let app, _)
      where app == asked && expected.take(asked, at: Self.now()):
        settle()
        next { [self] in
          if let taken = await listed(matching: { $0.id == window }) {
            await take(taken, new: true, over: askedOver)
          }
        }
        return
      case .focusChanged(let window?, let workspace)
      where workspace == SpecialWorkspace.name && expected.take(asked, at: Self.now()):
        // A hidden special window focused while the app is asked: it shows the thing there
        settle()
        next { [self] in
          if let taken = await listed(matching: { $0.id == window }) {
            await take(taken, new: false, over: askedOver)
          }
        }
        return
      default: break
      }
    }
    guard shown != nil else { return }
    switch event {
    case .focusedWorkspaceChanged(let workspace, _) where workspace != shown?.workspace:
      // Another screen focused keeps them; their workspace gone from its screen puts them back
      next { [self] in if await !isVisible(shown?.workspace) { await hide() } }
    case .focusChanged:
      // A window closing moves the focus: the last special window closed ends the showing
      next { [self] in await forgetClosed() }
    case .bindingTriggered(let mode, let binding):
      if let direction = screenMoves[mode]?[binding] {
        next { [self] in await moveShowing(toward: direction) }
      }
    default: break
    }
  }

  private func readScreenMoves() async {
    do {
      screenMoves = try await aeroSpace.configFacts().screenMoves
    } catch {
      Problems.report("special could not read AeroSpace's move bindings: \(error)")
    }
  }

  /// Takes the special windows showing and the dimming to the screen `direction` of theirs, over
  /// its workspace, when one of them is focused; that one stays focused. With no screen that way
  /// they stay.
  private func moveShowing(toward direction: CardinalDirection) async {
    guard let showing = shown else { return }
    do {
      guard
        let focused = UInt32(
          try await aeroSpace.run(["list-windows", "--focused", "--format", "%{window-id}"])
            .trimmingCharacters(in: .whitespacesAndNewlines)),
        showing.windows.contains(focused)
      else { return }
      let workspaces = try await listedWorkspaces()
      let screens = NSScreen.screens.map { Self.windowServerRect($0.frame) }
      guard let here = workspaces.first(where: { $0.name == showing.workspace }),
        screens.indices.contains(here.monitorId - 1)
      else { return }
      guard let there = direction.screen(from: screens[here.monitorId - 1], among: screens) else {
        log.info("no screen \(direction.rawValue, privacy: .public) of the special workspace's")
        return
      }
      guard let index = screens.firstIndex(of: there),
        let workspace = workspaces.first(where: { $0.isVisible && $0.monitorId == index + 1 })
      else { return }
      for window in showing.windows { try await move(window, to: workspace.name) }
      shown = (showing.windows, workspace.name)
      let listed = try await aeroSpace.run(
        ["list-windows", "--workspace", workspace.name, "--json", "--format", ListedWindow.format],
        as: [ListedWindow].self)
      let display = NSScreen.aeroSpaceMonitor(workspace.monitorId)
      await place(showing.windows.compactMap { id in listed.first { $0.id == id } }, on: display)
      _ = try await aeroSpace.run(["focus", "--window-id", String(focused)])
      dim.show(on: display)
      log.notice("moved the special workspace over \(workspace.name, privacy: .public)")
    } catch {
      log.error("could not move the special workspace: \(error, privacy: .public)")
    }
  }

  /// Notes that `app` was just asked to open something, and the workspace in use then
  private func expect(_ app: String) {
    expected.expect(app, at: Self.now())
    asked = app
    reuse?.cancel()
    next { [self] in
      // Asked before the app was, so read ahead of the work on any window it opens
      askedOver = try? await focusedWorkspace()
    }
    reuse = Task { [self] in
      try? await Task.sleep(for: Self.reuseWait)
      // An app still starting has no window yet: looked at again until the request lapses
      while !Task.isCancelled, let asked, expects(asked) {
        if let window = await focusedWindow(of: asked) {
          guard expected.take(asked, at: Self.now()) else { break }
          settle()
          next { [self] in await take(window, new: false, over: askedOver) }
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
      return try await aeroSpace.run(
        ["list-windows", "--all", "--json", "--format", ListedWindow.format],
        as: [ListedWindow].self
      ).first(where: matching)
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
    guard var showing = shown else {
      // Hidden in the special workspace, it shows with the others; anywhere else, it joins them
      await show(
        adding: taken.workspace == SpecialWorkspace.name ? nil : taken, focusing: window,
        over: workspace)
      return
    }
    do {
      if !showing.windows.contains(window) {
        if taken.workspace != showing.workspace { try await move(window, to: showing.workspace) }
        _ = try await aeroSpace.run(["layout", "--window-id", String(window), "floating"])
        showing.windows.append(window)
        shown = showing
        await place(
          [taken], from: showing.windows.count - 1, on: await screen(of: showing.workspace))
      }
      _ = try await aeroSpace.run(["focus", "--window-id", String(window)])
    } catch {
      log.error(
        "could not show window \(window) in the special workspace: \(error, privacy: .public)")
    }
  }

  /// Seconds since boot, for ExpectedWindows
  private static func now() -> Double {
    ProcessInfo.processInfo.systemUptime
  }

  private func next(_ work: @escaping () async -> Void) {
    working = Task { [previous = working] in
      await previous?.value
      await work()
    }
  }

  /// Brings the special windows over `target` (the focused workspace when nil), with `adding`
  /// joining them last, and `focusing` (else `adding`, else the first) focused
  private func show(
    adding: ListedWindow? = nil, focusing: UInt32? = nil, over target: String? = nil,
    waited: Int = 0
  )
    async
  {
    var steps = Steps(waited: waited)
    defer { log.notice("showed the special workspace: \(steps.text, privacy: .public)") }
    do {
      let special = try await aeroSpace.run(
        [
          "list-windows", "--workspace", SpecialWorkspace.name, "--json", "--format",
          ListedWindow.format,
        ], as: [ListedWindow].self)
      let windows = special + (adding.map { [$0] } ?? [])
      steps.mark("list")
      guard let focus = focusing ?? adding?.id ?? windows.first?.id else { return }
      // The app's focus may have gone to the hidden special workspace meanwhile
      let workspace: String
      if let target { workspace = target } else { workspace = try await focusedWorkspace() }
      steps.mark("workspace")
      for window in windows where window.workspace != workspace {
        try await move(window.id, to: workspace)
      }
      steps.mark("move \(windows.count)")
      for window in windows {
        _ = try await aeroSpace.run(["layout", "--window-id", String(window.id), "floating"])
      }
      steps.mark("float")
      shown = (windows.map(\.id), workspace)
      let display = await screen(of: workspace)
      await place(windows, on: display)
      steps.mark("place")
      _ = try await aeroSpace.run(["focus", "--window-id", String(focus)])
      steps.mark("focus")
      dim.show(on: display)
    } catch {
      log.error("could not show the special workspace: \(error, privacy: .public)")
    }
  }

  /// Whether `workspace` is on a screen; true when AeroSpace cannot say, so nothing is put back on
  /// a guess
  private func isVisible(_ workspace: String?) async -> Bool {
    guard let workspace else { return false }
    do {
      return try await aeroSpace.run(["list-workspaces", "--monitor", "all", "--visible"])
        .split(whereSeparator: \.isNewline).contains { $0 == workspace }
    } catch {
      log.error("could not read the workspaces on screen: \(error, privacy: .public)")
      return true
    }
  }

  /// Forgets the special windows showing that closed, and ends the showing when none is left
  private func forgetClosed() async {
    guard var showing = shown else { return }
    do {
      let open = Set(
        try await aeroSpace.run(["list-windows", "--all", "--format", "%{window-id}"])
          .split(whereSeparator: \.isNewline).compactMap { UInt32($0) })
      showing.windows.removeAll { !open.contains($0) }
    } catch {
      log.error("could not read the windows open: \(error, privacy: .public)")
      return
    }
    guard showing.windows.count != shown?.windows.count else { return }
    shown = showing.windows.isEmpty ? nil : showing
    if shown == nil { dim.hide() }
  }

  private func hide(waited: Int = 0) async {
    guard let showing = shown else { return }
    var steps = Steps(waited: waited)
    shown = nil
    dim.hide()
    for window in showing.windows {
      // A window closed meanwhile is gone; the rest still go back
      try? await move(window, to: SpecialWorkspace.name)
    }
    steps.mark("move \(showing.windows.count)")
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
    let focused: ListedWindow
    do {
      guard
        let window = try await aeroSpace.run(
          ["list-windows", "--focused", "--json", "--format", ListedWindow.format],
          as: [ListedWindow].self
        ).first
      else { return }
      focused = window
      let id = String(focused.id)
      if var showing = shown {
        if let index = showing.windows.firstIndex(of: focused.id) {
          // Out of the special workspace: tiled where it shows
          showing.windows.remove(at: index)
          shown = showing.windows.isEmpty ? nil : showing
          if shown == nil { dim.hide() }
          _ = try await aeroSpace.run(["layout", "--window-id", id, "tiling"])
        } else {
          // Into it, among the others showing
          _ = try await aeroSpace.run(["layout", "--window-id", id, "floating"])
          showing.windows.append(focused.id)
          shown = showing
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

  private func focusedWorkspace() async throws -> String {
    try await aeroSpace.run(["list-workspaces", "--focused"]).trimmingCharacters(
      in: .whitespacesAndNewlines)
  }

  private func move(_ window: UInt32, to workspace: String) async throws {
    _ = try await aeroSpace.run([
      "move-node-to-workspace", "--window-id", String(window), "--", workspace,
    ])
  }

  /// The workspaces on the screens and those assigned to one
  private func listedWorkspaces() async throws -> [ListedWorkspace] {
    try await aeroSpace.run(
      ["list-workspaces", "--monitor", "all", "--json", "--format", ListedWorkspace.format],
      as: [ListedWorkspace].self)
  }

  /// The screen `workspace` is on, or is assigned to while hidden
  private func screen(of workspace: String) async -> NSScreen? {
    do {
      return try await listedWorkspaces().first { $0.name == workspace }
        .flatMap { NSScreen.aeroSpaceMonitor($0.monitorId) }
    } catch {
      log.error("could not read the workspaces' screens: \(error, privacy: .public)")
      return nil
    }
  }

  /// Gives `windows` their frames on `screen`, the first as the `from`th
  private func place(_ windows: [ListedWindow], from first: Int = 0, on screen: NSScreen?) async {
    guard let screen else { return }
    let visible = Self.windowServerRect(screen.visibleFrame)
    let frames = windows.enumerated().map { offset, window in
      (window, SpecialWorkspace.frame(index: first + offset, in: visible))
    }
    await Self.setFrames(frames)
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
    let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
    return CGRect(
      x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
  }

  private func save() {
    if let shown {
      UserDefaults.standard.set(
        ["windows": shown.windows.map { Int($0) }, "workspace": shown.workspace],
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

  func show(on screen: NSScreen?) {
    guard let screen else { return }
    let window = self.window ?? Self.make()
    self.window = window
    window.setFrame(screen.frame, display: false)
    window.alphaValue = 0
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
    NSAnimationContext.runAnimationGroup { context in
      context.duration = Self.fade
      context.timingFunction = Self.easeOut
      window.animator().alphaValue = 0
    } completionHandler: {
      // Called on the main thread. Shown again meanwhile: the new fade-in owns it
      MainActor.assumeIsolated {
        if window.alphaValue == 0 { window.orderOut(nil) }
      }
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
