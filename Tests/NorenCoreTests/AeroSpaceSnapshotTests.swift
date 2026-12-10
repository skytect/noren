import NorenCore
import Testing

@Suite struct AeroSpaceSnapshotTests {
  static func window(_ id: UInt32, on workspace: String, layout: String = "h_tiles") -> ListedWindow
  {
    ListedWindow(
      id: id, nativeId: id + 100, layout: layout, workspace: workspace, pid: 1,
      bundleId: "com.example.app", appName: "app")
  }

  let workspaces = [
    ListedWorkspace(name: "1", monitorId: 1, isVisible: true, isFocused: true),
    ListedWorkspace(name: "2", monitorId: 1, isVisible: false, isFocused: false),
    ListedWorkspace(name: "3", monitorId: 2, isVisible: true, isFocused: false),
  ]

  @Test func `the focused window is the listed one the focus events named`() {
    let snapshot = AeroSpaceSnapshot(
      windows: [Self.window(7, on: "1"), Self.window(8, on: "3")], workspaces: workspaces,
      focusedId: 8)

    #expect(snapshot.focused?.nativeId == 108)
  }

  @Test func `a focused window no longer listed is no focused window`() {
    let snapshot = AeroSpaceSnapshot(
      windows: [Self.window(7, on: "1")], workspaces: workspaces, focusedId: 8)

    #expect(snapshot.focused == nil)
  }

  @Test func `a workspace is used when any window is on it, minimized or floating ones too`() {
    let snapshot = AeroSpaceSnapshot(
      windows: [
        Self.window(7, on: "2", layout: "macos_minimized_windows_container"),
        Self.window(8, on: "3", layout: "floating"),
      ], workspaces: workspaces, focusedId: nil)

    #expect(snapshot.used == ["2", "3"])
  }

  @Test func `the visible workspaces are those on a screen, the focused one among them`() {
    let snapshot = AeroSpaceSnapshot(windows: [], workspaces: workspaces, focusedId: nil)

    #expect(snapshot.visible.map(\.name) == ["1", "3"])
    #expect(snapshot.focusedWorkspace?.name == "1")
  }
}
