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

  static func run(_ arguments: [String]) async -> Int32 {
    guard (1...2).contains(arguments.count), let arrow = ResizeArrow(rawValue: arguments[0]),
      let points = arguments.count == 2 ? Int(arguments[1]) : 20, points > 0
    else { return Commands.fail(usage, status: 2) }
    let aeroSpace = AeroSpaceClient()
    let focused: UInt32
    let listing: String
    do {
      async let focusedOut = aeroSpace.run([
        "list-windows", "--focused", "--format", "%{window-id-native}",
      ])
      async let listingOut = aeroSpace.run([
        "list-windows", "--workspace", "focused", "--format",
        "%{window-id-native} %{window-parent-container-layout}",
      ])
      guard let id = UInt32(try await focusedOut.trimmingCharacters(in: .whitespacesAndNewlines))
      else { return Commands.fail("noren resize: AeroSpace lost the focused window's id") }
      focused = id
      listing = try await listingOut
    } catch {
      return Commands.fail("noren resize: \(error)")
    }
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
    do {
      _ = try await aeroSpace.run(resize.arguments)
      let after = WindowFrames.settled(windows)
      let overshoot = TileSpill.overshoot(
        from: windows.compactMap { frames[$0] }, to: windows.compactMap { after[$0] },
        screens: WindowFrames.screens(), along: resize.axis)
      if overshoot > 0 { _ = try await aeroSpace.run(resize.takingBack(overshoot)) }
    } catch {
      return Commands.fail("noren resize: \(error)")
    }
    return 0
  }
}
