// A column of the scrolling layout and the windows stacked in it, after niri's `Column` (niri
// 0e0d706c src/layout/scrolling.rs:165-300 for the data, 4579-4935 for widths, heights and focus).
// Every tile in a column has the column's width. Heights are shared out by weight, except a tile
// given a fixed height. A tabbed column shows only its active tile, at the column's full height. A
// fullscreen column fills the display below the menu bar, ignoring gaps and the Dock: macOS keeps
// windows out of the menu bar and the notch, as its own fullscreen does.
//
// Frames here are in the display's view: points from the display's top-left corner, y down, with x
// measured from the column's own left edge.

import CoreGraphics

/// The window server's id of a window (`CGWindowID`).
public typealias WindowID = UInt32

/// How wide a column is (niri `ColumnWidth`, scrolling.rs:265-271).
public enum ColumnWidth: Equatable, Sendable, Codable {
  /// A share of the working area, gaps included: two columns of 0.5 fill it exactly.
  case proportion(Double)
  /// Points.
  case fixed(Double)

  /// The width in points in a working area `available` wide (niri `resolve_column_width`,
  /// scrolling.rs:4579-4590).
  public func resolved(in available: Double, gaps: Double) -> Double {
    switch self {
    case .proportion(let share): max((available - gaps) * share - gaps, 1)
    case .fixed(let width): max(width, 1)
    }
  }
}

/// How tall a tile is in its column (niri `WindowHeight`, scrolling.rs:285-298, without presets).
public enum TileHeight: Equatable, Sendable, Codable {
  /// A share of the height the fixed tiles leave, by weight.
  case auto(weight: Double)
  /// Points.
  case fixed(Double)
}

/// One window in a column.
public struct Tile: Equatable, Sendable, Codable {
  public let window: WindowID
  public internal(set) var height: TileHeight
  /// The least size the app has been seen to keep, learned when it reported a size larger than
  /// the one laid out; the layout never lays the tile out smaller (the plan's TileSpill rule).
  public internal(set) var minimumSize = CGSize.zero
  /// How far the shown frame is from the laid-out one, gliding back to nothing. Not saved: a
  /// restored layout is at rest.
  var motion: FrameMotion?
  /// When its open animation starts (Opening); nil once played, or for a window that plays none.
  /// Not saved.
  var opening: Double?

  private enum CodingKeys: String, CodingKey {
    case window, height, minimumSize
  }

  init(window: WindowID, height: TileHeight = .auto(weight: 1)) {
    self.window = window
    self.height = height
  }
}

/// A column of tiles.
public struct Column: Equatable, Sendable, Codable {
  public internal(set) var tiles: [Tile]
  public internal(set) var activeTile = 0
  public internal(set) var width: ColumnWidth
  /// The preset the width was last cycled to, so the next cycle steps from it rather than from a
  /// width the app rounded (niri `preset_width_idx`, scrolling.rs:4033-4044).
  var presetIndex: Int?
  /// Shown at the working area's full width, `width` kept for when it is not (niri
  /// `is_full_width`)
  public internal(set) var isFullWidth = false
  public internal(set) var isFullscreen = false
  public internal(set) var isTabbed = false

  private enum CodingKeys: String, CodingKey {
    case tiles, activeTile, width, presetIndex, isFullWidth, isFullscreen, isTabbed
  }

  init(tile: Tile, width: ColumnWidth, presets: [ColumnWidth]) {
    self.tiles = [tile]
    self.width = width
    self.presetIndex = presets.firstIndex(of: width)
  }

