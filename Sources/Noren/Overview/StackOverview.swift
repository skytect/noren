// The niri mode's overview: while the World has it open (four fingers up, or `noren overview`),
// the World shows every display's workspace stack zoomed out, the real windows scaled by the Dock
// (OverviewZoom in NorenCore has the geometry). This part puts a clear panel over each display
// that takes the clicks: a click on a window focuses it, a click elsewhere on a workspace goes to
// that workspace, and either closes the overview, as does Escape. The panels take the keys without
// making noren the active app, so focus stays where it was until a click moves it.
import AppKit
import NorenCore
import QuartzCore

final class StackOverview: Part {
  private static let escape: UInt16 = 53

  private let world: World
  private var panels: [ClickPanel] = []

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
      panel.setFrame(screen.frame, display: false)
      panel.orderFrontRegardless()
      panels.append(panel)
    }
    panels.first?.makeKey()
  }

  private func close() {
    for panel in panels { panel.orderOut(nil) }
    panels = []
  }

  /// `point` in AppKit's screen coordinates
  private func clicked(at point: NSPoint) {
    // The window server's y grows down from the primary screen's top; AppKit's up from its bottom
    let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
    let global = CGPoint(x: point.x, y: primaryHeight - point.y)
    let model = world.model
    let now = CACurrentMediaTime()
    guard let display = model.layout.displays.first(where: { $0.spec.frame.contains(global) })
    else { return }
    let zoom = OverviewZoom(
      display: display.spec.frame, stride: display.workspaceStride,
      top: Int(display.renderIndex(at: now).rounded()), count: display.workspaces.count)
    // Later placements are drawn over earlier ones: floating windows over tiles
    let presented = model.layout.placements(at: now).reversed()
      .filter { $0.display == display.id }
      .map { (window: $0.window, frame: zoom.presented($0.frame)) }
    if let window = OverviewZoom.window(at: global, in: presented) {
      world.send(.focusWindow(window))
    } else if let index = zoom.workspace(at: global) {
      world.send(.focusWorkspace(display.workspaces[index].id))
    }
    world.send(.toggleOverview)
  }
}

/// A clear panel over a display that hands on its clicks and keys.
private final class ClickPanel: NSPanel {
  var clicked: ((NSPoint) -> Void)?
  var typed: ((NSEvent) -> Void)?

  override var canBecomeKey: Bool { true }

  override func mouseDown(with event: NSEvent) {
    clicked?(convertPoint(toScreen: event.locationInWindow))
  }

  override func keyDown(with event: NSEvent) {
    typed?(event)
  }
}
