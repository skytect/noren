// A mode's mouse wheel bindings, after niri (0e0d706c src/input/mod.rs:3625-3790). Each step of a
// wheel (not a trackpad, which scrolls continuously) runs the binding for its direction and the
// modifiers held. While the modifiers held are those of any wheel binding on an axis, every step on
// that axis is noren's, bound or not, and the app under the pointer gets none of it; the other axis
// still reaches the app (niri docs/wiki/Configuration:-Key-Bindings.md, "Scroll Bindings").
// Directions are the scroll's as macOS reports it, so they turn with natural scrolling, as niri's
// turn with `natural-scroll`.

/// One step of a mouse wheel, as macOS reports it.
public struct WheelStep: Equatable, Sendable {
  /// Positive scrolls up (CGEvent's scrollWheelEventDeltaAxis1)
  public var vertical: Double
  /// Positive scrolls left (scrollWheelEventDeltaAxis2)
  public var horizontal: Double
  public var modifiers: KeyChord.Modifiers

  public init(vertical: Double, horizontal: Double, modifiers: KeyChord.Modifiers) {
    self.vertical = vertical
    self.horizontal = horizontal
    self.modifiers = modifiers
  }
}

public struct WheelBinds: Sendable {
  /// What a step does: the bindings to run, and the axes taken from the app.
  public struct Outcome: Equatable, Sendable {
    public var run: [KeyBinding] = []
    public var takesVertical = false
    public var takesHorizontal = false
  }

  private let bindings: [KeyChord.Wheel: [KeyChord.Modifiers: KeyBinding]]

  /// The wheel bindings among `bindings`.
  public init(_ bindings: [KeyBinding]) {
    var wheel: [KeyChord.Wheel: [KeyChord.Modifiers: KeyBinding]] = [:]
    for binding in bindings {
      if case .wheel(let direction) = binding.chord.trigger {
        wheel[direction, default: [:]][binding.chord.modifiers] = binding
      }
    }
    self.bindings = wheel
  }

  public var isEmpty: Bool { bindings.isEmpty }

  public func outcome(of step: WheelStep) -> Outcome {
    var outcome = Outcome()
    outcome.takesVertical = takes(step.modifiers, [.wheelScrollUp, .wheelScrollDown])
    if outcome.takesVertical, step.vertical != 0,
      let binding = bindings[step.vertical > 0 ? .wheelScrollUp : .wheelScrollDown]?[
        step.modifiers]
    {
      outcome.run.append(binding)
    }
    outcome.takesHorizontal = takes(step.modifiers, [.wheelScrollLeft, .wheelScrollRight])
    if outcome.takesHorizontal, step.horizontal != 0,
      let binding = bindings[step.horizontal > 0 ? .wheelScrollLeft : .wheelScrollRight]?[
        step.modifiers]
    {
      outcome.run.append(binding)
    }
    return outcome
  }

  /// Whether `modifiers` are those of a binding in `directions` (niri
  /// `mods_with_vertical_wheel_binds` and `mods_with_horizontal_wheel_binds`)
  private func takes(_ modifiers: KeyChord.Modifiers, _ directions: [KeyChord.Wheel]) -> Bool {
    directions.contains { bindings[$0]?[modifiers] != nil }
  }
}

/// The bindings resting after a run, for their `cooldown` (niri's `bind_cooldown_timers`,
/// src/input/mod.rs:849-880): a binding run is not run again until its cooldown is over.
public struct Cooldowns: Equatable, Sendable {
  private var until: [KeyChord: Double] = [:]

  public init() {}

  /// Whether `binding` runs at `now`; if it does, its cooldown starts.
  public mutating func allows(_ binding: KeyBinding, at now: Double) -> Bool {
    if let end = until[binding.chord], now < end { return false }
    until[binding.chord] = binding.cooldown.map { now + $0 }
    return true
  }
}
