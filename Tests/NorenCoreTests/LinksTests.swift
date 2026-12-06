import NorenCore
import Testing

@Suite struct LinksTests {
  private let links = try! Config(
    toml: """
      [links]
      browser = "dev.example.browser"
      background = ["net.example.chat"]
      """
  ).links

  @Test func `links are off until a browser is named`() throws {
    #expect(try Config(toml: "").links.browser == nil)
    #expect(links.browser == "dev.example.browser")
  }

  @Test func `a link from a background app leaves the browser behind`() {
    #expect(links.raisesBrowser(openedBy: "net.example.chat") == false)
  }

  @Test func `a link from any other app, or from one not known, brings the browser forward`() {
    #expect(links.raisesBrowser(openedBy: "com.example.mail") == true)
    #expect(links.raisesBrowser(openedBy: nil) == true)
  }
}
