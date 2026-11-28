// Window hints (NorenCore/WindowHints): `noren hints` puts a letter on each window of the
// workspaces on screen; typing one focuses its window. Escape, a click anywhere, a workspace switch
// or `noren hints` again takes them away. It is a key pressed many times a day, so nothing
// animates. Each letter is a small tile of the strip's dark glass at its window's centre, a panel
// that takes the keys without making noren the active app; taken away with no letter typed, focus
// goes back to the window that had it.
import AppKit
import NorenCore
import os

final class Hints: Part {
  private static let side: CGFloat = 44
  private static let radius: CGFloat = 12
  private static let escape: UInt16 = 53

  private let log = Logger(subsystem: "local.noren", category: "hints")
  private let aeroSpace: AeroSpaceClient
  private var tiles: [HintTile] = []
  /// The window each letter focuses (AeroSpace's ids)
  private var targets: [Character: UInt32] = [:]
  /// The window focused when the letters came up
  private var focusedBefore: UInt32?
  private var clicks: Any?
  private var showing: Task<Void, Never>?

  init(aeroSpace: AeroSpaceClient) {
    self.aeroSpace = aeroSpace
  }

  func handle(_ request: Request) {
    guard request == .toggleHints else { return }
    if showing != nil || !tiles.isEmpty {
      dismiss(refocus: true)
      return
    }
    showing = Task { [self] in
      await show()
      showing = nil
    }
  }

  func handle(_ event: AeroSpaceEvent) {
    if case .focusedWorkspaceChanged = event { dismiss(refocus: false) }
  }

  private func show() async {
    let windows: [ListedWindow]
    do {
      windows = try await aeroSpace.run(
        ["list-windows", "--workspace", "visible", "--json", "--format", ListedWindow.format],
        as: [ListedWindow].self)
      focusedBefore =
        try? await aeroSpace.run(
          ["list-windows", "--focused", "--json", "--format", ListedWindow.format],
          as: [ListedWindow].self
        ).first?.id
    } catch {
      log.error("could not list the windows: \(error, privacy: .public)")
      return
    }
    guard !Task.isCancelled else { return }
    let frames = WindowFrames.of(windows.compactMap(\.nativeId))
    let placed = windows.compactMap { window in
      window.nativeId.flatMap { frames[$0] }.map { (id: window.id, frame: $0) }
    }
    let frameOf = Dictionary(
      placed.map { ($0.id, $0.frame) }, uniquingKeysWith: { first, _ in first })
    let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
    for hint in WindowHints.assign(placed) {
      guard let frame = frameOf[hint.id] else { continue }
      targets[hint.letter] = hint.id
      // The window server's y grows down from the primary screen's top; AppKit's up from its bottom
      let center = CGPoint(x: frame.midX, y: primaryHeight - frame.midY)
      let tile = Self.tile(hint.letter, at: center)
      tile.typed = { [unowned self] in typed($0) }
      tiles.append(tile)
    }
    guard let first = tiles.first else { return }
    for tile in tiles { tile.orderFrontRegardless() }
    first.makeKey()
    clicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) {
      [unowned self] _ in
      MainActor.assumeIsolated { dismiss(refocus: false) }
    }
  }

  private func typed(_ event: NSEvent) {
    if event.keyCode == Self.escape {
      dismiss(refocus: true)
      return
    }
    guard let letter = event.charactersIgnoringModifiers?.lowercased().first,
      let window = targets[letter]
    else { return }
    dismiss(refocus: false)
    focus(window)
  }

  private func dismiss(refocus: Bool) {
    showing?.cancel()
    showing = nil
    for tile in tiles { tile.orderOut(nil) }
    let hadTiles = !tiles.isEmpty
    tiles = []
    targets = [:]
    if let clicks { NSEvent.removeMonitor(clicks) }
    clicks = nil
    if refocus, hadTiles, let focusedBefore { focus(focusedBefore) }
    focusedBefore = nil
  }

  private func focus(_ window: UInt32) {
    Task { [aeroSpace, log] in
      do {
        _ = try await aeroSpace.run(["focus", "--window-id", String(window)])
      } catch {
        log.error("could not focus window \(window): \(error, privacy: .public)")
      }
    }
  }

  private static func tile(_ letter: Character, at center: CGPoint) -> HintTile {
    let frame = NSRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
    let tile = HintTile(
      contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    tile.isReleasedWhenClosed = false
    tile.isOpaque = false
    tile.backgroundColor = .clear
    tile.hasShadow = true
    tile.level = .popUpMenu
    tile.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]

    let glass = NSVisualEffectView(frame: NSRect(origin: .zero, size: frame.size))
    glass.material = .hudWindow
    glass.blendingMode = .behindWindow
    glass.state = .active
    glass.appearance = NSAppearance(named: .darkAqua)
    glass.wantsLayer = true
    glass.layer?.cornerRadius = radius
    glass.layer?.masksToBounds = true
    tile.contentView = glass

    let label = NSTextField(labelWithString: String(letter).uppercased())
    label.font = .systemFont(ofSize: 22, weight: .semibold)
    label.textColor = .white
    label.alignment = .center
    label.sizeToFit()
    label.frame.origin = CGPoint(
      x: (side - label.frame.width) / 2, y: (side - label.frame.height) / 2)
    glass.addSubview(label)
    return tile
  }
}

/// A letter's panel: takes the keys typed while the letters are up, without activating noren.
private final class HintTile: NSPanel {
  var typed: ((NSEvent) -> Void)?

  override var canBecomeKey: Bool { true }

  override func keyDown(with event: NSEvent) {
    typed?(event)
  }
}
