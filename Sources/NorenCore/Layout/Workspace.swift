// One workspace: a strip of columns scrolled by a view, after niri's `ScrollingSpace` (niri
// 0e0d706c src/layout/scrolling.rs). The view offset is kept relative to the active column, so a
// window opening or closing to the left never moves the focused one (scrolling.rs:52-57).
//
// This file holds the structure and the view; motion of the windows themselves is not here. The
// Layout keeps every window's shown frame continuous across each change and lets it glide to its
// new place, which is what niri's per-operation `animate_move_*_from` calls amount to.

import CoreGraphics

/// A stable id for a workspace; it never changes when workspaces are added, removed or reordered.
public struct WorkspaceID: Hashable, Sendable, Codable, CustomStringConvertible {
  public let raw: UInt64
  public init(_ raw: UInt64) { self.raw = raw }
  public var description: String { "workspace-\(raw)" }
}

/// Where the view is, relative to the active column's left edge (niri `ViewOffset`,
/// scrolling.rs:121-127).
enum ViewOffset: Equatable, Sendable {
  case still(Double)
  case moving(Spring)
  case tracking(ViewGesture)
  case edgeScrolling(EdgeScroll)

  func current(at time: Double) -> Double {
    switch self {
    case .still(let offset): offset
    case .moving(let spring): spring.value(at: time)
    case .tracking(let gesture): gesture.current
    case .edgeScrolling(let scroll): scroll.value(at: time)
    }
  }

  func velocity(at time: Double) -> Double {
    switch self {
    case .moving(let spring): spring.velocity(at: time)
    case .edgeScrolling(let scroll): scroll.velocity(at: time)
    case .still, .tracking: 0
    }
  }

  /// Where the view is headed (niri `ViewOffset::target`, scrolling.rs:3899-3906).
  var target: Double {
    switch self {
    case .still(let offset): offset
    case .moving(let spring): spring.target
    case .tracking(let gesture): gesture.current
    case .edgeScrolling(let scroll): scroll.from
    }
  }

  /// A value fit to save and restore later: never one mid-motion (niri `stationary`,
  /// scrolling.rs:3911-3918).
  var stationary: Double {
    switch self {
    case .still(let offset): offset
    case .moving(let spring): spring.target
    case .tracking(let gesture): gesture.stationary
    case .edgeScrolling(let scroll): scroll.from
    }
  }

  var isTracking: Bool {
    if case .tracking = self { return true }
    return false
  }

  var isEdgeScrolling: Bool {
    if case .edgeScrolling = self { return true }
    return false
  }

  func isSettled(at time: Double) -> Bool {
    switch self {
    case .still: true
    case .moving(let spring): spring.isSettled(at: time)
    case .tracking, .edgeScrolling: false
    }
  }

  /// Re-expresses the offset against a column `delta` further left (niri `offset`,
  /// scrolling.rs:3940-3950).
  mutating func shift(by delta: Double) {
    switch self {
    case .still(let offset): self = .still(offset + delta)
    case .moving(var spring):
      spring.shift(by: delta)
      self = .moving(spring)
    case .tracking(var gesture):
      gesture.stationary += delta
      gesture.deltaFromTracker += delta
      gesture.current += delta
      self = .tracking(gesture)
    case .edgeScrolling(var scroll):
      scroll.from += delta
      scroll.lower += delta
      scroll.upper += delta
      self = .edgeScrolling(scroll)
    }
  }
}

/// The view scrolling on its own while a dragged window is held near the edge of the display
/// (niri's DnD edge scroll, workspace.rs:1942-1969 and scrolling.rs:3194-3266): at a speed set by
/// how deep in the edge zone the pointer is, from `since`, kept within the strip. A function of
/// time, so it scrolls on while the pointer rests there.
struct EdgeScroll: Equatable, Sendable {
  /// The edge zone's width (niri's `trigger-width`, from GTK 4).
  static let zone = 30.0
  /// How long the pointer must be in the zone before the view moves (niri's `delay-ms`), so
  /// crossing between displays does not scroll.
  static let delay = 0.1
  /// The speed deep in the zone, points per second (niri's `max-speed`).
  static let maxSpeed = 1500.0

  var from: Double
  var since: Double
  var speed: Double
  var lower: Double
  var upper: Double

  func value(at time: Double) -> Double {
    min(max(from + speed * max(time - since, 0), lower), upper)
  }

  func velocity(at time: Double) -> Double {
    let value = value(at: time)
    return time < since || value <= lower || value >= upper ? 0 : speed
  }
}

