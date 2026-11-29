import CoreGraphics
import NorenCore

/// The parts `config` turns on, in the order they start.
func makeParts(config: Config, world: World) -> [any Part] {
  var parts: [any Part] = []
  // First: the windows the World places
  parts.append(Windows(rules: config.windows, world: world))
  // Always made: logs at debug level only, kept only while something streams it
  parts.append(Trace(world: world))
  // The one event tap, for the parts that follow the mouse: started after them, with what they
  // follow
  let tap = EventTap()
  if !config.keys.modes.isEmpty {
    parts.append(HotKeys(keys: config.keys, world: world, tap: tap))
  }
  // Parts that reach one another do so through closures over these, so any of them can be off
  // Read once for the parts that mark the focused window
  let focus = config.border.enable || config.dim.enable ? Focus(world: world) : nil
  let border = focus.flatMap { focus in
    config.border.enable
      ? Border(
        config: config.border, glides: config.motion.enable, world: world, focus: focus,
        isHeld: { [unowned world] in !world.isShown($0) })
      : nil
  }
  let shade = focus.flatMap { config.dim.enable ? Shade(config: config.dim, focus: $0) : nil }

  if config.bar.enable {
    parts.append(Bar(config: config.bar, showsStatus: config.status.enable, world: world))
  }
  if config.strip.enable {
    parts.append(Gestures(world: world))
  }
  if config.drag.enable {
    parts.append(Drag(config: config.drag, world: world, tap: tap))
    parts.append(Touchscreen(world: world))
  }
  parts.append(tap)
  if config.pointer.enable {
    parts.append(Pointer(world: world))
  }
  if let focus {
    parts.append(focus)
  }
  if let border {
    parts.append(border)
  }
  if let shade {
    parts.append(shade)
  }
  if !config.focusRules.isEmpty {
    parts.append(FocusRules(rules: config.focusRules, world: world))
  }
  if config.restore.enable {
    parts.append(Restore(world: world))
  }
  if config.layers.enable {
    parts.append(
      Layers(
        world: world,
        relayered: {
          border?.wake()
          shade?.refresh()
        }))
  }
  if config.sticky.enable {
    parts.append(Sticky(config: config.sticky, world: world))
  }
  if !config.swallow.terminals.isEmpty {
    parts.append(Swallow(config: config.swallow, world: world))
  }
  if config.overview.enable {
    parts.append(StackOverview(world: world))
  }
  // Always made: it shows only while a key bound to `next-window` holds it open
  parts.append(RecentWindowsPanel(world: world))
  if config.hints.enable {
    parts.append(Hints(world: world))
  }
  if config.special.enable {
    parts.append(Special(world: world))
  }
  // Always made: turned off, it puts back the system's cursors it replaced
  parts.append(Cursors(config: config.cursors))
  // Always made: turned off, it tells the Dock payload so
  parts.append(Motion(config: config.motion))
  if config.battery.enable {
    parts.append(LowBattery(config: config.battery))
  }
  if config.duplicates.enable {
    parts.append(Duplicates())
  }
  if config.displays.enable {
    parts.append(Displays(config: config.displays))
  }
  return parts
}
