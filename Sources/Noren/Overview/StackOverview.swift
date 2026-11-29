// The niri mode's overview: while the World has it open (four fingers, the toggle-overview key, or
// `noren overview`), the World shows every display's workspace stack zoomed out, the real windows
// scaled by the Dock (OverviewZoom and Layout/Overview.swift in NorenCore have the geometry). This
// part puts a clear panel over each display that takes what the windows would: a click on a
// workspace away from its windows goes to that workspace and closes the overview, as Escape
// closes it, and scrolling moves through the workspaces and along their columns
// (OverviewScroll). The panels take the keys without making noren the active app, so focus stays
// where it was until a click moves it. Pressing on a window, to focus or drag it, is the Drag
// part's: its event tap sees the press before any panel.
//
// Scrolling is read from the panels' scroll events, not from the trackpads' raw frames (Trackpads):
// AppKit has already told two fingers scrolling from a pinch or a rest, turned them for natural
// scrolling as the person set it, given each its phase, and sends a mouse wheel the same way; and
// only the overview's panels receive them, so scrolling outside it stays the apps'.
import AppKit
import NorenCore
import QuartzCore

final class StackOverview: Part {
  private static let escape: UInt16 = 53

  private let world: World
  private var panels: [ClickPanel] = []
  private var scroll = OverviewScroll()

  init(world: World) {
    self.world = world
  }

  func start() {
    world.onRevision { [unowned self] model in
      if model.overviewShown != !panels.isEmpty {
        model.overviewShown ? open() : close()
      }
    }
  }

  private func open() {
    for screen in NSScreen.screens {
      let panel = ClickPanel(
        contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered, defer: false)
      panel.level = .popUpMenu
      panel.isOpaque = false
      // All but clear: a panel's clear pixels let clicks through
      panel.backgroundColor = NSColor(white: 0, alpha: 0.001)
      panel.hasShadow = false
      panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
      panel.clicked = { [unowned self] in clicked(at: $0) }
      panel.typed = { [unowned self] in
        if $0.keyCode == Self.escape { world.send(.toggleOverview) }
      }
      panel.scrolled = { [unowned self] in scrolled($0) }
      panel.setFrame(screen.frame, display: false)
      panel.orderFrontRegardless()
      panels.append(panel)
    }
    panels.first?.makeKey()
  }

  private func close() {
    for panel in panels { panel.orderOut(nil) }
    panels = []
    // A scroll under way gets no more events once the panels go; it ends after this revision
    let ended = scroll.reset()
    if !ended.isEmpty {
      Task { [world] in
        for event in ended { world.handle(event) }
      }
    }
  }

  /// `point` in AppKit's screen coordinates
  private func clicked(at point: NSPoint) {
    if let workspace = world.model.layout.workspace(
      seenAt: Self.global(point), at: CACurrentMediaTime())
    {
      world.send(.focusWorkspace(workspace))
    }
    world.send(.toggleOverview)
  }

  private func scrolled(_ event: NSEvent) {
    let phase: ScrollEvent.Phase =
      switch event.phase {
      case .began: .began
      case .changed: .changed
      case .ended, .cancelled: .ended
      default: .none
      }
    let scrollEvent = ScrollEvent(
      point: Self.global(NSEvent.mouseLocation), dx: event.scrollingDeltaX,
      dy: event.scrollingDeltaY, isPrecise: event.hasPreciseScrollingDeltas, phase: phase,
      time: CACurrentMediaTime())
    for event in scroll.follow(scrollEvent) { world.handle(event) }
  }

  /// `point`, in AppKit's screen coordinates, in the window server's: y grows down from the
  /// primary screen's top, where AppKit's grows up from its bottom
  private static func global(_ point: NSPoint) -> CGPoint {
    CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.height ?? 0) - point.y)
  }
}

/// A clear panel over a display that hands on its clicks, keys and scrolling.
private final class ClickPanel: NSPanel {
  var clicked: ((NSPoint) -> Void)?
  var typed: ((NSEvent) -> Void)?
  var scrolled: ((NSEvent) -> Void)?

  override var canBecomeKey: Bool { true }

  override func mouseDown(with event: NSEvent) {
    clicked?(convertPoint(toScreen: event.locationInWindow))
  }

  override func keyDown(with event: NSEvent) {
    typed?(event)
  }

  override func scrollWheel(with event: NSEvent) {
    scrolled?(event)
  }
}
