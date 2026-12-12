import CoreGraphics
import NorenCore

/// The parts `config` turns on, in the order they start and are handed each event: the
/// Objective-C noren's order, with Appear last (see below).
func makeParts(config: Config, aeroSpace: AeroSpaceClient) -> [any Part] {
  var parts: [any Part] = []
  // First: the AeroSpace the rest follow
  if let aeroSpace = BundledAeroSpace() {
    parts.append(aeroSpace)
    // Its patches take a finger on a touchscreen for a press
    parts.append(Touchscreen())
  }
  // Parts that reach one another do so through closures over these, so any of them can be off
  // Made last, below
  var appear: Appear?
  let pointer = config.pointer.enable ? Pointer(aeroSpace: aeroSpace) : nil
  // Read once for the parts that mark the focused window
  let focus = config.border.enable || config.dim.enable ? Focus(aeroSpace: aeroSpace) : nil
  let border = focus.flatMap { focus in
    config.border.enable
      ? Border(
        config: config.border, glides: config.motion.enable, focus: focus,
        isHeld: { appear?.holds($0) ?? false })
      : nil
  }
  let shade = focus.flatMap { config.dim.enable ? Shade(config: config.dim, focus: $0) : nil }
  let overview = config.overview.enable ? Overview(aeroSpace: aeroSpace) : nil
  let layers =
    config.layers.enable
    ? Layers(
      aeroSpace: aeroSpace,
      relayered: {
        border?.wake()
        shade?.refresh()
      }) : nil
  let special =
    config.special.enable
    ? Special(
      aeroSpace: aeroSpace, show: { appear?.show($0, fade: $1) },
      relayer: { layers?.refresh() }) : nil

  if config.bar.enable {
    parts.append(
      Bar(
        config: config.bar, showsStatus: config.status.enable, showsNotes: config.notes.enable,
        aeroSpace: aeroSpace,
        stayPointer: { pointer?.stay(forSwitchTo: $0) }))
  }
  if config.strip.enable {
    parts.append(
      Strip(
        config: config.strip, aeroSpace: aeroSpace, swipedVertically: { overview?.swiped(up: $0) }))
  }
  if let pointer {
    parts.append(pointer)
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
  if config.dwindle.enable {
    parts.append(
      Dwindle(
        aeroSpace: aeroSpace, terminals: Set(config.swallow.terminals),
        isSpecial: { special?.expects($0) ?? false },
        show: { appear?.show($0, fade: $1) }, place: { appear?.place($0) }))
  }
  if config.overflow.enable {
    parts.append(Overflow(aeroSpace: aeroSpace))
  }
  if !config.focusRules.isEmpty {
    parts.append(FocusRules(rules: config.focusRules, aeroSpace: aeroSpace))
  }
  if config.restore.enable {
    parts.append(Restore(aeroSpace: aeroSpace))
  }
  if let layers {
    parts.append(layers)
  }
  if config.drag.enable {
    parts.append(
      Drag(
        config: config.drag, aeroSpace: aeroSpace, began: { border?.dragBegan() },
        moved: { border?.dragged() }, ended: { border?.dragEnded() },
        grabbed: { focus?.pressed($0, pid: $1) }))
  }
  if config.sticky.enable {
    parts.append(Sticky(config: config.sticky, aeroSpace: aeroSpace))
  }
  if config.hints.enable {
    parts.append(Hints(aeroSpace: aeroSpace))
  }
  if let overview {
    parts.append(overview)
  }
  // After Dwindle, which leaves it the windows it expects
  if let special {
    parts.append(special)
  }
  // Always made: turned off, it puts back the system's cursors it replaced
  parts.append(Cursors(config: config.cursors))
  // Always made: turned off, it tells the Dock payload so
  parts.append(Motion(config: config.motion))
  if config.battery.enable {
    parts.append(LowBattery(config: config.battery))
  }
  if let browser = config.links.browser {
    parts.append(Links(browser: browser, config: config.links))
  }
  if config.duplicates.enable {
    parts.append(Duplicates())
  }
  if config.displays.enable {
    parts.append(Displays(config: config.displays))
  }
  if config.notes.enable {
    parts.append(Notes(config: config.notes))
  }
  // After every part that opens windows: the payload hides none of noren's own while Appear's port
  // is not there yet
  if config.appear.enable {
    let made = Appear(
      config: config.appear, glides: config.motion.enable, aeroSpace: aeroSpace,
      wakeBorder: { border?.wake() })
    appear = made
    parts.append(made)
  }
  return parts
}
