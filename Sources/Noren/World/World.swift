// noren's niri mode: the one owner of the Model (NorenCore/World, docs/niri-architecture.md).
// Every input arrives here as an Event and is reduced at once; the effects go to apps through the
// windows part, and once a display frame what changed goes to the Dock as one Frame. Parts read
// `model` and hear of each new revision; they change things only by sending a Command.
import AppKit
import NorenCore
import QuartzCore
import os

final class World {
  private let log = Logger(subsystem: "local.noren", category: "world")
  private let config: WorldConfig
  private(set) var model: Model
  private var committer = Committer()
  private var revisionObservers: [(Model) -> Void] = []
  private var frameObservers: [(Model, Double) -> Void] = []
  private var link: CADisplayLink?
  /// How windows out of view are hidden: one choice for all (Effect.swift)
  var hideMethod = HideMethod.transparent
  /// Sends a Frame to the Dock payload; nil while there is no payload
  var commit: ((Frame) -> Void)?
  /// Asks an app, over Accessibility, for a size, focus or close
  var perform: ((Effect) -> Void)?

  init(config: WorldConfig) {
    self.config = config
    model = Model(config: config, saved: Self.savedLayout(options: config.layout))
    savedLayout = model.layout
  }

  /// Where the layout is kept at rest, so a restart of noren (a switch, a config change) finds
  /// every window where it was
  private static let layoutFile = FileManager.default
    .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appending(components: "noren", "layout.json")

  /// The layout last written to `layoutFile`
  private var savedLayout: Layout

  /// The layout saved, without the windows the window server no longer has; nil if none reads.
  private static func savedLayout(options: LayoutOptions) -> Layout? {
    guard let data = try? Data(contentsOf: layoutFile) else { return nil }
    let skyLight = SkyLight.shared
    return try? Layout(saved: data, options: options) { skyLight?.bounds(of: $0) == nil }
  }

  /// Writes the layout, once settled, if it changed since it was last written.
  private func saveLayout() {
    guard model.layout != savedLayout else { return }
    do {
      try FileManager.default.createDirectory(
        at: Self.layoutFile.deletingLastPathComponent(), withIntermediateDirectories: true)
      try JSONEncoder().encode(model.layout).write(to: Self.layoutFile, options: .atomic)
      savedLayout = model.layout
    } catch {
      log.error("could not save the layout: \(error, privacy: .public)")
    }
  }

  /// Calls `observer` with the model after each change, and once now.
  func onRevision(_ observer: @escaping (Model) -> Void) {
    revisionObservers.append(observer)
    observer(model)
  }

  /// Calls `observer` with the model and the time at each display frame stepped, while anything
  /// moves or changes.
  func onFrame(_ observer: @escaping (Model, Double) -> Void) {
    frameObservers.append(observer)
  }

  /// Whether `window` is shown on screen: the Dock was last told to show it.
  func isShown(_ window: WindowID) -> Bool {
    committer.applied[window]?.visible == true
  }

  /// The event reduced last: what made the revision observers are told of
  private(set) var cause: Event?

  func send(_ command: Command) {
    handle(.command(command))
  }

  func handle(_ event: Event) {
    let now = CACurrentMediaTime()
    var event = event
    switch event {
    case .dockReady: committer.reset()
    case .observed(var fact):
      fact.echo = committer.observe(fact)
      event = .observed(fact)
    default: break
    }
    let revision = model.revision
    cause = event
    let held = model.heldFocus
    let effects = model.reduce(event, at: now, config: config)
    for effect in effects { perform?(effect) }
    if let hold = model.heldFocus, hold != held {
      Task { [weak self] in
        try? await Task.sleep(for: .seconds(max(0, hold.until - now)))
        self?.handle(.clock)
      }
    }
    if model.revision != revision {
      for observer in revisionObservers { observer(model) }
    }
    wake()
  }

  /// Steps frames until everything is still and shown.
  private func wake() {
    if let link {
      link.isPaused = false
      return
    }
    guard let screen = NSScreen.screens.first else { return }
    let link = screen.displayLink(target: self, selector: #selector(step))
    link.add(to: .main, forMode: .common)
    self.link = link
  }

  @objc private func step(_ link: CADisplayLink) {
    let now = CACurrentMediaTime()
    model.layout.advance(to: now)
    let ops = committer.ops(for: model.shown(at: now), in: model, at: now)
    if !ops.isEmpty, let commit {
      commit(Frame(hideMethod: hideMethod, ops: ops))
    }
    for observer in frameObservers { observer(model, now) }
    if ops.isEmpty && committer.isIdle && model.layout.isSettled(at: now) {
      link.isPaused = true
      saveLayout()
    }
  }
}

extension World {
  /// Tells the model of the displays now attached, and again whenever they change.
  func followDisplays() {
    handle(.displays(Self.displayFacts()))
    NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.handle(.displays(Self.displayFacts())) }
    }
  }

  /// Each screen in the window server's coordinates: top-left at the main screen's top-left, y
  /// down. A display is known by its name and serial, which survive unplugging it.
  static func displayFacts() -> [DisplayFacts] {
    guard let main = NSScreen.screens.first else { return [] }
    func flipped(_ rect: CGRect) -> CGRect {
      CGRect(
        x: rect.minX, y: main.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
    }
    return NSScreen.screens.map { screen in
      let number = screen.displayID
      return DisplayFacts(
        id: DisplayID("\(screen.localizedName) \(CGDisplaySerialNumber(number))"), number: number,
        frame: flipped(screen.frame), workArea: flipped(screen.visibleFrame))
    }
  }
}
