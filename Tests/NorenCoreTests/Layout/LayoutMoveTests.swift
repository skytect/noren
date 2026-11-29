import CoreGraphics
import Foundation
import NorenCore
import Testing

@Suite struct InteractiveMoveTests {
  /// Two half-width columns: window 1 at x 10 to 500, window 2 at 510 to 1000.
  func twoColumns() -> Layout {
    var layout = layout([.open(1), .open(2)])
    layout.advance(to: rest)
    return layout
  }

  @Test func `a held window follows the pointer but keeps its place until dragged far enough`() {
    var layout = twoColumns()
    layout.apply(.beginMove(2, at: CGPoint(x: 700, y: 400)), at: rest)

    layout.trackMove(to: CGPoint(x: 720, y: 410), at: rest + 0.05)

    #expect(layout.frame(2, at: rest + 0.05)?.origin == CGPoint(x: 530, y: 20))
    #expect(layout.insertHint(at: rest + 0.05) == nil)
    #expect(layout.displays[0].workspaces[0].windows == [1, 2])
  }

  @Test func `a window is held while it or its edges are dragged, and let go after`() {
    var layout = twoColumns()

    layout.apply(.beginMove(2, at: CGPoint(x: 700, y: 400)), at: rest)
    let moving = layout.heldWindow
    layout.apply(.endMove, at: rest)
    layout.apply(.beginResize(1, edges: .right), at: rest)
    let resizing = layout.heldWindow
    layout.apply(.endResize, at: rest)

    #expect(moving == 2)
    #expect(resizing == 1)
    #expect(layout.heldWindow == nil)
  }

  @Test func `a short drag let go puts the window back in its place`() {
    var layout = twoColumns()
    layout.apply(.beginMove(2, at: CGPoint(x: 700, y: 400)), at: rest)
    layout.trackMove(to: CGPoint(x: 720, y: 410), at: rest + 0.05)

    layout.apply(.endMove, at: rest + 0.1)

    #expect(layout.frame(2, at: rest + 0.1)?.origin == CGPoint(x: 530, y: 20))
    #expect(layout.frame(2, at: 2 * rest)?.origin == CGPoint(x: 510, y: 10))
  }

  @Test func `dragged far, the window leaves its place and its neighbours close up`() {
    // Windows 2 and 3 on screen, 1 off to the left.
    var layout = layout([.open(1), .open(2), .open(3)])
    layout.advance(to: rest)
    layout.apply(.beginMove(2, at: CGPoint(x: 200, y: 400)), at: rest)

    layout.trackMove(to: CGPoint(x: 400, y: 400), at: rest + 0.1)

    #expect(layout.movingWindow == 2)
    #expect(layout.displays[0].workspaces[0].windows == [1, 3])
    // Under the pointer, with no jump, and on top.
    #expect(layout.frame(2, at: rest + 0.1)?.origin == CGPoint(x: 210, y: 10))
    #expect(layout.placements(at: rest + 0.1).last?.window == 2)
    #expect(layout.frame(1, at: 2 * rest)?.minX == 10)
    #expect(layout.frame(3, at: 2 * rest)?.minX == 510)
  }

  @Test func `let go in the gap left of a column, the window becomes a column there`() {
    var layout = twoColumns()
    layout.apply(.beginMove(2, at: CGPoint(x: 700, y: 400)), at: rest)
    layout.trackMove(to: CGPoint(x: 20, y: 400), at: rest + 0.1)

    let hint = layout.insertHint(at: rest + 0.1)
    layout.apply(.endMove, at: rest + 0.2)

    #expect(hint?.position == .newColumn(0))
    #expect(layout.displays[0].workspaces[0].windows == [2, 1])
    #expect(layout.focusedWindow == 2)
  }

  @Test func `let go at the bottom of a column, the window joins it there`() {
    var layout = twoColumns()
    layout.apply(.beginMove(2, at: CGPoint(x: 700, y: 400)), at: rest)
    layout.trackMove(to: CGPoint(x: 250, y: 790), at: rest + 0.1)

    let hint = layout.insertHint(at: rest + 0.1)
    layout.apply(.endMove, at: rest + 0.2)

    #expect(hint?.position == .inColumn(column: 0, tile: 1))
    #expect(layout.displays[0].workspaces[0].columns.map { $0.tiles.map(\.window) } == [[1, 2]])
  }

