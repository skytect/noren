import CoreGraphics
import NorenCore
import Testing

@Suite struct OverviewZoomTests {
  /// A 1000 by 600 display at the origin, workspaces 660 apart, the second of four at the top,
  /// the overview open
  private static let zoom = OverviewZoom(
    display: CGRect(x: 0, y: 0, width: 1000, height: 600), stride: 660, top: 1, count: 4,
    zoom: 0.5)

  @Test func `a window filling the display is shown at half size in its middle`() {
    let presented = Self.zoom.presented(CGRect(x: 0, y: 0, width: 1000, height: 600))

    #expect(presented == CGRect(x: 250, y: 150, width: 500, height: 300))
  }

  @Test func `the workspace below shows under the focused one, still on the display`() {
    let presented = Self.zoom.presented(CGRect(x: 0, y: 660, width: 1000, height: 600))

    #expect(presented == CGRect(x: 250, y: 480, width: 500, height: 300))
    #expect(Self.zoom.shows(presented))
  }

  @Test func `a workspace three below is off the display`() {
    let presented = Self.zoom.presented(CGRect(x: 0, y: 1980, width: 1000, height: 600))

    #expect(!Self.zoom.shows(presented))
  }

  @Test(arguments: [
    (CGPoint(x: 500, y: 300), 1), (CGPoint(x: 500, y: 500), 2), (CGPoint(x: 500, y: 100), 0),
  ])
  func `a click picks the workspace whose band it is in`(point: CGPoint, workspace: Int) {
    #expect(Self.zoom.workspace(at: point) == workspace)
  }

  @Test func `no workspace past the stack's ends or off the display`() {
    let first = OverviewZoom(
      display: CGRect(x: 0, y: 0, width: 1000, height: 600), stride: 660, top: 0, count: 1,
      zoom: 0.5)

    #expect(first.workspace(at: CGPoint(x: 500, y: 100)) == nil)
    #expect(first.workspace(at: CGPoint(x: 500, y: 500)) == nil)
    #expect(first.workspace(at: CGPoint(x: 1500, y: 300)) == nil)
  }

  @Test func `a click picks the front window of those under it`() {
    let frames: [(window: WindowID, frame: CGRect)] = [
      (7, CGRect(x: 0, y: 0, width: 100, height: 100)),
      (8, CGRect(x: 50, y: 50, width: 100, height: 100)),
    ]

    #expect(OverviewZoom.window(at: CGPoint(x: 75, y: 75), in: frames) == 7)
    #expect(OverviewZoom.window(at: CGPoint(x: 140, y: 140), in: frames) == 8)
    #expect(OverviewZoom.window(at: CGPoint(x: 300, y: 300), in: frames) == nil)
  }
}
