// What noren learns from AeroSpace's own config, so the same fact is not written twice: which apps
// float, which keys close a window or move it to another screen, and the gaps between tiles.
import TOMLDecoder

/// The facts noren reads from AeroSpace's config file.
public struct AeroSpaceConfigFacts: Equatable, Sendable {
  /// Apps AeroSpace floats by app id alone: an `on-window-detected` rule whose only condition is
  /// `app-id` and whose only command is `layout floating`. A rule that also tests a title or a
  /// workspace floats only some of the app's windows, so it does not count.
  public let floatingApps: Set<String>
  /// The bindings, in any mode, whose commands include `close`, or run `noren close`.
  public let closeBindings: Set<String>
  /// The way each binding sends the focused window to another screen, by mode, then binding: its
  /// first `move` that may leave the screen (`--boundaries all-monitors-outer-frame`) and is not of
  /// a window named by id. A `move` within the workspace's bounds, AeroSpace's default, never does.
  public let screenMoves: [String: [String: CardinalDirection]]
  /// The gap between tiles side by side (`gaps.inner.horizontal`) and one above the other
  /// (`gaps.inner.vertical`), in points. A per-monitor list counts by its default, its last entry.
  public let innerGaps: (horizontal: Double, vertical: Double)

  public static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.floatingApps == rhs.floatingApps && lhs.closeBindings == rhs.closeBindings
      && lhs.screenMoves == rhs.screenMoves && lhs.innerGaps == rhs.innerGaps
  }

  /// The facts in AeroSpace's config `toml`.
  public init(toml: String) throws(ConfigError) {
    let config: AeroSpaceConfig
    do {
      config = try TOMLDecoder().decode(AeroSpaceConfig.self, from: toml)
    } catch let error as TOMLError {
      throw ConfigError("AeroSpace's config: \(error.description)")
    } catch {
      throw ConfigError("AeroSpace's config: \(error)")
    }
    floatingApps = Set(
      config.onWindowDetected.compactMap { rule in
        rule.conditions?.keys == ["app-id"] && rule.commands == ["layout floating"]
          ? rule.conditions?.appId : nil
      })
    closeBindings = Set(
      config.modes.values.flatMap { mode in
        mode.bindings.filter { $0.value.contains(where: closes) }.keys
      })
    screenMoves = config.modes.mapValues { mode in
      mode.bindings.compactMapValues { $0.lazy.compactMap(screenMove).first }
    }
    let inner = config.gaps?.inner
    innerGaps = (inner?.horizontal?.value ?? 0, inner?.vertical?.value ?? 0)
  }
}

/// Whether the AeroSpace command `command` closes the focused window: AeroSpace's `close`, or
/// `exec-and-forget noren close`, by name or by path.
private func closes(_ command: String) -> Bool {
  let words = command.split(separator: " ")
  return words.first == "close"
    || (words.count == 3 && words[0] == "exec-and-forget"
      && words[1].split(separator: "/").last == "noren" && words[2] == "close")
}

/// The way the AeroSpace command `command` sends the focused window to another screen, if it can.
private func screenMove(_ command: String) -> CardinalDirection? {
  let words = command.split(separator: " ")
  guard words.first == "move", !words.contains("--window-id"),
    let boundaries = words.firstIndex(of: "--boundaries"),
    words.indices.contains(boundaries + 1), words[boundaries + 1] == "all-monitors-outer-frame",
    let last = words.last
  else { return nil }
  return CardinalDirection(rawValue: String(last))
}

/// The parts of aerospace.toml read here; AeroSpace's other keys are left alone.
private struct AeroSpaceConfig: Decodable {
  struct Rule: Decodable {
    enum CodingKeys: String, CodingKey {
      case conditions = "if"
      case commands = "run"
    }

    /// A rule's `if` table: which conditions it has, and its app id if it has one.
    struct Conditions: Decodable {
      let keys: [String]
      let appId: String?

      init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: AnyKey.self)
        keys = container.allKeys.map(\.stringValue)
        appId = try container.decodeIfPresent(String.self, forKey: AnyKey(stringValue: "app-id"))
      }
    }

    let conditions: Conditions?
    let commands: [String]

    init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      conditions = try container.decodeIfPresent(Conditions.self, forKey: .conditions)
      commands = try container.decode(Commands.self, forKey: .commands).list
    }
  }

  struct Mode: Decodable {
    enum CodingKeys: String, CodingKey {
      case bindings = "binding"
    }

    let bindings: [String: [String]]

    init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      bindings =
        try container.decodeIfPresent([String: Commands].self, forKey: .bindings)?.mapValues(\.list)
        ?? [:]
    }
  }

  /// A command, or a list of them: AeroSpace takes both.
  struct Commands: Decodable {
    let list: [String]

    init(from decoder: any Decoder) throws {
      if let one = try? decoder.singleValueContainer().decode(String.self) {
        list = [one]
        return
      }
      var container = try decoder.unkeyedContainer()
      var list: [String] = []
      while !container.isAtEnd {
        list.append(try container.decode(String.self))
      }
      self.list = list
    }
  }

  /// A gap: points, or a per-monitor list whose last entry, plain points, is the default
  struct Gap: Decodable {
    let value: Double

    init(from decoder: any Decoder) throws {
      if let points = Points(try? decoder.singleValueContainer()) {
        value = points.value
        return
      }
      var container = try decoder.unkeyedContainer()
      var last: Double?
      while !container.isAtEnd {
        let entry = try container.decode(Entry.self)
        if let points = entry.points { last = points }
      }
      value = last ?? 0
    }

    /// Whole or fractional points
    private struct Points {
      let value: Double

      init?(_ container: (any SingleValueDecodingContainer)?) {
        if let whole = try? container?.decode(Int.self) {
          value = Double(whole)
        } else if let points = try? container?.decode(Double.self) {
          value = points
        } else {
          return nil
        }
      }
    }

    /// A list entry: points, or a per-monitor table, passed over
    private struct Entry: Decodable {
      let points: Double?

      init(from decoder: any Decoder) throws {
        points = Points(try? decoder.singleValueContainer())?.value
      }
    }
  }

  struct Gaps: Decodable {
    struct Inner: Decodable {
      let horizontal: Gap?
      let vertical: Gap?
    }

    let inner: Inner?
  }

  enum CodingKeys: String, CodingKey {
    case onWindowDetected = "on-window-detected"
    case modes = "mode"
    case gaps
  }

  let onWindowDetected: [Rule]
  let modes: [String: Mode]
  let gaps: Gaps?

  init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    onWindowDetected = try container.decodeIfPresent([Rule].self, forKey: .onWindowDetected) ?? []
    modes = try container.decodeIfPresent([String: Mode].self, forKey: .modes) ?? [:]
    gaps = try container.decodeIfPresent(Gaps.self, forKey: .gaps)
  }
}
