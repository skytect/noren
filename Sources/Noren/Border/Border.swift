// The focused window's border: a ring over the window's outermost `width` points, just above its
// window. Over a window at the normal level it is one level up, above app windows. Over a tiled
// window Layers put at the backstop sublevel (under the other windows of the normal level, as the
// window server reports it), it sits at the normal level one sublevel up: above the tiled windows,
// under the floating ones. Inside the window's edge, so the gaps between windows look the same
// whichever window has focus. Ordering it just above the window instead did not hold: activating
// an app raises its windows over the ring. The level's cost: a window on the same level overlapping
// the focused one shows the ring over it. A window AeroSpace fills its monitor with has no ring.
//
// The focused window comes from AeroSpace, asked after each focus event for the window server's
// id of it (%{window-id-native}; the events' windowId is AeroSpace's own numbering); its frame and
// stacking from the window server. Nothing is looked at while nothing happens: the ring is fitted
// again when Accessibility says the window moved, resized, minimized or closed, or its app hid
// (WindowWatch), and after any AeroSpace event. For a moment after each of those, and while the
// mouse drags, the frame is followed every frame of the display too, in case the notifications come too far
// apart to keep the ring on a window being dragged or resized, and because the window server may
// report a window's new corners a moment after it moved.
//
// A new window the Dock payload holds hidden gets its ring only once it has faded in (Appear).
//
// The ring moves the way its window does. Focus going to another window glides it there, quickly
// (focus moves many times a day). A window changing size draws the ring into itself, thinning and
// clearing, and once the size holds the ring comes back out over it, instead of trailing every step
// of the reshape; a window only moving, as one dragged, is followed frame by frame. With Reduce
// Motion the glide is a jump and the ring only fades in and out. The ring is drawn in a window
// covering its window's screen, so all of this runs on the GPU, not by resizing a window.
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
import os

final class Border: Part {
  /// How long the ring follows every frame after something moved the window, or may have
  private static let followAfterEvent: TimeInterval = 0.5
  /// Frames a reshaped window's size must hold for before the ring comes back out over it
  private static let settleFrames = 3

  private let log = Logger(subsystem: "local.noren", category: "border")
  private let config: BorderConfig
  private let aeroSpace: AeroSpaceClient
  private let isHeld: (CGWindowID) -> Bool
  private let ring: Ring
  /// The focused window, nil when none is or it fills its monitor
  private var target: CGWindowID?
  /// Accessibility's notifications about the focused window
  private var watch: WindowWatch?
  private var reportedUntrusted = false
  /// Calls on every frame of the ring's screen while the ring follows the window closely, nil
  /// otherwise: in step with the display, at its rate (120 Hz on ProMotion), so the ring keeps up
  private var frames: CADisplayLink?
  private var followUntil = Date.distantPast
  /// The next fit glides the ring over from the window it was on
  private var glideNext = false
  /// The focused window's size at the last fit, to tell a reshape from a move
  private var lastSize: CGSize?
  /// Frames the window's size has held for while the ring is drawn into it
  private var steadyFrames = 0
  /// The latest read of the focused window; each waits for the one before, so the ring ends on
  /// the window focused last
  private var following: Task<Void, Never>?

  /// `isHeld` tells whether the Dock payload holds a new window hidden, or it is still fading in.
  init(
    config: BorderConfig, aeroSpace: AeroSpaceClient, isHeld: @escaping (CGWindowID) -> Bool
  ) {
    self.config = config
    self.aeroSpace = aeroSpace
    self.isHeld = isHeld
    ring = Ring(width: config.width)
  }

