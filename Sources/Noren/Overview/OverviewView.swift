// The overview's tiles: one per workspace, its name in the top-left corner and a picture of each
// of its windows laid out inside it (OverviewLayout). The focused workspace's tile is ringed in
// the accent colour, the one under the pointer in white, at once as the pointer moves. A press on
// a tile chooses it; a press anywhere else takes the overview away.
import AppKit
import NorenCore

final class OverviewView: NSView {
  private static let radius: CGFloat = 12
  private static let pictureRadius: CGFloat = 6
  /// Around the windows inside a tile; more at the top, for the name
  private static let inset = NSEdgeInsets(top: 40, left: 14, bottom: 14, right: 14)
  private static let windowGap: CGFloat = 10
  private static let ring: CGFloat = 3
  private static let iconSide: CGFloat = 64
  private static let pictureFade: TimeInterval = 0.1

  /// A tile was pressed: its workspace's name
  var chosen: ((String) -> Void)?
  /// A press outside the tiles
  var dismissed: (() -> Void)?
  private var tiles: [(name: String, view: NSView, isFocused: Bool)] = []
  /// Each window's picture, by the window server's id
  private var pictureViews: [CGWindowID: NSView] = [:]
  private var hovered: Int?

  override var isFlipped: Bool { true }

  /// The size, in pixels, each window's picture is shown at.
  var pictureSizes: [CGWindowID: CGSize] {
    let scale = window?.backingScaleFactor ?? 2
    return pictureViews.mapValues {
      CGSize(width: $0.bounds.width * scale, height: $0.bounds.height * scale)
    }
  }

  /// Adds `workspace`'s tile at `frame`, each window at its shape in `frames` (the window
  /// server's), or the screen's shape without one, shown as in `pictures` or as its app's icon.
  func addTile(
    _ workspace: OverviewWorkspaces.Workspace, at frame: CGRect, screenAspect: Double,
    frames: [CGWindowID: CGRect], pictures: [CGWindowID: CGImage]
  ) {
    let tile = FlippedView(frame: frame)
    tile.wantsLayer = true
    tile.layer?.backgroundColor = NSColor(white: 1, alpha: 0.08).cgColor
    tile.layer?.cornerRadius = Self.radius
    tile.layer?.borderWidth = Self.ring
    addSubview(tile)
    tiles.append((workspace.name, tile, workspace.isFocused))
    ring(tiles.count - 1)

    let label = NSTextField(labelWithString: workspace.name)
    label.font = .monospacedDigitSystemFont(ofSize: 15, weight: .semibold)
    label.textColor = .white
    label.sizeToFit()
    label.frame.origin = CGPoint(x: Self.inset.left, y: (Self.inset.top - label.frame.height) / 2)
    tile.addSubview(label)

    let area = CGRect(
      x: Self.inset.left, y: Self.inset.top,
      width: frame.width - Self.inset.left - Self.inset.right,
      height: frame.height - Self.inset.top - Self.inset.bottom)
    let aspects = workspace.windows.map { window in
      guard let id = window.nativeId, let frame = frames[id], frame.height > 0 else {
        return screenAspect
      }
      return Double(frame.width / frame.height)
    }
    let placed = OverviewLayout.pack(aspects, in: area.size, gap: Self.windowGap)
    for (window, place) in zip(workspace.windows, placed) {
      let picture = NSView(frame: place.offsetBy(dx: area.minX, dy: area.minY))
      picture.wantsLayer = true
      picture.layer?.backgroundColor = NSColor(white: 1, alpha: 0.1).cgColor
      picture.layer?.cornerRadius = Self.pictureRadius
      picture.layer?.masksToBounds = true
      picture.layer?.contentsGravity = .resizeAspect
      tile.addSubview(picture)
      if let id = window.nativeId {
        pictureViews[id] = picture
        if let image = pictures[id] {
          picture.layer?.contents = image
          continue
        }
      }
      let side = min(Self.iconSide, place.width * 0.6, place.height * 0.6)
      let icon = NSImageView(
        frame: CGRect(
          x: (place.width - side) / 2, y: (place.height - side) / 2, width: side, height: side))
      icon.image =
        NSRunningApplication(processIdentifier: window.pid)?.icon
        ?? NSWorkspace.shared.icon(for: .application)
      icon.imageScaling = .scaleProportionallyUpOrDown
      picture.addSubview(icon)
    }
  }

  /// Shows `image` for the window `id`, over its icon or older picture.
  func show(_ image: CGImage, for id: CGWindowID) {
    guard let picture = pictureViews[id], let layer = picture.layer else { return }
    let fade = CATransition()
    fade.type = .fade
    fade.duration = Self.pictureFade
    layer.add(fade, forKey: nil)
    for icon in picture.subviews { icon.removeFromSuperview() }
    layer.contents = image
  }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    for area in trackingAreas { removeTrackingArea(area) }
    addTrackingArea(
      NSTrackingArea(
        rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
        owner: self))
  }

  override func mouseMoved(with event: NSEvent) {
    hover(tile(at: event))
  }

  override func mouseExited(with event: NSEvent) {
    hover(nil)
  }

  override func mouseDown(with event: NSEvent) {
    if let index = tile(at: event) { chosen?(tiles[index].name) } else { dismissed?() }
  }

  private func tile(at event: NSEvent) -> Int? {
    let point = convert(event.locationInWindow, from: nil)
    return tiles.firstIndex { $0.view.frame.contains(point) }
  }

  private func hover(_ index: Int?) {
    guard index != hovered else { return }
    let before = hovered
    hovered = index
    for changed in [before, index].compactMap(\.self) { ring(changed) }
  }

  private func ring(_ index: Int) {
    let color: NSColor =
      if tiles[index].isFocused { .controlAccentColor } else if index == hovered {
        NSColor(white: 1, alpha: 0.7)
      } else { .clear }
    tiles[index].view.layer?.borderColor = color.cgColor
  }
}

/// A view laid out from its top-left corner, as the overview's layout is.
private final class FlippedView: NSView {
  override var isFlipped: Bool { true }
}