/// A view swipe in progress (niri `ViewGesture`, scrolling.rs:129-148).
struct ViewGesture: Equatable, Sendable {
  var tracker = SwipeTracker()
  /// Points of view movement per unit of the deltas followed: touchpad travel, or the pointer's
  /// points through the overview's zoom (niri's `is_touchpad`, scrolling.rs:3076-3098)
  var scale: Double
  var deltaFromTracker: Double
  var current: Double
  var stationary: Double
}

/// What a workspace operation needs to know about where it is laid out.
struct LayoutContext {
  var area: LayoutArea
  var options: LayoutOptions
  var now: Double
}

/// A workspace's columns, its view, and the windows floating over them.
public struct Workspace: Equatable, Sendable {
  /// Touchpad travel that scrolls the view one working-area width (niri
  /// `VIEW_GESTURE_WORKING_AREA_MOVEMENT`, scrolling.rs:31-32).
  public static let viewGestureTravel = 1200.0

  public let id: WorkspaceID
  /// Set for the workspaces named in the config or by `nameWorkspace`; a named workspace stays
  /// when empty.
  public internal(set) var name: String?
  public internal(set) var columns: [Column] = []
  public internal(set) var activeColumn = 0
  var view = ViewOffset.still(0)
  /// The view offset to go back to when the column just opened right of focus closes (niri
  /// `activate_prev_column_on_removal`, scrolling.rs:59-69).
  var activatePrevColumnOnRemoval: Double?
  /// The view offset to go back to when the active column leaves fullscreen.
  var viewOffsetToRestore: Double?
  /// The display this workspace was made on, to go back to when it reconnects.
  var originalDisplay: DisplayID
  /// Windows over the columns, bottom first; the last is on top.
  public internal(set) var floating: [FloatingWindow] = []
  /// Whether focus is on the top floating window rather than the columns.
  public internal(set) var focusesFloating = false
  /// A column edge being dragged with the mouse.
  var resize: InteractiveResize?

  init(id: WorkspaceID, name: String? = nil, display: DisplayID) {
    self.id = id
    self.name = name
    self.originalDisplay = display
  }

  public var isEmpty: Bool { columns.isEmpty && floating.isEmpty }

  public var windows: [WindowID] {
    columns.flatMap { $0.tiles.map(\.window) } + floating.map(\.window)
  }

  public var activeWindow: WindowID? {
    if focusesFloating, let top = floating.last { return top.window }
    return columns.isEmpty ? nil : columns[activeColumn].activeWindow
  }

  func columnIndex(of window: WindowID) -> Int? { columns.firstIndex { $0.contains(window) } }

  // MARK: Geometry

  /// Each column's left edge in the strip, plus one past the last (niri `column_xs`,
  /// scrolling.rs:2352-2365).
  func columnXs(_ area: LayoutArea) -> [Double] {
    var x = 0.0
    var xs: [Double] = []
    for column in columns {
      xs.append(x)
      x += column.resolvedWidth(area) + area.gaps
    }
    xs.append(x)
    return xs
  }

  func columnX(_ index: Int, _ area: LayoutArea) -> Double { columnXs(area)[index] }

  /// A tile where the layout puts it.
  struct LaidOutTile {
    var tile: Tile
    /// In the display's view.
    var frame: CGRect
    /// A tab of a tabbed column other than its active one, which is never shown.
    var isBackgroundTab: Bool
  }

  /// Each tile's laid-out frame in the display's view, with the view offset `offset`.
  func laidOutTiles(_ area: LayoutArea, viewOffset offset: Double) -> [LaidOutTile] {
    guard !columns.isEmpty else { return [] }
    let xs = columnXs(area)
    let viewX = xs[activeColumn] + offset
    var result: [LaidOutTile] = []
    for (index, column) in columns.enumerated() {
      for (tileIndex, frame) in column.tileFrames(area).enumerated() {
        result.append(
          LaidOutTile(
            tile: column.tiles[tileIndex], frame: frame.offsetBy(dx: xs[index] - viewX, dy: 0),
            isBackgroundTab: column.isTabbed && tileIndex != column.activeTile))
      }
    }
    return result
  }

  // MARK: The view (niri scrolling.rs:575-835)

  private func targetViewX(_ area: LayoutArea) -> Double {
    columns.isEmpty ? view.target : columnX(activeColumn, area) + view.target
  }

  private func fitOffset(at targetX: Double?, column index: Int, _ area: LayoutArea) -> Double {
    let column = columns[index]
    if column.isFullscreen { return 0 }
    let x = targetX ?? targetViewX(area)
    let offset = Self.newViewOffset(
      viewX: x + area.work.minX, viewWidth: area.work.width, columnX: columnX(index, area),
      columnWidth: column.resolvedWidth(area), gaps: area.gaps)
    return offset - area.work.minX
  }

