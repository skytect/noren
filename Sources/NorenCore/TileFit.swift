// Containers whose windows cannot all fit. An app may keep its window larger than the tile
// AeroSpace gives it, at the least size it allows; in a row of such windows each spills over the
// next. A container whose windows' least sizes, with the gaps between them, add up to more than
// the container has along its axis cannot fit them however they are resized, and is better an
// accordion (the Overflow part); one noren made an accordion goes back to tiles once they fit.
//
// The least sizes are learned from AeroSpace (nix/aerospace/tile-sizes.patch): it reads back the
// size an app settles at each time it sets one, so a window kept wider than asked is at its least
// width. A read of an app still on its way from its old size is not one: AeroSpace tells a size
// larger than asked only once a later read agrees. A window never kept larger counts as having no
// least size, so a container is only turned into an accordion once it surely cannot fit, never on
// a guess: a resize that went past one app's least size (Resize, GapResize, which take it back)
// leaves the rest room to fit.
//
// Containers have no ids, so a container is known by its windows: an accordion noren made is
// followed by the windows in it, and one the person set back to tiles is left alone until a
// window joins it. When AeroSpace starts again it makes its tree afresh: an accordion noren made
// that comes back as tiles was not set back by the person. Which accordions noren made, and which the
// person set back, outlive noren itself (Kept): forgotten, an accordion noren made before it
// started again would count as the person's, and never go back to tiles.
import CoreGraphics

public struct TileFit: Sendable {
  /// A layout command for the container holding a window (AeroSpace's window id).
  public enum Change: Equatable, Sendable {
    /// `layout accordion`: the container cannot fit its windows
    case accordion(window: UInt32)
    /// `layout tiles`: a container noren made an accordion fits its windows again
    case tiles(window: UInt32)
  }

  /// How far, in points, sizes may be off and still count as the same
  static let slack: CGFloat = 1

  /// Each window's least width and height known, by window server id
  private var least: [UInt32: [TileSpill.Axis: CGFloat]] = [:]
  /// The gap between tiles along each axis on each workspace, as last seen
  private var gaps: [String: [TileSpill.Axis: CGFloat]] = [:]
  /// The containers noren made accordions
  private var made: [Made] = []
  /// The containers the person set back to tiles after noren made them accordions, by the window
  /// server ids of the windows in them then
  private var declined: [Set<UInt32>] = []
  /// The windows of the container each change decided on is for, by the change's window
  private var deciding: [UInt32: Set<UInt32>] = [:]

  /// An accordion noren made
  private struct Made: Sendable {
    /// The window server ids of the windows in it
    var windows: Set<UInt32>
    /// Whether AeroSpace started again since it was last seen, so it may have come back as tiles
    var afresh = false
  }

  public init() {}

  /// The least width and height known for a window (window server id), for the log
  public func least(of window: UInt32) -> String {
    let sizes = least[window] ?? [:]
    let width = sizes[.width].map { "\(Int($0))" } ?? "-"
    let height = sizes[.height].map { "\(Int($0))" } ?? "-"
    return "\(width)x\(height)"
  }

  /// What outlives noren: the window server ids in each accordion noren made, and in each
  /// container the person set back to tiles
  public struct Kept: Codable, Equatable, Sendable {
    public var made: [[UInt32]]
    public var declined: [[UInt32]]
  }

  /// What to keep for when noren starts again
  public var kept: Kept {
    Kept(made: made.map { $0.windows.sorted() }, declined: declined.map { $0.sorted() })
  }

  /// A fit that knows what an earlier noren kept. AeroSpace may have started again meanwhile, as
  /// after reconnected().
  public init(kept: Kept) {
    made = kept.made.map { Made(windows: Set($0), afresh: true) }
    declined = kept.declined.map(Set.init)
  }

