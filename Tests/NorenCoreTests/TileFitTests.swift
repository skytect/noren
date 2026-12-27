import CoreGraphics
import NorenCore
import Testing

@Suite struct TileFitTests {
  /// A screen-wide row, 1000 points wide, three tiles 330 wide with 5 between them
  let row = ListedWindow.TreeStep("h_tiles", CGRect(x: 0, y: 0, width: 1000, height: 800))
  let tiles = [0, 335, 670].map { CGRect(x: $0, y: 0, width: 330, height: 800) }

  /// Window `id` (window server id 100 + `id`) on `workspace` at `tile` under `containers`, whose
  /// app took `width` when asked for the tile's, or the tile's own width when nil
  func window(
    _ id: UInt32, under containers: [ListedWindow.TreeStep], at tile: CGRect,
    tookWidth width: CGFloat? = nil, workspace: String = "1", visible: Bool = true
  ) -> ListedWindow {
    ListedWindow(
      id: id, nativeId: 100 + id, layout: containers.last?.layout ?? "floating",
      workspace: workspace, isWorkspaceVisible: visible, pid: 1, bundleId: "com.example.sheets",
      appName: "Sheets",
      treePath: containers + [ListedWindow.TreeStep("window", tile)],
      sizeSet: ListedWindow.SizeSet(
        asked: tile.size, taken: CGSize(width: width ?? tile.width, height: tile.height)))
  }

  /// A fit with the 5-point gaps the rows here are laid out with, as AeroSpace's config gives them
  func fitWithGaps() -> TileFit {
    var fit = TileFit()
    fit.gaps = [.width: 5, .height: 5]
    return fit
  }

  /// The row of three windows whose apps kept each 400 wide: 1210 points of windows and gaps
  var crowded: [ListedWindow] {
    (1...3).map { window(UInt32($0), under: [row], at: tiles[$0 - 1], tookWidth: 400) }
  }

  /// The row turned into an accordion: each window given most of its width, and taking it
  func accordion(_ ids: [UInt32]) -> [ListedWindow] {
    let accordion = ListedWindow.TreeStep("h_accordion", row.rect)
    return ids.map {
      window($0, under: [accordion], at: CGRect(x: 0, y: 0, width: 950, height: 800))
    }
  }

  @Test func `a row whose apps keep its windows too wide to fit becomes an accordion`() {
    var fit = fitWithGaps()

    #expect(fit.changes(for: crowded) == [.accordion(window: 1)])
  }

  @Test func `a row with one window kept wider than its tile, the rest fitting, is left as tiles`()
  {
    var fit = fitWithGaps()
    let windows = [
      window(1, under: [row], at: tiles[0], tookWidth: 400),
      window(2, under: [row], at: tiles[1]),
      window(3, under: [row], at: tiles[2]),
    ]

    #expect(fit.changes(for: windows) == [])
  }

  @Test func `an accordion noren made goes back to tiles once its windows fit`() {
    var fit = fitWithGaps()
    fit.applied(fit.changes(for: crowded)[0])
    #expect(fit.changes(for: accordion([1, 2, 3])) == [])

    let afterOneClosed = fit.changes(for: accordion([1, 2]))

    #expect(afterOneClosed == [.tiles(window: 1)])
  }

  @Test func `an accordion noren made before it started again still goes back to tiles`() {
    var before = fitWithGaps()
    before.applied(before.changes(for: crowded)[0])
    var fit = TileFit(kept: before.kept)

    let afterOneClosed = fit.changes(for: accordion([1, 2]))

    #expect(afterOneClosed == [.tiles(window: 1)])
  }

  @Test func `a row the person set back to tiles before noren started again stays tiles`() {
    var before = fitWithGaps()
    before.applied(before.changes(for: crowded)[0])
    _ = before.changes(for: crowded)
    var fit = TileFit(kept: before.kept)

    #expect(fit.changes(for: crowded) == [])
  }