  func centredOffset(at targetX: Double?, column index: Int, _ area: LayoutArea) -> Double {
    let column = columns[index]
    let width = column.resolvedWidth(area)
    if column.isFullscreen || area.work.width <= width {
      return fitOffset(at: targetX, column: index, area)
    }
    return -(area.work.width - width) / 2 - area.work.minX
  }

  /// The view offset that shows column `index` after focus came from `previous` (niri
  /// `compute_new_view_offset_for_column`, scrolling.rs:655-713).
  private func viewOffset(
    at targetX: Double?, column index: Int, from previous: Int?, _ context: LayoutContext
  ) -> Double {
    let area = context.area
    switch context.options.centering {
    case .always: return centredOffset(at: targetX, column: index, area)
    case .never: return fitOffset(at: targetX, column: index, area)
    case .onOverflow:
      guard let previous, previous != index else {
        return fitOffset(at: targetX, column: index, area)
      }
      let source = previous > index ? min(index + 1, columns.count - 1) : max(index - 1, 0)
      let sourceX = columnX(source, area)
      let targetColumnX = columnX(index, area)
      let total =
        (sourceX < targetColumnX
          ? targetColumnX - sourceX + columns[index].resolvedWidth(area)
          : sourceX - targetColumnX + columns[source].resolvedWidth(area)) + 2 * area.gaps
      return total <= area.work.width
        ? fitOffset(at: targetX, column: index, area)
        : centredOffset(at: targetX, column: index, area)
    }
  }

  /// The offset that shows a column with the least motion from `viewX` (niri
  /// `compute_new_view_offset`, scrolling.rs:5647-5679).
  static func newViewOffset(
    viewX: Double, viewWidth: Double, columnX: Double, columnWidth: Double, gaps: Double
  ) -> Double {
    if viewWidth <= columnWidth { return 0 }
    let padding = min(max((viewWidth - columnWidth) / 2, 0), gaps)
    let left = columnX - padding
    let right = columnX + columnWidth + padding
    if viewX <= left && right <= viewX + viewWidth { return -(columnX - viewX) }
    let toLeft = abs(viewX - left)
    let toRight = abs(viewX + viewWidth - right)
    return toLeft <= toRight ? -padding : -(viewWidth - padding - columnWidth)
  }

  /// Moves the view to `offset` against column `index`, from where it is now and as fast as it
  /// is going (niri `animate_view_offset_with_config`, scrolling.rs:723-767, without its FIXME).
  mutating func animateView(column index: Int, to offset: Double, _ context: LayoutContext) {
    let area = context.area
    view.shift(by: columnX(activeColumn, area) - columnX(index, area))
    let difference = offset - view.target
    if abs(difference) < 0.5 {
      view.shift(by: difference)
      return
    }
    view = .moving(
      Spring(
        from: view.current(at: context.now), to: offset, velocity: view.velocity(at: context.now),
        at: context.now, parameters: context.options.motion))
  }

  mutating func animateView(
    toColumn index: Int, from previous: Int?, _ context: LayoutContext
  ) {
    animateView(
      column: index, to: viewOffset(at: nil, column: index, from: previous, context), context)
  }

  /// Focuses column `index` and moves the view to show it (niri `activate_column`,
  /// scrolling.rs:804-834).
  mutating func activateColumn(_ index: Int, _ context: LayoutContext) {
    guard activeColumn != index else { return }
    animateView(toColumn: index, from: activeColumn, context)
    activeColumn = index
    activatePrevColumnOnRemoval = nil
    viewOffsetToRestore = nil
  }

  /// Keeps the active column in view after its size changed (niri `update_window`,
  /// scrolling.rs:1420-1437).
  mutating func revealActiveColumn(_ context: LayoutContext) {
    guard !columns.isEmpty, !view.isTracking else { return }
    animateView(toColumn: activeColumn, from: nil, context)
  }

  // MARK: Adding and removing (niri scrolling.rs:903-1275)

  /// Inserts `column` at `index`, or right of the active column, focusing it when `activate`
  /// (niri `add_column`, scrolling.rs:999-1060).
  mutating func addColumn(
    _ column: Column, at index: Int? = nil, activate: Bool, _ context: LayoutContext
  ) {
    let wasEmpty = columns.isEmpty
    let index = index ?? (wasEmpty ? 0 : activeColumn + 1)
    columns.insert(column, at: index)
    if !wasEmpty && index <= activeColumn { activeColumn += 1 }
    guard activate else { return }
    if wasEmpty {
      view = .still(0)
      view = .still(viewOffset(at: nil, column: index, from: nil, context))
    }
    let previousOffset = !wasEmpty && index == activeColumn + 1 ? view.stationary : nil
    activateColumn(index, context)
    activatePrevColumnOnRemoval = previousOffset
  }

