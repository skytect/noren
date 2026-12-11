// The overview: every workspace with windows (NorenCore's OverviewWorkspaces), each a tile of the
// focused screen's shape holding a picture of each of its windows, laid out by OverviewLayout. A
// three-finger swipe up opens it (SwipeGesture, through the strip, which reads the trackpads), as
// does `noren overview`. A click on a tile, or typing its workspace's name, goes there; a swipe
// down, Escape, a click outside the tiles, a workspace switch or `noren overview` again takes it
// away. Like the hints, it is a panel that takes the keys without making noren the active app;
// taken away with no workspace chosen, focus goes back to the window that had it.
//
// A window on a workspace out of sight sits in AeroSpace's corner of the screen, all but a sliver
// of it off the screen, yet the window server still has all of it: ScreenCaptureKit captures it
// whole (Screen Recording), as it does a window on screen. Listing the windows to capture takes
// about 140 ms and the captures about 20 ms each, all at once, so the tiles show at once, each
// window as its app's icon or as it was the last time the overview was open, and each picture
// takes its place as it comes. Without Screen Recording, the icons stay.
//
// It opens many times a day, so the only motion is a short fade in and out, and a picture fading
// over its icon as it comes.
import AppKit
import NorenCore
import ScreenCaptureKit
import os

final class Overview: Part {
  /// Around the tiles, from the screen's edges
  private static let margin: CGFloat = 48
  private static let tileGap: CGFloat = 32
  private static let fadeIn: TimeInterval = 0.12
  private static let fadeOut: TimeInterval = 0.1
  /// After a name that begins a longer one, the wait for another key
  private static let typeAhead = Duration.milliseconds(500)
  private static let escape: UInt16 = 53
  private static let returnKeys: Set<UInt16> = [36, 76]

  private let log = Logger(subsystem: "local.noren", category: "overview")
  private let aeroSpace: AeroSpaceClient
  private var panel: OverviewPanel?
  private var workspaces = OverviewWorkspaces(workspaces: [])
  /// Lists the windows, shows the tiles and captures the windows
  private var opening: Task<Void, Never>?
  /// The keys typed toward a workspace's name
  private var typed = ""
  /// Waits for another key after a name that begins a longer one
  private var typing: Task<Void, Never>?
  /// The window focused when the overview opened (AeroSpace's id)
  private var focusedBefore: UInt32?
  private var clicks: Any?
  /// Each window's last picture, by the window server's id, shown until a new one comes
  private var pictures: [CGWindowID: CGImage] = [:]

  init(aeroSpace: AeroSpaceClient) {
    self.aeroSpace = aeroSpace
  }

  private var isOpen: Bool { opening != nil || panel != nil }

  func handle(_ request: Request) {
    guard request == .toggleOverview else { return }
    if isOpen { close(refocus: true) } else { open() }
  }

  func handle(_ event: AeroSpaceEvent) {
    if case .focusedWorkspaceChanged = event { close(refocus: false) }
  }

  /// Follows a vertical three-finger swipe: up opens the overview, down takes it away.
  func swiped(up: Bool) {
    if up, !isOpen { open() }
    if !up, isOpen { close(refocus: true) }
  }

  private func open() {
    opening = Task { [self] in
      let listed: [ListedWorkspace]
      let windows: [ListedWindow]
      let focused: UInt32?
      do {
        let snapshot = try await aeroSpace.snapshot()
        listed = snapshot.workspaces
        windows = snapshot.windows
        focused = snapshot.focusedId
      } catch {
        log.error("could not list the workspaces: \(error, privacy: .public)")
        if !Task.isCancelled { opening = nil }
        return
      }
      guard !Task.isCancelled else { return }
      focusedBefore = focused
      workspaces = OverviewWorkspaces(listed: listed, windows: windows)
      let focusedMonitor = listed.first(where: \.isFocused)?.monitorId ?? 1
      guard !workspaces.workspaces.isEmpty,
        let screen = NSScreen.aeroSpaceMonitor(focusedMonitor) ?? NSScreen.main
      else {
        opening = nil
        return
      }
      let view = present(on: screen)
      await capture(into: view)
      if !Task.isCancelled { opening = nil }
    }
  }

  /// Shows the tiles on `screen`, each window as its last picture or its app's icon.
  private func present(on screen: NSScreen) -> OverviewView {
    let frame = screen.frame
    let area = CGSize(width: frame.width - 2 * Self.margin, height: frame.height - 2 * Self.margin)
    let aspect = Double(frame.width / frame.height)
    let tiles = OverviewLayout.pack(
      Array(repeating: aspect, count: workspaces.workspaces.count), in: area, gap: Self.tileGap)
    let windowIds = Set(workspaces.workspaces.flatMap(\.windows).compactMap(\.nativeId))
    pictures = pictures.filter { windowIds.contains($0.key) }
    let frames = WindowFrames.of(Array(windowIds))
    let view = OverviewView(frame: NSRect(origin: .zero, size: frame.size))
    for (workspace, tile) in zip(workspaces.workspaces, tiles) {
      view.addTile(
        workspace, at: tile.offsetBy(dx: Self.margin, dy: Self.margin), screenAspect: aspect,
        frames: frames, pictures: pictures)
    }
    view.chosen = { [unowned self] in choose($0) }
    view.dismissed = { [unowned self] in close(refocus: true) }

    let panel = OverviewPanel(
      contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    panel.isReleasedWhenClosed = false
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.level = .popUpMenu
    panel.acceptsMouseMovedEvents = true
    panel.collectionBehavior = [
      .canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary,
    ]
    let glass = NSVisualEffectView(frame: NSRect(origin: .zero, size: frame.size))
    glass.material = .fullScreenUI
    glass.blendingMode = .behindWindow
    glass.state = .active
    glass.appearance = NSAppearance(named: .darkAqua)
    glass.addSubview(view)
    panel.contentView = glass
    panel.typed = { [unowned self] in typed($0) }
    panel.setFrame(frame, display: false)
    panel.alphaValue = 0
    panel.orderFrontRegardless()
    panel.makeKey()
    NSAnimationContext.runAnimationGroup { context in
      context.duration = Self.fadeIn
      context.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
      panel.animator().alphaValue = 1
    }
    self.panel = panel
    // A click on another screen
    clicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) {
      [unowned self] _ in
      MainActor.assumeIsolated { close(refocus: false) }
    }
    return view
  }

