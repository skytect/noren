import CoreGraphics
import NorenCore
import Testing

/// niri's column, window and workspace actions beyond focus and moves (niri 0e0d706c
/// src/layout/scrolling.rs, monitor.rs, mod.rs).
@Suite struct LayoutActionTests {
  func columns(_ layout: Layout, workspace: Int = 0) -> [[WindowID]] {
    layout.displays[0].workspaces[workspace].columns.map { $0.tiles.map(\.window) }
  }

  @Test func `consuming takes the next column's top window under the focused one`() {
    var layout = layout([.open(1), .open(2), .open(3), .focus(.left)])

    layout.apply(.consumeIntoColumn, at: 0)

    #expect(columns(layout) == [[1], [2, 3]])
    #expect(layout.focusedWindow == 2)
  }

  @Test func `expelling takes the column's bottom window out, wherever focus is`() {
    var layout = layout([.open(1), .open(2), .consumeOrExpel(.left), .focus(.up)])

    layout.apply(.expelFromColumn, at: 0)

    #expect(columns(layout) == [[1], [2]])
    #expect(layout.focusedWindow == 1)
  }

  @Test func `swapping trades the focused window with the next column's, and focus follows`() {
    var layout = layout([.open(1), .open(2), .consumeOrExpel(.left), .open(3), .focus(.left)])

    layout.apply(.swapWindow(.right), at: 0)

    #expect(columns(layout) == [[1, 3], [2]])
    #expect(layout.focusedWindow == 2)
  }

  @Test func `a height reset after a height was set shares the column evenly again`() {
    var layout = layout([.open(1), .open(2), .consumeOrExpel(.left), .setHeight(.fixed(200))])

    layout.apply(.resetHeight, at: 0)

    // (780 - 10) / 2 each
    #expect(layout.frame(1)?.height == 385)
    #expect(layout.frame(2)?.height == 385)
  }

  /// Two 300-point columns, both in view at the display's left edge
  func twoNarrow() -> Layout {
    layout([.open(1), .setWidth(.fixed(300)), .open(2), .setWidth(.fixed(300))])
  }

  @Test func `expanding widens the column into the space the columns in view leave`() {
    var layout = twoNarrow()

    layout.apply(.expandColumnToAvailableWidth, at: 0)

    // 1010 less a gap each side and between, less the other column
    #expect(layout.frame(2) == CGRect(x: 320, y: 10, width: 680, height: 780))
    #expect(layout.frame(1)?.minX == 10)
  }

  @Test func `centring the visible columns leaves as much room either side`() {
    var layout = twoNarrow()

    layout.apply(.centreVisibleColumns, at: 0)

    // 610 points of columns in 1010: 200 either side
    #expect(layout.frame(1)?.minX == 200)
    #expect(layout.frame(2)?.maxX == 810)
  }

  @Test func `the previous workspace is the one shown before, not the one above`() {
    var layout = layout([
      .open(1), .focusWorkspace(1), .open(2), .focusWorkspace(2), .open(3), .focusWorkspace(0),
    ])

    layout.apply(.focusPreviousWorkspace, at: 0)

    #expect(layout.displays[0].activeWorkspace == 2)
    #expect(layout.focusedWindow == 3)
  }

  @Test func `a named workspace stays when empty`() {
    var layout = layout([.open(1), .focusWorkspace(1), .nameWorkspace("mail"), .focusWorkspace(0)])

    layout.advance(to: rest)

    #expect(layout.displays[0].workspaces.map(\.name) == [nil, "mail", nil])
  }

  @Test func `moving a column to a workspace carries every window in it`() {
    var layout = layout([.open(1), .open(2), .consumeOrExpel(.left)])

    layout.apply(.moveTo(display: 0, workspace: 1, .column), at: 0)

    #expect(columns(layout, workspace: 1) == [[1, 2]])
    #expect(layout.displays[0].activeWorkspace == 1)
    #expect(layout.focusedWindow == 2)
  }

  @Test func `a window moved to a new workspace above gets one of its own there`() {
    var layout = layout([.open(1), .open(2)])

    layout.apply(.moveToNewWorkspace(below: false, .window), at: 0)

    #expect(layout.displays[0].workspaces.map(\.windows) == [[2], [1], []])
    #expect(layout.displays[0].activeWorkspace == 0)
  }

  @Test func `a workspace moved to the display below goes over its empty one, shown and focused`() {
    var layout = layout([.open(1)], displays: [top, bottom])

    layout.apply(.moveWorkspaceToDisplay(1), at: 0)
    layout.advance(to: rest)

    #expect(layout.displays.map { $0.workspaces.map(\.windows) } == [[[]], [[1], []]])
    #expect(layout.focusedDisplay == 1)
    #expect(layout.focusedWindow == 1)
  }
}
