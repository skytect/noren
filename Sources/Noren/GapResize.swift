// Dragging the gap between tiled windows resizes them (GapHit says which), as Hyprland's
// resize_on_border does; where gaps cross, both ways. Drag's event tap hands over a plain press
// that lands on no window, and the drag after it. The gap follows the pointer: where it was grabbed
// is kept as an offset from the right and bottom edges of the windows before the gap, and each
// resize asks `aerospace resize` for the distance from that edge to the pointer now, never a sum
// of moves, so it cannot drift from the pointer. Moves come faster than AeroSpace answers; while a
// resize is under way the pointer just moves, and the next one goes from where it is then.
// A resize that leaves a window spilling over its neighbour or off the screen, past where it did
// as the drag began, its app keeping it at the least size it allows, is taken back by that much
// (NorenCore/TileSpill): the gap stops right at that size, and goes again once the pointer is back
// on the other side of it.
//
// Over a gap the pointer is a resize arrow. Only the app under the pointer may set the cursor, the
// desktop here, unless the window server lets noren's connection set it in the background
// (SkyLight's SetsCursorInBackground, the property other window managers set for the same).
//
// The tiled windows on the visible workspaces are listed again when AeroSpace says those tiles
// changed (layout-changed, nix/aerospace/tile-sizes.patch) or another workspace shows; their frames
// are read from the window server at each look, so they are never stale.
import AppKit
import NorenCore
import Synchronization
import os

final class GapResize {
  private nonisolated struct TiledWindow {
    let id: UInt32
    let nativeId: CGWindowID
  }

  private nonisolated struct LayoutCache {
    var tiled: [TiledWindow] = []
    var tiles: [GapHit.Tile] = []
    var screens: [CGRect] = []
  }

  private let log = Logger(subsystem: "local.noren", category: "gaps")
  private let aeroSpace: AeroSpaceClient
  /// Cached tiled windows, their frames, and active display bounds. Drag's tap reads them on its
  /// own thread for each press without WindowServer IPC.
  private let cache = Mutex(LayoutCache())
  private var tiledIds: Set<CGWindowID> = []
  private var refreshScheduled = false
  /// The listings, one at a time
  private let listings = SerialQueue()
  /// The resize under way: its gap, and where the pointer was grabbed from its edges
  private var resizing: (hit: GapHit, grab: CGVector)?
  /// The pointer now, which the gap follows
  private var pointer = CGPoint.zero
  /// The way, -1 or 1 on each axis, the gap can go no further: an app's least size is there
  private var stopped = CGVector.zero
  /// The tiled windows' frames as the drag began: how far windows spill is measured against it
  private var startFrames: [CGWindowID: CGRect] = [:]
  /// Resizing towards the pointer, nil when nothing is
  private var sending: Task<Void, Never>?
  /// Whether noren set the cursor, and so must give it back
  private var cursorSet = false

  init(aeroSpace: AeroSpaceClient) {
    self.aeroSpace = aeroSpace
  }