  @Test func `let go on another display, the window lands on its shown workspace`() {
    var layout = layout([.open(1), .open(2)], displays: [top, bottom])
    layout.apply(.beginMove(2, at: CGPoint(x: 700, y: 400)), at: rest)
    layout.trackMove(to: CGPoint(x: 500, y: 1200), at: rest + 0.1)

    layout.apply(.endMove, at: rest + 0.2)

    #expect(layout.placement(2, at: 2 * rest)?.display == bottom.id)
    #expect(layout.focusedDisplay == 1)
    #expect(layout.focusedWindow == 2)
  }

  @Test func `toggling floating mid-drag lands the window floating where it was let go, on screen`()
  {
    var layout = twoColumns()
    layout.apply(.beginMove(2, at: CGPoint(x: 700, y: 400)), at: rest)
    layout.trackMove(to: CGPoint(x: 600, y: 300), at: rest + 0.1)

    layout.apply(.toggleFloating, at: rest + 0.15)
    let hint = layout.insertHint(at: rest + 0.15)
    layout.apply(.endMove, at: rest + 0.2)

    #expect(hint?.position == .floating)
    #expect(hint?.frame == nil)
    #expect(layout.placement(2, at: 2 * rest)?.isFloating == true)
    #expect(layout.frame(2, at: 2 * rest) == CGRect(x: 410, y: 0, width: 490, height: 780))
  }

  @Test func `toggling floating with no drag floats the focused tile where it is, and back`() {
    var layout = twoColumns()

    layout.apply(.toggleFloating, at: rest)
    let floated = layout.placement(2, at: 2 * rest)
    layout.apply(.toggleFloating, at: 2 * rest)

    #expect(floated?.isFloating == true)
    #expect(floated?.frame == CGRect(x: 510, y: 10, width: 490, height: 780))
    #expect(layout.placement(2, at: 3 * rest)?.isFloating == false)
  }
}

@Suite struct EdgeScrollTests {
  /// Three half-width columns with window 3 lifted at the middle of the display and everything
  /// settled: windows 1 and 2 shown, 1 at x 10.
  func lifted() -> Layout {
    var layout = layout([.open(1), .open(2), .open(3)])
    layout.apply(.beginMove(3, at: CGPoint(x: 700, y: 400)), at: rest)
    layout.trackMove(to: CGPoint(x: 500, y: 400), at: rest + 0.1)
    layout.advance(to: 2 * rest)
    return layout
  }

  @Test func `held near the left edge, the view scrolls left after a moment, faster deeper in`() {
    var layout = lifted()
    let start = layout.frame(1, at: 2 * rest)?.minX

    layout.trackMove(to: CGPoint(x: 5, y: 400), at: 2 * rest)

    #expect(start == 10)
    #expect(layout.frame(1, at: 2 * rest + 0.1)?.minX == 10)
    // 25 of the 30 point zone deep: 1250 points a second.
    #expect(layout.frame(1, at: 2 * rest + 0.2)?.minX.rounded() == 135)
  }

  @Test func `the view scrolls no further than the first column leaving the screen`() {
    var layout = lifted()

    layout.trackMove(to: CGPoint(x: 0, y: 400), at: 2 * rest)

    #expect(layout.frame(1, at: 2 * rest + 10)?.minX == 1010)
  }

  @Test func `moved out of the edge, the view stays where it scrolled to`() {
    var layout = lifted()
    layout.trackMove(to: CGPoint(x: 5, y: 400), at: 2 * rest)

    layout.trackMove(to: CGPoint(x: 500, y: 400), at: 2 * rest + 0.2)

    #expect(layout.frame(1, at: 2 * rest + 0.2)?.minX.rounded() == 135)
    #expect(layout.frame(1, at: 3 * rest)?.minX.rounded() == 135)
  }

  @Test func `a drag that will land floating does not scroll the view`() {
    var layout = lifted()
    layout.apply(.toggleFloating, at: 2 * rest)

    layout.trackMove(to: CGPoint(x: 5, y: 400), at: 2 * rest)

    #expect(layout.frame(1, at: 2 * rest + 0.5)?.minX == 10)
  }
}

@Suite struct LayoutUsualWorkspaceTests {
  @Test func `the usual workspace is the one holding most of the app's other windows`() {
    let layout = layout([.open(1), .open(2), .focus(.down), .open(3)])

    #expect(layout.usualWorkspace(of: [1, 2, 3]) == layout.displays[0].workspaces[0].id)
    #expect(layout.usualWorkspace(of: [1, 3]) == nil)
    #expect(layout.usualWorkspace(of: []) == nil)
  }