  /// Adds `tile` at the bottom of column `index` (niri `add_tile_to_column`, scrolling.rs:925-978).
  mutating func addTile(
    _ tile: Tile, toColumn index: Int, activate: Bool, _ context: LayoutContext
  ) {
    columns[index].insert(tile, at: columns[index].tiles.count)
    guard activate else { return }
    columns[index].activeTile = columns[index].tiles.count - 1
    activateColumn(index, context)
  }

  /// Removes `window`, returning its tile and its column's width.
  mutating func removeWindow(_ window: WindowID, _ context: LayoutContext) -> (Tile, ColumnWidth)? {
    guard let columnIndex = columnIndex(of: window),
      let tileIndex = columns[columnIndex].index(of: window)
    else { return nil }
    return removeTile(column: columnIndex, tile: tileIndex, context)
  }

  /// niri `remove_tile_by_idx`, scrolling.rs:1074-1174.
  private mutating func removeTile(
    column columnIndex: Int, tile tileIndex: Int, _ context: LayoutContext
  )
    -> (Tile, ColumnWidth)
  {
    let width = columns[columnIndex].shownWidth
    if columns[columnIndex].tiles.count == 1 {
      let column = removeColumn(columnIndex, context)
      return (column.tiles[0], width)
    }
    return (columns[columnIndex].remove(at: tileIndex), width)
  }

  /// Removes column `index`; when it was the one just opened right of focus, focus and the view go
  /// back to where they were (niri `remove_column_by_idx`, scrolling.rs:1192-1275).
  mutating func removeColumn(_ index: Int, _ context: LayoutContext) -> Column {
    let column = columns.remove(at: index)
    if index + 1 == activeColumn { activatePrevColumnOnRemoval = nil }
    if index == activeColumn { viewOffsetToRestore = nil }
    if columns.isEmpty {
      activeColumn = 0
      activatePrevColumnOnRemoval = nil
      return column
    }
    if index < activeColumn {
      activeColumn -= 1
      activatePrevColumnOnRemoval = nil
    } else if index == activeColumn, let previousOffset = activatePrevColumnOnRemoval {
      if index > 0 {
        activateColumn(activeColumn - 1, context)
        animateView(column: activeColumn, to: previousOffset, context)
        animateView(toColumn: activeColumn, from: nil, context)
      }
    } else {
      activateColumn(min(activeColumn, columns.count - 1), context)
    }
    return column
  }

  // MARK: Focus and moves (niri scrolling.rs:1465-1806)

  mutating func activate(_ window: WindowID, _ context: LayoutContext) {
    if raiseFloating(window) { return }
    guard let index = columnIndex(of: window), let tile = columns[index].index(of: window) else {
      return
    }
    focusesFloating = false
    columns[index].activeTile = tile
    activateColumn(index, context)
  }

  /// Focuses the column `step` away; false at either end.
  mutating func focusColumn(by step: Int, _ context: LayoutContext) -> Bool {
    let target = activeColumn + step
    guard columns.indices.contains(target) else { return false }
    activateColumn(target, context)
    return true
  }

  /// Focuses the tile `step` away in the active column; false at either end.
  mutating func focusTile(by step: Int) -> Bool {
    guard !columns.isEmpty else { return false }
    return columns[activeColumn].focus(by: step)
  }

  /// Moves the active column `step` places, keeping it focused (niri `move_column_to`,
  /// scrolling.rs:1710-1759); false at either end.
  mutating func moveColumn(by step: Int, _ context: LayoutContext) -> Bool {
    let target = activeColumn + step
    guard !columns.isEmpty, columns.indices.contains(target) else { return false }
    let area = context.area
    let oldX = columnX(activeColumn, area)
    let column = columns.remove(at: activeColumn)
    columns.insert(column, at: target)
    view.shift(by: oldX - columnX(activeColumn, area))
    activateColumn(target, context)
    return true
  }

  /// Moves the active tile `step` places within its column; false at either end.
  mutating func moveTile(by step: Int) -> Bool {
    guard !columns.isEmpty else { return false }
    return columns[activeColumn].moveActive(by: step)
  }