  func start() {
    applyColors()
    if config.color == nil {
      // The accent colour can change while noren runs
      NotificationCenter.default.addObserver(
        forName: NSColor.systemColorsDidChangeNotification, object: nil, queue: .main
      ) { [unowned self] _ in
        MainActor.assumeIsolated { applyColors() }
      }
    }
    // A window dragged or resized may tell Accessibility only when the drag ends
    NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { [unowned self] _ in
      follow()
    }
    NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
    ) { [unowned self] _ in
      MainActor.assumeIsolated { wake() }
    }
  }

  func handle(_ event: AeroSpaceEvent) {
    switch event {
    // A binding may have made the window fill its monitor, or float it
    case .connected, .focusChanged, .focusedWorkspaceChanged, .bindingTriggered:
      readFocusedWindow()
    default: wake()
    }
  }

  /// Looks at the focused window again now, and follows it closely for a moment: AeroSpace is
  /// moving windows about, or a window the ring left alone may have appeared.
  func wake() {
    followUntil = Date(timeIntervalSinceNow: Self.followAfterEvent)
    tick()
  }

  /// Follows the window every frame for a moment, without fitting the ring now if it already is.
  /// Called too by Drag for each move of a window it drags: it takes those mouse events from
  /// every other app, the global monitor below included.
  func follow() {
    followUntil = Date(timeIntervalSinceNow: Self.followAfterEvent)
    if frames == nil { tick() }
  }

  private func applyColors() {
    let start = (config.color.map { NSColor($0) } ?? NSColor.controlAccentColor)
      .withAlphaComponent(config.opacity)
    let end = config.colorEnd.map { NSColor($0, alpha: config.opacity) } ?? start
    ring.setColors(start: start, end: end)
  }

  private func readFocusedWindow() {
    following = Task { [previous = following] in
      await previous?.value
      retarget(await focusedWindow())
    }
  }

  /// The focused window, nil when none is or it fills its monitor
  private func focusedWindow() async -> CGWindowID? {
    let window: ListedWindow?
    do {
      window = try await aeroSpace.run(
        ["list-windows", "--focused", "--json", "--format", ListedWindow.format],
        as: [ListedWindow].self
      ).first
    } catch AeroSpaceError.noWindowFocused {
      return nil
    } catch {
      log.error("could not read the focused window: \(error, privacy: .public)")
      return nil
    }
    guard let window, !window.isFullscreen else { return nil }
    return window.nativeId
  }

  private func retarget(_ window: CGWindowID?) {
    if window != target {
      target = window
      glideNext = true
      lastSize = nil
      watch?.stop()
      watch = window.flatMap(watchWindow)
    }
    wake()
  }

  /// Starts Accessibility's notifications about `window`; nil when they cannot start.
  private func watchWindow(_ window: CGWindowID) -> WindowWatch? {
    guard AXIsProcessTrusted() else {
      if !reportedUntrusted {
        reportedUntrusted = true
        Problems.report(
          "noren needs Accessibility for the border to follow windows; until then it moves only"
            + " on AeroSpace's events")
      }
      return nil
    }
    guard let pid = Self.windowInfo(window)?[kCGWindowOwnerPID as String] as? pid_t else {
      return nil
    }
    return WindowWatch(window: window, pid: pid) { [unowned self] in follow() }
  }

  /// Fits the ring, and keeps doing so every frame until the moment of following is over.
  private func tick() {
    fit()
    let following = followUntil.timeIntervalSinceNow > 0
    if following, frames == nil {
      frames = ring.displayLink { [unowned self] in tick() }
    } else if !following {
      frames?.invalidate()
      frames = nil
    }
  }

  /// Fits the ring over the focused window's edge, or hides it when there is nothing to ring. A
  /// window changing size has the ring drawn into it until its size has held for `settleFrames`
  /// frames, then the ring comes back out over it; one only moving (dragged) is followed as it
  /// goes; another window has the ring glide over to it.
  private func fit() {
    guard let target, !isHeld(target), let frame = Self.frame(of: target) else {
      ring.hide()
      lastSize = nil
      return
    }
    let resized = lastSize.map { $0 != frame.size } ?? false
    lastSize = frame.size
    if resized {
      steadyFrames = 0
      ring.retractIntoWindow()
      // Followed until it holds still
      followUntil = max(followUntil, Date(timeIntervalSinceNow: Self.followAfterEvent))
      return
    }
    if ring.isRetracted {
      steadyFrames += 1
      guard steadyFrames >= Self.settleFrames else { return }
    }
    let motion: Ring.Motion = glideNext ? .glide : ring.isRetracted ? .emerge : .none
    glideNext = false
    // Asked each time, not only when the frame changes: the window server may report an app's new
    // corners a moment after its window has moved
    ring.show(
      frame: frame, corners: CornerRadii.of(target, frame: frame),
      below: SkyLight.shared?.isBelow(target) ?? false, motion: motion)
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
  /// Moving to another window: quick, as focus moves many times a day
  private static let glide: CFTimeInterval = 0.12
  /// Drawing into the window as it reshapes, and back out once it has
  private static let retract: CFTimeInterval = 0.1
  private static let emerge: CFTimeInterval = 0.15
  private static let easeOut = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)

  /// How the ring gets to where it is shown next
  enum Motion {
    /// At once: the window moved under it
    case none
    /// Sliding and reshaping from where it was: another window has focus
    case glide
    /// Coming back out of the window, thin and clear to full: the window has reshaped
    case emerge
  }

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
  /// Drawn into its window while the window reshapes
  private(set) var isRetracted = false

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

  /// Fits the ring over `frame` with `corners`, getting there by `motion`, and orders it in if it
  /// is out. A glide from nowhere, or onto another screen, is at once.
  func show(frame: CGRect, corners: WindowCorners, below: Bool, motion: Motion) {
    let ordered = !window.isVisible
    if below != shownBelow {
      window.level = below ? .normal : Self.level
    }
    let screen = NSScreen.screens.first { $0.frame.intersects(frame) }?.frame ?? frame
    var motion = motion
    if screen != window.frame {
      window.setFrame(screen, display: false)
      motion = motion == .glide ? .none : motion
    }
    if ordered || shownFrame == .zero, motion == .glide { motion = .none }
    let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    if frame != shownFrame || corners != shownCorners || motion == .emerge {
      shownFrame = frame
      shownCorners = corners
      let ring = frame.offsetBy(dx: -window.frame.minX, dy: -window.frame.minY)
      layOut(ring, corners, animated: motion == .glide && !reduce)
    }
    if motion == .emerge || isRetracted {
      isRetracted = false
      set(width: width, opacity: 1, over: Self.emerge, reduce: reduce)
    }
    if ordered { window.orderFrontRegardless() }
    // After ordering in, which may set the sublevel afresh
    if below != shownBelow || ordered {
      shownBelow = below
      SkyLight.shared?.setSubLevel(
        below ? Self.subLevelBelow : 0, of: CGWindowID(window.windowNumber))
    }
  }

  /// Draws the ring into its window, which has begun to reshape: thinning and clearing to nothing
  func retractIntoWindow() {
    guard !isRetracted, window.isVisible else { return }
    isRetracted = true
    set(
      width: 0, opacity: 0, over: Self.retract,
      reduce: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
  }

  func hide() {
    window.orderOut(nil)
    shownFrame = .zero
  }

  /// The rings' width and the gradient's opacity, animated over `duration`; with Reduce Motion,
  /// only the opacity changes and the width is set at once
  private func set(width: CGFloat, opacity: Float, over duration: CFTimeInterval, reduce: Bool) {
    CATransaction.begin()
    CATransaction.setAnimationDuration(duration)
    CATransaction.setAnimationTimingFunction(Self.easeOut)
    gradient.opacity = opacity
    CATransaction.commit()
    CATransaction.begin()
    CATransaction.setDisableActions(reduce)
    CATransaction.setAnimationDuration(duration)
    CATransaction.setAnimationTimingFunction(Self.easeOut)
    for ring in rings { ring.borderWidth = reduce ? self.width : width }
    CATransaction.commit()
  }

  /// Lays the four pieces over `ring`, the window's frame in the ring window's content (origin at
  /// its bottom-left), each ring with its corner's radius.
  private func layOut(_ ring: CGRect, _ corners: WindowCorners, animated: Bool) {
    let bounds = CGRect(origin: .zero, size: ring.size)
    let radii = [corners.topLeft, corners.topRight, corners.bottomLeft, corners.bottomRight]
    CATransaction.begin()
    CATransaction.setDisableActions(!animated)
    CATransaction.setAnimationDuration(Self.glide)
    CATransaction.setAnimationTimingFunction(Self.easeOut)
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
