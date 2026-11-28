import NorenCore
import Testing

@Suite struct RequestTests {
  @Test func `the command's words name the request`() {
    #expect(Request(arguments: ["special"]) == .toggleSpecial)
    #expect(Request(arguments: ["special", "send"]) == .sendToSpecial)
    #expect(Request(arguments: ["pin"]) == .togglePin)
    #expect(Request(arguments: ["hints"]) == .toggleHints)
  }

  @Test func `words that name no request are none`() {
    #expect(Request(arguments: ["special", "hide"]) == nil)
    #expect(Request(arguments: []) == nil)
  }

  @Test func `a request travels as the words that make it`() {
    #expect(Request(arguments: Request.sendToSpecial.arguments) == .sendToSpecial)
  }
}