  @Test
  func `tiles read mid-layout, with a hole between them, do not make the next row overflow`() {
    var fit = fitWithGaps()
    // One window just left: the two others still have their old places, a hole between them
    let midLayout = [
      window(1, under: [row], at: CGRect(x: 0, y: 0, width: 100, height: 800)),
      window(2, under: [row], at: CGRect(x: 900, y: 0, width: 100, height: 800)),
    ]
    _ = fit.changes(for: midLayout)
    let laidOut = (1...3).map { window(UInt32($0), under: [row], at: tiles[$0 - 1]) }

    #expect(fit.changes(for: laidOut) == [])
  }

  @Test func `an accordion the person made is never set back to tiles`() {
    var fit = fitWithGaps()
    _ = fit.changes(for: crowded)

    #expect(fit.changes(for: accordion([1, 2])) == [])
  }

  @Test func `a row the person set back to tiles stays tiles until a window joins it`() {
    var fit = fitWithGaps()
    fit.applied(fit.changes(for: crowded)[0])
    _ = fit.changes(for: accordion([1, 2, 3]))
    #expect(fit.changes(for: crowded) == [])
    let narrower = [0, 251, 502, 753].map { CGRect(x: $0, y: 0, width: 247, height: 800) }

    let joined = (1...4).map {
      window(UInt32($0), under: [row], at: narrower[$0 - 1], tookWidth: 400)
    }

    #expect(fit.changes(for: joined) == [.accordion(window: 1)])
  }

  @Test func `the innermost container that cannot fit becomes an accordion, not the one around it`()
  {
    var fit = fitWithGaps()
    let column = ListedWindow.TreeStep("v_tiles", CGRect(x: 505, y: 0, width: 495, height: 800))
    let inner = ListedWindow.TreeStep("h_tiles", CGRect(x: 505, y: 405, width: 495, height: 395))
    let windows = [
      window(1, under: [row], at: CGRect(x: 0, y: 0, width: 500, height: 800), tookWidth: 600),
      window(2, under: [row, column], at: CGRect(x: 505, y: 0, width: 495, height: 400)),
      window(
        3, under: [row, column, inner], at: CGRect(x: 505, y: 405, width: 245, height: 395),
        tookWidth: 400),
      window(
        4, under: [row, column, inner], at: CGRect(x: 755, y: 405, width: 245, height: 395),
        tookWidth: 400),
    ]

    #expect(fit.changes(for: windows) == [.accordion(window: 3)])
  }

  @Test func `a column whose apps keep its windows too tall to fit becomes an accordion`() {
    var fit = fitWithGaps()
    let column = ListedWindow.TreeStep("v_tiles", CGRect(x: 0, y: 0, width: 1000, height: 800))
    let windows = [0, 405].enumerated().map { index, y in
      ListedWindow(
        id: UInt32(index + 1), nativeId: UInt32(index + 101), layout: "v_tiles", workspace: "1",
        pid: 1, bundleId: nil, appName: "Editor",
        treePath: [column, .init("window", CGRect(x: 0, y: y, width: 1000, height: 395))],
        sizeSet: .init(
          asked: CGSize(width: 1000, height: 395), taken: CGSize(width: 1000, height: 500)))
    }

    #expect(fit.changes(for: windows) == [.accordion(window: 1)])
  }

  @Test func `a workspace that is not on screen is left alone`() {
    var fit = fitWithGaps()
    let hidden = (1...3).map {
      window(
        UInt32($0), under: [row], at: tiles[$0 - 1], tookWidth: 400, workspace: "2", visible: false)
    }

    #expect(fit.changes(for: hidden) == [])
  }

  @Test func `an app that later takes less than it kept counts as fitting`() {
    var fit = fitWithGaps()
    fit.applied(fit.changes(for: crowded)[0])
    let shrunk = accordion([1, 2, 3]).map { listed in
      ListedWindow(
        id: listed.id, nativeId: listed.nativeId, layout: listed.layout,
        workspace: listed.workspace,
        pid: listed.pid, bundleId: listed.bundleId, appName: listed.appName,
        treePath: listed.treePath,
        sizeSet: .init(
          asked: CGSize(width: 300, height: 800), taken: CGSize(width: 300, height: 800)))
    }

    #expect(fit.changes(for: shrunk) == [.tiles(window: 1)])
  }

