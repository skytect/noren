import CoreGraphics
import Foundation
import NorenCore
import Testing

/// SplitMix64, so a failing sequence replays from its seed.
struct SeededGenerator: RandomNumberGenerator {
  var state: UInt64

  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var z = state
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return z ^ (z >> 31)
  }
}

/// Random operation sequences, checked after every step the way niri's layout tests check
/// `verify_invariants` (niri 0e0d706c src/layout/tests.rs, monitor.rs:2140-2200).
@Suite struct LayoutInvariantTests {
  let directions: [Direction] = [.left, .right, .up, .down]

  func randomCommand(
    _ random: inout SeededGenerator, _ layout: Layout, open: [WindowID], next: WindowID
  ) -> LayoutCommand {
    let direction = directions.randomElement(using: &random)!
    let any = open.randomElement(using: &random)
    func size() -> CGSize {
      CGSize(
        width: Double.random(in: 100...1200, using: &random),
        height: Double.random(in: 100...900, using: &random))
    }
    switch Int.random(in: 0..<35, using: &random) {
    case 22: return .toggleFloating
    case 23:
      let siblings = Array(open.shuffled(using: &random).prefix(3))
      return .open(next, on: layout.usualWorkspace(of: siblings))
    case 20: return .open(next, float: size())
    case 21:
      // The window server only reports windows on screen, where they are.
      guard
        let shown = layout.placements(at: 0).filter(\.isTargetVisible).randomElement(
          using: &random)
      else { return .open(next) }
      return .observe(shown.window, frame: CGRect(origin: shown.target.origin, size: size()))
    case 0, 1, 2: return .open(next)
    case 3: return any.map { .close($0) } ?? .open(next)
    case 4: return any.map { .activate($0) } ?? .open(next)
    case 5, 6: return .focus(direction)
    case 7: return .move(direction)
    case 8: return .consumeOrExpel(Bool.random(using: &random) ? .left : .right)
    case 9: return .cycleWidth(forward: Bool.random(using: &random))
    case 10: return .setHeight(.fixed(Double.random(in: 50...900, using: &random)))
    case 11: return .toggleTabbed
    case 12: return .toggleFullscreen
    case 13: return .centreColumn
    case 14: return .focusWorkspace(Int.random(in: 0..<4, using: &random))
    case 15:
      return .moveTo(
        display: Int.random(in: 0..<2, using: &random),
        workspace: Int.random(in: 0..<4, using: &random),
        Bool.random(using: &random) ? .window : .column)
    case 16: return .focusDisplay(Int.random(in: 0..<2, using: &random))
    case 17: return .moveWorkspaceToDisplay(Int.random(in: 0..<2, using: &random))
    case 24: return .consumeIntoColumn
    case 25: return .expelFromColumn
    case 26: return .swapWindow(Bool.random(using: &random) ? .left : .right)
    case 27: return .resetHeight
    case 28: return .centreVisibleColumns
    case 29: return .expandColumnToAvailableWidth
    case 30: return .focusPreviousWorkspace
    case 31: return .focusColumn(Int.random(in: 0..<5, using: &random))
    case 32: return .focusTile(Int.random(in: 0..<3, using: &random))
    case 34:
      return .moveToNewWorkspace(
        below: Bool.random(using: &random), Bool.random(using: &random) ? .window : .column)
    case 33: return .nameWorkspace(Bool.random(using: &random) ? "named" : nil)
    case 18: return .setDisplays(Bool.random(using: &random) ? [top, bottom] : [bottom])
    default: return .setWidth(.fixed(Double.random(in: 100...1200, using: &random)))
    }
  }

  @Test(arguments: 0..<40)
  func `random sequences keep the layout whole`(seed: Int) {
    var random = SeededGenerator(state: UInt64(seed))
    var layout = Layout(displays: [top, bottom], options: LayoutOptions(gaps: 10))
    var open: [WindowID] = []
    var next: WindowID = 1
    var now = 0.0

    for _ in 0..<300 {
      now += Double.random(in: 0...0.2, using: &random)
      if Int.random(in: 0..<10, using: &random) == 0 {
        swipe(&layout, &random, &now)
        continue
      }
      if Int.random(in: 0..<15, using: &random) == 0,
        let window = open.randomElement(using: &random)
      {
        drag(window, &layout, &random, &now)
        continue
      }
      if Int.random(in: 0..<10, using: &random) == 0 {
        moveWindow(&layout, &random, &now)
        checkWhole(layout, open: open)
        continue
      }
      let command = randomCommand(&random, layout, open: open, next: next)
      let before = layout.placements(at: now)
      layout.apply(command, at: now)
      switch command {
      case .open(let window, _, _):
        open.append(window)
        next += 1
      case .close(let window): open.removeAll { $0 == window }
      default: break
      }

      checkWhole(layout, open: open)
      checkNoJump(layout, before: before, at: now, after: command)
      if Int.random(in: 0..<8, using: &random) == 0 {
        now += 5
        layout.advance(to: now)
        checkSettled(layout, at: now)
        checkSaved(layout)
      }
    }
  }