  @Test func `a window an app opens by itself goes to its usual workspace, quietly`() {
    var layout = layout([.open(1), .focus(.down), .open(3)])
    let usual = layout.usualWorkspace(of: [1])

    layout.apply(.open(2, on: usual), at: 0)

    #expect(layout.displays[0].workspaces[0].windows == [1, 2])
    #expect(layout.displays[0].activeWorkspace == 1)
    #expect(layout.focusedWindow == 3)
  }

  @Test func `a window moved to another workspace goes quietly, the shown one and focus staying`() {
    var layout = layout([.open(1), .focus(.down), .open(2), .open(3)])
    let first = layout.displays[0].workspaces[0].id

    layout.apply(.moveWindow(2, to: first), at: 0)

    #expect(layout.displays[0].workspaces[0].windows == [1, 2])
    #expect(layout.displays[0].workspaces[1].windows == [3])
    #expect(layout.displays[0].activeWorkspace == 1)
    #expect(layout.focusedWindow == 3)
  }
}

@Suite struct HotPlugTests {
  /// The AW2725Q above the built-in display, as on the desk.
  let monitor = DisplaySpec(
    id: DisplayID("AW2725Q"), frame: CGRect(x: 0, y: -1080, width: 1920, height: 1080),
    workArea: CGRect(x: 0, y: -1050, width: 1920, height: 1050), newColumnWidth: .proportion(0.5))
  let builtIn = DisplaySpec(
    id: DisplayID("built-in"), frame: CGRect(x: 204, y: 0, width: 1512, height: 982),
    workArea: CGRect(x: 204, y: 32, width: 1512, height: 950), newColumnWidth: .proportion(2.0 / 3))
  let sidecar = DisplaySpec(
    id: DisplayID("Sidecar"), frame: CGRect(x: 1716, y: 0, width: 1180, height: 820),
    workArea: CGRect(x: 1716, y: 0, width: 1180, height: 820))

  /// Windows 1 and 2 on the monitor's first workspace, 3 on its second (shown), 4 on the
  /// built-in display.
  func desk() -> Layout {
    var layout = Layout(displays: [monitor, builtIn], options: LayoutOptions(gaps: 10))
    for command: LayoutCommand in [
      .open(1), .open(2), .focus(.down), .open(3), .focusDisplay(1), .open(4),
      .focusDisplay(0),
    ] {
      layout.apply(command, at: 0)
    }
    layout.advance(to: rest)
    return layout
  }

  @Test func `unplugging the monitor moves its workspaces to the built-in display`() {
    var layout = desk()

    layout.apply(.setDisplays([builtIn]), at: rest)

    let only = layout.displays[0]
    #expect(layout.displays.map(\.id) == [builtIn.id])
    #expect(only.workspaces.map(\.windows) == [[4], [1, 2], [3], []])
    #expect(layout.focusedWindow == 4)
  }

  @Test func `replugging the monitor brings its workspaces back as they were`() {
    let before = desk()
    var layout = before
    layout.apply(.setDisplays([builtIn]), at: rest)
    layout.apply(.focus(.down), at: rest)
    layout.advance(to: 2 * rest)

    layout.apply(.setDisplays([monitor, builtIn]), at: 2 * rest)
    layout.advance(to: 3 * rest)

    #expect(
      layout.displays.map { $0.workspaces.map(\.windows) } == [[[1, 2], [3], []], [[4], []]])
    #expect(layout.shownWorkspace(on: monitor.id) == before.shownWorkspace(on: monitor.id))
    for window: WindowID in [1, 2, 3] {
      #expect(layout.frame(window, at: 3 * rest) == before.frame(window, at: rest))
    }
  }

  @Test func `windows put on Sidecar go to the first display while it is away and come back`() {
    var layout = desk()
    layout.apply(.setDisplays([monitor, builtIn, sidecar]), at: rest)
    layout.apply(.activate(4), at: rest)
    layout.apply(
      .moveTo(display: layout.display(toward: .right)!, workspace: nil, .window), at: rest)

    layout.apply(.setDisplays([monitor, builtIn]), at: rest)
    let away = layout.placement(4)?.display
    layout.apply(.setDisplays([monitor, builtIn, sidecar]), at: rest)

    #expect(away == monitor.id)
    #expect(layout.placement(4, at: 2 * rest)?.display == sidecar.id)
  }
}
