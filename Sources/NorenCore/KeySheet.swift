// `noren keys`: AeroSpace's bindings as a cheat sheet, read from the running AeroSpace (`aerospace
// config --get mode --json`), so it is always the config in use. Each mode is listed with its keys
// in the order of what they do, keys doing the same on one line; a run of keys that differ only in a digit and do the same with one
// number (ctrl-1 to ctrl-9 and ctrl-0 for workspaces 1 to 10) is one line; modifiers are drawn as
// macOS draws them, and a shell command is cut to its program and the start of its arguments.

/// The cheat sheet for AeroSpace's `modes`: by mode name, each key's commands.
public struct KeySheet: Equatable, Sendable {
  public struct Line: Equatable, Sendable {
    public let keys: String
    public let action: String

    public init(keys: String, action: String) {
      self.keys = keys
      self.action = action
    }
  }

  public let modes: [(name: String, lines: [Line])]

  /// Commands longer than this are cut, with an ellipsis
  static let actionWidth = 64

  public init(modes: [String: [String: [String]]]) {
    // The main mode first, the rest by name
    let names = modes.keys.sorted { ($0 == "main" ? 0 : 1, $0) < ($1 == "main" ? 0 : 1, $1) }
    self.modes = names.map { name in (name, Self.lines(modes[name] ?? [:])) }
  }

  public static func == (a: KeySheet, b: KeySheet) -> Bool {
    a.modes.map(\.name) == b.modes.map(\.name) && a.modes.map(\.lines) == b.modes.map(\.lines)
  }

  /// The sheet as text, each mode's keys in a column
  public var text: String {
    modes.map { mode in
      let width = mode.lines.map(\.keys.count).max() ?? 0
      let lines = mode.lines.map { line in
        "  " + line.keys + String(repeating: " ", count: width - line.keys.count + 2) + line.action
      }
      return ([mode.name] + lines).joined(separator: "\n")
    }.joined(separator: "\n\n")
  }

  private static func lines(_ bindings: [String: [String]]) -> [Line] {
    // Runs: keys ending in a lone digit whose actions are the same but for one number, by the key
    // without its digit and the action with that number as "#"
    var runs: [String: [(digit: Int, key: String, number: Int)]] = [:]
    var lines: [Line] = []
    for (key, commands) in bindings {
      let action = commands.map(describe).joined(separator: "; ")
      if let digit = key.last?.wholeNumberValue, !(key.dropLast().last?.isNumber ?? false),
        let number = action.matches(of: /\b\d+\b/).last.flatMap({ Int(action[$0.range]) })
      {
        let template = action.replacing(/\b\d+\b/) {
          Int(action[$0.range]) == number ? "#" : action[$0.range]
        }
        runs["\(key.dropLast())\u{0}\(template)", default: []].append((digit, key, number))
        continue
      }
      lines.append(Line(keys: symbols(key), action: action))
    }
    for (run, members) in runs {
      let parts = run.split(separator: "\u{0}", omittingEmptySubsequences: false)
      // In the keyboard's order: 1 to 9, then 0
      let ordered = members.sorted {
        ($0.digit == 0 ? 10 : $0.digit) < ($1.digit == 0 ? 10 : $1.digit)
      }
      let first = ordered.first!
      let last = ordered.last!
      let keys = ordered.count == 1 ? symbols(first.key) : symbols(first.key) + "…\(last.digit)"
      let numbers = ordered.count == 1 ? "\(first.number)" : "\(first.number)…\(last.number)"
      lines.append(Line(keys: keys, action: parts[1].replacingOccurrences(of: "#", with: numbers)))
    }
    // Keys doing the same share a line
    let byAction = Dictionary(grouping: lines, by: \.action)
    return byAction.map { action, same in
      Line(keys: same.map(\.keys).sorted().joined(separator: " "), action: action)
    }.sorted { $0.action < $1.action }
  }

  /// A command as the sheet shows it: `exec-and-forget` as the program's name and its arguments,
  /// and anything too long cut
  static func describe(_ command: String) -> String {
    var words = command.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
    if words.first == "exec-and-forget" || words.first == "exec" {
      words.removeFirst()
      if let program = words.first?.split(separator: "/").last { words[0] = String(program) }
    }
    let text = words.joined(separator: " ")
    return text.count > actionWidth ? String(text.prefix(actionWidth - 1)) + "…" : text
  }

  /// A key as macOS draws it: ctrl-shift-1 as ⌃⇧1
  static func symbols(_ key: String) -> String {
    let modifiers = ["cmd": "⌘", "ctrl": "⌃", "alt": "⌥", "shift": "⇧"]
    let names = [
      "backtick": "`", "enter": "↩", "esc": "⎋", "backspace": "⌫", "left": "←", "right": "→",
      "up": "↑", "down": "↓", "slash": "/", "backslash": "\\", "comma": ",", "period": ".",
      "semicolon": ";", "quote": "'", "minus": "-", "equal": "=", "tab": "⇥", "space": "␣",
      "leftSquareBracket": "[", "rightSquareBracket": "]", "home": "↖", "end": "↘",
      "pageUp": "⇞", "pageDown": "⇟", "forwardDelete": "⌦", "keypadEnter": "⌤",
      "wheelScrollUp": "wheel↑", "wheelScrollDown": "wheel↓", "wheelScrollLeft": "wheel←",
      "wheelScrollRight": "wheel→",
    ]
    let parts = key.split(separator: "-").map(String.init)
    // macOS's order: ⌃⌥⇧⌘
    let order = ["ctrl", "alt", "shift", "cmd"]
    let held = order.filter { parts.dropLast().contains($0) }.compactMap { modifiers[$0] }
    let last = parts.last ?? key
    return held.joined() + (names[last] ?? (last.count == 1 ? last.uppercased() : last))
  }
}
