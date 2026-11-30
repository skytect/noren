// noren.toml's [keys] as global hotkeys: each chord of the current mode is registered with the
// system (Carbon's RegisterEventHotKey, as AeroSpace's HotKey dependency does), so a press goes to
// noren and not to the app in front. A press runs its binding: one of niri's actions goes straight
// to the World; any other `noren` command does what it does on the command line (a request to the
// app the same way, a command of its own as a process of this same program); a program runs as it
// is. The World's mode (`noren mode NAME`) picks the
// bindings; a chord another app holds is reported.
//
// Mouse wheel bindings (`ctrl-wheelScrollDown`) come through noren's event tap instead, which can
// take a wheel's steps from the app under the pointer (WheelBinds has the rules). A binding with a
// cooldown runs at most once in it, whatever sets it off.
import AppKit
import Carbon.HIToolbox
import NorenCore
import QuartzCore
import os

final class HotKeys: Part {
  private let log = Logger(subsystem: "local.noren", category: "keys")
  private let keys: KeysConfig
  private let world: World
  /// The mode whose chords are registered, nil before the first
  private var mode: String?
  /// The current mode's key bindings, by the id each was registered with
  private var bound: [UInt32: KeyBinding] = [:]
  /// The current mode's wheel bindings
  private var wheel = WheelBinds([])
  private var cooldowns = Cooldowns()
  private var registered: [EventHotKeyRef] = []
  private var handler: EventHandlerRef?
  /// Programs a binding started, kept until they exit
  private var running: Set<Process> = []
  /// The binding a held chord runs again at the key repeat rate, until its key comes up; one at a
  /// time, as niri's, so a new press stops it
  private var repeating: Timer?

  /// "nren": the signature noren's hotkeys are registered with
  private static let signature: OSType = 0x6e72_656e

  /// Binds `keys`, sending their actions to `world`; the wheel's through `tap`.
  init(keys: KeysConfig, world: World, tap: EventTap) {
    self.keys = keys
    self.world = world
    if keys.modes.values.contains(where: { !WheelBinds($0).isEmpty }) {
      tap.add([.scrollWheel]) { [unowned self] _, event in scrolled(event) }
    }
  }

  func start() {
    reportUnknownCommands()
    var pressed = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    let status = InstallEventHandler(
      GetEventDispatcherTarget(),
      { _, event, context in
        var id = EventHotKeyID()
        guard let event, let context,
          GetEventParameter(
            event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
            nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr
        else { return OSStatus(eventNotHandledErr) }
        let keys = Unmanaged<HotKeys>.fromOpaque(context).takeUnretainedValue()
        MainActor.assumeIsolated { keys.pressed(id.id) }
        return noErr
      }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), &handler)
    guard status == noErr else {
      Problems.report("noren cannot take global keys (Carbon error \(status)); [keys] is off")
      return
    }
    world.onRevision { [unowned self] model in
      guard model.mode != mode else { return }
      guard keys.modes[model.mode] != nil else {
        Problems.report("noren mode \(model.mode): [keys] has no mode \(model.mode)")
        return
      }
      bind(model.mode)
    }
  }

  /// Registers `mode`'s chords in place of the current mode's.
  private func bind(_ mode: String) {
    repeating?.invalidate()
    for ref in registered { UnregisterEventHotKey(ref) }
    registered = []
    bound = [:]
    self.mode = mode
    let bindings = keys.modes[mode] ?? []
    wheel = WheelBinds(bindings)
    for (index, binding) in bindings.enumerated() {
      guard case .key(let keyCode) = binding.chord.trigger else { continue }
      let id = UInt32(index)
      var ref: EventHotKeyRef?
      let status = RegisterEventHotKey(
        UInt32(keyCode), Self.carbonModifiers(binding.chord.modifiers),
        EventHotKeyID(signature: Self.signature, id: id), GetEventDispatcherTarget(), 0, &ref)
      guard status == noErr, let ref else {
        Problems.report(
          "noren cannot take \(binding.chord): another app holds it (Carbon error \(status))")
        continue
      }
      registered.append(ref)
      bound[id] = binding
    }
    log.info("mode \(mode, privacy: .public): \(self.registered.count) keys")
  }

