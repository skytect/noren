// Windows that are not tiles, and what the mouse and the apps tell the layout. Floating windows
// are dialogs, panels and fixed-size windows (the window classifier's `.float`): they open centred
// on their display, sit over the columns, and belong to a workspace, so they leave and come back
// with it, like niri's floating layer (niri 0e0d706c src/layout/floating.rs). Their app or the
// person places them; the layout only remembers where.
//
// Also here: an app's least size, learned from what it reports, and dragging a column's edge.

import CoreGraphics

/// A window over the columns.
public struct FloatingWindow: Equatable, Sendable, Codable {
  public let window: WindowID
  /// In the display's view: points from its top-left, y down.
  public internal(set) var frame: CGRect
  /// As for a tile: the shown frame's distance from `frame`, gliding back. Not saved.
  var motion: FrameMotion?
  /// As for a tile: when its open animation starts. Not saved.
  var opening: Double?

  private enum CodingKeys: String, CodingKey {
    case window, frame
  }
}

/// A window taken out of a workspace, to put into another.
enum RemovedWindow {
  case tile(Tile, ColumnWidth)
  case floating(FloatingWindow)
}

/// The edges of a window being dragged.
public struct ResizeEdges: OptionSet, Hashable, Sendable {
  public let rawValue: Int
  public init(rawValue: Int) { self.rawValue = rawValue }

  public static let left = ResizeEdges(rawValue: 1)
  public static let right = ResizeEdges(rawValue: 2)
  public static let top = ResizeEdges(rawValue: 4)
  public static let bottom = ResizeEdges(rawValue: 8)
}

/// A drag of a tile's edges in progress (niri `InteractiveResize`, scrolling.rs:3607-3720).
struct InteractiveResize: Equatable, Sendable {
  let window: WindowID
  let edges: ResizeEdges
  /// The tile's size when the drag began; the drag's distance is added to it.
  let originalSize: CGSize
}

extension Workspace {
  // MARK: Floating windows

  func floatingIndex(of window: WindowID) -> Int? {
    floating.firstIndex { $0.window == window }
  }

  /// Opens `window` at `size`, centred in the working area and no larger than it, on top and
  /// focused.
  mutating func addFloating(_ window: WindowID, size: CGSize, _ area: LayoutArea) {
    let width = min(size.width, area.work.width)
    let height = min(size.height, area.work.height)
    let frame = CGRect(
      x: area.work.midX - width / 2, y: area.work.midY - height / 2, width: width, height: height)
    insertFloating(FloatingWindow(window: window, frame: frame), area)
  }

  /// Puts `float` on top and focuses it, moved inside the working area if it came from somewhere
  /// it would not be.
  mutating func insertFloating(_ float: FloatingWindow, _ area: LayoutArea) {
    var float = float
    let work = area.work
    let size = CGSize(
      width: min(float.frame.width, work.width), height: min(float.frame.height, work.height))
    let x = min(max(float.frame.minX, work.minX), work.maxX - size.width)
    let y = min(max(float.frame.minY, work.minY), work.maxY - size.height)
    float.frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
    floating.append(float)
    focusesFloating = true
  }

  /// Raises and focuses `window` if it floats here.
  mutating func raiseFloating(_ window: WindowID) -> Bool {
    guard let index = floatingIndex(of: window) else { return false }
    floating.append(floating.remove(at: index))
    focusesFloating = true
    return true
  }

  /// Takes the floating window `window` to where its app or the person put it.
  mutating func placeFloating(_ window: WindowID, at frame: CGRect) {
    guard let index = floatingIndex(of: window) else { return }
    floating[index].frame = frame
  }

  // MARK: Any window

  /// Removes `window`, tile or floating.
  mutating func remove(_ window: WindowID, _ context: LayoutContext) -> RemovedWindow? {
    if let index = floatingIndex(of: window) {
      let float = floating.remove(at: index)
      if floating.isEmpty { focusesFloating = false }
      return .floating(float)
    }
    return removeWindow(window, context).map { .tile($0, $1) }
  }