  @Test
  func
    `an accordion noren made that comes back as tiles after AeroSpace starts again is made again`()
  {
    var fit = fitWithGaps()
    fit.applied(fit.changes(for: crowded)[0])

    fit.reconnected()

    #expect(fit.changes(for: crowded) == [.accordion(window: 1)])
  }

  /// A row of window 1 beside a column of windows 2 and 3, the row an accordion or tiles
  func beside(_ layout: String, tookWidth width: CGFloat? = nil) -> [ListedWindow] {
    let row = ListedWindow.TreeStep(layout, row.rect)
    let column = ListedWindow.TreeStep("v_tiles", CGRect(x: 505, y: 0, width: 495, height: 800))
    return [
      window(
        1, under: [row], at: CGRect(x: 0, y: 0, width: 500, height: 800), tookWidth: width),
      window(
        2, under: [row, column], at: CGRect(x: 505, y: 0, width: 495, height: 400),
        tookWidth: width),
      window(3, under: [row, column], at: CGRect(x: 505, y: 405, width: 495, height: 395)),
    ]
  }

  @Test
  func `an accordion noren made is still its own after a new window split a tile in it and closed`()
  {
    var fit = fitWithGaps()
    fit.applied(fit.changes(for: beside("h_tiles", tookWidth: 600))[0])
    let accordion = ListedWindow.TreeStep("h_accordion", row.rect)
    let split = ListedWindow.TreeStep("v_tiles", CGRect(x: 0, y: 0, width: 950, height: 800))
    let joined =
      beside("h_accordion", tookWidth: 600).dropFirst()
      + [(1, 0), (4, 405)].map { id, y in
        window(
          UInt32(id), under: [accordion, split],
          at: CGRect(x: 0, y: CGFloat(y), width: 950, height: 395))
      }
    #expect(fit.changes(for: Array(joined)) == [])

    // Its apps now take the widths of their tiles
    let afterItClosed = fit.changes(for: beside("h_accordion"))

    #expect(afterItClosed == [.tiles(window: 1)])
  }

  @Test
  func `least sizes read for the tiles a workspace had before do not make its new ones overflow`() {
    var fit = fitWithGaps()
    // Read back while each tile was 300 wide; the tiles are 500 and 495 wide now
    let shown = beside("h_tiles").map { listed in
      ListedWindow(
        id: listed.id, nativeId: listed.nativeId, layout: listed.layout,
        workspace: listed.workspace,
        pid: listed.pid, bundleId: listed.bundleId, appName: listed.appName,
        treePath: listed.treePath,
        sizeSet: .init(
          asked: CGSize(width: 300, height: 800), taken: CGSize(width: 600, height: 800)))
    }
    #expect(fit.changes(for: shown) == [])

    let keptThere = fit.changes(for: beside("h_tiles", tookWidth: 600))

    #expect(keptThere == [.accordion(window: 1)])
  }

  @Test
  func `a column left when the accordion around it went is not taken for one set back to tiles`() {
    var fit = fitWithGaps()
    fit.applied(fit.changes(for: beside("h_tiles", tookWidth: 600))[0])
    let column = ListedWindow.TreeStep("v_tiles", row.rect)
    let left = [(2, 0), (3, 405)].map { id, y in
      ListedWindow(
        id: UInt32(id), nativeId: UInt32(id + 100), layout: "v_tiles", workspace: "1", pid: 1,
        bundleId: nil, appName: "Editor",
        treePath: [column, .init("window", CGRect(x: 0, y: y, width: 1000, height: 395))],
        sizeSet: .init(
          asked: CGSize(width: 1000, height: 395), taken: CGSize(width: 1000, height: 500)))
    }

    #expect(fit.changes(for: left) == [.accordion(window: 2)])
  }
}