  /// Puts the active window into the column on the left, or, when it shares its column, into a
  /// new column of its own there (niri `consume_or_expel_window_left` and `_right`,
  /// scrolling.rs:1809-2007).
  mutating func consumeOrExpel(left: Bool, _ context: LayoutContext) {
    guard !columns.isEmpty else { return }
    let source = activeColumn
    let tileIndex = columns[source].activeTile
    if columns[source].tiles.count == 1 {
      if left {
        guard source > 0 else { return }
        let offset = columnX(source, context.area) - columnX(source - 1, context.area)
        if activatePrevColumnOnRemoval == nil {
          activatePrevColumnOnRemoval = view.stationary + offset
        }
        let (tile, _) = removeTile(column: source, tile: 0, context)
        addTile(tile, toColumn: source - 1, activate: true, context)
      } else {
        guard source + 1 < columns.count else { return }
        activatePrevColumnOnRemoval = nil
        let (tile, _) = removeTile(column: source, tile: 0, context)
        addTile(tile, toColumn: source, activate: true, context)
      }
    } else {
      let (tile, width) = removeTile(column: source, tile: tileIndex, context)
      let column = Column(tile: tile, width: width, presets: context.options.presetWidths)
      addColumn(column, at: left ? source : source + 1, activate: true, context)
      if left { activatePrevColumnOnRemoval = nil }
    }
  }

  /// niri `consume_into_column`, scrolling.rs:2009-2035.
  mutating func consumeIntoColumn(_ context: LayoutContext) {
    let source = activeColumn + 1
    guard columns.indices.contains(source) else { return }
    let (tile, _) = removeTile(column: source, tile: 0, context)
    addTile(tile, toColumn: activeColumn, activate: false, context)
  }

  /// niri `expel_from_column`, scrolling.rs:2037-2073.
  mutating func expelFromColumn(_ context: LayoutContext) {
    guard !columns.isEmpty, columns[activeColumn].tiles.count > 1 else { return }
    let (tile, width) = removeTile(
      column: activeColumn, tile: columns[activeColumn].tiles.count - 1, context)
    let column = Column(tile: tile, width: width, presets: context.options.presetWidths)
    addColumn(column, at: activeColumn + 1, activate: false, context)
  }

  /// The active window and the active window of the column on that side trade places; two
  /// columns of one window each simply trade places (niri `swap_window_in_direction`,
  /// scrolling.rs:2075-2206).
  mutating func swapWindow(left: Bool, _ context: LayoutContext) {
    let source = activeColumn
    let target = source + (left ? -1 : 1)
    guard !columns.isEmpty, columns.indices.contains(target) else { return }
    if columns[source].tiles.count == 1 && columns[target].tiles.count == 1 {
      _ = moveColumn(by: target - source, context)
      return
    }
    let sourceTile = columns[source].activeTile
    let targetTile = columns[target].activeTile
    let drained = columns[source].tiles.count == 1
    let (moving, width) = removeTile(column: source, tile: sourceTile, context)
    // Removing the source's last window removed its column, so the one on its right moved left
    let landing = !left && drained ? target - 1 : target
    columns[landing].insert(moving, at: targetTile)
    let displaced = columns[landing].remove(at: targetTile + 1)
    if drained {
      let column = Column(tile: displaced, width: width, presets: context.options.presetWidths)
      addColumn(column, at: source, activate: true, context)
    } else {
      columns[source].insert(displaced, at: sourceTile)
    }
    columns[source].activeTile = sourceTile
    columns[target].activeTile = targetTile
    activateColumn(target, context)
  }

  /// Focuses window `index` of the active column, or its last.
  mutating func focusTile(at index: Int) {
    guard !columns.isEmpty else { return }
    columns[activeColumn].activeTile = min(max(index, 0), columns[activeColumn].tiles.count - 1)
  }

  // MARK: Sizes and display modes

  mutating func cycleWidth(forward: Bool, _ context: LayoutContext) {
    guard !columns.isEmpty else { return }
    columns[activeColumn].forgetWidthFloors()
    columns[activeColumn].cycleWidth(
      forward: forward, presets: context.options.presetWidths, context.area)
    revealActiveColumn(context)
  }

  mutating func setWidth(_ width: ColumnWidth, _ context: LayoutContext) {
    guard !columns.isEmpty else { return }
    columns[activeColumn].forgetWidthFloors()
    columns[activeColumn].width = width
    columns[activeColumn].isFullWidth = false
    columns[activeColumn].presetIndex = context.options.presetWidths.firstIndex(of: width)
    revealActiveColumn(context)
  }

  /// niri `toggle_full_width`, scrolling.rs:5045-5053.
  mutating func toggleFullWidth(_ context: LayoutContext) {
    guard !columns.isEmpty else { return }
    columns[activeColumn].forgetWidthFloors()
    columns[activeColumn].isFullWidth.toggle()
    revealActiveColumn(context)
  }

  mutating func setHeight(_ height: TileHeight, _ context: LayoutContext) {
    guard !columns.isEmpty else { return }
    columns[activeColumn].setHeight(
      height, ofTile: columns[activeColumn].activeTile, context.area)
  }

