import NorenCore
import Testing

@Suite struct UsualWorkspaceTests {
  func window(_ id: UInt32, app pid: Int32, on workspace: String) -> ListedWindow {
    ListedWindow(
      id: id, nativeId: id, layout: "h_tiles", workspace: workspace, pid: pid, bundleId: nil,
      appName: "App", title: "")
  }

  @Test func `a new window goes where most of its app's windows are`() {
    let windows = [
      window(1, app: 7, on: "5"), window(2, app: 7, on: "5"), window(3, app: 7, on: "2"),
      window(4, app: 9, on: "3"), window(10, app: 7, on: "3"),
    ]

    #expect(UsualWorkspace.of(10, among: windows) == "5")
  }

  @Test func `a window opening where its app already lives stays`() {
    let windows = [window(1, app: 7, on: "3"), window(10, app: 7, on: "3")]

    #expect(UsualWorkspace.of(10, among: windows) == nil)
  }

  @Test func `the first window of an app stays`() {
    let windows = [window(1, app: 9, on: "5"), window(10, app: 7, on: "3")]

    #expect(UsualWorkspace.of(10, among: windows) == nil)
  }

  @Test func `an app split evenly between two workspaces has no usual one`() {
    let windows = [
      window(1, app: 7, on: "5"), window(2, app: 7, on: "2"), window(10, app: 7, on: "3"),
    ]

    #expect(UsualWorkspace.of(10, among: windows) == nil)
  }

  @Test func `a hidden workspace is no app's home`() {
    let windows = [window(1, app: 7, on: "special"), window(10, app: 7, on: "3")]

    #expect(UsualWorkspace.of(10, among: windows) == nil)
  }
}
