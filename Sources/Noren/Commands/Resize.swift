// `noren resize ARROW [POINTS]`: the resize keys, moving the edge the arrow points at
// (NorenCore/EdgeResize) instead of AeroSpace's grow-or-shrink. Bind it in AeroSpace's config,
// for example `alt-ctrl-h = 'exec-and-forget noren resize left'`. A resize that leaves a window
// spilling over its neighbour or off the screen, its app keeping it at the least size it allows, is
// taken back by that much (NorenCore/TileSpill): the edge stops right there.
import CoreGraphics
import Foundation
import NorenCore

enum Resize {
  static let usage = "usage: noren resize left|right|up|down [POINTS]"

  static func run(_ arguments: [String]) -> Int32 {
    guard (1...2).contains(arguments.count), let arrow = ResizeArrow(rawValue: arguments[0]),
      let points = arguments.count == 2 ? Int(arguments[1]) : 20, points > 0
    else { return Commands.fail(usage, status: 2) }
    guard
      let focused = UInt32(
        AeroSpaceCommand.output(["list-windows", "--focused", "--format", "%{window-id-native}"])
          ?? ""),
      let listing = AeroSpaceCommand.output(
        [
          "list-windows", "--workspace", "focused", "--format",
          "%{window-id-native} %{window-parent-container-layout}",
        ])
    else { return Commands.fail("noren resize: AeroSpace has no focused window") }
    let tiled = listing.split(separator: "\n").compactMap { line -> UInt32? in
      let fields = line.split(separator: " ")
      guard fields.count == 2, fields[1].hasSuffix("_tiles") || fields[1].hasSuffix("_accordion")
      else { return nil }
      return UInt32(fields[0])
    }
    let windows = Array(Set(tiled + [focused]))
    let frames = WindowFrames.of(windows)
    guard let frame = frames[focused] else {
      return Commands.fail("noren resize: the focused window is not on screen")
    }
    let resize = EdgeResize(
      arrow, by: points, focused: frame,
      others: tiled.filter { $0 != focused }.compactMap { frames[$0] })
    guard AeroSpaceCommand.output(resize.arguments) != nil else { return 1 }
    let after = WindowFrames.settled(windows)
    let overshoot = TileSpill.overshoot(
      from: windows.compactMap { frames[$0] }, to: windows.compactMap { after[$0] },
      screens: WindowFrames.screens(), along: resize.axis)
    if overshoot > 0 {
      _ = AeroSpaceCommand.output(resize.takingBack(overshoot))
    }
    return 0
  }
}
