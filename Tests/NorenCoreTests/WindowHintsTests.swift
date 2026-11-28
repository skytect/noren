import CoreGraphics
import NorenCore
import Testing

struct WindowHintsTests {
  @Test func `windows side by side get the home row from the left`() {
    let hints = WindowHints.assign([
      (id: "right", frame: CGRect(x: 800, y: 0, width: 400, height: 800)),
      (id: "left", frame: CGRect(x: 0, y: 0, width: 400, height: 800)),
      (id: "middle", frame: CGRect(x: 400, y: 0, width: 400, height: 800)),
    ])

    #expect(hints.map(\.id) == ["left", "middle", "right"])
    #expect(hints.map(\.letter) == ["a", "s", "d"])
  }

  @Test func `of windows one above the other the top one comes first`() {
    let hints = WindowHints.assign([
      (id: "bottom", frame: CGRect(x: 0, y: 400, width: 400, height: 400)),
      (id: "top", frame: CGRect(x: 0, y: 0, width: 400, height: 400)),
    ])

    #expect(hints.map(\.id) == ["top", "bottom"])
  }

  @Test func `windows past the last letter get none`() {
    let windows = (0..<30).map { (id: $0, frame: CGRect(x: $0 * 10, y: 0, width: 10, height: 10)) }

    let hints = WindowHints.assign(windows)

    #expect(hints.count == 26)
    #expect(hints.last?.letter == "m")
  }
}
