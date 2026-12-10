// A window as `aerospace list-windows --json --format ListedWindow.format` lists it. The format
// asks for every field any part of noren reads, so every listing of windows decodes to this one
// type. Its tree path and sizes are the bundled AeroSpace's own (nix/aerospace/tile-sizes.patch).
// Not its title: AeroSpace reads each title from the window's app, so a listing with titles waits
// for the slowest app (Accessibility, up to seconds), and delays that app's other calls too.
import CoreGraphics

/// One window in AeroSpace's list-windows output.
public struct ListedWindow: Decodable, Equatable, Sendable {
  /// The `--format` that lists every field below.
  public static let format =
    "%{window-id} %{window-id-native} %{window-parent-container-layout} %{window-is-fullscreen}"
    + " %{workspace} %{workspace-is-visible} %{app-pid} %{app-bundle-id} %{app-name}"
    + " %{window-tree-path} %{window-size-asked} %{window-size-taken}"

  /// What AeroSpace prints for `%{app-bundle-id}` when the app has no bundle id
  /// (AeroSpace's Sources/AppBundle/command/format.swift).
  static let noBundleId = "NULL-APP-BUNDLE-ID"
  /// What AeroSpace prints for `%{window-id-native}` when it has lost the window server's id
  static let noNativeId = "NULL-WINDOW-ID"
  /// What AeroSpace prints for `%{window-size-asked}` and `%{window-size-taken}` before it set
  /// the window's size
  static let noSize = "NULL-SIZE"
  /// The layout AeroSpace names for a window of a hidden app (AeroSpace's
  /// Sources/AppBundle/command/format.swift)
  public static let hiddenAppLayout = "macos_native_window_of_hidden_app"

  enum CodingKeys: String, CodingKey {
    case id = "window-id"
    case nativeId = "window-id-native"
    case layout = "window-parent-container-layout"
    case isFullscreen = "window-is-fullscreen"
    case workspace
    case isWorkspaceVisible = "workspace-is-visible"
    case pid = "app-pid"
    case bundleId = "app-bundle-id"
    case appName = "app-name"
    case treePath = "window-tree-path"
    case sizeAsked = "window-size-asked"
    case sizeTaken = "window-size-taken"
  }

  /// A container above a tiled window, or the window itself, with the rect AeroSpace's last
  /// layout gave it (the window server's coordinates).
  public struct TreeStep: Hashable, Sendable {
    /// The container's layout, such as `h_tiles`, or `window` for the window
    public let layout: String
    public let rect: CGRect

    public init(_ layout: String, _ rect: CGRect) {
      self.layout = layout
      self.rect = rect
    }

    public func hash(into hasher: inout Hasher) {
      hasher.combine(layout)
      for value in [rect.minX, rect.minY, rect.width, rect.height] { hasher.combine(value) }
    }
  }

  /// The size AeroSpace last asked a window's app to take, and the size the app settled at. An app
  /// keeps a window larger than asked at the least size it allows.
  public struct SizeSet: Equatable, Sendable {
    public let asked: CGSize
    public let taken: CGSize

    public init(asked: CGSize, taken: CGSize) {
      self.asked = asked
      self.taken = taken
    }
  }

  /// AeroSpace's id of the window
  public let id: UInt32
  /// The window server's id of the window (CGWindowID), nil when AeroSpace has lost it
  public let nativeId: UInt32?
  /// The layout of the container the window is in: `h_tiles`, `v_tiles`, `h_accordion`,
  /// `v_accordion` or `floating`; AeroSpace names other values for a window it does not lay out,
  /// such as a minimized one
  public let layout: String
  /// Whether the window floats; AeroSpace's `layout floating` on it would do nothing but say so
  public var isFloating: Bool { layout == "floating" }
  /// Whether AeroSpace's `fullscreen` fills its monitor with the window
  public let isFullscreen: Bool
  public let workspace: String
  /// Whether the window's workspace is on a screen
  public let isWorkspaceVisible: Bool
  /// The process of the window's app
  public let pid: Int32
  /// The app's bundle id, nil for an app without one
  public let bundleId: String?
  public let appName: String
  /// The containers from the workspace's root down to the window, then the window, as the last
  /// layout gave them; empty when the window is not tiled
  public let treePath: [TreeStep]
  /// The size AeroSpace last asked the app to take, and the one it took; nil until it set one
  public let sizeSet: SizeSet?