  /// The changes the containers of the visible workspaces need, at most one each, given every
  /// window as AeroSpace lists them now (`--all`). Call applied(_:) for each one carried out.
  public mutating func changes(for windows: [ListedWindow]) -> [Change] {
    learn(from: windows)
    let tree = Tree(windows, gaps: &gaps)
    deciding = [:]
    var changes: [Change] = []
    var stillMade: [Made] = []
    var seen: Set<Tree.Path> = []
    for accordion in made {
      // Two noren made that the person put together count as one
      guard let container = tree.holding(accordion.windows), seen.insert(container).inserted
      else { continue }
      guard tree.isVisible(container) else {
        stillMade.append(accordion)
        continue
      }
      let now = tree.windowIds(in: container)
      guard tree.isAccordion(container) else {
        // The person changed its layout: it is theirs now
        if !accordion.afresh { declined.append(now) }
        continue
      }
      stillMade.append(Made(windows: now))
      if tree.fits(container, least: least), let first = tree.windows(in: container).first {
        changes.append(.tiles(window: first.id))
        deciding[first.id] = now
      }
    }
    made = stillMade
    declined = declined.filter { windows in
      guard let container = tree.holding(windows) else { return false }
      return !tree.isAccordion(container) && tree.windowIds(in: container).isSubset(of: windows)
    }
    let overflowing = tree.containers.filter { container in
      tree.isVisible(container) && !tree.isAccordion(container) && tree.childCount(container) > 1
        && !tree.windows(in: container).isEmpty && !tree.fits(container, least: least)
        && !declined.contains { tree.windowIds(in: container).isSubset(of: $0) }
    }
    // The innermost first: an accordion inside may be enough for the container around it
    for container in overflowing
    where !overflowing.contains(where: { $0.count > container.count && $0.starts(with: container) })
    {
      guard let first = tree.windows(in: container).first else { continue }
      changes.append(.accordion(window: first.id))
      deciding[first.id] = tree.windowIds(in: container)
    }
    return changes
  }

  /// Notes that AeroSpace carried out `change`, one changes(for:) gave.
  public mutating func applied(_ change: Change) {
    switch change {
    case .accordion(let window):
      if let windows = deciding.removeValue(forKey: window) { made.append(Made(windows: windows)) }
    case .tiles(let window):
      if let windows = deciding.removeValue(forKey: window) {
        made.removeAll { $0.windows == windows }
      }
    }
  }

  /// Notes that the connection to AeroSpace opened again: AeroSpace may have started again and
  /// made its tree afresh. The windows' least sizes still hold.
  public mutating func reconnected() {
    for index in made.indices { made[index].afresh = true }
    deciding = [:]
  }

  /// Learns least sizes from the sizes apps took, and forgets those of windows gone
  private mutating func learn(from windows: [ListedWindow]) {
    var learned: [UInt32: [TileSpill.Axis: CGFloat]] = [:]
    for window in windows {
      guard let id = window.nativeId else { continue }
      var sizes = least[id] ?? [:]
      if let set = window.sizeSet {
        for axis in [TileSpill.Axis.width, .height] {
          let asked = Self.extent(set.asked, axis)
          let taken = Self.extent(set.taken, axis)
          if taken > asked + Self.slack {
            sizes[axis] = taken
          } else if let known = sizes[axis], taken < known - Self.slack {
            // The app took less since: what was learned no longer holds
            sizes[axis] = nil
          }
        }
      }
      if !sizes.isEmpty { learned[id] = sizes }
    }
    least = learned
  }

  static func extent(_ size: CGSize, _ axis: TileSpill.Axis) -> CGFloat {
    axis == .width ? size.width : size.height
  }

  static func extent(_ rect: CGRect, _ axis: TileSpill.Axis) -> CGFloat {
    axis == .width ? rect.width : rect.height
  }
}

/// The tiling containers in a listing, each known by its tree path: the steps from its workspace's
/// root down to it.
private struct Tree {
  typealias Path = [ListedWindow.TreeStep]

  /// Every container, outermost first
  let containers: [Path]
  /// The windows directly in each container, in the listing's order
  private let windowsIn: [Path: [ListedWindow]]
  /// The containers directly in each container
  private let containersIn: [Path: [Path]]
  /// Each container's workspace, and whether it is on a screen
  private let workspaceOf: [Path: (name: String, isVisible: Bool)]
  /// The gaps on each workspace
  private let gaps: [String: [TileSpill.Axis: CGFloat]]

