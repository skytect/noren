import NorenCore
import Testing

@Suite struct ActionsTests {
  @Test func `niri's action names name the engine's commands`() {
    #expect(Command(action: ["focus-column-left"]) == .layout(.focus(.left)))
    #expect(Command(action: ["focus-window-or-workspace-down"]) == .layout(.focus(.down)))
    #expect(Command(action: ["move-column-to-monitor-up"]) == .layout(.moveToDisplay(.up)))
    #expect(
      Command(action: ["switch-preset-column-width-back"]) == .layout(.cycleWidth(forward: false)))
    #expect(Command(action: ["close-window"]) == .closeWindow(nil))
  }

  @Test func `workspaces count from 1, as in niri`() {
    #expect(Command(action: ["focus-workspace", "1"]) == .layout(.focusWorkspace(0)))
    #expect(Command(action: ["move-column-to-workspace", "9"]) == .layout(.moveToWorkspace(8)))
  }

  @Test(arguments: [
    ["focus-workspace", "0"], ["focus-workspace", "two"], ["focus-workspace"],
    ["focus-column-left", "1"], ["focus-column-sideways"], [],
  ])
  func `words that name no action, or give it the wrong argument, are none`(_ words: [String]) {
    #expect(Command(action: words) == nil)
  }

  @Test func `noren's special workspace and pinning keep their command words`() {
    #expect(Command(action: ["special"]) == .toggleSpecial)
    #expect(Command(action: ["special", "send"]) == .moveToSpecial(nil))
    #expect(Command(action: ["pin"]) == .toggleSticky(nil))
  }

  @Test func `a mode is changed to by its name`() {
    #expect(Command(action: ["mode", "passthrough"]) == .setMode("passthrough"))
  }
}
