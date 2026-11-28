import NorenCore
import Testing

@Suite struct AeroSpaceShellTests {
  @Test func `commands run one after another, each word quoted`() {
    #expect(
      AeroSpaceShell.sequence([["workspace", "--", "2"], ["focus", "--window-id", "7"]])
        == "'workspace' '--' '2'; 'focus' '--window-id' '7'")
  }

  @Test func `a word with the shell's own characters is read as itself`() {
    #expect(
      AeroSpaceShell.sequence([["workspace", "--", "a b; c && d #e"]])
        == "'workspace' '--' 'a b; c && d #e'")
  }

  @Test func `a word with a single quote is quoted with double quotes`() {
    #expect(
      AeroSpaceShell.sequence([["workspace", "--", "Today's"]]) == #"'workspace' '--' "Today's""#)
  }

  @Test func `a word with both quotes cannot be written`() {
    #expect(AeroSpaceShell.sequence([["workspace", "--", #"a'b"c"#]]) == nil)
  }

  @Test func `no commands are an empty expression`() {
    #expect(AeroSpaceShell.sequence([]) == "")
  }
}
