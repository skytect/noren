// The focused window's border: a ring over the window's outermost `width` points, just above its
// window. Over a window at the normal level it is one level up, above app windows. Over a tiled
// window Layers put at the backstop sublevel (under the other windows of the normal level, as the
// window server reports it), it sits at the normal level one sublevel up: above the tiled windows,
// under the floating ones. Inside the window's edge, so the gaps between windows look the same
// whichever window has focus. Ordering it just above the window instead did not hold: activating
// an app raises its windows over the ring. The level's cost: a window on the same level overlapping
// the focused one shows the ring over it. A window AeroSpace fills its monitor with has no ring.
//
// The focused window comes from Focus, told as soon as it is known; its frame and stacking from the
// window server. Nothing is looked at while nothing happens: the ring is fitted again when the
// window server says the window moved, resized, was raised, hidden (minimized, or its app hidden),
// shown or closed (WindowEvents), and after any AeroSpace event. Those notifications come from the
// window server itself, not the window's app, so they keep up with an app slow to answer
// Accessibility, and none is missed for a change the app does not report. They come for every step
// of a window dragged by its title bar, by Drag or resized live, often several to a frame of the
// display: the first is fitted at once, the rest at most once a frame, in step with the display
// (a display link that runs only while they keep coming). Once they stop, the ring is fitted once
// more a moment later (`cornersLag`): the window server may report a window's new corners a moment
// after it moved.
//
// A new window the Dock payload holds hidden gets its ring only once it has faded in (Appear).
//
// The ring keeps out of the way of motion. Focus going to another window moves it there at once
// (focus moves many times a day). A window the pointer drags or resizes is followed frame by
// frame. A window moved any other way, as AeroSpace re-tiling it, glides there under the Dock
// payload's cover (Dock/glide.m) while its frame is already the new one: the window server moves it
// once, and the glide is the cover's transform, which it sends nothing about. So the ring leaves at
// once and fades back in, quickly, once the frame has held for as long as a glide takes
// (NOR_GLIDE_RESPONSE), instead of jumping ahead of the window or trailing every step: a timer, not
// a look every frame. So too on a workspace switch, while the workspace's windows slide in. The ring
// is drawn in a window covering its window's screen, so it moves on the GPU, not by resizing a
// window.
//
// Each corner follows the window's own (CornerRadii works them out again each time the ring is
// fitted): a window's corners can differ, a bottom one near the screen's rounded corner from the
// rest, so the ring is four pieces, each a quarter of the ring clipped from a ring with that
// corner's radius, all with continuous corners like the windows'.
//
// The ring's colour runs from `color` at its top-left to `color-end` at its bottom-right, as
// Hyprland's gradient borders do: one gradient, with the four pieces as its mask.
import AppKit
import NorenCore
import NorenPrivate

final class Border: Part {
  /// How long after the last notification the ring is fitted once more, for corners the window
  /// server reports late
  private static let cornersLag: TimeInterval = 0.5
  /// How long a window's frame must hold, after a move the pointer did not make, before the ring
  /// comes back over it: as long as the payload's glide takes
  private static let settle: TimeInterval = NOR_GLIDE_RESPONSE
  /// How long after Drag's last move the window counts as moved by the pointer
  private static let dragMoveHold: TimeInterval = 0.1
  /// How far, in points, a window's edge must go to count as moved: an app answering a frame it
  /// already has may nudge its window by a point
  private static let moveSlack: CGFloat = 2

  private let config: BorderConfig
  private let focus: Focus
  private let isHeld: (CGWindowID) -> Bool
  /// Whether windows glide under the Dock payload's covers (Motion): only then does the ring wait
  private let glides: Bool
  private let ring: Ring
  /// The focused window, nil when none is or it fills its monitor
  private var target: CGWindowID?
  /// Calls on every frame of the ring's screen while notifications keep coming, paused otherwise
  private var frames: CADisplayLink?
  /// When the next notification is fitted: at once, or on the next frame
  private var pacing = FramePacing()
  /// Fits the ring once the window has held still for `settle`
  private var settleCheck: Timer?
  /// Fits the ring `cornersLag` after the notifications stop
  private var cornersCheck: Timer?
  /// The focused window's frame at the last fit, to tell when it moves
  private var lastFrame: CGRect?
  /// When the focused window last moved without the pointer moving it
  private var movedAt = Date.distantPast
  /// Workspace named by a `.focusedMonitorChanged` or `.focusedWorkspaceChanged` that arrived
  /// first in a cross-monitor focus switch (which does not pan workspaces), valid within 250 ms
  private var monitorSwitch: (workspace: String, at: Date)?
  private var workspaceSwitch: (workspace: String, at: Date)?
  /// How many times `fit()` has retried while waiting for a slow app to move out of a screen corner
  private var cornerRetries = 0
  /// Until when Drag counts as moving the window: it takes the mouse from every other app, so
  /// macOS reads the button as up
  private var draggedUntil = Date.distantPast