  mutating func resetHeight() {
    guard !columns.isEmpty else { return }
    columns[activeColumn].resetHeight(ofTile: columns[activeColumn].activeTile)
  }

  /// niri `toggle_column_tabbed_display`, scrolling.rs:2208-2220.
  mutating func toggleTabbed() {
    guard !columns.isEmpty else { return }
    columns[activeColumn].isTabbed.toggle()
  }

  /// Makes the active window a column that fills the display, or back. A window sharing an
  /// untabbed column leaves it first (niri `set_fullscreen`, scrolling.rs:2930-2959); the view
  /// offset before is restored after (niri `update_window`, scrolling.rs:1395-1433).
  mutating func toggleFullscreen(_ context: LayoutContext) {
    guard !columns.isEmpty else { return }
    let entering = !columns[activeColumn].isFullscreen
    if entering && columns[activeColumn].tiles.count > 1 && !columns[activeColumn].isTabbed {
      consumeOrExpel(left: false, context)
    }
    if entering {
      let restore = view.stationary
      columns[activeColumn].isFullscreen = true
      viewOffsetToRestore = restore
    } else {
      columns[activeColumn].isFullscreen = false
      if let restore = viewOffsetToRestore {
        animateView(column: activeColumn, to: restore, context)
        viewOffsetToRestore = nil
      }
    }
    guard !view.isTracking else { return }
    animateView(toColumn: activeColumn, from: nil, context)
  }

  /// niri `center_column`, scrolling.rs:2247-2260.
  mutating func centreColumn(_ context: LayoutContext) {
    guard !columns.isEmpty else { return }
    animateView(
      column: activeColumn, to: centredOffset(at: nil, column: activeColumn, context.area),
      context)
  }

  /// The columns fully inside the working area, with the view where it is headed: the leftmost's
  /// x, the active column's x if it is one of them, the width they take with a gap after each, and
  /// whether any other than the active one is among them (niri scrolling.rs:2290-2323 and
  /// 2867-2902).
  private func columnsInView(_ area: LayoutArea)
    -> (leftmostX: Double?, activeX: Double?, taken: Double, others: Bool)
  {
    let left = targetViewX(area) + area.work.minX
    let xs = columnXs(area)
    var result: (leftmostX: Double?, activeX: Double?, taken: Double, others: Bool) = (
      nil, nil, 0, false
    )
    for (index, column) in columns.enumerated() {
      let x = xs[index]
      // Going off the left edge
      if x < left + area.gaps { continue }
      if result.leftmostX == nil { result.leftmostX = x }
      let width = column.resolvedWidth(area)
      // Going off the right edge: none further is in view
      if left + area.work.width < x + width + area.gaps { break }
      if index == activeColumn {
        result.activeX = x
      } else {
        result.others = true
      }
      result.taken += width + area.gaps
    }
    return result
  }

  /// niri `center_visible_columns`, scrolling.rs:2284-2340.
  mutating func centreVisibleColumns(_ context: LayoutContext) {
    let area = context.area
    guard !columns.isEmpty, context.options.centering != .always else { return }
    let inView = columnsInView(area)
    guard let leftmostX = inView.leftmostX, let activeX = inView.activeX else { return }
    let free = area.work.width - inView.taken + area.gaps
    animateView(column: activeColumn, to: leftmostX - free / 2 - area.work.minX - activeX, context)
    animateView(toColumn: activeColumn, from: nil, context)
  }

  /// Widens the active column into the space the columns fully in view leave, and scrolls them
  /// all into view; alone in view (or always centred), it becomes the working area's full width
  /// (niri `expand_column_to_available_width`, scrolling.rs:2833-2928).
  mutating func expandColumnToAvailableWidth(_ context: LayoutContext) {
    let area = context.area
    guard !columns.isEmpty, !columns[activeColumn].isFullscreen,
      columns[activeColumn].width != .proportion(1)
    else { return }
    if context.options.centering == .always {
      setWidth(.proportion(1), context)
      return
    }
    let inView = columnsInView(area)
    guard let leftmostX = inView.leftmostX, let activeX = inView.activeX else { return }
    let available = area.work.width - area.gaps - inView.taken
    guard available > 0 else { return }
    guard inView.others else {
      setWidth(.proportion(1), context)
      return
    }
    let width = columns[activeColumn].resolvedWidth(area)
    columns[activeColumn].forgetWidthFloors()
    columns[activeColumn].width = .fixed(width + available)
    columns[activeColumn].presetIndex = nil
    animateView(
      column: activeColumn, to: leftmostX - area.gaps - area.work.minX - activeX, context)
    animateView(toColumn: activeColumn, from: nil, context)
  }

  // MARK: The view swipe (niri scrolling.rs:3119-3577)

