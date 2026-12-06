import Foundation
import NorenCore
import Testing

@Suite struct OpenRequestTests {
  private let home = URL(filePath: "/Users/someone/", directoryHint: .isDirectory)
  private let link = "https://example.com/page#part"

  @Test func `a web link opens as it is given`() {
    let request = OpenRequest([link], app: nil, linksBrowser: nil, directory: home)
    #expect(request.urls == [URL(string: link)!])
    #expect(request.missing.isEmpty)
  }

  @Test func `a path opens as a file against the working directory`() {
    let request = OpenRequest(["drafts/../notes.md"], app: nil, linksBrowser: nil, directory: home)
    #expect(request.urls == [URL(filePath: "/Users/someone/notes.md")])
  }

  @Test func `a web link with no app named goes to the links browser`() {
    let request = OpenRequest(
      [link], app: nil, linksBrowser: "dev.example.browser", directory: home)
    #expect(request.app == "dev.example.browser")
  }

  @Test func `the app named wins over the links browser`() {
    let request = OpenRequest(
      [link], app: "dev.example.other", linksBrowser: "dev.example.browser", directory: home)
    #expect(request.app == "dev.example.other")
  }

  @Test func `a file with no app named goes to its default app`() {
    let request = OpenRequest(
      ["/tmp/notes.md"], app: nil, linksBrowser: "dev.example.browser", directory: home)
    #expect(request.app == nil)
  }

  @Test func `a file that is not there is missing`() {
    let request = OpenRequest(
      ["/nonexistent/noren-notes.md", link], app: nil, linksBrowser: nil, directory: home)
    #expect(request.missing == [URL(filePath: "/nonexistent/noren-notes.md")])
  }
}
