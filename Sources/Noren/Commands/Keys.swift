// `noren keys`: the running AeroSpace's bindings as a cheat sheet (NorenCore/KeySheet).
import Foundation
import NorenCore

enum Keys {
  static func run(_ arguments: [String]) -> Int32 {
    guard arguments.isEmpty else { return Commands.fail("usage: noren keys", status: 2) }
    guard let json = AeroSpaceCommand.output(["config", "--get", "mode", "--json"]),
      let modes = try? JSONDecoder().decode([String: Mode].self, from: Data(json.utf8))
    else { return Commands.fail("noren keys: could not read AeroSpace's bindings") }
    print(KeySheet(modes: modes.mapValues(\.bindings)).text)
    return 0
  }

  /// A mode as `aerospace config` gives it: each key's command, or list of commands
  private struct Mode: Decodable {
    let bindings: [String: [String]]

    enum CodingKeys: String, CodingKey {
      case binding
    }

    init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      let raw = try container.decodeIfPresent([String: CommandList].self, forKey: .binding) ?? [:]
      bindings = raw.mapValues(\.list)
    }
  }

  private struct CommandList: Decodable {
    let list: [String]

    init(from decoder: any Decoder) throws {
      let container = try decoder.singleValueContainer()
      if let one = try? container.decode(String.self) {
        list = [one]
      } else {
        list = try container.decode([String].self)
      }
    }
  }
}