  /// Puts a removed window in, focused: a tile as a new column right of focus.
  mutating func insert(_ removed: RemovedWindow, _ context: LayoutContext) {
    switch removed {
    case .tile(let tile, let width):
      focusesFloating = false
      let column = Column(tile: tile, width: width, presets: context.options.presetWidths)
      addColumn(column, activate: true, context)
    case .floating(let float): insertFloating(float, context.area)
    }
  }

  // MARK: What apps keep

  /// Records that the app shows `window` at `size` after being asked for its laid-out size: a
  /// size larger than asked is the least the app keeps, and the tile is never laid out smaller.
  mutating func observeSize(_ window: WindowID, _ size: CGSize, _ context: LayoutContext) {
    guard let c = columnIndex(of: window), let t = columns[c].index(of: window) else { return }
    let laidOut = columns[c].tileFrames(context.area)[t].size
    var minimum = columns[c].tiles[t].minimumSize
    if size.width > laidOut.width + 1 { minimum.width = size.width }
    if size.height > laidOut.height + 1 && !columns[c].isTabbed { minimum.height = size.height }
    columns[c].tiles[t].minimumSize = minimum
    // The active column may have grown out of view (niri `update_window`, scrolling.rs:1420-1437).
    if c == activeColumn && resize == nil { revealActiveColumn(context) }
  }

  // MARK: Dragging an edge (niri scrolling.rs:3607-3720)

  /// Starts a drag of `edges` of tile `window`; the view stops where it is.
  mutating func beginResize(_ window: WindowID, edges: ResizeEdges, _ context: LayoutContext) {
    guard resize == nil, let c = columnIndex(of: window), !columns[c].isFullscreen,
      let t = columns[c].index(of: window)
    else { return }
    let size = columns[c].tileFrames(context.area)[t].size
    resize = InteractiveResize(window: window, edges: edges, originalSize: size)
    view = .still(view.current(at: context.now))
    if !edges.isDisjoint(with: [.left, .right]) { columns[c].forgetWidthFloors() }
    if !edges.isDisjoint(with: [.top, .bottom]) { columns[c].tiles[t].minimumSize.height = 0 }
  }

  /// Follows the mouse 1:1: `delta` is its distance from where the drag began. Dragging a left
  /// edge keeps the right edge still on screen.
  mutating func trackResize(by delta: CGSize, _ context: LayoutContext) {
    guard let resize, let c = columnIndex(of: resize.window),
      let t = columns[c].index(of: resize.window)
    else { return }
    let area = context.area
    if !resize.edges.isDisjoint(with: [.left, .right]) {
      var dx = resize.edges.contains(.left) ? -delta.width : delta.width
      if context.options.centering == .always { dx *= 2 }
      let before = columns[c].resolvedWidth(area)
      columns[c].width = .fixed(max(resize.originalSize.width + dx, 1).rounded())
      columns[c].presetIndex = nil
      columns[c].isFullWidth = false
      if c == activeColumn {
        if context.options.centering == .always {
          view = .still(centredOffset(at: nil, column: c, area))
        } else if resize.edges.contains(.left) {
          view.shift(by: columns[c].resolvedWidth(area) - before)
        }
      }
    }
    if !resize.edges.isDisjoint(with: [.top, .bottom]) && !(resize.edges.contains(.top) && t == 0) {
      let dy = resize.edges.contains(.top) ? -delta.height : delta.height
      columns[c].setHeight(
        .fixed(max(resize.originalSize.height + dy, 1).rounded()), ofTile: t, area)
    }
  }

  /// Ends the drag and brings the active column into view, whichever column was dragged: the view
  /// stopped as the drag began, maybe short of it (niri brings it in only for the active one,
  /// scrolling.rs:3703-3720, and can leave focus off screen so).
  mutating func endResize(_ context: LayoutContext) {
    guard resize != nil else { return }
    resize = nil
    animateView(toColumn: activeColumn, from: nil, context)
  }
}