  /// Starts following a swipe or a drag whose deltas move the view `scale` points each; nil
  /// for touchpad travel.
  mutating func beginViewGesture(scale: Double?, _ context: LayoutContext) {
    guard !columns.isEmpty else { return }
    let current = view.current(at: context.now)
    view = .tracking(
      ViewGesture(
        scale: scale ?? context.area.work.width / Self.viewGestureTravel,
        deltaFromTracker: current, current: current, stationary: view.stationary))
  }

  /// Follows the fingers or the pointer 1:1: `delta` positive moving the view right.
  mutating func trackView(delta: Double, at time: Double) {
    guard case .tracking(var gesture) = view else { return }
    gesture.tracker.push(delta, at: time)
    gesture.current = gesture.tracker.position * gesture.scale + gesture.deltaFromTracker
    view = .tracking(gesture)
  }

  /// Lets go: the view springs, with the fingers' speed, to the snap point nearest where it would
  /// have coasted to, and focus goes to the furthest column fully in view that way.
  mutating func endViewGesture(_ context: LayoutContext) {
    guard case .tracking(var gesture) = view else { return }
    let area = context.area
    gesture.tracker.push(0, at: context.now)
    let scale = gesture.scale
    let velocity = gesture.tracker.velocity * scale
    let currentOffset = gesture.tracker.position * scale + gesture.deltaFromTracker
    if columns.isEmpty {
      view = .still(currentOffset)
      return
    }
    let targetOffset = gesture.tracker.projectedEnd * scale + gesture.deltaFromTracker
    let xs = columnXs(area)
    let activeX = xs[activeColumn]
    let currentViewX = activeX + currentOffset
    let snap = snapPoint(near: activeX + targetOffset, from: currentViewX, context)
    let newColumn = furthestVisibleColumn(
      from: snap.column, snapX: snap.viewX, forward: targetOffset >= currentOffset, context)
    let newX = xs[newColumn]
    if activeColumn != newColumn { viewOffsetToRestore = nil }
    activeColumn = newColumn
    view = .moving(
      Spring(
        from: currentOffset + activeX - newX, to: snap.viewX - newX, velocity: velocity,
        at: context.now, parameters: context.options.motion))
    animateView(toColumn: newColumn, from: nil, context)
  }

  /// The snap point nearest `targetX`: each column's centre, and its left and right edges unless
  /// centring on overflow would never rest there (niri scrolling.rs:3303-3471).
  private func snapPoint(near targetX: Double, from currentX: Double, _ context: LayoutContext)
    -> (viewX: Double, column: Int)
  {
    let area = context.area
    let gaps = area.gaps
    let work = area.work
    let leftStrut = work.minX
    let rightStrut = area.view.width - work.width - work.minX
    let widths = columns.map { $0.resolvedWidth(area) }
    let xs = columnXs(area)
    var snaps: [(viewX: Double, column: Int)] = []
    var leftmost: Double?
    var rightmost: Double?
    let last = columns.count - 1
    for (index, column) in columns.enumerated() {
      let x = xs[index]
      let width = widths[index]
      if column.isFullscreen {
        snaps.append((x, index))
        if index == 0 { leftmost = x } else if index == last { rightmost = x }
        continue
      }
      let centre = work.width <= width ? x - leftStrut : x - (work.width - width) / 2 - leftStrut
      snaps.append((centre, index))
      if context.options.centering == .always { continue }
      if index == 0 { leftmost = centre } else if index == last { rightmost = centre }
      let padding = min(max((work.width - width) / 2, 0), gaps)
      func overflows(_ neighbour: Double?) -> Bool {
        guard context.options.centering == .onOverflow, let neighbour else { return false }
        return neighbour + 3 * gaps + width > work.width
      }
      if !overflows(index + 1 < columns.count ? widths[index + 1] : nil) {
        let left = x - padding - leftStrut
        snaps.append((left, index))
        if index == 0 { leftmost = left }
      }
      if !overflows(index > 0 ? widths[index - 1] : nil) {
        let right = x + width + padding + rightStrut - area.view.width
        snaps.append((right, index))
        if index == last { rightmost = right }
      }
    }
    if context.options.centering != .always, let leftmost, let rightmost {
      let low = min(leftmost, rightmost)
      let high = max(leftmost, rightmost)
      snaps.removeAll {
        !((currentX < low || low <= $0.viewX) && (high < currentX || $0.viewX <= high))
      }
    }
    return snaps.min { abs($0.viewX - targetX) < abs($1.viewX - targetX) }!
  }