  init(_ windows: [ListedWindow], gaps: inout [String: [TileSpill.Axis: CGFloat]]) {
    var windowsIn: [Path: [ListedWindow]] = [:]
    var containersIn: [Path: Set<Path>] = [:]
    var workspaceOf: [Path: (name: String, isVisible: Bool)] = [:]
    for window in windows where window.treePath.count > 1 {
      let parent = Array(window.treePath.dropLast())
      windowsIn[parent, default: []].append(window)
      for depth in 1...parent.count {
        let container = Array(parent.prefix(depth))
        workspaceOf[container] = (window.workspace, window.isWorkspaceVisible)
        if depth > 1 {
          containersIn[Array(parent.prefix(depth - 1)), default: []].insert(container)
        }
      }
    }
    containers = workspaceOf.keys.sorted { $0.count < $1.count }
    self.windowsIn = windowsIn
    self.containersIn = containersIn.mapValues(Array.init)
    self.workspaceOf = workspaceOf
    // A gap is seen in tiles with more than one child: what their extents leave of the container's
    for container in containers {
      guard let (workspace, _) = workspaceOf[container], let step = container.last,
        let axis = Self.axis(of: step), step.layout.hasSuffix("_tiles")
      else { continue }
      let children =
        (windowsIn[container] ?? []).compactMap(\.treePath.last?.rect)
        + (containersIn[container] ?? []).compactMap(\.last?.rect)
      guard children.count > 1 else { continue }
      let left =
        TileFit.extent(step.rect, axis) - children.map { TileFit.extent($0, axis) }.reduce(0, +)
      gaps[workspace, default: [:]][axis] = max(0, left / CGFloat(children.count - 1))
    }
    self.gaps = gaps
  }

  func windows(in container: Path) -> [ListedWindow] {
    windowsIn[container] ?? []
  }

  func windowIds(in container: Path) -> Set<UInt32> {
    Set(windows(in: container).compactMap(\.nativeId))
  }

  func childCount(_ container: Path) -> Int {
    windows(in: container).count + (containersIn[container]?.count ?? 0)
  }

  func isVisible(_ container: Path) -> Bool {
    workspaceOf[container]?.isVisible ?? false
  }

  func isAccordion(_ container: Path) -> Bool {
    container.last?.layout.hasSuffix("_accordion") ?? false
  }

  /// The container holding most of `windows` (window server ids), nil when none holds any
  func holding(_ windows: Set<UInt32>) -> Path? {
    var counts: [Path: Int] = [:]
    for (container, listed) in windowsIn {
      let held = listed.count(where: { $0.nativeId.map(windows.contains) ?? false })
      if held > 0 { counts[container] = held }
    }
    return counts.max {
      $0.value < $1.value || ($0.value == $1.value && $0.key.count < $1.key.count)
    }?
    .key
  }

  /// Whether `container`'s children, laid out as tiles along its axis, can each have its least
  /// size there
  func fits(_ container: Path, least: [UInt32: [TileSpill.Axis: CGFloat]]) -> Bool {
    guard let step = container.last, let axis = Self.axis(of: step) else { return true }
    return need(container, along: axis, asTiles: true, least: least)
      <= TileFit.extent(step.rect, axis) + TileFit.slack
  }

  /// The least extent along `axis` `container` can be: its children's least sizes side by side
  /// with the gaps between them when it tiles along `axis`, else the largest of them
  private func need(
    _ container: Path, along axis: TileSpill.Axis, asTiles: Bool,
    least: [UInt32: [TileSpill.Axis: CGFloat]]
  ) -> CGFloat {
    guard let step = container.last else { return 0 }
    let children =
      windows(in: container).map { window in window.nativeId.flatMap { least[$0]?[axis] } ?? 0 }
      + (containersIn[container] ?? []).map {
        need($0, along: axis, asTiles: $0.last?.layout.hasSuffix("_tiles") ?? false, least: least)
      }
    guard asTiles, Self.axis(of: step) == axis else { return children.max() ?? 0 }
    let gap = workspaceOf[container].flatMap { gaps[$0.name]?[axis] } ?? 0
    return children.reduce(0, +) + gap * CGFloat(max(0, children.count - 1))
  }

  /// The axis a container lays its children along: width for `h_` layouts, height for `v_`
  private static func axis(of step: ListedWindow.TreeStep) -> TileSpill.Axis? {
    if step.layout.hasPrefix("h_") { return .width }
    if step.layout.hasPrefix("v_") { return .height }
    return nil
  }
}
