// A workspace's tiling tree as the bundled AeroSpace prints it (`%{workspace-tiling-tree}`) and
// builds it again (`restore-tree`), both nix/aerospace/workspace-trees.patch: each container's
// layout and its children in order, every node's weight in its parent, and the windows by window
// server id, which outlive an AeroSpace process. noren keeps each workspace's tree with the
// snapshot (WorkspacePlacements), so the order, nesting and sizes come back after AeroSpace or the
// Mac restarts.
import Foundation

/// A container (a layout and children) or a window (a window server id), with its weight.
public struct TilingTree: Codable, Equatable, Sendable {
  /// A container's layout, as `aerospace layout` takes it; nil for a window
  public let layout: String?
  /// A window's window server id; nil for a container
  public let window: UInt32?
  /// The node's weight along its parent's orientation
  public let weight: Double
  /// A container's children, in order; nil for a window
  public let children: [TilingTree]?

  public static func container(_ layout: String, weight: Double = 1, _ children: [TilingTree])
    -> Self
  {
    Self(layout: layout, window: nil, weight: weight, children: children)
  }

  public static func window(_ id: UInt32, weight: Double = 1) -> Self {
    Self(layout: nil, window: id, weight: weight, children: nil)
  }

  private init(layout: String?, window: UInt32?, weight: Double, children: [TilingTree]?) {
    self.layout = layout
    self.window = window
    self.weight = weight
    self.children = children
  }

  /// The tree `text` holds (the JSON AeroSpace prints), nil when it is none
  public init?(text: String) {
    guard let tree = try? JSONDecoder().decode(Self.self, from: Data(text.utf8)) else { return nil }
    self = tree
  }

  /// The JSON `restore-tree` takes
  public var text: String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    // A tree of strings and numbers always encodes
    return String(decoding: try! encoder.encode(self), as: UTF8.self)
  }

  /// The window server ids of its windows, in order
  public var windows: [UInt32] {
    if let window { return [window] }
    return (children ?? []).flatMap(\.windows)
  }

  /// The tree with each window's id as `ids` maps it, nil when none is mapped. A window `ids`
  /// does not map is left out, and so is a container left with no window; one left with a single
  /// child is that child in its place, as AeroSpace flattens it. AeroSpace's weights are lengths,
  /// and it shares out what its children's weights leave of a container evenly, so the children
  /// that stay are scaled to the weight they all had: they keep their proportions.
  public func renamed(_ ids: [UInt32: UInt32]) -> TilingTree? {
    renamed(ids, isRoot: true)
  }

  private func renamed(_ ids: [UInt32: UInt32], isRoot: Bool) -> TilingTree? {
    guard let children else {
      return window.flatMap { ids[$0] }.map { .window($0, weight: weight) }
    }
    let kept = children.compactMap { $0.renamed(ids, isRoot: false) }
    guard !kept.isEmpty else { return nil }
    if kept.count == 1, !isRoot, let only = kept.first {
      return only.weighing(weight)
    }
    let scale = children.map(\.weight).reduce(0, +) / kept.map(\.weight).reduce(0, +)
    return Self(
      layout: layout, window: nil, weight: weight,
      children: kept.map { $0.weighing($0.weight * scale) })
  }

  /// The node with the weight `weight`
  private func weighing(_ weight: Double) -> TilingTree {
    Self(layout: layout, window: window, weight: weight, children: children)
  }

  /// The aerospace command that builds `workspace`'s tiling tree as this one
  public func restoring(_ workspace: String) -> [String] {
    ["restore-tree", "--workspace", workspace, "--", text]
  }
}