  /// `isHeld` tells whether the Dock payload holds a new window hidden, or it is still fading in.
  init(
    config: BorderConfig, glides: Bool, focus: Focus, isHeld: @escaping (CGWindowID) -> Bool
  ) {
    self.config = config
    self.glides = glides
    self.focus = focus
    self.isHeld = isHeld
    ring = Ring(width: config.width)
  }

  func start() {
    applyColors()
    focus.observe { [unowned self] in retarget($0) }
    WindowEvents.observe { [unowned self] event in
      switch event {
      case .changed(let window), .reordered(let window):
        if window == target { wake() }
      case .frontChanged: break
      }
    }
    if config.color == nil {
      // The accent colour can change while noren runs
      NotificationCenter.default.addObserver(
        forName: NSColor.systemColorsDidChangeNotification, object: nil, queue: .main
      ) { [unowned self] _ in
        MainActor.assumeIsolated { applyColors() }
      }
    }
    NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
    ) { [unowned self] _ in
      MainActor.assumeIsolated { wake() }
    }
  }

  func handle(_ event: AeroSpaceEvent) {
    switch event {
    case .focusedMonitorChanged(let workspace, _):
      // Moving focus to another monitor also emits focusedWorkspaceChanged, in either order,
      // without panning any workspace
      let now = Date()
      if let ws = workspaceSwitch, ws.workspace == workspace, now.timeIntervalSince(ws.at) < 0.25 {
        workspaceSwitch = nil
        cancelLeave()
        wake()
      } else {
        monitorSwitch = (workspace, now)
      }
    case .focusedWorkspaceChanged(let workspace, _):
      let now = Date()
      if let ms = monitorSwitch, ms.workspace == workspace, now.timeIntervalSince(ms.at) < 0.25 {
        monitorSwitch = nil
        cancelLeave()
        wake()
      } else if glides {
        // The workspace's windows pan in (Dock/glide.m): the ring waits for them
        workspaceSwitch = (workspace, now)
        movedAt = now
        ring.leave()
        wake()
      }
    // Focus reads the focused window and tells
    case .connected, .focusChanged, .bindingTriggered: break
    default: wake()
    }
  }

  private func cancelLeave() {
    movedAt = .distantPast
    settleCheck?.invalidate()
    settleCheck = nil
    ring.cancelLeave()
  }

  /// Fits the ring to the focused window: at once, or on the display's next frame if it was
  /// fitted since the last one. Something moved the window or may have, or a window the ring left
  /// alone may have appeared.
  func wake() {
    guard pacing.notified() else { return }
    fit()
    if ring.isVisible {
      if frames == nil {
        frames = ring.displayLink { [unowned self] in tick() }
      }
    } else {
      stopFrames()
    }
  }

  /// Fits the ring for a move of the window by the pointer. Called by Drag for each move of a
  /// window it drags: it takes those mouse events from every other app.
  func dragged() {
    draggedUntil = Date(timeIntervalSinceNow: Self.dragMoveHold)
    wake()
  }

  private func applyColors() {
    let start = (config.color.map { NSColor($0) } ?? NSColor.controlAccentColor)
      .withAlphaComponent(config.opacity)
    let end = config.colorEnd.map { NSColor($0, alpha: config.opacity) } ?? start
    ring.setColors(start: start, end: end)
  }

  private func retarget(_ window: CGWindowID?) {
    if window != target {
      target = window
      lastFrame = nil
      cornerRetries = 0
      stopFrames()
    }
    wake()
  }

  /// Stops the display link and resets frame pacing: an ordered-out window's display link does not
  /// fire, so leaving pacing armed would block every future `wake()`.
  private func stopFrames() {
    frames?.invalidate()
    frames = nil
    pacing.reset()
  }

  /// A frame of the display: fits the ring if a notification waits, and stops after a frame with
  /// no fit, leaving the late look at the corners to `cornersCheck`.
  private func tick() {
    switch pacing.frame() {
    case .redraw:
      fit()
      if !ring.isVisible { stopFrames() }
    case .idle: break
    case .stop:
      stopFrames()
      cornersCheck = Self.timer(cornersCheck, after: Self.cornersLag) { [unowned self] in fit() }
    }
  }

  /// Fits the ring over the focused window's edge, or hides it when there is nothing to ring. A
  /// window the pointer moves is followed as it goes; one moved otherwise has the ring leave until
  /// its frame has held for `settle`.
  private func fit() {
    guard let target, !isHeld(target), let frame = Self.frame(of: target) else {
      cancelLeave()
      ring.hide()
      lastFrame = nil
      cornerRetries = 0
      return
    }
    // A window AeroSpace parked in a display corner (inactive workspace, or a slow app not yet
    // moved onto screen after a workspace switch) must not be ringed there or seed `lastFrame`.
    // Retry briefly in case its WindowEvents.changed notification was missed.
    guard Self.isMostlyOnScreen(frame) else {
      ring.leave()
      lastFrame = nil
      if cornerRetries < 15 {
        cornerRetries += 1
        settleCheck = Self.timer(settleCheck, after: 0.1) { [unowned self] in fit() }
      }
      return
    }
    cornerRetries = 0
    let moved = lastFrame.map { Self.differs($0, frame) } ?? false
    lastFrame = frame
    let now = Date()
    let byPointer = NSEvent.pressedMouseButtons != 0 || draggedUntil > now
    if moved, !byPointer, glides {
      movedAt = now
      ring.leave()
    }
    let held = now.timeIntervalSince(movedAt)
    if ring.isAway, !byPointer, held < Self.settle {
      settleCheck = Self.timer(settleCheck, after: Self.settle - held) { [unowned self] in fit() }
      return
    }
    // Asked each time, not only when the frame changes: the window server may report an app's new
    // corners a moment after its window has moved
    ring.show(
      frame: frame, corners: CornerRadii.of(target, frame: frame),
      below: SkyLight.shared?.isBelow(target) ?? false)
  }

  /// A timer on the main run loop calling `action` once `delay` from now, replacing `previous`.
  private static func timer(
    _ previous: Timer?, after delay: TimeInterval, _ action: @escaping @MainActor () -> Void
  ) -> Timer {
    previous?.invalidate()
    let timer = Timer(timeInterval: delay, repeats: false) { _ in
      MainActor.assumeIsolated { action() }
    }
    RunLoop.main.add(timer, forMode: .common)
    return timer
  }

  /// Whether an edge of `a` and `b` is more than `moveSlack` apart
  private static func differs(_ a: CGRect, _ b: CGRect) -> Bool {
    abs(a.minX - b.minX) > moveSlack || abs(a.minY - b.minY) > moveSlack
      || abs(a.maxX - b.maxX) > moveSlack || abs(a.maxY - b.maxY) > moveSlack
  }

  /// The window server's description of `window`, nil if it is gone.
  private static func windowInfo(_ window: CGWindowID) -> [String: Any]? {
    // The array holds the window ids themselves, not number objects
    var ids: [UnsafeRawPointer?] = [UnsafeRawPointer(bitPattern: UInt(window))]
    guard let array = CFArrayCreate(nil, &ids, 1, nil),
      let infos = CGWindowListCreateDescriptionFromArray(array) as? [[String: Any]]
    else { return nil }
    return infos.first
  }

  /// Whether at least half of `frame` (in Cocoa coordinates) lies on a screen.
  private static func isMostlyOnScreen(_ frame: CGRect) -> Bool {
    let area = frame.width * frame.height
    guard area > 0 else { return false }
    var shown: CGFloat = 0
    for screen in NSScreen.screens {
      let overlap = frame.intersection(screen.frame)
      if !overlap.isNull { shown += overlap.width * overlap.height }
    }
    return shown >= area / 2
  }

  /// `window`'s frame in Cocoa coordinates, or nil if it is gone or not on screen.
  private static func frame(of window: CGWindowID) -> CGRect? {
    guard let info = windowInfo(window), info[kCGWindowIsOnscreen as String] as? Bool == true,
      let bounds = info[kCGWindowBounds as String] as? NSDictionary,
      let quartz = CGRect(dictionaryRepresentation: bounds)
    else { return nil }
    // The window server's origin is the primary screen's top-left, with y growing downwards
    let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
    return CGRect(
      x: quartz.minX, y: primaryHeight - quartz.maxY, width: quartz.width, height: quartz.height)
  }
}

