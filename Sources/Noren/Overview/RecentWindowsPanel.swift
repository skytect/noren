// The recent windows switcher's panel (the World's `switcher`, NorenCore/RecentWindows.swift),
// after niri's (niri 0e0d706c src/ui/mru.rs): while it is open, a row of the recent windows on
// the focused display, each its app's icon over its title, the pick lit. A bind such as
// ctrl-tab (`next-window`) opens it and steps the pick, with shift back; letting go of every
// modifier focuses the pick, as does Return; Escape, or a click elsewhere, closes it with focus
// where it was. It shows only after Switcher.openDelay, so a quick tap switches with nothing
// coming up.
//
// The panel takes the keys without making noren the active app (as Hints' letters do), so focus
// stays where it was until the pick. A Carbon hotkey sees no modifier let go; the key panel does,
// as flagsChanged. Live window previews would need Screen Recording, which noren does not ask
// for, so each window is shown by its app's icon.
import AppKit
import NorenCore
import QuartzCore

final class RecentWindowsPanel: Part {
  private static let item = CGSize(width: 132, height: 124)
  private static let icon: CGFloat = 64
  private static let padding: CGFloat = 12
  private static let radius: CGFloat = 16
  private static let escape: UInt16 = 53
  private static let returnKey: UInt16 = 36
  private static let leftArrow: UInt16 = 123
  private static let rightArrow: UInt16 = 124
  private static let modifiers: NSEvent.ModifierFlags = [.control, .option, .command, .shift]

  private let world: World
  private var panel: KeyPanel?
  /// The switcher the panel shows
  private var shown: Switcher?

  init(world: World) {
    self.world = world
  }

  func start() {
    world.onRevision { [unowned self] model in
      guard model.switcher != shown else { return }
      if let switcher = model.switcher {
        show(switcher, in: model)
      } else {
        close()
      }
    }
  }

