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
// The ring keeps out of the way of motion. Focus going to another window moves it there at once
// (focus moves many times a day). A window the pointer drags or resizes is followed frame by
// frame. A window moved any other way, as AeroSpace re-tiling it, glides there under the Dock
// payload's cover (Dock/glide.m) while its frame is already the new one: the ring leaves at once
// and fades back in, quickly, once the frame has held for as long as a glide takes
// (NOR_GLIDE_RESPONSE), instead of jumping ahead of the window or trailing every step. So too on a
// workspace switch, while the workspace's windows slide in. The ring is
// drawn in a window covering its window's screen, so it moves on the GPU, not by resizing a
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
import os

final class Border: Part {
  /// How long the ring follows every frame after something moved the window, or may have
  private static let followAfterEvent: TimeInterval = 0.5
  /// How long a window's frame must hold, after a move the pointer did not make, before the ring
  /// comes back over it: as long as the payload's glide takes
  private static let settle: TimeInterval = NOR_GLIDE_RESPONSE
  /// How long after Drag's last move the window counts as moved by the pointer
  private static let dragMoveHold: TimeInterval = 0.1
  /// How far, in points, a window's edge must go to count as moved: an app answering a frame it
  /// already has may nudge its window by a point
  private static let moveSlack: CGFloat = 2

  private let log = Logger(subsystem: "local.noren", category: "border")
  private let config: BorderConfig
  private let aeroSpace: AeroSpaceClient
  private let isHeld: (CGWindowID) -> Bool
  /// Whether windows glide under the Dock payload's covers (Motion): only then does the ring wait
  private let glides: Bool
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
  /// The focused window's frame at the last fit, to tell when it moves
  private var lastFrame: CGRect?
  /// When the focused window last moved without the pointer moving it
  private var movedAt = Date.distantPast
  /// Until when Drag counts as moving the window: it takes the mouse from every other app, so
  /// macOS reads the button as up
  private var draggedUntil = Date.distantPast
  /// The latest read of the focused window; each waits for the one before, so the ring ends on
  /// the window focused last
  private var following: Task<Void, Never>?

  /// `isHeld` tells whether the Dock payload holds a new window hidden, or it is still fading in.
  init(
    config: BorderConfig, glides: Bool, aeroSpace: AeroSpaceClient,
    isHeld: @escaping (CGWindowID) -> Bool
  ) {
    self.config = config
    self.glides = glides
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
    case .focusedWorkspaceChanged:
      // The workspace's windows pan in (Dock/glide.m): the ring waits for them
      if glides {
        movedAt = Date()
        ring.leave()
      }
      readFocusedWindow()
    // A binding may have made the window fill its monitor, or float it
    case .connected, .focusChanged, .bindingTriggered:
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

  /// Follows the window every frame for a moment, a window the pointer moves, without fitting the
  /// ring now if it already is. Called by Drag for each move of a window it drags: it takes those
  /// mouse events from every other app, the global monitor below included.
  func dragged() {
    draggedUntil = Date(timeIntervalSinceNow: Self.dragMoveHold)
    follow()
  }

  /// Follows the window every frame for a moment, without fitting the ring now if it already is.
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
      lastFrame = nil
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
  /// window the pointer moves is followed as it goes; one moved otherwise has the ring leave until
  /// its frame has held for `settle`.
  private func fit() {
    guard let target, !isHeld(target), let frame = Self.frame(of: target) else {
      ring.hide()
      lastFrame = nil
      return
    }
    let moved = lastFrame.map { Self.differs($0, frame) } ?? false
    lastFrame = frame
    let now = Date()
    let byPointer = NSEvent.pressedMouseButtons != 0 || draggedUntil > now
    if moved, !byPointer, glides {
      movedAt = now
      ring.leave()
      // Followed until it holds still
      followUntil = max(followUntil, now.addingTimeInterval(Self.followAfterEvent))
      return
    }
    if ring.isAway, !byPointer, now.timeIntervalSince(movedAt) < Self.settle { return }
    // Asked each time, not only when the frame changes: the window server may report an app's new
    // corners a moment after its window has moved
    ring.show(
      frame: frame, corners: CornerRadii.of(target, frame: frame),
      below: SkyLight.shared?.isBelow(target) ?? false)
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
