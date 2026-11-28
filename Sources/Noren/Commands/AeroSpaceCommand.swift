// The `aerospace` command beside this noren, as the one-shot commands run it: the same build as the
// AeroSpace noren runs, so the two always speak the same protocol.
import Foundation

enum AeroSpaceCommand {
  /// The `aerospace` next to this noren's own executable, symlinks followed
  static var path: String? {
    Bundle.main.executableURL.map {
      $0.resolvingSymlinksInPath().deletingLastPathComponent().appending(path: "aerospace").path
    }
  }

  /// What `aerospace ARGUMENTS` prints, trimmed, or nil when it fails
  static func output(_ arguments: [String]) -> String? {
    guard let path else { return nil }
    let process = Process()
    process.executableURL = URL(filePath: path)
    process.arguments = arguments
    let pipe = Pipe()
    process.standardOutput = pipe
    do {
      try process.run()
    } catch {
      return nil
    }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { return nil }
    return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
  }
}