  private func show(_ switcher: Switcher, in model: Model) {
    let opening = panel == nil || shown?.opened != switcher.opened
    shown = switcher
    let panel = panel ?? makePanel()
    self.panel = panel
    guard let screen = screen(of: model) else { return }
    let content = row(switcher, in: model, width: screen.visibleFrame.width)
    panel.setContentSize(content.frame.size)
    panel.contentView = content
    panel.setFrameOrigin(
      NSPoint(
        x: screen.frame.midX - content.frame.width / 2,
        y: screen.frame.midY - content.frame.height / 2))
    guard opening else { return }
    panel.alphaValue = 0
    panel.orderFrontRegardless()
    panel.makeKey()
    let delay = max(0, switcher.opened + Switcher.openDelay - CACurrentMediaTime())
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
      MainActor.assumeIsolated {
        guard let self, self.shown?.opened == switcher.opened else { return }
        self.panel?.alphaValue = 1
      }
    }
    // Let go before the panel took the keys: no flagsChanged comes for that. Sent after this
    // revision's observers have all run, not from within them
    if NSEvent.modifierFlags.intersection(Self.modifiers).isEmpty {
      DispatchQueue.main.async { [weak self] in
        MainActor.assumeIsolated { self?.world.send(.switcher(.confirm)) }
      }
    }
  }

  private func close() {
    shown = nil
    panel?.orderOut(nil)
    panel = nil
  }

  private func makePanel() -> KeyPanel {
    let panel = KeyPanel(
      contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    panel.isReleasedWhenClosed = false
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.level = .popUpMenu
    panel.collectionBehavior = [
      .canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary,
    ]
    panel.typed = { [unowned self] event in
      switch event.keyCode {
      case Self.escape: world.send(.switcher(.cancel))
      case Self.returnKey: world.send(.switcher(.confirm))
      case Self.leftArrow: world.send(.switcher(.step(forward: false, sameApp: false)))
      case Self.rightArrow: world.send(.switcher(.step(forward: true, sameApp: false)))
      default: break
      }
    }
    panel.modifiersChanged = { [unowned self] flags in
      if flags.intersection(Self.modifiers).isEmpty { world.send(.switcher(.confirm)) }
    }
    // A click elsewhere takes the keys away: closed, focus where it was
    panel.resigned = { [unowned self] in
      if shown != nil { world.send(.switcher(.cancel)) }
    }
    return panel
  }

  /// The screen of the focused display
  private func screen(of model: Model) -> NSScreen? {
    let layout = model.layout
    guard layout.displays.indices.contains(layout.focusedDisplay) else {
      return NSScreen.main
    }
    // The window server's y grows down from the primary screen's top; AppKit's up from its bottom
    let frame = layout.displays[layout.focusedDisplay].spec.frame
    let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
    let centre = NSPoint(x: frame.midX, y: primaryHeight - frame.midY)
    return NSScreen.screens.first { $0.frame.contains(centre) } ?? NSScreen.main
  }

  /// The glass row of items, as many as fit in `width`, the pick among them
  private func row(_ switcher: Switcher, in model: Model, width: CGFloat) -> NSView {
    let fits = max(Int((width - 2 * Self.padding) / Self.item.width) - 1, 1)
    let count = min(switcher.windows.count, fits)
    let first = min(max(switcher.selected - count / 2, 0), switcher.windows.count - count)
    let size = NSSize(
      width: CGFloat(count) * Self.item.width + 2 * Self.padding,
      height: Self.item.height + 2 * Self.padding)
    let glass = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
    glass.material = .hudWindow
    glass.blendingMode = .behindWindow
    glass.state = .active
    glass.appearance = NSAppearance(named: .darkAqua)
    glass.wantsLayer = true
    glass.layer?.cornerRadius = Self.radius
    glass.layer?.masksToBounds = true
    for slot in 0..<count {
      let index = first + slot
      let origin = NSPoint(x: Self.padding + CGFloat(slot) * Self.item.width, y: Self.padding)
      glass.addSubview(
        itemView(
          model.windows[switcher.windows[index]], picked: index == switcher.selected,
          at: origin))
    }
    return glass
  }

  private func itemView(_ window: Window?, picked: Bool, at origin: NSPoint) -> NSView {
    let view = NSView(frame: NSRect(origin: origin, size: Self.item))
    view.wantsLayer = true
    view.layer?.cornerRadius = 10
    if picked { view.layer?.backgroundColor = NSColor(white: 1, alpha: 0.18).cgColor }
    let image = NSImageView(
      frame: NSRect(
        x: (Self.item.width - Self.icon) / 2, y: Self.item.height - Self.icon - 14,
        width: Self.icon, height: Self.icon))
    image.image = window.flatMap { NSRunningApplication(processIdentifier: $0.pid)?.icon }
    view.addSubview(image)
    let title = window.map { $0.title.isEmpty ? $0.appName : $0.title } ?? ""
    let label = NSTextField(labelWithString: title)
    label.font = .systemFont(ofSize: 12, weight: picked ? .semibold : .regular)
    label.textColor = picked ? .white : NSColor(white: 1, alpha: 0.75)
    label.alignment = .center
    label.lineBreakMode = .byTruncatingTail
    label.maximumNumberOfLines = 2
    label.cell?.wraps = true
    label.frame = NSRect(x: 6, y: 8, width: Self.item.width - 12, height: 32)
    view.addSubview(label)
    return view
  }
}

/// The switcher's panel: takes the keys while open, without activating noren.
private final class KeyPanel: NSPanel {
  var typed: ((NSEvent) -> Void)?
  var modifiersChanged: ((NSEvent.ModifierFlags) -> Void)?
  var resigned: (() -> Void)?

  override var canBecomeKey: Bool { true }

  override func keyDown(with event: NSEvent) {
    typed?(event)
  }

  override func flagsChanged(with event: NSEvent) {
    modifiersChanged?(event.modifierFlags)
  }

  override func resignKey() {
    super.resignKey()
    resigned?()
  }
}
