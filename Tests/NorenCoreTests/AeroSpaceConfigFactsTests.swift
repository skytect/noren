import NorenCore
import Testing

@Suite struct AeroSpaceConfigFactsTests {
  let toml = """
    [[on-window-detected]]
    if.app-id = 'com.example.calculator'
    run = 'layout floating'

    [[on-window-detected]]
    if.app-id = 'com.example.settings'
    run = ['layout floating']

    [[on-window-detected]]
    if.app-id = 'com.example.browser'
    if.window-title-regex-substring = 'Picture in Picture'
    run = 'layout floating'

    [[on-window-detected]]
    if.app-id = 'com.example.terminal'
    run = 'move-node-to-workspace 1'

    [mode.main.binding]
    alt-q = 'close'
    alt-shift-q = ['close --quit-if-last-window', 'workspace-back-and-forth']
    alt-enter = 'exec-and-forget open -a Terminal'
    ctrl-q = 'exec-and-forget noren close'
    ctrl-shift-q = 'exec-and-forget /Applications/Noren.app/Contents/MacOS/noren close'
    alt-backslash = 'exec-and-forget noren lock'

    [mode.service.binding]
    q = ['close', 'mode main']
    """

  @Test func `apps floated by app id alone float`() throws {
    let facts = try AeroSpaceConfigFacts(toml: toml)

    #expect(facts.floatingApps == ["com.example.calculator", "com.example.settings"])
  }

  @Test func `bindings that close a window or run noren close, in any mode, close`() throws {
    let facts = try AeroSpaceConfigFacts(toml: toml)

    #expect(facts.closeBindings == ["alt-q", "alt-shift-q", "q", "ctrl-q", "ctrl-shift-q"])
  }

  @Test func `the inner gaps are the config's, a per-monitor list by its default`() throws {
    let facts = try AeroSpaceConfigFacts(
      toml: """
        [gaps]
        inner.horizontal = 12
        inner.vertical = [{ monitor.main = 20 }, 8]
        """)

    #expect(facts.innerGaps == (horizontal: 12, vertical: 8))
  }

  @Test func `a config without rules or modes has no facts`() throws {
    let facts = try AeroSpaceConfigFacts(toml: "start-at-login = true")

    #expect(facts.floatingApps.isEmpty)
    #expect(facts.closeBindings.isEmpty)
  }
}
