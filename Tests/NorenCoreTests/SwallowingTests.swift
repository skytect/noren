import NorenCore
import Testing

@Suite struct SwallowingTests {
  let ghostty = "com.mitchellh.ghostty"
  /// The shell (40) under Ghostty (30), and an app (50) the shell started; 60 started by launchd
  let parents: [Int32: Int32] = [50: 40, 40: 30, 30: 1, 60: 1]

  func window(
    _ id: UInt32, app pid: Int32, bundleId: String? = nil, layout: String = "h_tiles",
    on workspace: String = "1"
  ) -> ListedWindow {
    ListedWindow(
      id: id, nativeId: id, layout: layout, workspace: workspace, pid: pid, bundleId: bundleId,
      appName: "App", title: "")
  }

  func swallowed(_ window: UInt32, among windows: [ListedWindow]) -> UInt32? {
    Swallowing.swallowed(by: window, among: windows, terminals: [ghostty]) { parents[$0] }?.id
  }

  @Test func `an app started from the terminal swallows the terminal window before it`() {
    let windows = [window(1, app: 30, bundleId: ghostty), window(2, app: 50)]

    #expect(swallowed(2, among: windows) == 1)
  }

  @Test func `an app launchd started swallows nothing`() {
    let windows = [window(1, app: 30, bundleId: ghostty), window(2, app: 60)]

    #expect(swallowed(2, among: windows) == nil)
  }

  @Test func `a window after another app's window swallows nothing`() {
    let windows = [
      window(1, app: 30, bundleId: ghostty), window(3, app: 70, bundleId: "other"),
      window(2, app: 50),
    ]

    #expect(swallowed(2, among: windows) == nil)
  }

  @Test func `a floating window swallows nothing`() {
    let windows = [window(1, app: 30, bundleId: ghostty), window(2, app: 50, layout: "floating")]

    #expect(swallowed(2, among: windows) == nil)
  }

  @Test func `a terminal window on another workspace is not swallowed`() {
    let windows = [window(1, app: 30, bundleId: ghostty, on: "2"), window(2, app: 50, on: "1")]

    #expect(swallowed(2, among: windows) == nil)
  }
}
