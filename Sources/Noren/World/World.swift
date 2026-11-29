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
    let skyLight = SkyLight.shared
    let isGone = { (window: WindowID) in skyLight?.bounds(of: window) == nil }
    let layout = (try? Data(contentsOf: Self.layoutFile)).flatMap {
      try? Layout(saved: $0, options: config.layout, isGone: isGone)
    }
    let marks = (try? Data(contentsOf: Self.marksFile)).flatMap {
      try? JSONDecoder().decode([WindowID: WindowMarks].self, from: $0)
    }
    model = Model(
      config: config, saved: layout, marks: (marks ?? [:]).filter { !isGone($0.key) })
    savedLayout = model.layout
    savedMarks = model.marks
  }

  /// Where the layout and the windows' marks are kept at rest, so a restart of noren (a switch, a
  /// config change) finds every window where it was and as it was
  private static let layoutFile = URL.applicationSupportDirectory
    .appending(components: "noren", "layout.json")
  private static let marksFile = URL.applicationSupportDirectory
    .appending(components: "noren", "marks.json")

  /// What was last written to each file
  private var savedLayout: Layout
  private var savedMarks: [WindowID: WindowMarks]

  /// Writes the layout and the marks, once settled, each if it changed since it was last written.
  private func saveLayout() {
    if model.layout != savedLayout, save(model.layout, to: Self.layoutFile) {
      savedLayout = model.layout
    }
    let marks = model.marks
    if marks != savedMarks, save(marks, to: Self.marksFile) { savedMarks = marks }
  }

  private func save(_ value: some Encodable, to file: URL) -> Bool {
    do {
      try FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try JSONEncoder().encode(value).write(to: file, options: .atomic)
      return true
    } catch {
      log.error(
        "could not save \(file.lastPathComponent, privacy: .public): \(error, privacy: .public)")
      return false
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
