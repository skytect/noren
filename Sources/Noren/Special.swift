// The special workspace, Hyprland's scratchpad: `noren special` shows the special windows over the
// focused display, floating, and hides them again; `noren special send` puts the focused window in
// it, or takes one of the special windows back out. The World does both (Command(request:in:))
// and keeps which windows are special and where the special workspace shows (Model's special and
// specialShown); this part dims the screen behind the special windows while they show.
//
// The windows show at once: it is a key pressed many times a day. Only the dimming fades, briefly,
// so the change reads as one; it sits at the normal level, one sublevel under the floating
// windows.
import AppKit
import NorenCore

final class Special: Part {
  private let world: World
  private let dim = Dim()
  /// The display the special workspace showed over at the last revision
  private var shown: DisplayID?

  init(world: World) {
    self.world = world
  }

  func start() {
    world.onRevision { [unowned self] model in follow(model) }
  }

  /// Dims the screen the special workspace shows over, while it does.
  private func follow(_ model: Model) {
    let display = model.specialShown.first
    guard display != shown else { return }
    shown = display
    guard let index = display.flatMap({ NSScreen.indices[$0] }),
      NSScreen.screens.indices.contains(index)
    else {
      dim.hide()
      return
    }
    dim.show(on: NSScreen.screens[index])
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
    // Under the floating windows (sublevel 0)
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
