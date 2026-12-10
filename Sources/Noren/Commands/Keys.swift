// `noren keys`: the running AeroSpace's bindings as a cheat sheet (NorenCore/KeySheet).
import Foundation
import NorenCore

enum Keys {
  static func run(_ arguments: [String]) async -> Int32 {
    guard arguments.isEmpty else { return Commands.fail("usage: noren keys", status: 2) }
    let modes: [String: Mode]
    do {
      modes = try await AeroSpaceClient().run(
        ["config", "--get", "mode", "--json"], as: [String: Mode].self)
    } catch {
      return Commands.fail("noren keys: could not read AeroSpace's bindings: \(error)")
    }
    print(KeySheet(modes: modes.mapValues(\.bindings)).text)
    return 0
  }

  /// A mode as `aerospace config` gives it: each key's command, or list of commands
  private nonisolated struct Mode: Decodable {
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

  private nonisolated struct CommandList: Decodable {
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
