// The focus ring's look, from noren.toml's `[border]`: the World draws the ring, the tab
// indicator and the insert hint with each display frame (NorenCore/World/Decorations.swift), and
// this part gives it their colours and width. The ring's colour runs from `color` at its top-left
// to `color-end` at its bottom-right, as Hyprland's gradient borders do; with no `color`, from the
// system's accent colour, followed as it changes.
import AppKit
import NorenCore

final class Border: Part {
  private let config: BorderConfig
  private let world: World

  init(config: BorderConfig, world: World) {
    self.config = config
    self.world = world
  }

  func start() {
    applyStyle()
    if config.color == nil {
      NotificationCenter.default.addObserver(
        forName: NSColor.systemColorsDidChangeNotification, object: nil, queue: .main
      ) { [unowned self] _ in
        MainActor.assumeIsolated { applyStyle() }
      }
    }
  }

  private func applyStyle() {
    let start = config.color.map { NSColor($0) } ?? NSColor.controlAccentColor
    let end = config.colorEnd.map { NSColor($0) } ?? start
    world.decorationStyle = DecorationStyle(
      width: config.width, start: Self.rgba(start, alpha: config.opacity),
      end: Self.rgba(end, alpha: config.opacity))
  }

  /// `color`'s sRGB components, at `alpha`.
  private static func rgba(_ color: NSColor, alpha: Double) -> RGBA {
    let srgb = color.usingColorSpace(.sRGB) ?? color
    return RGBA(
      red: srgb.redComponent, green: srgb.greenComponent, blue: srgb.blueComponent, alpha: alpha)
  }
}
