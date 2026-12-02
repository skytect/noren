import NorenCore
import Testing

@Suite struct RequestTests {
  @Test func `the command's words name the request`() {
    #expect(Request(arguments: ["special"]) == .toggleSpecial)
    #expect(Request(arguments: ["special", "send"]) == .sendToSpecial)
    #expect(
      Request(arguments: ["special", "expect", "dev.example.editor"])
        == .expectSpecialWindow(app: "dev.example.editor"))
    #expect(Request(arguments: ["pin"]) == .togglePin)
    #expect(Request(arguments: ["hints"]) == .toggleHints)
    #expect(Request(arguments: ["overview"]) == .toggleOverview)
    #expect(
      Request(arguments: ["workspace", "prev"]) == .stepWorkspace(forward: false, carrying: false))
    #expect(
      Request(arguments: ["workspace", "next", "move"])
        == .stepWorkspace(forward: true, carrying: true))
    #expect(
      Request(arguments: ["expect", "dev.example.browser"])
        == .expectWindow(app: "dev.example.browser"))
  }

  @Test func `words that name no request are none`() {
    #expect(Request(arguments: ["special", "hide"]) == nil)
    #expect(Request(arguments: []) == nil)
    #expect(Request(arguments: ["expect"]) == nil)
    #expect(Request(arguments: ["special", "expect"]) == nil)
    #expect(Request(arguments: ["special", "expect", ""]) == nil)
  }

  @Test func `a request travels as the words that make it`() {
    #expect(Request(arguments: Request.sendToSpecial.arguments) == .sendToSpecial)
    let step = Request.stepWorkspace(forward: true, carrying: true)
    #expect(Request(arguments: step.arguments) == step)
    let expect = Request.expectWindow(app: "dev.example.browser")
    #expect(Request(arguments: expect.arguments) == expect)
    let special = Request.expectSpecialWindow(app: "dev.example.editor")
    #expect(Request(arguments: special.arguments) == special)
  }
}