  public init(
    id: UInt32, nativeId: UInt32?, layout: String, isFullscreen: Bool = false, workspace: String,
    isWorkspaceVisible: Bool = true, pid: Int32, bundleId: String?, appName: String,
    treePath: [TreeStep] = [], sizeSet: SizeSet? = nil
  ) {
    self.id = id
    self.nativeId = nativeId
    self.layout = layout
    self.isFullscreen = isFullscreen
    self.workspace = workspace
    self.isWorkspaceVisible = isWorkspaceVisible
    self.pid = pid
    self.bundleId = bundleId
    self.appName = appName
    self.treePath = treePath
    self.sizeSet = sizeSet
  }

  /// Decodes a window, with `bundleId` nil when AeroSpace gives none: null, left out, or its
  /// placeholder for an app without one; `nativeId` nil for its placeholder of a lost id; and
  /// `sizeSet` nil for its placeholder of a size not set yet.
  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let bundleId = try container.decodeIfPresent(String.self, forKey: .bundleId)
    let nativeId: UInt32?
    if (try? container.decode(String.self, forKey: .nativeId)) == Self.noNativeId {
      nativeId = nil
    } else {
      nativeId = try container.decode(UInt32.self, forKey: .nativeId)
    }
    self.init(
      id: try container.decode(UInt32.self, forKey: .id),
      nativeId: nativeId,
      layout: try container.decode(String.self, forKey: .layout),
      isFullscreen: try container.decode(Bool.self, forKey: .isFullscreen),
      workspace: try container.decode(String.self, forKey: .workspace),
      isWorkspaceVisible: try container.decode(Bool.self, forKey: .isWorkspaceVisible),
      pid: try container.decode(Int32.self, forKey: .pid),
      bundleId: bundleId == Self.noBundleId ? nil : bundleId,
      appName: try container.decode(String.self, forKey: .appName),
      treePath: try Self.treePath(container.decode(String.self, forKey: .treePath), container),
      sizeSet: try Self.sizeSet(
        asked: container.decode(String.self, forKey: .sizeAsked),
        taken: container.decode(String.self, forKey: .sizeTaken), container))
  }

  /// The steps of AeroSpace's `%{window-tree-path}`: "<layout> x y width height" each, joined by
  /// " / "; empty for a window that is not tiled
  private static func treePath(
    _ text: String, _ container: KeyedDecodingContainer<CodingKeys>
  ) throws -> [TreeStep] {
    guard !text.isEmpty else { return [] }
    return try text.split(separator: " / ").map { step in
      let fields = step.split(separator: " ")
      let numbers = fields.dropFirst().compactMap { Double($0) }
      guard fields.count == 5, numbers.count == 4 else {
        throw DecodingError.dataCorruptedError(
          forKey: .treePath, in: container, debugDescription: "not a tree path step: \(step)")
      }
      return TreeStep(
        String(fields[0]),
        CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3]))
    }
  }

  /// AeroSpace's `%{window-size-asked}` and `%{window-size-taken}`: "width height" each, or both
  /// its placeholder before it set the window's size
  private static func sizeSet(
    asked: String, taken: String, _ container: KeyedDecodingContainer<CodingKeys>
  ) throws -> SizeSet? {
    guard asked != noSize || taken != noSize else { return nil }
    func size(_ text: String, _ key: CodingKeys) throws -> CGSize {
      let numbers = text.split(separator: " ").compactMap { Double($0) }
      guard numbers.count == 2 else {
        throw DecodingError.dataCorruptedError(
          forKey: key, in: container, debugDescription: "not a size: \(text)")
      }
      return CGSize(width: numbers[0], height: numbers[1])
    }
    return SizeSet(asked: try size(asked, .sizeAsked), taken: try size(taken, .sizeTaken))
  }
}
