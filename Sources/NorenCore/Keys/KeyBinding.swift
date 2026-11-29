// noren.toml's [keys]: global key bindings, each a chord and what it does, in modes. The main mode
// is on from the start; `noren mode NAME` changes to another (a focus rule can, to hand every key
// to a remote desktop and back).
//
//   [[keys.main]]
//   key = "ctrl-h"
//   command = "focus-column-left"        # a `noren` command, the same words as on the command line
//
//   [[keys.main]]
//   key = "ctrl-enter"
//   run = ["open", "-a", "Terminal"]     # a program and its arguments, run as they are
//
//   [[keys.main]]
//   key = "ctrl-wheelScrollDown"         # a step of the mouse wheel
//   command = "focus-workspace-down"
//   cooldown-ms = 150                    # runs at most once in this long (niri's cooldown-ms)

/// What a binding does.
public enum KeyAction: Equatable, Sendable {
  /// A `noren` command, by its words: `noren focus-workspace 1` is ["focus-workspace", "1"]
  case command([String])
  /// A program and its arguments, run with no shell between
  case run([String])
}

/// One binding: a chord and its action.
public struct KeyBinding: Equatable, Sendable {
  public let chord: KeyChord
  public let action: KeyAction
  /// Once run, the binding does nothing for this long, in seconds (niri `cooldown-ms`)
  public let cooldown: Double?

  public init(chord: KeyChord, action: KeyAction, cooldown: Double? = nil) {
    self.chord = chord
    self.action = action
    self.cooldown = cooldown
  }

  /// Whether holding the chord runs the binding again at the system's key repeat: niri repeats a
  /// held bind (src/input/mod.rs:779-805) but for close-window, which its default config stops.
  /// Programs and noren's other commands run once a press.
  public var repeats: Bool {
    guard case .command(let words) = action, let name = words.first else { return false }
    return Command.isAction(name) && name != "close-window"
  }
}

/// Every mode's bindings, by mode name. The modes noren knows are the ones named here; "main" is
/// on from the start.
public struct KeysConfig: Equatable, Sendable {
  public var modes: [String: [KeyBinding]]

  public init(modes: [String: [KeyBinding]] = [:]) {
    self.modes = modes
  }

  /// The cheat sheet `noren keys` prints for these bindings
  public var sheet: KeySheet {
    KeySheet(
      modes: modes.mapValues { bindings in
        Dictionary(
          bindings.map { binding in
            let action =
              switch binding.action {
              case .command(let words): words.joined(separator: " ")
              case .run(let arguments): Self.describe(arguments)
              }
            return (binding.chord.description, [action])
          }, uniquingKeysWith: { first, _ in first })
      })
  }

  /// A program as the sheet shows it: a shell's script on its own, otherwise the program and its
  /// arguments, the program by its name
  private static func describe(_ arguments: [String]) -> String {
    let program = arguments.first?.split(separator: "/").last.map(String.init) ?? ""
    let command =
      ["sh", "bash", "zsh"].contains(program) && arguments.count == 3 && arguments[1] == "-c"
      ? arguments[2] : arguments.joined(separator: " ")
    return KeySheet.describe("exec-and-forget " + command)
  }
}