  /// From the snapped column, the furthest column on toward the swipe that still fits in view at
  /// the snap point (niri scrolling.rs:3490-3555).
  private func furthestVisibleColumn(
    from start: Int, snapX: Double, forward: Bool, _ context: LayoutContext
  ) -> Int {
    guard context.options.centering != .always else { return start }
    let area = context.area
    let xs = columnXs(area)
    func padding(_ width: Double) -> Double {
      min(max((area.work.width - width) / 2, 0), area.gaps)
    }
    var result = start
    if forward {
      for index in (start + 1)..<columns.count {
        let width = columns[index].resolvedWidth(area)
        let fits =
          columns[index].isFullscreen
          ? xs[index] + width <= snapX + area.view.width
          : xs[index] + width + padding(width) <= snapX + area.work.minX + area.work.width
        guard fits else { break }
        result = index
      }
    } else {
      for index in stride(from: start - 1, through: 0, by: -1) {
        let width = columns[index].resolvedWidth(area)
        let fits =
          columns[index].isFullscreen
          ? snapX <= xs[index]
          : snapX + area.work.minX <= xs[index] - padding(width)
        guard fits else { break }
        result = index
      }
    }
    return result
  }

  // MARK: Settling

  func isSettled(at time: Double) -> Bool {
    func opened(_ start: Double?) -> Bool { start.map { time >= $0 + Opening.duration } ?? true }
    return view.isSettled(at: time)
      && columns.allSatisfy {
        $0.tiles.allSatisfy { ($0.motion?.isSettled(at: time) ?? true) && opened($0.opening) }
      }
      && floating.allSatisfy { ($0.motion?.isSettled(at: time) ?? true) && opened($0.opening) }
  }

  /// Ends motion and open animations that are over by `time`, so a settled workspace holds no
  /// springs.
  mutating func settle(at time: Double) {
    func over(_ start: Double?) -> Double? {
      start.flatMap { time >= $0 + Opening.duration ? nil : $0 }
    }
    if case .moving(let spring) = view, spring.isSettled(at: time) { view = .still(spring.target) }
    for c in columns.indices {
      for t in columns[c].tiles.indices {
        if columns[c].tiles[t].motion?.isSettled(at: time) == true {
          columns[c].tiles[t].motion = nil
        }
        columns[c].tiles[t].opening = over(columns[c].tiles[t].opening)
      }
    }
    for f in floating.indices {
      if floating[f].motion?.isSettled(at: time) == true { floating[f].motion = nil }
      floating[f].opening = over(floating[f].opening)
    }
  }

  /// Starts `window`'s open animation at `now`.
  mutating func startOpening(_ window: WindowID, at now: Double) {
    if let index = columnIndex(of: window),
      let t = columns[index].tiles.firstIndex(where: { $0.window == window })
    {
      columns[index].tiles[t].opening = now
    } else if let f = floatingIndex(of: window) {
      floating[f].opening = now
    }
  }
}

// MARK: Saving

/// A workspace saves at rest: the view where it was headed, no motion, no drag. A noren restart
/// reads it back and shows every window where it already is.
extension Workspace: Codable {
  private enum CodingKeys: String, CodingKey {
    case id, name, columns, activeColumn, viewOffset, activatePrevColumnOnRemoval
    case viewOffsetToRestore, originalDisplay, floating, focusesFloating
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(WorkspaceID.self, forKey: .id)
    name = try container.decodeIfPresent(String.self, forKey: .name)
    columns = try container.decode([Column].self, forKey: .columns)
    activeColumn = try container.decode(Int.self, forKey: .activeColumn)
    view = .still(try container.decode(Double.self, forKey: .viewOffset))
    activatePrevColumnOnRemoval = try container.decodeIfPresent(
      Double.self, forKey: .activatePrevColumnOnRemoval)
    viewOffsetToRestore = try container.decodeIfPresent(Double.self, forKey: .viewOffsetToRestore)
    originalDisplay = try container.decode(DisplayID.self, forKey: .originalDisplay)
    floating = try container.decode([FloatingWindow].self, forKey: .floating)
    focusesFloating = try container.decode(Bool.self, forKey: .focusesFloating)
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(id, forKey: .id)
    try container.encodeIfPresent(name, forKey: .name)
    try container.encode(columns, forKey: .columns)
    try container.encode(activeColumn, forKey: .activeColumn)
    try container.encode(view.target, forKey: .viewOffset)
    try container.encodeIfPresent(
      activatePrevColumnOnRemoval, forKey: .activatePrevColumnOnRemoval)
    try container.encodeIfPresent(viewOffsetToRestore, forKey: .viewOffsetToRestore)
    try container.encode(originalDisplay, forKey: .originalDisplay)
    try container.encode(floating, forKey: .floating)
    try container.encode(focusesFloating, forKey: .focusesFloating)
  }
}
