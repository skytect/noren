import Foundation
import NorenCore
import Testing

@Suite struct WorkspacePlacementsTests {
  /// AeroSpace's window `id` (window server id `nativeId`) on `workspace`, laid out as `layout`
  func window(_ id: UInt32, _ nativeId: UInt32?, on workspace: String, _ layout: String = "h_tiles")
    -> ListedWindow
  {
    ListedWindow(
      id: id, nativeId: nativeId, layout: layout, workspace: workspace, pid: 1, bundleId: nil,
      appName: "App", title: "")
  }

  /// Workspace `name` on screen `monitorId`
  func workspace(_ name: String, on monitorId: Int, visible: Bool = true, focused: Bool = false)
    -> ListedWorkspace
  {
    ListedWorkspace(name: name, monitorId: monitorId, isVisible: visible, isFocused: focused)
  }

  /// Placements of `windows` recorded with no window focused and workspace 1 on the one screen
  func recorded(_ windows: [ListedWindow]) -> WorkspacePlacements {
    WorkspacePlacements(
      windows, workspaces: [workspace("1", on: 1, focused: true)], focused: nil, aeroSpace: 100)
  }

  @Test func `a window AeroSpace put elsewhere after a restart goes back to its workspace`() {
    let before = recorded([window(16, 208, on: "6")])

    #expect(
      before.putBack([window(1, 208, on: "1")], focusedWorkspace: "1") == [
        ["move-node-to-workspace", "--window-id", "1", "--", "6"]
      ])
  }

  @Test func `a window AeroSpace laid out as an accordion at its start gets its layout back`() {
    let before = recorded([window(16, 208, on: "1", "h_tiles")])

    #expect(
      before.putBack([window(1, 208, on: "1", "h_accordion")], focusedWorkspace: "1") == [
        ["layout", "--fail-if-noop", "--window-id", "1", "h_tiles"]
      ])
  }

  @Test func `every window goes to its workspace before any layout is set`() {
    let before = recorded([window(16, 208, on: "6", "v_tiles"), window(17, 209, on: "7")])

    #expect(
      before.putBack(
        [window(1, 208, on: "1", "h_accordion"), window(2, 209, on: "1", "h_accordion")],
        focusedWorkspace: "1") == [
          ["move-node-to-workspace", "--window-id", "1", "--", "6"],
          ["move-node-to-workspace", "--window-id", "2", "--", "7"],
          ["layout", "--fail-if-noop", "--window-id", "1", "v_tiles"],
          ["layout", "--fail-if-noop", "--window-id", "2", "h_tiles"],
        ])
  }

  @Test func `windows still where they were, on the workspace still shown, are left alone`() {
    let before = recorded([window(16, 208, on: "1")])

    #expect(before.putBack([window(1, 208, on: "1")], focusedWorkspace: "1") == [])
  }

  @Test func `a window minimized before keeps the layout AeroSpace gives it`() {
    let before = recorded([window(16, 208, on: "1", "macos_native_minimized")])

    #expect(before.putBack([window(1, 208, on: "1", "h_tiles")], focusedWorkspace: "1") == [])
  }

  @Test func `a window opened since stays where it is`() {
    let before = recorded([window(16, 208, on: "6")])

    #expect(before.putBack([window(2, 340, on: "1")], focusedWorkspace: "1") == [])
  }

  @Test func `a window whose window server id AeroSpace lost is not recorded`() {
    #expect(recorded([window(16, nil, on: "6")]).placements == [])
  }

  @Test func `each screen shows its workspace again, the focused one last, then focus goes back`() {
    let before = WorkspacePlacements(
      [window(16, 208, on: "2"), window(17, 209, on: "7")],
      workspaces: [
        workspace("2", on: 2), workspace("1", on: 2, visible: false),
        workspace("7", on: 1, focused: true),
      ],
      focused: window(17, 209, on: "7"), aeroSpace: 100)

    #expect(
      before.putBack(
        [window(1, 208, on: "1"), window(2, 209, on: "6")], focusedWorkspace: "1") == [
          ["move-node-to-workspace", "--window-id", "1", "--", "2"],
          ["move-node-to-workspace", "--window-id", "2", "--", "7"],
          ["workspace", "--", "2"],
          ["workspace", "--", "7"],
          ["focus", "--window-id", "2"],
        ])
  }

  @Test func `the focused window is not focused again once it has closed`() {
    let before = WorkspacePlacements(
      [window(16, 208, on: "1")], workspaces: [workspace("1", on: 1, focused: true)],
      focused: window(16, 208, on: "1"), aeroSpace: 100)

    #expect(before.putBack([window(3, 400, on: "1")], focusedWorkspace: "1") == [])
  }

  @Test func `placements saved by one noren put windows back for the next`() throws {
    let saved = recorded([window(16, 208, on: "6")])

    let loaded = try JSONDecoder().decode(
      WorkspacePlacements.self, from: try JSONEncoder().encode(saved))

    #expect(loaded == saved)
  }

  @Test func `placements saved before the view was kept still put the windows back`() throws {
    let json =
      #"{"aeroSpace":100,"placements":[{"window":208,"workspace":"6","layout":"h_tiles"}]}"#

    let loaded = try JSONDecoder().decode(WorkspacePlacements.self, from: Data(json.utf8))

    #expect(
      loaded.putBack([window(1, 208, on: "1")], focusedWorkspace: "1") == [
        ["move-node-to-workspace", "--window-id", "1", "--", "6"]
      ])
  }

  @Test func `a window the restarted AeroSpace has not found yet waits while it is open`() {
    let before = recorded([window(16, 208, on: "6"), window(17, 209, on: "1")])

    #expect(before.missing(from: [window(1, 209, on: "1")], alive: [208, 209]) == [208])
  }

  @Test func `a window closed meanwhile does not wait`() {
    let before = recorded([window(16, 208, on: "6")])

    #expect(before.missing(from: [], alive: []) == [])
  }

  @Test func `a waiting window goes back to its workspace once AeroSpace lists it`() {
    var before = recorded([window(16, 208, on: "6", "h_tiles")])
    before.waiting = [208]

    #expect(
      before.putBackWaiting([window(3, 208, on: "1", "h_accordion"), window(4, 300, on: "1")]) == [
        ["move-node-to-workspace", "--window-id", "3", "--", "6"],
        ["layout", "--fail-if-noop", "--window-id", "3", "h_tiles"],
      ])
  }

  @Test func `a fresh record keeps a window AeroSpace still has not found`() {
    var before = recorded([window(16, 208, on: "6")])
    before.waiting = [208]
    let fresh = recorded([window(1, 209, on: "1")])

    let carried = before.carried(into: fresh, alive: [208, 209])

    #expect(carried.waiting == [208])
    #expect(carried.placements.map(\.window) == [209, 208])
  }

  @Test func `a window found since is recorded where it is now and waits no more`() {
    var before = recorded([window(16, 208, on: "6")])
    before.waiting = [208]
    let fresh = recorded([window(1, 208, on: "6")])

    let carried = before.carried(into: fresh, alive: [208])

    #expect(carried.waiting == nil)
    #expect(carried.placements.map(\.workspace) == ["6"])
  }
}
