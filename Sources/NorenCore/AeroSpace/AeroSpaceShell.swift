// AeroSpace's own shell, as `aerospace eval` takes it (Sources/AppBundle/shell in AeroSpace's
// sources, at the commit AeroSpaceWire names): words, which may be quoted with ' or " and then hold
// any character but that quote, and commands joined by `;`, `&&`, `||` or `|`. An eval runs in one
// refresh session, so AeroSpace lays out once for all its commands instead of once each.

/// Writing commands as AeroSpace's shell reads them.
public enum AeroSpaceShell {
  /// The expression that runs `commands`, each its arguments, one after another, whether or not
  /// the ones before failed; nil when an argument holds both quote characters, which no word can.
  public static func sequence(_ commands: [[String]]) -> String? {
    var words: [[String]] = []
    for command in commands {
      var quoted: [String] = []
      for argument in command {
        guard let word = word(argument) else { return nil }
        quoted.append(word)
      }
      words.append(quoted)
    }
    return words.map { $0.joined(separator: " ") }.joined(separator: "; ")
  }

  /// `argument` quoted, so no character in it is read as the shell's own
  private static func word(_ argument: String) -> String? {
    if !argument.contains("'") { return "'\(argument)'" }
    if !argument.contains("\"") { return "\"\(argument)\"" }
    return nil
  }
}