  func start() {
    SkyLight.shared?.setCursorInBackground()
    NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [unowned self] _ in
      hover(at: Self.pointer)
    }
    WindowEvents.observe { [unowned self] event in
      if case .changed(let window) = event, tiledIds.contains(window) {
        scheduleRefresh()
      }
    }
    NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
    ) { [unowned self] _ in
      MainActor.assumeIsolated { scheduleRefresh() }
    }
  }

  /// Lists the tiled windows again when other workspaces show or the tiles on one showing changed
  func handle(_ event: AeroSpaceEvent) {
    switch event {
    case .connected, .layoutChanged, .focusedWorkspaceChanged: break
    default: return
    }
    listings.enqueue { [self] in
      do {
        let tiled = try await aeroSpace.snapshot().windows.compactMap { window -> TiledWindow? in
          guard window.isWorkspaceVisible,
            window.layout.hasSuffix("_tiles") || window.layout.hasSuffix("_accordion"),
            let nativeId = window.nativeId
          else { return nil }
          return TiledWindow(id: window.id, nativeId: nativeId)
        }
        tiledIds = Set(tiled.map(\.nativeId))
        let frames = WindowFrames.of(tiled.map(\.nativeId))
        let tiles = tiled.compactMap { window in
          frames[window.nativeId].map { GapHit.Tile(id: window.id, frame: $0) }
        }
        let screens = WindowFrames.screens()
        cache.withLock {
          $0.tiled = tiled
          $0.tiles = tiles
          $0.screens = screens
        }
      } catch {
        log.error("could not list the windows: \(error, privacy: .public)")
      }
    }
  }

  /// The gap at `point` (the window server's coordinates), if a press there resizes. Safe off the
  /// main thread; uses cached frames with no WindowServer IPC.
  nonisolated func hit(at point: CGPoint) -> GapHit? {
    cache.withLock { GapHit(at: point, among: $0.tiles, screens: $0.screens) }
  }

  /// Starts resizing `hit`'s windows from `point`
  func begin(_ hit: GapHit, at point: CGPoint) {
    startFrames = WindowFrames.of(tiled.map(\.nativeId))
    let edge = edges(of: hit)
    resizing = (hit, CGVector(dx: point.x - (edge.x ?? 0), dy: point.y - (edge.y ?? 0)))
    pointer = point
    showCursor(for: hit)
  }

  var isResizing: Bool { resizing != nil }

  /// Follows the pointer to `point`
  func drag(to point: CGPoint) {
    guard let (hit, _) = resizing else { return }
    pointer = point
    showCursor(for: hit)
    if sending == nil { send() }
  }

  func end() {
    sending?.cancel()
    sending = nil
    resizing = nil
    startFrames = [:]
    stopped = .zero
    refreshFrames()
    hover(at: Self.pointer)
  }

  private func scheduleRefresh() {
    guard !refreshScheduled else { return }
    refreshScheduled = true
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.refreshScheduled = false
      self.refreshFrames()
    }
  }

  private func refreshFrames() {
    let tiled = self.tiled
    let frames = WindowFrames.of(tiled.map(\.nativeId))
    let tiles = tiled.compactMap { window in
      frames[window.nativeId].map { GapHit.Tile(id: window.id, frame: $0) }
    }
    let screens = WindowFrames.screens()
    cache.withLock {
      $0.tiles = tiles
      $0.screens = screens
    }
  }

  /// Resizes until the gap is under the pointer, whole points at a time, or stopped there
  private func send() {
    sending = Task {
      while let (hit, grab) = resizing {
        let edge = edges(of: hit)
        let dx = Self.allowed(edge.x.map { pointer.x - grab.dx - $0 } ?? 0, &stopped.dx)
        let dy = Self.allowed(edge.y.map { pointer.y - grab.dy - $0 } ?? 0, &stopped.dy)
        guard dx != 0 || dy != 0 else { break }
        if let id = hit.width, dx != 0, await !resize(id, "width", dx) {
          stopped.dx = dx.sign == .plus ? 1 : -1
        }
        if let id = hit.height, dy != 0, await !resize(id, "height", dy) {
          stopped.dy = dy.sign == .plus ? 1 : -1
        }
        // The next distance is read from where the windows are: wait a moment for them to get there.
        // A resize AeroSpace did not carry out stops the gap that way too, so this never spins.
        let moved = await edges(of: hit, changedFrom: edge, waitX: dx != 0, waitY: dy != 0)
        guard resizing != nil, !Task.isCancelled else { break }
        if dx != 0, moved.x == edge.x { stopped.dx = dx.sign == .plus ? 1 : -1 }
        if dy != 0, moved.y == edge.y { stopped.dy = dy.sign == .plus ? 1 : -1 }
      }
      sending = nil
    }
  }

  /// `distance` in whole points, or 0 when it goes on the way the gap is `stopped`; going back
  /// the other way lets it go again
  private static func allowed(_ distance: CGFloat, _ stopped: inout CGFloat) -> CGFloat {
    let whole = distance.rounded(.towardZero)
    if stopped != 0, whole * stopped < 0 { stopped = 0 }
    return whole * stopped > 0 ? 0 : whole
  }

  /// `hit`'s edges once all requested axes differ from `before`, or after 150 ms: an app takes its
  /// new size a moment after AeroSpace sets it
  private func edges(
    of hit: GapHit, changedFrom before: (x: CGFloat?, y: CGFloat?), waitX: Bool, waitY: Bool
  ) async -> (x: CGFloat?, y: CGFloat?) {
    for _ in 0..<30 {
      guard !Task.isCancelled else { break }
      let now = edges(of: hit)
      if (!waitX || now.x != before.x) && (!waitY || now.y != before.y) { return now }
      try? await Task.sleep(for: .milliseconds(5))
    }
    return edges(of: hit)
  }

  /// The right edge of `hit`'s window left of the gap and the bottom edge of its window above it,
  /// as the window server has them now
  private func edges(of hit: GapHit) -> (x: CGFloat?, y: CGFloat?) {
    let native = { (id: UInt32?) in id.flatMap { id in self.tiled.first { $0.id == id }?.nativeId }
    }
    let frames = WindowFrames.of([native(hit.width), native(hit.height)].compactMap { $0 })
    return (
      native(hit.width).flatMap { frames[$0]?.maxX },
      native(hit.height).flatMap { frames[$0]?.maxY }
    )
  }

  /// Resizes `window` by `by` points at once; false when the windows now spill further than
  /// when the drag began, past an app's least size, and were taken back by as much. Frames are read
  /// without waiting, so an app slow to take its size is caught at a later step; only after a take
  /// back does it wait for them to settle, so it is not counted twice.
  private func resize(_ window: UInt32, _ dimension: String, _ by: CGFloat) async -> Bool {
    let windows = tiled.map(\.nativeId)
    do {
      _ = try await aeroSpace.run(
        ["resize", "--window-id", String(window), dimension, Self.amount(by)])
      guard resizing != nil, !Task.isCancelled else { return true }
      let now = WindowFrames.of(windows)
      let overshoot = TileSpill.overshoot(
        from: windows.compactMap { startFrames[$0] }, to: windows.compactMap { now[$0] },
        screens: WindowFrames.screens(), along: dimension == "width" ? .width : .height)
      guard overshoot > 0 else { return true }
      _ = try await aeroSpace.run(
        [
          "resize", "--window-id", String(window), dimension,
          Self.amount(CGFloat(overshoot) * (by > 0 ? -1 : 1)),
        ])
      _ = await Self.settled(windows)
      return false
    } catch {
      log.error("could not resize window \(window): \(error, privacy: .public)")
      return true
    }
  }

  private static func amount(_ by: CGFloat) -> String {
    (by > 0 ? "+" : "-") + String(Int(abs(by)))
  }

  /// WindowFrames.settled, off the main thread: it waits
  @concurrent
  private nonisolated static func settled(_ windows: [CGWindowID]) async -> [CGWindowID: CGRect] {
    WindowFrames.settled(windows)
  }

  /// Shows the resize arrow over a gap, and gives the cursor back once off it
  private func hover(at point: CGPoint) {
    guard resizing == nil else { return }
    if let hit = hit(at: point) {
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

  private nonisolated var tiled: [TiledWindow] { cache.withLock(\.tiled) }

  /// The pointer in the window server's coordinates
  private static var pointer: CGPoint {
    CGEvent(source: nil)?.location ?? .zero
  }
}
