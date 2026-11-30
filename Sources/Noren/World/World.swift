// noren's niri mode: the one owner of the Model (NorenCore/World, docs/niri-architecture.md).
// Every input arrives here as an Event and is reduced at once; the effects go to apps through the
// windows part, and once a display frame what changed goes to the Dock as one Frame, with the
// decorations (focus rings, tab indicators, the insert hint) around the windows as that frame
// shows them. Parts read `model` and hear of each new revision; they change things only by sending
// a Command.
//
// The frames step at the rate of the fastest display (a ProMotion screen's 120 Hz), whichever
// display is the main one: a window gliding on it would otherwise step at the main one's rate.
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
  private var link: CADisplayLink?
  /// When `step` last said why it went on
  private var lastBusyLog = 0.0
  /// How windows out of view are hidden: one choice for all (Effect.swift)
  var hideMethod = HideMethod.transparent
  /// How the decorations look; nil draws none (`[border]` off)
  var decorationStyle: DecorationStyle? {
    didSet { wake() }
  }
  /// The decorations the Dock was last sent; nil when it has none from this noren
  private var sentDecorations: [Decoration]?
  /// The window server's corner radius of each window decorated at the last frame
  private var serverRadii: [WindowID: CGFloat] = [:]
  /// Sends a Frame to the Dock payload; nil while there is no payload
  var commit: ((Frame, _ applied: (@MainActor @Sendable () -> Void)?) -> Void)?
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

  /// The window whose tab a press at `point` (global, window-server coordinates) lands on: a
  /// segment of a tab indicator, as last drawn.
  func tab(at point: CGPoint) -> WindowID? {
    sentDecorations?.first { $0.focuses != nil && $0.frame.contains(point) }?.focuses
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
    case .dockReady:
      committer.reset()
      sentDecorations = nil
    case .observed(var fact):
      fact.echo = committer.observe(fact)
      event = .observed(fact)
    default: break
    }
    let revision = model.revision
    cause = event
    let due = model.due
    let effects = model.reduce(event, at: now, config: config)
    // An app is asked a size only once the Dock has applied this frame: a resize's cover goes up
    // over the window as it was, before its app redraws it
    let sizes = effects.filter { if case .setSize = $0 { true } else { false } }
    for effect in effects where !sizes.contains(effect) { perform?(effect) }
    if !sizes.isEmpty {
      commitFrame(at: now) { [weak self] in
        for effect in sizes { self?.perform?(effect) }
      }
    }
    if let next = model.due, next != due {
      Task { [weak self] in
        try? await Task.sleep(for: .seconds(max(0, next - now)))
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
    guard
      let screen = NSScreen.screens.max(by: {
        $0.maximumFramesPerSecond < $1.maximumFramesPerSecond
      })
    else { return }
    let link = screen.displayLink(target: self, selector: #selector(step))
    link.add(to: .main, forMode: .common)
    self.link = link
  }

  /// Drops the display link, to step on the fastest display there is now at the next wake.
  private func displaysChanged() {
    link?.invalidate()
    link = nil
  }

  @objc private func step(_ link: CADisplayLink) {
    let now = CACurrentMediaTime()
    model.layout.advance(to: now)
    let (ops, decorationsChanged) = commitFrame(at: now)
    let settled = model.layout.isSettled(at: now)
    if ops == 0 && !decorationsChanged && settled {
      link.isPaused = true
      saveLayout()
    } else if now - lastBusyLog > 2 {
      // Why the frames go on, every 2 s at most: a loop that never stops costs CPU and saves nothing
      lastBusyLog = now
      log.debug(
        "busy: ops \(ops) decorations \(decorationsChanged) settled \(settled)"
      )
    }
  }

  /// Sends the Dock what changed in how windows and their decorations are seen at `now`: how
  /// many ops, and whether the decorations changed. `applied` runs once the Dock has applied
  /// them, at once when nothing went.
  @discardableResult
  private func commitFrame(
    at now: Double, applied: (@MainActor @Sendable () -> Void)? = nil
  ) -> (ops: Int, decorationsChanged: Bool) {
    let shown = model.shown(at: now)
    let ops = committer.ops(for: shown, in: model, at: now)
    let decorations = decorations(shown: shown, at: now)
    let decorationsChanged = decorations != sentDecorations
    if let commit, !ops.isEmpty || decorationsChanged {
      commit(Frame(hideMethod: hideMethod, ops: ops, decorations: decorations), applied)
      sentDecorations = decorations
    } else {
      applied?()
    }
    return (ops.count, decorationsChanged)
  }

  /// The decorations around the windows as `shown` has them, after the Dock applies this frame.
  private func decorations(shown: [WindowID: Shown], at now: Double) -> [Decoration] {
    guard let style = decorationStyle else { return [] }
    var radii: [WindowID: CGFloat] = [:]
    let decorations = model.decorations(
      shown: shown, isShown: { committer.applied[$0]?.visible == true }, style: style,
      corners: { window, frame in
        let radius = radii[window] ?? serverRadii[window] ?? CornerRadii.serverRadius(of: window)
        radii[window] = radius
        return CornerRadii.corners(at: frame, serverRadius: radius)
      }, at: now)
    serverRadii = radii
    return decorations
  }
}

extension World {
  /// Tells the model of the displays now attached, and again whenever they change.
  func followDisplays() {
    handle(.displays(Self.displayFacts()))
    NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.displaysChanged()
        self?.handle(.displays(Self.displayFacts()))
      }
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
