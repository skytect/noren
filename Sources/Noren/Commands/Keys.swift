// `noren keys`: noren.toml's [keys] as a cheat sheet (NorenCore/KeySheet).
import Foundation
import NorenCore

enum Keys {
  static func run(_ arguments: [String]) -> Int32 {
    guard arguments.isEmpty else { return Commands.fail("usage: noren keys", status: 2) }
    let keys: KeysConfig
    do {
      keys = try ConfigFile.config(ConfigFile.text()).keys
    } catch {
      return Commands.fail("noren keys: \(ConfigFile.url.path): \(error)")
    }
    guard !keys.modes.isEmpty else { return Commands.fail("noren keys: noren.toml binds no keys") }
    print(keys.sheet.text)
    return 0
  }
}
