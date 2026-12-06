// A workspace as `aerospace list-workspaces --json --format ListedWorkspace.format` lists it. The
// format asks for every field any part of noren reads, so every listing of workspaces decodes to
// this one type.

/// One workspace in AeroSpace's list-workspaces output.
public struct ListedWorkspace: Decodable, Equatable, Sendable {
  /// The `--format` that lists every field below.
  public static let format =
    "%{workspace} %{monitor-appkit-nsscreen-screens-id} %{workspace-is-visible}"
    + " %{workspace-is-focused} %{workspace-tiling-tree}"

  enum CodingKeys: String, CodingKey {
    case name = "workspace"
    case monitorId = "monitor-appkit-nsscreen-screens-id"
    case isVisible = "workspace-is-visible"
    case isFocused = "workspace-is-focused"
    case tilingTree = "workspace-tiling-tree"
  }

  public let name: String
  /// The workspace's screen: its place in NSScreen.screens, counted from 1.
  public let monitorId: Int
  /// On a screen, focused or not
  public let isVisible: Bool
  public let isFocused: Bool
  /// Its tiling tree, as the bundled AeroSpace prints it (TilingTree)
  public let tilingTree: TilingTree?

  public init(
    name: String, monitorId: Int, isVisible: Bool, isFocused: Bool, tilingTree: TilingTree? = nil
  ) {
    self.name = name
    self.monitorId = monitorId
    self.isVisible = isVisible
    self.isFocused = isFocused
    self.tilingTree = tilingTree
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    name = try container.decode(String.self, forKey: .name)
    monitorId = try container.decode(Int.self, forKey: .monitorId)
    isVisible = try container.decode(Bool.self, forKey: .isVisible)
    isFocused = try container.decode(Bool.self, forKey: .isFocused)
    // A string holding the tree's JSON
    tilingTree = try container.decodeIfPresent(String.self, forKey: .tilingTree).flatMap(
      TilingTree.init(text:))
  }
}