  private var captureTasks: [Task<Void, Never>] = []

  /// Captures every window in the overview at the size it is shown, each picture shown as it
  /// comes.
  private func capture(into view: OverviewView) async {
    let sizes = view.pictureSizes
    let content: SCShareableContent
    do {
      content = try await SCShareableContent.excludingDesktopWindows(
        false, onScreenWindowsOnly: false)
    } catch {
      log.notice("the overview shows icons: \(error, privacy: .public)")
      return
    }
    guard !Task.isCancelled else { return }
    for task in captureTasks { task.cancel() }
    captureTasks.removeAll()
    for window in content.windows {
      let windowID = window.windowID
      guard let size = sizes[windowID] else { continue }
      let configuration = SCStreamConfiguration()
      configuration.width = Int(size.width.rounded(.up))
      configuration.height = Int(size.height.rounded(.up))
      configuration.showsCursor = false
      let filter = SCContentFilter(desktopIndependentWindow: window)
      let task = Task { [self, log] in
        do {
          let picture = try await SCScreenshotManager.captureImage(
            contentFilter: filter, configuration: configuration)
          guard !Task.isCancelled, let panel = self.panel, view.window === panel else { return }
          self.pictures[windowID] = picture
          view.show(picture, for: windowID)
        } catch {
          if !Task.isCancelled {
            log.error("could not capture window \(windowID): \(error, privacy: .public)")
          }
        }
      }
      captureTasks.append(task)
    }
  }

  private func typed(_ event: NSEvent) {
    if event.keyCode == Self.escape {
      close(refocus: true)
      return
    }
    if Self.returnKeys.contains(event.keyCode) {
      if case .unlessMore(let name) = workspaces.match(typed) { choose(name) }
      return
    }
    guard let key = event.charactersIgnoringModifiers, !key.isEmpty else { return }
    typing?.cancel()
    typed += key
    // Keys that lead nowhere start the name afresh
    if workspaces.match(typed) == .none { typed = key }
    switch workspaces.match(typed) {
    case .only(let name):
      choose(name)
    case .unlessMore(let name):
      typing = Task { [self] in
        try? await Task.sleep(for: Self.typeAhead)
        if !Task.isCancelled { choose(name) }
      }
    case .more:
      break
    case .none:
      typed = ""
    }
  }

  /// Goes to the workspace `name`.
  private func choose(_ name: String) {
    let isFocused = workspaces.workspaces.first { $0.name == name }?.isFocused ?? false
    // The focused one is left as it is: `workspace` may go back to the one before
    close(refocus: isFocused)
    if isFocused { return }
    Task { [aeroSpace, log] in
      do {
        _ = try await aeroSpace.run(["workspace", name])
      } catch {
        log.error(
          "could not switch to workspace \(name, privacy: .public): \(error, privacy: .public)")
      }
    }
  }

  private func close(refocus: Bool) {
    opening?.cancel()
    opening = nil
    for task in captureTasks { task.cancel() }
    captureTasks.removeAll()
    typing?.cancel()
    typing = nil
    typed = ""
    if let clicks { NSEvent.removeMonitor(clicks) }
    clicks = nil
    if let panel {
      self.panel = nil
      // Stop accepting keys and clicks immediately so the 100ms fade-out never fires late switches
      panel.typed = nil
      panel.ignoresMouseEvents = true
      panel.resignKey()
      if let view = panel.contentView as? OverviewView {
        view.chosen = nil
        view.dismissed = nil
      }
      Task {
        await NSAnimationContext.runAnimationGroup { context in
          context.duration = Self.fadeOut
          panel.animator().alphaValue = 0
        }
        panel.orderOut(nil)
      }
    }
    if refocus, let focusedBefore {
      Task { [aeroSpace, log] in
        do {
          _ = try await aeroSpace.run(["focus", "--window-id", String(focusedBefore)])
        } catch {
          log.error("could not focus window \(focusedBefore): \(error, privacy: .public)")
        }
      }
    }
    focusedBefore = nil
  }
}

/// The overview's panel: takes the keys typed while it is up, without activating noren.
private final class OverviewPanel: NSPanel {
  var typed: ((NSEvent) -> Void)?

  override var canBecomeKey: Bool { true }

  override func keyDown(with event: NSEvent) {
    typed?(event)
  }
}