  /// The column `decoder` holds; one saved before columns had a full width has none
  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    tiles = try container.decode([Tile].self, forKey: .tiles)
    activeTile = try container.decode(Int.self, forKey: .activeTile)
    width = try container.decode(ColumnWidth.self, forKey: .width)
    presetIndex = try container.decodeIfPresent(Int.self, forKey: .presetIndex)
    isFullWidth = try container.decodeIfPresent(Bool.self, forKey: .isFullWidth) ?? false
    isFullscreen = try container.decode(Bool.self, forKey: .isFullscreen)
    isTabbed = try container.decode(Bool.self, forKey: .isTabbed)
  }

  public var activeWindow: WindowID { tiles[activeTile].window }

  /// The width it is laid out at
  var shownWidth: ColumnWidth { isFullWidth ? .proportion(1) : width }

  func contains(_ window: WindowID) -> Bool { tiles.contains { $0.window == window } }

  func index(of window: WindowID) -> Int? { tiles.firstIndex { $0.window == window } }

  /// The column's width on screen: never narrower than any of its apps keeps its window.
  func resolvedWidth(_ area: LayoutArea) -> Double {
    if isFullscreen { return area.view.width }
    let floor = tiles.map { Double($0.minimumSize.width) }.max() ?? 0
    return max(shownWidth.resolved(in: area.work.width, gaps: area.gaps), floor)
  }

  /// Forgets the widths apps were seen to keep, so a new width is asked of them afresh; an app
  /// that still refuses it sets its floor again.
  mutating func forgetWidthFloors() {
    for index in tiles.indices { tiles[index].minimumSize.width = 0 }
  }

  /// Each tile's frame, x from the column's left edge (niri `tile_offsets_iter` and
  /// `update_tile_sizes`, scrolling.rs:5384-5430 and 4605-4898).
  func tileFrames(_ area: LayoutArea) -> [CGRect] {
    let width = resolvedWidth(area)
    if isFullscreen {
      let top = area.work.minY
      return tiles.map { _ in CGRect(x: 0, y: top, width: width, height: area.view.height - top) }
    }
    let top = area.work.minY + area.gaps
    let full = max(area.work.height - 2 * area.gaps, 1)
    if isTabbed {
      return tiles.map { _ in CGRect(x: 0, y: top, width: width, height: full) }
    }
    let heights = Self.shareHeights(
      tiles.map(\.height), minimums: tiles.map { Double($0.minimumSize.height) },
      available: full - Double(tiles.count - 1) * area.gaps)
    var y = top
    return heights.map { height in
      defer { y += height + area.gaps }
      return CGRect(x: 0, y: y, width: width, height: height)
    }
  }

  /// Each tile's height: as `distribute` shares them, except that a tile shorter than its
  /// minimum is held at it and the rest share what is left, as niri's min-size pass does
  /// (scrolling.rs:4790-4830). The tiles always fit the working area together (niri's
  /// `verify_invariants`, scrolling.rs:5620-5640): minimums that cannot all fit are scaled down
  /// alike.
  static func shareHeights(_ heights: [TileHeight], minimums: [Double], available: Double)
    -> [Double]
  {
    let total = minimums.reduce(0, +)
    let minimums = total > available ? minimums.map { $0 * available / total } : minimums
    var heights = heights
    var result = distribute(heights, available: available)
    for _ in heights.indices {
      let short = result.indices.filter { result[$0] < minimums[$0] - 0.5 }
      guard !short.isEmpty else { break }
      for index in short { heights[index] = .fixed(minimums[index]) }
      result = distribute(heights, available: available)
    }
    return result
  }

  /// Fixed heights first, shrunk together when they would not fit, then what is left by weight.
  private static func distribute(_ heights: [TileHeight], available: Double) -> [Double] {
    var fixedTotal = 0.0
    var weightTotal = 0.0
    for height in heights {
      switch height {
      case .fixed(let points): fixedTotal += points
      case .auto(let weight): weightTotal += weight
      }
    }
    let autoMinimum = weightTotal > 0 ? 1.0 : 0
    let fixedScale =
      fixedTotal > available - autoMinimum ? (available - autoMinimum) / fixedTotal : 1
    let left = max(available - fixedTotal * fixedScale, 0)
    return heights.map { height in
      switch height {
      case .fixed(let points): max(points * fixedScale, 1)
      case .auto(let weight): max(left * weight / weightTotal, 1)
      }
    }
  }

  // MARK: Focus and order within the column (niri scrolling.rs:4916-4990)

  /// Focuses the tile `step` away, if there is one.
  mutating func focus(by step: Int) -> Bool {
    let target = activeTile + step
    guard tiles.indices.contains(target) else { return false }
    activeTile = target
    return true
  }

  /// Swaps the active tile with the one `step` away, if there is one.
  mutating func moveActive(by step: Int) -> Bool {
    let target = activeTile + step
    guard tiles.indices.contains(target) else { return false }
    tiles.swapAt(activeTile, target)
    activeTile = target
    return true
  }

  mutating func insert(_ tile: Tile, at index: Int) {
    tiles.insert(tile, at: index)
    if index <= activeTile && tiles.count > 1 { activeTile += 1 }
  }

  /// Removes the tile at `index`, keeping the active tile where it was or moving to the one that
  /// takes its place (niri `remove_tile_by_idx`, scrolling.rs:1129-1143).
  mutating func remove(at index: Int) -> Tile {
    let tile = tiles.remove(at: index)
    if index < activeTile {
      activeTile -= 1
    } else if activeTile == tiles.count {
      activeTile = max(tiles.count - 1, 0)
    }
    if tiles.count == 1, case .auto = tiles[0].height { tiles[0].height = .auto(weight: 1) }
    return tile
  }

  /// Gives tile `index` `height`, the change coming out of the others' shares (niri
  /// `set_window_height`, scrolling.rs:5104-5182). Only one tile is fixed at a time: unless it
  /// already is, every tile first turns auto, weighted to keep its current height. The tile's
  /// learned least height is forgotten, so the app is asked afresh.
  mutating func setHeight(_ height: TileHeight, ofTile index: Int, _ area: LayoutArea) {
    if case .auto = tiles[index].height {
      // niri `convert_heights_to_auto` (scrolling.rs:5260-5273): the median height weighs 1, so
      // a height reset to an even share (weight 1) is the size of a typical one
      let current = tileFrames(area).map(\.height)
      let median = max(current.sorted()[current.count / 2], 1)
      for other in tiles.indices { tiles[other].height = .auto(weight: current[other] / median) }
    }
    tiles[index].height = height
    tiles[index].minimumSize.height = 0
  }

  /// Gives tile `index` an automatic height again, or every tile when tabbed (niri
  /// `reset_window_height`, scrolling.rs:5183-5196). The learned least height is forgotten, so the
  /// app is asked afresh.
  mutating func resetHeight(ofTile index: Int) {
    for other in isTabbed ? Array(tiles.indices) : [index] {
      tiles[other].height = .auto(weight: 1)
      tiles[other].minimumSize.height = 0
    }
  }

  /// Steps the width through `presets` (niri `toggle_width`, scrolling.rs:4991-5040): from the
  /// preset last chosen, or else to the first preset wider (or narrower, going back) than now. A
  /// full-width column steps from its full width.
  mutating func cycleWidth(forward: Bool, presets: [ColumnWidth], _ area: LayoutArea) {
    guard !presets.isEmpty else { return }
    let count = presets.count
    let next: Int
    if let presetIndex, !isFullWidth {
      next = (presetIndex + (forward ? 1 : count - 1)) % count
    } else {
      let current = shownWidth.resolved(in: area.work.width, gaps: area.gaps)
      let resolved = presets.map { $0.resolved(in: area.work.width, gaps: area.gaps) }
      next =
        forward
        ? resolved.firstIndex { current + 1 < $0 } ?? 0
        : resolved.lastIndex { $0 + 1 < current } ?? count - 1
    }
    width = presets[next]
    presetIndex = next
    isFullWidth = false
  }
}
