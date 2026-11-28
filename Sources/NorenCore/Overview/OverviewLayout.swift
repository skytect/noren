// Where the overview's tiles go: the workspaces in a grid on the screen, and each workspace's
// windows in a grid inside its tile. A window on a workspace out of sight sits in AeroSpace's
// corner of the screen, so its place in the tiling is not known, only its size; the windows are
// laid out afresh, as Mission Control does. One rule does both: of every number of columns, the
// one that shows the items largest, rows filled in order and the last one centred. Coordinates
// grow right and down from the top-left of the area.
import CoreGraphics

public enum OverviewLayout {
  /// Frames for items of `aspects` (width over height) in `area`, cells `gap` apart, each item as
  /// large as fits its cell without changing its shape, centred in it.
  public static func pack(_ aspects: [Double], in area: CGSize, gap: Double) -> [CGRect] {
    guard !aspects.isEmpty, area.width > 0, area.height > 0 else { return [] }
    var best: (shown: Double, frames: [CGRect]) = (-1, [])
    for columns in 1...aspects.count {
      let frames = grid(aspects, columns: columns, in: area, gap: gap)
      let shown = frames.reduce(0) { $0 + $1.width * $1.height }
      if shown > best.shown { best = (shown, frames) }
    }
    return best.frames
  }

  private static func grid(_ aspects: [Double], columns: Int, in area: CGSize, gap: Double)
    -> [CGRect]
  {
    let rows = (aspects.count + columns - 1) / columns
    let cellWidth = (area.width - gap * Double(columns - 1)) / Double(columns)
    let cellHeight = (area.height - gap * Double(rows - 1)) / Double(rows)
    guard cellWidth > 0, cellHeight > 0 else { return [] }
    return aspects.enumerated().map { index, aspect in
      let row = index / columns
      let inRow = min(columns, aspects.count - row * columns)
      let left = (area.width - (cellWidth * Double(inRow) + gap * Double(inRow - 1))) / 2
      let cell = CGRect(
        x: left + Double(index % columns) * (cellWidth + gap),
        y: Double(row) * (cellHeight + gap), width: cellWidth, height: cellHeight)
      let width = min(cell.width, cell.height * aspect)
      let height = width / aspect
      return CGRect(
        x: cell.midX - width / 2, y: cell.midY - height / 2, width: width, height: height)
    }
  }
}