  private func pressed(_ id: UInt32) {
    guard let binding = bound[id] else { return }
    repeating?.invalidate()
    repeating = nil
    run(binding)
    guard binding.repeats, case .key(let code) = binding.chord.trigger else { return }
    // Carbon tells of the press only, so the key's own state says when it is let go
    let key = CGKeyCode(code)
    let timer = Timer(timeInterval: NSEvent.keyRepeatInterval, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.repeated(binding, while: key) }
    }
    timer.fireDate = Date(timeIntervalSinceNow: NSEvent.keyRepeatDelay)
    RunLoop.main.add(timer, forMode: .common)
    repeating = timer
  }

  /// Runs a held binding again, or stops repeating it once `key` is up.
  private func repeated(_ binding: KeyBinding, while key: CGKeyCode) {
    guard CGEventSource.keyState(.combinedSessionState, key: key) else {
      repeating?.invalidate()
      repeating = nil
      return
    }
    run(binding)
  }

  /// Runs a wheel step's bindings; false to take the step from the app, and the axes it takes are
  /// taken out of it otherwise.
  private func scrolled(_ event: CGEvent) -> Bool {
    // A trackpad's and a Magic Mouse's scrolls are continuous: no wheel steps
    guard event.getIntegerValueField(.scrollWheelEventIsContinuous) == 0 else { return true }
    let step = WheelStep(
      vertical: event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1),
      horizontal: event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2),
      modifiers: Self.modifiers(event.flags))
    let outcome = wheel.outcome(of: step)
    for binding in outcome.run { run(binding) }
    guard outcome.takesVertical || outcome.takesHorizontal else { return true }
    if outcome.takesVertical {
      for field in [
        CGEventField.scrollWheelEventDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis1,
        .scrollWheelEventPointDeltaAxis1,
      ] {
        event.setIntegerValueField(field, value: 0)
      }
    }
    if outcome.takesHorizontal {
      for field in [
        CGEventField.scrollWheelEventDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis2,
        .scrollWheelEventPointDeltaAxis2,
      ] {
        event.setIntegerValueField(field, value: 0)
      }
    }
    return (!outcome.takesVertical && step.vertical != 0)
      || (!outcome.takesHorizontal && step.horizontal != 0)
  }

  private func run(_ binding: KeyBinding) {
    guard cooldowns.allows(binding, at: CACurrentMediaTime()) else { return }
    switch binding.action {
    case .command(let words):
      if Command.isAction(words[0]) {
        // An action that does not apply now (a resize with nothing focused) does nothing
        if let command = Command(action: words, in: world.model) { world.send(command) }
      } else if Commands.runsAlone(words[0]) {
        if let executable = Bundle.main.executablePath { start([executable] + words) }
      } else {
        // A request goes where the `noren` command's go, so it is answered the same way
        DistributedNotificationCenter.default().postNotificationName(
          .init(Request.notification), object: words.joined(separator: " "), userInfo: nil,
          deliverImmediately: true)
      }
    case .run(let arguments):
      start(["/usr/bin/env"] + arguments)
    }
  }

  /// Starts `arguments[0]` with the rest as its arguments, not waiting for it.
  private func start(_ arguments: [String]) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: arguments[0])
    process.arguments = Array(arguments.dropFirst())
    process.terminationHandler = { [weak self] process in
      DispatchQueue.main.async {
        MainActor.assumeIsolated { _ = self?.running.remove(process) }
      }
    }
    do {
      try process.run()
      running.insert(process)
    } catch {
      log.error("could not start \(arguments, privacy: .public): \(error, privacy: .public)")
    }
  }

  /// Reports, once at start and in one message, the bindings whose command noren does not have;
  /// those keys do nothing
  private func reportUnknownCommands() {
    let unknown = keys.modes.sorted { $0.key < $1.key }.flatMap { mode, bindings in
      bindings.compactMap { binding -> String? in
        guard case .command(let words) = binding.action, !Command.isAction(words[0]),
          Request(arguments: words) == nil, !Commands.runsAlone(words[0])
        else { return nil }
        return "\(mode) \(binding.chord) (\(words.joined(separator: " ")))"
      }
    }
    guard !unknown.isEmpty else { return }
    Problems.report(
      "[keys] binds commands noren does not have: \(unknown.joined(separator: ", "))")
  }

  private static func modifiers(_ flags: CGEventFlags) -> KeyChord.Modifiers {
    var modifiers: KeyChord.Modifiers = []
    if flags.contains(.maskControl) { modifiers.insert(.ctrl) }
    if flags.contains(.maskAlternate) { modifiers.insert(.alt) }
    if flags.contains(.maskShift) { modifiers.insert(.shift) }
    if flags.contains(.maskCommand) { modifiers.insert(.cmd) }
    return modifiers
  }

  private static func carbonModifiers(_ modifiers: KeyChord.Modifiers) -> UInt32 {
    var carbon = 0
    if modifiers.contains(.ctrl) { carbon |= controlKey }
    if modifiers.contains(.alt) { carbon |= optionKey }
    if modifiers.contains(.shift) { carbon |= shiftKey }
    if modifiers.contains(.cmd) { carbon |= cmdKey }
    return UInt32(carbon)
  }
}
