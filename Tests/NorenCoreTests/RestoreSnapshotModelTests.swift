import CoreGraphics
import NorenCore
import Testing

/// How a niri-mode snapshot names workspaces, and finds them again.
@Suite struct RestoreSnapshotModelTests {
  /// On `top`: "chat" (empty), then window 1's workspace, then the empty one at the bottom.
  func model() -> Model {
    let named = DisplaySpec(
      id: top.id, frame: top.frame, workArea: top.workArea, namedWorkspaces: ["chat"])
    var layout = layout([.open(1)], displays: [named])
    layout.apply(.move(.down), at: 0)
    layout.advance(to: rest)
    return Model(layout: layout)
  }

  @Test func `an unnamed workspace is named by its display and place`() {
    #expect(RestoreSnapshot.workspace(of: 1, in: model()) == "top#1")
  }

  @Test func `a floating window is named by the workspace it floats over`() {
    var model = model()
    model.layout.apply(.focusWorkspace(0), at: rest)
    model.layout.apply(.open(9, float: CGSize(width: 200, height: 100)), at: rest)

    #expect(RestoreSnapshot.workspace(of: 9, in: model) == "chat")
  }

  @Test func `a named workspace is found by its name`() {
    let model = model()

    #expect(
      RestoreSnapshot.workspace(named: "chat", in: model)
        == model.layout.displays[0].workspaces[0].id)
  }

  @Test func `a place past the display's workspaces is its empty one at the bottom`() {
    let model = model()

    #expect(
      RestoreSnapshot.workspace(named: "top#7", in: model)
        == model.layout.displays[0].workspaces[2].id)
  }

  @Test func `a display not attached has no workspace`() {
    #expect(RestoreSnapshot.workspace(named: "gone#0", in: model()) == nil)
  }
}
