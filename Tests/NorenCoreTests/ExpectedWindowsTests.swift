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
}
