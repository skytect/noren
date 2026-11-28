import NorenCore
import Testing

@Suite struct OverviewWorkspacesTests {
  func window(_ id: UInt32, on workspace: String) -> ListedWindow {
    ListedWindow(
      id: id, nativeId: id + 100, layout: "h_tiles", workspace: workspace, pid: 1,
      bundleId: "com.example.app", appName: "App", title: "window \(id)")
  }

  func workspace(_ name: String, monitor: Int = 1, focused: Bool = false) -> ListedWorkspace {
    ListedWorkspace(name: name, monitorId: monitor, isVisible: focused, isFocused: focused)
  }

  @Test func `every screen's workspaces with windows show, in AeroSpace's order`() {
    let overview = OverviewWorkspaces(
      listed: [
        workspace("1"), workspace("2", focused: true), workspace("3"),
        workspace("6", monitor: 2),
      ],
      windows: [window(1, on: "6"), window(2, on: "1"), window(3, on: "1")])

    #expect(overview.workspaces.map(\.name) == ["1", "6"])
    #expect(overview.workspaces[0].windows.map(\.id) == [2, 3])
  }

  @Test func `the focused workspace is marked`() {
    let overview = OverviewWorkspaces(
      listed: [workspace("1"), workspace("2", focused: true)],
      windows: [window(1, on: "1"), window(2, on: "2")])

    #expect(overview.workspaces.map(\.isFocused) == [false, true])
  }

  @Test func `workspaces noren keeps out of sight do not show`() {
    let overview = OverviewWorkspaces(
      listed: [workspace("1"), workspace(SpecialWorkspace.name)],
      windows: [window(1, on: "1"), window(2, on: SpecialWorkspace.name)])

    #expect(overview.workspaces.map(\.name) == ["1"])
  }

  @Test func `a name typed whole that begins no other goes there at once`() {
    let overview = OverviewWorkspaces(
      listed: [workspace("1"), workspace("2"), workspace("12")],
      windows: [window(1, on: "1"), window(2, on: "2"), window(3, on: "12")])

    #expect(overview.match("2") == .only("2"))
    #expect(overview.match("12") == .only("12"))
  }

  @Test func `a name that begins a longer one waits for another key`() {
    let overview = OverviewWorkspaces(
      listed: [workspace("1"), workspace("12")],
      windows: [window(1, on: "1"), window(2, on: "12")])

    #expect(overview.match("1") == .unlessMore("1"))
  }

  @Test func `the start of a name waits, and keys that begin none lead nowhere`() {
    let overview = OverviewWorkspaces(
      listed: [workspace("web"), workspace("3")], windows: [window(1, on: "web")])

    #expect(overview.match("we") == .more)
    // 3 has no windows, so is not in the overview
    #expect(overview.match("3") == .none)
    #expect(overview.match("") == .none)
  }
}