  /// A view or workspace swipe of a few random readings.
  func swipe(_ layout: inout Layout, _ random: inout SeededGenerator, _ now: inout Double) {
    let horizontal = Bool.random(using: &random)
    layout.apply(horizontal ? .beginViewGesture() : .beginWorkspaceGesture(), at: now)
    for _ in 0..<Int.random(in: 1...6, using: &random) {
      now += Double.random(in: 0.005...0.05, using: &random)
      let delta = Double.random(in: -300...300, using: &random)
      if horizontal {
        layout.trackView(delta: delta, at: now)
      } else {
        layout.trackWorkspaces(delta: delta, at: now)
      }
    }
    layout.apply(horizontal ? .endViewGesture : .endWorkspaceGesture, at: now)
  }

  /// A drag of random edges of `window` with the mouse.
  func drag(
    _ window: WindowID, _ layout: inout Layout, _ random: inout SeededGenerator,
    _ now: inout Double
  ) {
    let edges = ResizeEdges(rawValue: Int.random(in: 1...15, using: &random))
    layout.apply(.beginResize(window, edges: edges), at: now)
    for _ in 0..<Int.random(in: 1...6, using: &random) {
      now += Double.random(in: 0.005...0.05, using: &random)
      let delta = CGSize(
        width: Double.random(in: -400...400, using: &random),
        height: Double.random(in: -400...400, using: &random))
      layout.trackResize(by: delta, at: now)
    }
    layout.apply(.endResize, at: now)
  }

  /// A drag of a shown window to random points on either display, sometimes toggled to float or
  /// held at an edge.
  /// Only the held window moves with the pointer; nothing else jumps.
  func moveWindow(_ layout: inout Layout, _ random: inout SeededGenerator, _ now: inout Double) {
    guard let held = layout.placements(at: now).filter(\.isVisible).randomElement(using: &random)
    else { return }
    let start = CGPoint(x: held.frame.midX, y: held.frame.midY)
    layout.apply(.beginMove(held.window, at: start), at: now)
    for _ in 0..<Int.random(in: 1...6, using: &random) {
      // Long enough at times for a held edge to scroll the view.
      now += Double.random(in: 0.005...0.3, using: &random)
      let point = CGPoint(
        x: Double.random(in: -100...1100, using: &random),
        y: Double.random(in: -100...1700, using: &random))
      let before = layout.placements(at: now).filter { $0.window != held.window }
      layout.trackMove(to: point, at: now)
      checkNoJump(layout, before: before, at: now, after: .beginMove(held.window, at: point))
      if Int.random(in: 0..<5, using: &random) == 0 { layout.apply(.toggleFloating, at: now) }
    }
    let before = layout.placements(at: now)
    layout.apply(.endMove, at: now)
    checkNoJump(layout, before: before, at: now, after: .endMove)
    #expect(layout.movingWindow == nil)
  }

  /// A layout at rest reads back as itself.
  func checkSaved(_ layout: Layout) {
    let restored = try? Layout(
      saved: JSONEncoder().encode(layout), options: layout.options, isGone: { _ in false })
    #expect(restored == layout)
  }

  /// Every window in exactly one place, every index valid, one empty workspace at the bottom.
  func checkWhole(_ layout: Layout, open: [WindowID]) {
    let placed = layout.displays.flatMap { $0.workspaces.flatMap(\.windows) }
    #expect(placed.sorted() == open.sorted())
    #expect(layout.displays.indices.contains(layout.focusedDisplay))
    for display in layout.displays {
      #expect(display.workspaces.indices.contains(display.activeWorkspace))
      #expect(display.workspaces.last?.isEmpty == true)
      #expect(display.workspaces.last?.name == nil)
      for workspace in display.workspaces {
        #expect(
          workspace.columns.isEmpty
            ? workspace.activeColumn == 0
            : workspace.columns.indices.contains(workspace.activeColumn))
        for column in workspace.columns {
          #expect(!column.tiles.isEmpty)
          #expect(column.tiles.indices.contains(column.activeTile))
        }
      }
    }
  }

  /// Windows shown before a command are shown in the same place right after it.
  func checkNoJump(
    _ layout: Layout, before: [Placement], at now: Double, after command: LayoutCommand
  ) {
    let after = Dictionary(uniqueKeysWithValues: layout.placements(at: now).map { ($0.window, $0) })
    for old in before {
      if case .observe(old.window, _) = command { continue }
      guard let new = after[old.window] else { continue }
      let moved = max(
        abs(new.frame.minX - old.frame.minX), abs(new.frame.minY - old.frame.minY),
        abs(new.frame.width - old.frame.width), abs(new.frame.height - old.frame.height))
      #expect(moved < 10.001, "\(command) moved window \(old.window) by \(moved)")
    }
  }

  /// At rest: every window where it settles, only the focused or bottom workspace empty, and the
  /// focused window on screen.
  func checkSettled(_ layout: Layout, at now: Double) {
    #expect(layout.isSettled(at: now))
    let placements = layout.placements(at: now)
    for placement in placements {
      #expect(placement.frame == placement.target)
    }
    for display in layout.displays {
      for (index, workspace) in display.workspaces.enumerated()
      where workspace.isEmpty && workspace.name == nil {
        #expect(index == display.activeWorkspace || index == display.workspaces.count - 1)
      }
    }
    if let focused = layout.focusedWindow {
      #expect(placements.first { $0.window == focused }?.isVisible == true)
    }
  }
}