/// The ring's window: four quarter pieces of rings with their own corner radii, masking one
/// gradient.
private final class Ring {
  /// One above app windows (level 0), below floating panels, menus and the menu bar
  private static let level = NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue + 1)
  /// Over a tiled window Layers put under the others: the normal level, one sublevel above it
  private static let subLevelBelow = SkyLight.below + 1
  /// Coming back over a window that has moved
  private static let fadeIn: CFTimeInterval = 0.08
  private static let easeOut = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)

  /// Covers the screen of the window ringed; the ring is drawn in it, so it moves and reshapes on
  /// the GPU instead of the window being resized
  private let window: NSWindow
  private let width: CGFloat
  private let gradient = CAGradientLayer()
  /// Top-left, top-right, bottom-left, bottom-right: each clips its ring to its quarter
  private let pieces = (0..<4).map { _ in CALayer() }
  private let rings = (0..<4).map { _ in CALayer() }
  /// The frame the ring was last fitted to, in Cocoa coordinates; .zero when hidden
  private var shownFrame = CGRect.zero
  /// The corners the ring was last laid out with
  private var shownCorners: WindowCorners?
  /// Whether the ring was last shown over a window Layers put under the others
  private var shownBelow: Bool?
  /// Clear, out of the way of its window moving
  private(set) var isAway = false
  /// Whether the ring window is ordered on screen
  var isVisible: Bool { window.isVisible }

  init(width: CGFloat) {
    self.width = width
    window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 10, height: 10), styleMask: .borderless,
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.isOpaque = false
    window.backgroundColor = .clear
    window.hasShadow = false
    window.level = Self.level
    window.ignoresMouseEvents = true
    window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
    let view = NSView()
    view.wantsLayer = true
    window.contentView = view
    // Unit coordinates with the origin at the bottom-left: top-left to bottom-right
    gradient.startPoint = CGPoint(x: 0, y: 1)
    gradient.endPoint = CGPoint(x: 1, y: 0)
    let mask = CALayer()
    gradient.mask = mask
    view.layer?.addSublayer(gradient)
    for (piece, ring) in zip(pieces, rings) {
      piece.masksToBounds = true
      ring.borderWidth = width
      ring.borderColor = CGColor.black  // only its shape counts
      ring.cornerCurve = .continuous
      piece.addSublayer(ring)
      mask.addSublayer(piece)
    }
  }

  func setColors(start: NSColor, end: NSColor) {
    gradient.colors = [start.cgColor, end.cgColor]
  }

  /// A display link on the ring window's screen calling `action` every frame, added to the main
  /// run loop
  func displayLink(_ action: @escaping () -> Void) -> CADisplayLink {
    let link = window.displayLink(
      target: FrameTarget(action), selector: #selector(FrameTarget.frame))
    link.add(to: .main, forMode: .common)
    return link
  }

  /// Fits the ring over `frame` with `corners` at once, orders it in if it is out, and fades it
  /// back in if it is away.
  func show(frame: CGRect, corners: WindowCorners, below: Bool) {
    let ordered = !window.isVisible
    if below != shownBelow {
      window.level = below ? .normal : Self.level
    }
    let screen = NSScreen.screens.first { $0.frame.intersects(frame) }?.frame ?? frame
    if screen != window.frame {
      window.setFrame(screen, display: false)
    }
    if frame != shownFrame || corners != shownCorners {
      shownFrame = frame
      shownCorners = corners
      layOut(frame.offsetBy(dx: -window.frame.minX, dy: -window.frame.minY), corners)
    }
    if isAway {
      isAway = false
      CATransaction.begin()
      CATransaction.setAnimationDuration(Self.fadeIn)
      CATransaction.setAnimationTimingFunction(Self.easeOut)
      gradient.opacity = 1
      CATransaction.commit()
    }
    if ordered { window.orderFrontRegardless() }
    // After ordering in, which may set the sublevel afresh
    if below != shownBelow || ordered {
      shownBelow = below
      SkyLight.shared?.setSubLevel(
        below ? Self.subLevelBelow : 0, of: CGWindowID(window.windowNumber))
    }
  }

  /// Clears the ring at once: its window is moving
  func leave() {
    guard !isAway else { return }
    isAway = true
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    gradient.opacity = 0
    CATransaction.commit()
  }

  /// Restores the ring at once without fading: the workspace change was a monitor focus switch
  func cancelLeave() {
    guard isAway else { return }
    isAway = false
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    gradient.opacity = 1
    CATransaction.commit()
  }

  func hide() {
    window.orderOut(nil)
    shownFrame = .zero
  }

  /// Lays the four pieces over `ring`, the window's frame in the ring window's content (origin at
  /// its bottom-left), each ring with its corner's radius.
  private func layOut(_ ring: CGRect, _ corners: WindowCorners) {
    let bounds = CGRect(origin: .zero, size: ring.size)
    let radii = [corners.topLeft, corners.topRight, corners.bottomLeft, corners.bottomRight]
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    gradient.frame = ring
    gradient.mask?.frame = bounds
    for (index, (piece, ring)) in zip(pieces, rings).enumerated() {
      let right = index % 2 == 1
      let top = index < 2
      let quarter = CGRect(
        x: right ? bounds.width / 2 : 0, y: top ? bounds.height / 2 : 0, width: bounds.width / 2,
        height: bounds.height / 2)
      piece.frame = quarter
      ring.frame = bounds.offsetBy(dx: -quarter.minX, dy: -quarter.minY)
      ring.cornerRadius = radii[index]
    }
    CATransaction.commit()
  }
}

/// The display link's target: a display link calls an Objective-C selector, and holds its target
private final class FrameTarget: NSObject {
  private let action: () -> Void

  init(_ action: @escaping () -> Void) {
    self.action = action
  }

  @objc func frame() {
    action()
  }
}
