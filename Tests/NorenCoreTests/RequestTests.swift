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

  @Test func `notes requests name the panel's actions`() {
    #expect(Request(arguments: ["notes"]) == .notes(.toggle))
    #expect(Request(arguments: ["notes", "new"]) == .notes(.new))
    #expect(Request(arguments: ["notes", "scratch"]) == .notes(.scratch))
    #expect(
      Request(arguments: ["notes", "open", "20261207-210512-0a1f"])
        == .notes(.open(id: "20261207-210512-0a1f")))
  }

  @Test func `opening a note needs a real note id, not a path`() {
    #expect(Request(arguments: ["notes", "open", "../secrets"]) == nil)
    #expect(Request(arguments: ["notes", "open", "20261207-210512-0a1f.txt"]) == nil)
    #expect(Request(arguments: ["notes", "open"]) == nil)
  }

  @Test func `a request travels as the words that make it`() {
    #expect(Request(arguments: Request.sendToSpecial.arguments) == .sendToSpecial)
    let step = Request.stepWorkspace(forward: true, carrying: true)
    #expect(Request(arguments: step.arguments) == step)
    let expect = Request.expectWindow(app: "dev.example.browser")
    #expect(Request(arguments: expect.arguments) == expect)
    let special = Request.expectSpecialWindow(app: "dev.example.editor")
    #expect(Request(arguments: special.arguments) == special)
    let open = Request.notes(.open(id: "20261207-210512-0a1f"))
    #expect(Request(arguments: open.arguments) == open)
  }
}
