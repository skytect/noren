// The special workspace (NorenCore/SpecialWorkspace), Hyprland's scratchpad: `noren special`
// brings the windows of the AeroSpace workspace "special" over the focused workspace, floating,
// centred on the screen under the pointer, the first focused, with the rest of the screen dimmed;
// again, the workspace they show on leaving its screen, or closing the last of them puts them
// back; focusing another screen leaves them showing. `noren special
// send` puts the focused window in it and shows the special workspace with it, or, for one of the
// special windows showing, takes it back out, tiled where it is.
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

  private let log = Logger(subsystem: "local.noren", category: "special")
  private let aeroSpace: AeroSpaceClient
  private let dim = Dim()
  /// The special windows showing (AeroSpace's ids) and the workspace they show on
  private var shown: (windows: [UInt32], workspace: String)? {
    didSet { save() }
  }
  /// The latest request or event worked on; each waits for the one before
  private var working: Task<Void, Never>?

  init(aeroSpace: AeroSpaceClient) {
    self.aeroSpace = aeroSpace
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
    case .toggleSpecial: next { [self] in shown == nil ? await show() : await hide() }
    case .sendToSpecial: next { [self] in await send() }
    case .togglePin, .toggleHints, .toggleOverview, .stepWorkspace, .expectWindow: break
    }
  }

  func handle(_ event: AeroSpaceEvent) {
    guard shown != nil else { return }
    switch event {
    case .focusedWorkspaceChanged(let workspace, _) where workspace != shown?.workspace:
      // Another screen focused keeps them; their workspace gone from its screen puts them back
      next { [self] in if await !isVisible(shown?.workspace) { await hide() } }
    case .focusChanged:
      // A window closing moves the focus: the last special window closed ends the showing
      next { [self] in await forgetClosed() }
    default: break
    }
  }

  private func next(_ work: @escaping () async -> Void) {
    working = Task { [previous = working] in
      await previous?.value
      await work()
    }
  }

  /// Brings the special windows over the focused workspace, with `adding` (already on it) joining
  /// them last and focused
  private func show(adding: ListedWindow? = nil) async {
    do {
      let special = try await aeroSpace.run(
        [
          "list-windows", "--workspace", SpecialWorkspace.name, "--json", "--format",
          ListedWindow.format,
        ], as: [ListedWindow].self)
      let windows = special + (adding.map { [$0] } ?? [])
      guard let focus = adding ?? windows.first else { return }
      let workspace = try await focusedWorkspace()
      for window in special {
        try await move(window.id, to: workspace)
      }
      for window in windows {
        _ = try await aeroSpace.run(["layout", "--window-id", String(window.id), "floating"])
      }
      shown = (windows.map(\.id), workspace)
      await place(windows)
      _ = try await aeroSpace.run(["focus", "--window-id", String(focus.id)])
      dim.show(on: Self.screenUnderPointer())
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

  private func hide() async {
    guard let showing = shown else { return }
    shown = nil
    dim.hide()
    for window in showing.windows {
      // A window closed meanwhile is gone; the rest still go back
      try? await move(window, to: SpecialWorkspace.name)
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
          await place([focused], from: showing.windows.count - 1)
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

  /// Gives `windows` their frames on the screen under the pointer, the first as the `from`th
  private func place(_ windows: [ListedWindow], from first: Int = 0) async {
    let visible = Self.visibleArea(of: Self.screenUnderPointer())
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

  private static func screenUnderPointer() -> NSScreen? {
    let pointer = NSEvent.mouseLocation
    return NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main
  }

  /// `screen`'s free area in the window server's coordinates (y down from the primary screen's top)
  private static func visibleArea(of screen: NSScreen?) -> CGRect {
    guard let screen else { return .zero }
    let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
    let visible = screen.visibleFrame
    return CGRect(
      x: visible.minX, y: primaryHeight - visible.maxY, width: visible.width,
      height: visible.height)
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
