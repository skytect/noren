// Dragging windows with the pointer, as niri does (the engine's Move.swift): the drag modifier
// held with the left button moves a window to a new place in the columns, or floating; with the
// right button it drags the window's nearest edges. A window dragged by its title bar, which the
// window server moves itself, is followed the same way, so it lands in the columns too. An insert
// hint shows where a moved window would land.
//
// A left press with no key held that lands on no window, in the gap between tiles on screen
// (GapHit), drags the edge of the column left of it or the tile above it, as Hyprland's
// resize_on_border does. Over a gap the pointer is a resize arrow. Only the app under the pointer
// may set the cursor, the desktop here, unless the window server lets noren's connection set it in
// the background (SkyLight's SetsCursorInBackground, which other window managers set for the same).
//
// A press with the modifier never reaches the app under it (with Ctrl: no right-click). The window
// is never moved here: the World places it under the pointer and the Dock moves it, as every
// window.
//
// Needs Accessibility, to change events. An active tap whose process loses that grant can hold
// every click on the screen, so the tap runs only while the grant is there: it is looked at every
// grantCheckInterval, and the tap removed when it is gone and made again when it is back. The
// com.apple.accessibility.api notification does not replace the timer: it is not posted when an
// app's row is removed, and on a first grant it can arrive before the grant is committed.
import AppKit
import NorenCore
import QuartzCore
import os

final class Drag: Part {
  private static let grantCheckInterval: TimeInterval = 2
  /// How far a window may stray from following the pointer and still count as dragged by its
  /// title bar
  private static let followSlack = 4.0

  private enum Held {
    /// A press that passed to the app: if its window follows the pointer, a title-bar drag
    case pressed(WindowID, at: CGPoint, origin: CGPoint)
    /// The window server moves the window too when it is held by its title bar, so the events
    /// pass on to it
    case moving(byTitleBar: Bool)
    case resizing(at: CGPoint)
  }

  private let log = Logger(subsystem: "local.noren", category: "drag")
  private let world: World
  /// The key held for a drag
  private let modifier: CGEventFlags
  /// nil while there is no tap
  private var tap: (port: CFMachPort, source: CFRunLoopSource)?
  private var held: Held?
  /// The gap being dragged, for its cursor; nil while none is
  private var gap: GapHit?
  /// Whether noren set the cursor, and so must give it back
  private var cursorSet = false
  private let hint = InsertHintPanel()

  init(config: DragConfig, world: World) {
    self.world = world
    modifier =
      switch config.modifier {
      case .alt: .maskAlternate
      case .ctrl: .maskControl
      case .cmd: .maskCommand
      }
  }

