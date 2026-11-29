import NorenCore
import Testing

@Suite struct WheelBindsTests {
  let down = KeyBinding(
    chord: KeyChord("ctrl-wheelScrollDown")!, action: .command(["focus-workspace-down"]),
    cooldown: 0.15)
  let up = KeyBinding(
    chord: KeyChord("ctrl-wheelScrollUp")!, action: .command(["focus-workspace-up"]))

  @Test func `a step down with the binding's modifiers runs it and takes only that axis`() {
    let wheel = WheelBinds([down, up])

    let outcome = wheel.outcome(of: WheelStep(vertical: -1, horizontal: 2, modifiers: .ctrl))

    #expect(outcome.run == [down])
    #expect(outcome.takesVertical)
    #expect(!outcome.takesHorizontal)
  }

  @Test func `a step with other modifiers goes to the app`() {
    let wheel = WheelBinds([down])

    let outcome = wheel.outcome(
      of: WheelStep(vertical: -1, horizontal: 0, modifiers: [.ctrl, .shift]))

    #expect(outcome.run.isEmpty)
    #expect(!outcome.takesVertical)
    #expect(!outcome.takesHorizontal)
  }

  @Test func `a step the other way on a bound axis is taken though unbound`() {
    let wheel = WheelBinds([down])

    let outcome = wheel.outcome(of: WheelStep(vertical: 1, horizontal: 0, modifiers: .ctrl))

    #expect(outcome.run.isEmpty)
    #expect(outcome.takesVertical)
  }

  @Test func `a binding with a cooldown does not run again until it is over`() {
    var cooldowns = Cooldowns()

    let runs = [10, 10.1, 10.16].map { cooldowns.allows(down, at: $0) }

    #expect(runs == [true, false, true])
  }

  @Test func `a binding without a cooldown runs every time`() {
    var cooldowns = Cooldowns()

    #expect([cooldowns.allows(up, at: 10), cooldowns.allows(up, at: 10)] == [true, true])
  }
}
