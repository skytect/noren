import NorenCore
import Testing

@Suite struct ExpectedWindowsTests {
  @Test func `a slow app's next window is the one asked for`() {
    var expected = ExpectedWindows()
    expected.expect("dev.example.browser", at: 100)

    let asked = expected.take("dev.example.browser", at: 102.5)

    #expect(asked)
  }

  @Test func `only the next window is the one asked for`() {
    var expected = ExpectedWindows()
    expected.expect("dev.example.browser", at: 100)
    _ = expected.take("dev.example.browser", at: 101)

    let asked = expected.take("dev.example.browser", at: 101.5)

    #expect(!asked)
  }

  @Test func `another app's window is not the one asked for`() {
    var expected = ExpectedWindows()
    expected.expect("dev.example.browser", at: 100)

    let asked = expected.take("dev.example.chat", at: 101)

    #expect(!asked)
  }

  @Test func `a window long after the request is the app's own`() {
    var expected = ExpectedWindows()
    expected.expect("dev.example.browser", at: 100)

    let asked = expected.take("dev.example.browser", at: 130)

    #expect(!asked)
  }

  @Test func `looking at a request leaves it for the window`() {
    var expected = ExpectedWindows()
    expected.expect("dev.example.editor", at: 100)

    let looked = expected.expects("dev.example.editor", at: 101)
    let asked = expected.take("dev.example.editor", at: 101)

    #expect(looked)
    #expect(asked)
  }

  @Test func `a lapsed request is not looked at as one`() {
    let expected = {
      var made = ExpectedWindows()
      made.expect("dev.example.editor", at: 100)
      return made
    }()

    #expect(!expected.expects("dev.example.editor", at: 130))
    #expect(!expected.expects("dev.example.chat", at: 101))
  }
}