  func start() {
    SkyLight.shared?.setCursorInBackground()
    NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [unowned self] _ in
      hover(at: CGEvent(source: nil)?.location ?? .zero)
    }
    // Asks once (the system prompt); the later looks take no options: an empty dictionary there
    // crashed in AXIsProcessTrustedWithOptions. The key is kAXTrustedCheckOptionPrompt's value:
    // Swift 6 reads that C global as shared mutable state.
    let prompt = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
    if AXIsProcessTrustedWithOptions(prompt) {
      startTap()
    } else {
      log.info("no Accessibility permission yet: dragging windows starts once it is granted")
    }
    let timer = Timer(timeInterval: Self.grantCheckInterval, repeats: true) { [unowned self] _ in
      MainActor.assumeIsolated { grantMayHaveChanged() }
    }
    RunLoop.main.add(timer, forMode: .common)
    world.onRevision { [unowned self] model in
      hint.show(model.layout.insertHint(at: CACurrentMediaTime())?.frame)
    }
  }

  private func grantMayHaveChanged() {
    let granted = AXIsProcessTrusted()
    if granted, tap == nil { startTap() }
    if !granted, tap != nil { stopTap() }
  }

  private func startTap() {
    let types: [CGEventType] = [
      .leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown, .rightMouseDragged,
      .rightMouseUp,
    ]
    let mask = types.reduce(CGEventMask(0)) { $0 | 1 << $1.rawValue }
    guard
      let port = CGEvent.tapCreate(
        tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
        eventsOfInterest: mask,
        callback: { _, type, event, drag in
          // The tap's source is on the main run loop
          let passed = MainActor.assumeIsolated {
            Unmanaged<Drag>.fromOpaque(drag!).takeUnretainedValue().handle(type, event)
          }
          return passed ? Unmanaged.passUnretained(event) : nil
        }, userInfo: Unmanaged.passUnretained(self).toOpaque())
    else {
      log.error("could not create the event tap; dragging windows is off")
      return
    }
    let source = CFMachPortCreateRunLoopSource(nil, port, 0)!
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    CGEvent.tapEnable(tap: port, enable: true)
    tap = (port, source)
    log.info("dragging windows on")
  }

  private func stopTap() {
    guard let tap else { return }
    CGEvent.tapEnable(tap: tap.port, enable: false)
    CFRunLoopRemoveSource(CFRunLoopGetMain(), tap.source, .commonModes)
    CFMachPortInvalidate(tap.port)
    self.tap = nil
    end()
    log.info("Accessibility permission gone: dragging windows off until it is back")
  }

  /// Follows `event`; false to take it from the app under the pointer.
  private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
    let point = event.location
    let now = CACurrentMediaTime()
    switch type {
    case .tapDisabledByTimeout, .tapDisabledByUserInput:
      if let tap { CGEvent.tapEnable(tap: tap.port, enable: true) }
      return true
    case .leftMouseDown, .rightMouseDown:
      end()
      let keys = event.flags.intersection([.maskControl, .maskAlternate, .maskCommand])
      if type == .leftMouseDown, keys.isEmpty, window(at: point) == nil,
        let hit = gap(at: point)
      {
        // The column left of the gap, else the tile above it; at a crossing both, when one tile
        // has both edges
        let (tile, edges): (WindowID, ResizeEdges) =
          if let width = hit.width {
            (width, hit.height == width ? [.right, .bottom] : .right)
          } else {
            (hit.height!, .bottom)
          }
        held = .resizing(at: point)
        gap = hit
        showCursor(for: hit)
        world.handle(.gesture(.resizeBegan(tile, edges: edges)))
        return false
      }
      guard let window = window(at: point) else { return true }
      guard keys == modifier else {
        if type == .leftMouseDown, let origin = world.model.windows[window]?.actual?.origin {
          held = .pressed(window, at: point, origin: origin)
        }
        return true
      }
      if type == .leftMouseDown {
        held = .moving(byTitleBar: false)
        world.handle(.gesture(.moveBegan(window, at: point)))
      } else {
        held = .resizing(at: point)
        world.handle(.gesture(.resizeBegan(window, edges: edges(of: window, at: point))))
      }
      return false
    case .leftMouseDragged, .rightMouseDragged:
      switch held {
      case .pressed(let window, let start, let origin):
        // The window server moves a window held by its title bar: it keeps to the pointer
        guard let moved = world.model.windows[window]?.actual?.origin, moved != origin,
          abs(moved.x - origin.x - (point.x - start.x)) <= Self.followSlack,
          abs(moved.y - origin.y - (point.y - start.y)) <= Self.followSlack
        else { return true }
        held = .moving(byTitleBar: true)
        world.handle(.gesture(.moveBegan(window, at: start)))
        world.handle(.gesture(.moveTracked(to: point, time: now)))
        return true
      case .moving(let byTitleBar):
        world.handle(.gesture(.moveTracked(to: point, time: now)))
        return byTitleBar
      case .resizing(let start):
        let delta = CGSize(width: point.x - start.x, height: point.y - start.y)
        world.handle(.gesture(.resizeTracked(by: delta, time: now)))
        if let gap { showCursor(for: gap) }
        return false
      case nil:
        return true
      }
    case .leftMouseUp, .rightMouseUp:
      let passed: Bool
      switch held {
      case .pressed, nil: passed = true
      case .moving(let byTitleBar): passed = byTitleBar
      case .resizing: passed = false
      }
      end()
      return passed
    default:
      return true
    }
  }

  /// Ends the drag going on, if one is
  private func end() {
    switch held {
    case .moving: world.handle(.gesture(.moveEnded))
    case .resizing: world.handle(.gesture(.resizeEnded))
    case .pressed, nil: break
    }
    held = nil
    if gap != nil {
      gap = nil
      hover(at: CGEvent(source: nil)?.location ?? .zero)
    }
  }

  /// The gap at `point` between the tiles on screen, if a press there resizes
  private func gap(at point: CGPoint) -> GapHit? {
    let layout = world.model.layout
    let tiles = layout.placements(at: CACurrentMediaTime()).filter {
      $0.isVisible && !$0.isFloating
    }.map { GapHit.Tile(id: $0.window, frame: $0.frame) }
    return GapHit(at: point, among: tiles, screens: layout.displays.map(\.spec.frame))
  }

  /// Shows the resize arrow over a gap, and gives the cursor back once off it
  private func hover(at point: CGPoint) {
    guard held == nil else { return }
    if let hit = gap(at: point), window(at: point) == nil {
      showCursor(for: hit)
    } else if cursorSet {
      cursorSet = false
      NSCursor.arrow.set()
    }
  }

  private func showCursor(for hit: GapHit) {
    cursorSet = true
    switch (hit.width, hit.height) {
    case (.some, .some): NSCursor.frameResize(position: .bottomRight, directions: .all).set()
    case (.some, nil): NSCursor.columnResize.set()
    default: NSCursor.rowResize.set()
    }
  }

  /// The placed window a click at `point` (global) goes to. Asked of the window server's own hit
  /// test, which passes hidden windows and those that let clicks through (noren's border).
  private func window(at point: CGPoint) -> WindowID? {
    let number = NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0)
    guard number > 0 else { return nil }
    let window = WindowID(number)
    return world.model.isPlaced(window) ? window : nil
  }

  /// The edges nearest `point`, by thirds of the window as niri picks them; from its middle third,
  /// the bottom right
  private func edges(of window: WindowID, at point: CGPoint) -> ResizeEdges {
    guard
      let frame = world.model.layout.placements(at: CACurrentMediaTime())
        .first(where: { $0.window == window })?.frame
    else { return [.right, .bottom] }
    var edges: ResizeEdges = []
    let x = (point.x - frame.minX) / max(frame.width, 1)
    let y = (point.y - frame.minY) / max(frame.height, 1)
    if x < 1 / 3 { edges.insert(.left) } else if x > 2 / 3 { edges.insert(.right) }
    if y < 1 / 3 { edges.insert(.top) } else if y > 2 / 3 { edges.insert(.bottom) }
    return edges.isEmpty ? [.right, .bottom] : edges
  }
}

/// Where a dragged window would land: a tinted, rounded panel that lets clicks through.
private final class InsertHintPanel {
  private var panel: NSPanel?

  /// Shows the hint at `frame` (global, top-left), or hides it for nil.
  func show(_ frame: CGRect?) {
    guard let frame, let main = NSScreen.screens.first else {
      panel?.orderOut(nil)
      return
    }
    let panel = self.panel ?? make()
    panel.setFrame(
      NSRect(
        x: frame.minX, y: main.frame.maxY - frame.maxY, width: frame.width, height: frame.height),
      display: true)
    panel.orderFrontRegardless()
  }

  private func make() -> NSPanel {
    let panel = NSPanel(
      contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.ignoresMouseEvents = true
    panel.level = .floating
    panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
    let view = NSView()
    view.wantsLayer = true
    view.layer?.cornerRadius = 10
    view.layer?.borderWidth = 2
    view.layer?.borderColor = NSColor.controlAccentColor.cgColor
    view.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.2).cgColor
    panel.contentView = view
    self.panel = panel
    return panel
  }
}
