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
  /// comes back over it: aligned with the Dock glide spring (~150 ms) so the ring lands with the
  /// window instead of fading in over the sliding cover
  private static let settle: TimeInterval = 0.15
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
  /// Pure visibility and glide-settle state machine
  private var state = BorderState()
  /// Until when Drag counts as moving the window: it takes the mouse from every other app, so
  /// macOS reads the button as up
  private var draggedUntil = Date.distantPast
  /// True while Drag has an active window drag or gap resize in progress
  private var dragActive = false
  /// When focus last moved to a different window, so a slight post-focus nudge (e.g. accordion
  /// padding or app clamp) updates the ring in-place instead of flashing it away for `settle`
  private var lastRetargetAt = Date.distantPast
  /// Short deferral before ordering the ring out on `.focusedWorkspaceChanged` so a paired
  /// `.focusedMonitorChanged` (1–3 ms later on cross-monitor switches) cancels it with zero blink
  private var leaveCheck: Timer?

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
      MainActor.assumeIsolated {
        // The ring's CADisplayLink may be bound to a disconnected display; reset pacing so
        // `wake()` cannot stay wedged if `redrawnThisFrame` was armed.
        stopFrames()
        wake()
      }
    }
    // Lightweight drift & missing-ring guard: if WindowServer moves/clamps the target silently
    // without emitting notification 806, or if a race left the ring hidden on an on-screen target,
    // re-subscribe and re-fit in-place so the ring can never stay offset or missing.
    let drift = Timer(timeInterval: 1.0, repeats: true) { [unowned self] _ in
      MainActor.assumeIsolated {
        guard !dragActive, let target, !isHeld(target), let current = Self.frame(of: target) else {
          return
        }
        if !ring.isVisible {
          guard settleCheck == nil, Self.isMostlyOnScreen(current) else { return }
          WindowEvents.watchWindowsOnScreen(including: target)
          fit(allowGlide: false)
          return
        }
        guard !ring.isAway, let last = lastFrame, Self.differs(current, last) else { return }
        WindowEvents.watchWindowsOnScreen(including: target)
        fit(allowGlide: false)
      }
    }
    RunLoop.main.add(drift, forMode: .common)
  }

  func handle(_ event: AeroSpaceEvent) {
    let now = Date().timeIntervalSinceReferenceDate
    switch event {
    case .focusedMonitorChanged(let workspace, _):
      if state.focusedMonitorChanged(workspace: workspace, now: now) {
        leaveCheck?.invalidate()
        leaveCheck = nil
        settleCheck?.invalidate()
        settleCheck = nil
        wake()
      }
    case .focusedWorkspaceChanged(let workspace, _):
      cornersCheck?.invalidate()
      cornersCheck = nil
      if state.focusedWorkspaceChanged(
        workspace: workspace, glides: glides, settle: Self.settle, now: now)
      {
        // Defer `ring.leave()` by 25 ms so a paired `.focusedMonitorChanged` on a cross-monitor
        // switch cancels it before the ring ever flashes away.
        leaveCheck = Self.timer(leaveCheck, after: 0.025) { [unowned self] in
          leaveCheck = nil
          if state.isAway {
            ring.leave()
            wake()
          }
        }
      } else {
        leaveCheck?.invalidate()
        leaveCheck = nil
        settleCheck?.invalidate()
        settleCheck = nil
        wake()
      }
    // Focus reads the focused window and tells
    case .focusChanged, .bindingTriggered: break
    default: wake()
    }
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

  func dragBegan() {
    dragActive = true
  }

  func dragEnded() {
    dragActive = false
    draggedUntil = .distantPast
    cornersCheck = Self.timer(cornersCheck, after: 0.35) { [unowned self] in
      fit(allowGlide: false)
    }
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
      WindowEvents.pinned = window
      lastFrame = nil
      lastRetargetAt = Date()
      cornersCheck?.invalidate()
      cornersCheck = nil
      state.retargetChanged()
      stopFrames()
      if let window { WindowEvents.watchWindowsOnScreen(including: window) }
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
      cornersCheck = Self.timer(cornersCheck, after: Self.cornersLag) { [unowned self] in
        fit(allowGlide: false)
      }
    }
  }

  /// Fits the ring over the focused window's edge, or hides it when there is nothing to ring. A
  /// window the pointer moves is followed as it goes; one moved otherwise has the ring leave until
  /// its frame has held for `settle`.
  private func fit(allowGlide: Bool = true) {
    let now = Date()
    let heldTarget = target.map(isHeld) ?? false
    let frame = target.flatMap { heldTarget ? nil : Self.frame(of: $0) }
    // While Dock/glide.m hides an entering window at `systemAlpha = 0`, `kCGWindowIsOnscreen` can
    // be false: keep retrying (`hasTarget: true, onScreen: false`) while already away instead of
    // cancelling `settleCheck` via `.hide`.
    let hasTarget = frame != nil || (target != nil && !heldTarget && state.isAway)
    let onScreen = frame.map(Self.isMostlyOnScreen) ?? false
    let hadFrame = lastFrame != nil
    let moved =
      onScreen ? (frame.flatMap { f in lastFrame.map { Self.differs($0, f) } } ?? false) : false
    if onScreen, let frame {
      lastFrame = frame
      if !hadFrame, let target { WindowEvents.watchWindowsOnScreen(including: target) }
    } else {
      lastFrame = nil
    }
    let byPointer =
      dragActive || NSEvent.pressedMouseButtons != 0
      || CGEventSource.buttonState(.hidSystemState, button: .left) || draggedUntil > now
    let justRetargeted = now.timeIntervalSince(lastRetargetAt) < 0.2
    switch state.evaluate(
      hasTarget: hasTarget, onScreen: onScreen, moved: moved, byPointer: byPointer,
      glides: glides && allowGlide && !justRetargeted, settle: Self.settle,
      now: now.timeIntervalSinceReferenceDate)
    {
    case .hide:
      leaveCheck?.invalidate()
      leaveCheck = nil
      settleCheck?.invalidate()
      settleCheck = nil
      cornersCheck?.invalidate()
      cornersCheck = nil
      ring.cancelLeave()
      ring.hide()
      // An ordered-out window's CADisplayLink never fires; stop it here too so timer-driven hides
      // (`settleCheck`/`cornersCheck`) cannot leave `pacing` wedged.
      stopFrames()
    case .waitForWindow(let retry):
      leaveCheck?.invalidate()
      leaveCheck = nil
      cornersCheck?.invalidate()
      cornersCheck = nil
      stopFrames()
      ring.leave()
      if let retry {
        settleCheck = Self.timer(settleCheck, after: retry) { [unowned self] in fit() }
      }
    case .waitForGlide(let retry):
      cornersCheck?.invalidate()
      cornersCheck = nil
      stopFrames()
      if leaveCheck == nil { ring.leave() }
      settleCheck = Self.timer(settleCheck, after: retry) { [unowned self] in fit() }
    case .show(let cancelLeave):
      leaveCheck?.invalidate()
      leaveCheck = nil
      guard let target, let frame else { return }
      if cancelLeave { ring.cancelLeave() }
      let wasAway = ring.isAway
      // Asked each time, not only when the frame changes: the window server may report an app's new
      // corners a moment after its window has moved
      let screenChanged = ring.show(
        frame: frame, corners: CornerRadii.of(target, frame: frame),
        below: SkyLight.shared?.isBelow(target) ?? false)
      if screenChanged, frames != nil {
        // Rebind CADisplayLink to the new display's refresh rate after crossing screens
        frames?.invalidate()
        frames = ring.displayLink { [unowned self] in tick() }
      }
      // Re-fit in-place once more after a glide/leave lands in case a newly opened or slow-resizing
      // window finishes its AX frame change slightly after `settle`
      if wasAway {
        cornersCheck = Self.timer(cornersCheck, after: 0.25) { [unowned self] in
          fit(allowGlide: false)
        }
      }
    }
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
    // The window server's origin is the primary screen's top-left, with y growing downwards; read
    // it from CoreGraphics so it stays in sync with CGWindowBounds during display reconfigurations.
    let primaryHeight = CGDisplayBounds(CGMainDisplayID()).height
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
  private static let fadeIn: CFTimeInterval = 0.04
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
  /// The ring window's origin at the last layout, so moving the ring window re-computes its offset
  private var shownWindowOrigin: CGPoint?
  /// The corners the ring was last laid out with
  private var shownCorners: WindowCorners?
  /// Whether the ring was last shown over a window Layers put under the others
  private var shownBelow: Bool?
  /// Clear, out of the way of its window moving
  private(set) var isAway = false
  /// True while a fade-in `NSAnimationContext` is in flight
  private var isFading = false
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
  /// back in if it is away. Returns whether the ring window moved to a different screen frame.
  @discardableResult
  func show(frame: CGRect, corners: WindowCorners, below: Bool) -> Bool {
    let wasVisible = window.isVisible
    let levelChanged = below != shownBelow
    let screens = NSScreen.screens
    let screen =
      frame.indexOfLargestOverlap(in: screens.map(\.frame)).map { screens[$0].frame } ?? frame
    let screenChanged = screen != window.frame
    // Only order out on a window-level change (macOS requires re-ordering for level changes).
    // On screen changes, move + re-lay out atomically inside CATransaction without ordering out
    // so cross-monitor focus switches never drop the border window off screen.
    if wasVisible && levelChanged {
      window.orderOut(nil)
    }
    if levelChanged {
      window.level = below ? .normal : Self.level
    }
    if screenChanged {
      window.setFrame(screen, display: false)
      updateScale()
    }
    if frame != shownFrame || corners != shownCorners || window.frame.origin != shownWindowOrigin {
      shownFrame = frame
      shownWindowOrigin = window.frame.origin
      shownCorners = corners
      layOut(frame.offsetBy(dx: -window.frame.minX, dy: -window.frame.minY), corners)
    }
    let fadingIn = isAway
    let needsOrder = !wasVisible || levelChanged || fadingIn
    if fadingIn {
      isAway = false
      setAlphaImmediate(0)
    } else if window.alphaValue != 1 || isFading {
      setAlphaImmediate(1)
    }
    if needsOrder {
      shownBelow = below
      SkyLight.shared?.setSubLevel(
        below ? Self.subLevelBelow : 0, of: CGWindowID(window.windowNumber))
      window.orderFrontRegardless()
      SkyLight.shared?.setSubLevel(
        below ? Self.subLevelBelow : 0, of: CGWindowID(window.windowNumber))
    }
    if fadingIn {
      isFading = true
      NSAnimationContext.runAnimationGroup({ context in
        context.duration = Self.fadeIn
        context.timingFunction = Self.easeOut
        window.animator().alphaValue = 1
      }, completionHandler: { [weak self] in
        MainActor.assumeIsolated { self?.isFading = false }
      })
    }
    return screenChanged
  }

  /// Clears the ring at once: its window is moving. Ordering out instead of setting layer opacity
  /// to 0 prevents WindowServer from culling the transparent window's CAContext surface permanently.
  func leave() {
    guard !isAway else { return }
    isAway = true
    window.orderOut(nil)
    setAlphaImmediate(0)
  }

  /// Restores the ring at once without fading: the workspace change was a monitor focus switch
  func cancelLeave() {
    guard isAway else { return }
    isAway = false
    setAlphaImmediate(1)
  }

  func hide() {
    isAway = false
    window.orderOut(nil)
    setAlphaImmediate(1)
    shownFrame = .zero
    shownWindowOrigin = nil
  }

  /// Keeps manually created CALayers crisp when moving between 1x external and 2x Retina displays.
  private func updateScale() {
    let scale = window.backingScaleFactor
    gradient.contentsScale = scale
    gradient.mask?.contentsScale = scale
    for (piece, ring) in zip(pieces, rings) {
      piece.contentsScale = scale
      ring.contentsScale = scale
    }
  }

  /// Sets `window.alphaValue` immediately, cancelling any in-flight `animator()` fade.
  private func setAlphaImmediate(_ alpha: CGFloat) {
    if isFading {
      isFading = false
      NSAnimationContext.runAnimationGroup { context in
        context.duration = 0
        window.animator().alphaValue = alpha
      }
    }
    window.alphaValue = alpha
  }

  /// Lays the four pieces over `ring`, the window's frame in the ring window's content (origin at
  /// its bottom-left), each ring with its corner's radius.
  private func layOut(_ ring: CGRect, _ corners: WindowCorners) {
    let bounds = CGRect(origin: .zero, size: ring.size)
    let midX = floor(bounds.width / 2)
    let midY = floor(bounds.height / 2)
    let radii = [corners.topLeft, corners.topRight, corners.bottomLeft, corners.bottomRight]
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    gradient.frame = ring
    gradient.mask?.frame = bounds
    for (index, (piece, ring)) in zip(pieces, rings).enumerated() {
      let right = index % 2 == 1
      let top = index < 2
      let quarter = CGRect(
        x: right ? midX : 0,
        y: top ? midY : 0,
        width: right ? bounds.width - midX : midX,
        height: top ? bounds.height - midY : midY)
      piece.frame = quarter
      ring.frame = bounds.offsetBy(dx: -quarter.minX, dy: -quarter.minY)
      ring.cornerRadius = radii[index]
    }
    CATransaction.commit()
    CATransaction.flush()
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
