import NorenCore
import Testing

/// Swallowing: a window opened from a terminal takes the terminal window's place.
@Suite struct SwallowingTests {
  static let terminals: Set<String> = ["com.example.terminal"]
  /// Process 300 (the new window's app) was started by 200, a shell of the terminal 100
  static func parent(_ pid: Int32) -> Int32? { [300: 200, 200: 100, 100: 1][pid] }

  /// A terminal window (1) then a window (2) opened right of it, of the app with process `pid`
  func model(newPid pid: Int32, terminal: String = "com.example.terminal") -> Model {
    var model = Model(layout: layout([.open(1), .open(2)]))
    model.windows[1] = Window(id: 1, pid: 100, bundleID: terminal, appName: "T", title: "")
    model.windows[2] = Window(
      id: 2, pid: pid, bundleID: "com.example.viewer", appName: "V", title: "")
    return model
  }

  @Test func `a window started from the terminal swallows the terminal window before it`() {
    let swallowed = Swallowing.swallowed(
      by: 2, in: model(newPid: 300), terminals: Self.terminals, parent: Self.parent)

    #expect(swallowed == 1)
  }

  @Test func `a window of an app the terminal did not start swallows nothing`() {
    let swallowed = Swallowing.swallowed(
      by: 2, in: model(newPid: 400), terminals: Self.terminals, parent: Self.parent)

    #expect(swallowed == nil)
  }

  @Test func `a window after one that is no terminal swallows nothing`() {
    let swallowed = Swallowing.swallowed(
      by: 2, in: model(newPid: 300, terminal: "com.example.editor"), terminals: Self.terminals,
      parent: Self.parent)

    #expect(swallowed == nil)
  }

  @Test func `the first window of a workspace swallows nothing`() {
    let swallowed = Swallowing.swallowed(
      by: 1, in: model(newPid: 300), terminals: Self.terminals, parent: Self.parent)

    #expect(swallowed == nil)
  }
}
