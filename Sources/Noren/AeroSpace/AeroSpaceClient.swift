// noren's way to AeroSpace: its commands, the events every part follows, and AeroSpace's windows
// and workspaces as listed once for each change, which every part reads (snapshot).
//
// The parts follow the same events, and each used to ask AeroSpace for what it needed after each:
// a dozen requests for one focus change, queued on AeroSpace's main thread behind one another and
// behind the keys pressed. Now one listing of the windows and one of the workspaces serve them
// all: a part asks for the snapshot, and gets the one listed since the last change, the one being
// listed, or a new one. A change is an event that may move windows or focus (all but a key pressed
// or a mode entered), or a command noren sent that changes what AeroSpace lists (all but
// AeroSpaceWire.isReadOnly), counted once as it goes out and again once AeroSpace has answered:
// AeroSpace may answer a listing between the two. Events that arrive together are handed to every
// part before any part's work runs, so they cost one listing. The focused window is the one AeroSpace's focus-changed events name, read once as the
// connection opens. Listing and decoding run off the main thread.
import Foundation
import NorenCore
import os

final class AeroSpaceClient {
  private let log = Logger(subsystem: "local.noren", category: "aerospace")

  /// How long to wait before connecting again after AeroSpace went away (quit or restarted).
  /// Short: a restarted AeroSpace shows every window on the visible workspaces until noren puts
  /// them back, and a refused connection to its socket costs next to nothing.
  private let reconnectDelay = Duration.milliseconds(100)

  /// What AeroSpace's config says about floating apps, moves to another screen and gaps: read
  /// once each time the connection opens, before any part is handed `.connected`, as the config
  /// may have changed while AeroSpace was away. Nil until read; a read that fails is reported and
  /// leaves the facts read before.
  private(set) var configFacts: AeroSpaceConfigFacts?

  /// The changes counted so far
  private var changes = 0
  /// AeroSpace's focused window, as its events last named it
  private var focusedId: UInt32?
  /// The latest snapshot, and the count of changes it was listed after
  private var listed: (changes: Int, snapshot: AeroSpaceSnapshot)?
  /// The listing under way, and the count of changes it was started after
  private var listing: (changes: Int, task: Task<AeroSpaceSnapshot, any Error>)?
  /// The focused window's title, and the count of changes it was read after
  private var title: (changes: Int, task: Task<String, any Error>)?

  // MARK: Commands

  /// Runs the aerospace command `args` and returns its output. Each command has a connection of
  /// its own, as with AeroSpace's command-line client, so commands from different parts do not
  /// wait for each other.
  func run(_ args: [String]) async throws(AeroSpaceError) -> String {
    let readOnly = AeroSpaceWire.isReadOnly(args)
    if !readOnly { changes += 1 }
    defer { if !readOnly { changes += 1 } }
    return try AeroSpaceWire.output(ofAnswer: try await Self.answerFrame(args))
  }

  /// Runs the aerospace commands `commands`, each its arguments, one after another as one command
  /// (`eval`): AeroSpace refreshes and lays out once for them all, not once each, so the screen
  /// changes in one step. Each runs whether or not the ones before it failed; throws with what
  /// AeroSpace said of those that did. Only that tells: the exit code is the last command's, and a
  /// command told `--fail-if-noop` fails without a word when there is nothing to do.
  func run(all commands: [[String]]) async throws(AeroSpaceError) {
    guard !commands.isEmpty else { return }
    guard let expression = AeroSpaceShell.sequence(commands) else {
      throw .malformed("a request noren could not encode: an argument with both quote characters")
    }
    changes += 1
    defer { changes += 1 }
    let answer = try AeroSpaceWire.Answer(
      json: try await Self.answerFrame(["eval", "--", expression]))
    guard answer.stderr.isEmpty else {
      throw .failed(exitCode: answer.exitCode, stderr: answer.stderr)
    }
  }

  /// Runs the aerospace query `args`, which prints JSON (`--json`), and decodes its output, off the
  /// main thread.
  func run<T: Decodable & Sendable>(_ args: [String], as type: T.Type) async throws -> T {
    try await Self.decoded(type, from: run(args))
  }

  // MARK: The state every part reads

  /// AeroSpace's windows, workspaces and focused window as listed after the last change; with
  /// `fresh`, after now, for a change AeroSpace may have made without an event (a new native tab).
  func snapshot(fresh: Bool = false) async throws -> AeroSpaceSnapshot {
    if fresh { changes += 1 }
    let wanted = changes
    if let listed, listed.changes >= wanted { return listed.snapshot }
    if let listing, listing.changes >= wanted { return try await listing.task.value }
    let task = Task { try await Self.list() }
    listing = (wanted, task)
    defer { if listing?.changes == wanted { listing = nil } }
    let snapshot = try await task.value
    if changes == wanted { focusedId = snapshot.focusedId }
    if (listed?.changes ?? -1) < wanted { listed = (wanted, snapshot) }
    log.debug("listed \(snapshot.windows.count) windows after change \(wanted)")
    return snapshot
  }

  /// The focused window's title, "" when no window is focused, as read after the last change; with
  /// `fresh`, after now, for a title changed meanwhile. AeroSpace reads it from the window's app,
  /// which may take its time: only the parts that show or match a title ask.
  func focusedTitle(fresh: Bool = false) async throws -> String {
    let wanted = changes
    if !fresh, let title, title.changes >= wanted { return try await title.task.value }
    let task = Task {
      do {
        return try await Self.output(
          of: ["list-windows", "--focused", "--format", "%{window-title}"])
      } catch AeroSpaceError.noWindowFocused {
        return ""
      }
    }
    title = (wanted, task)
    do {
      return try await task.value
    } catch {
      if title?.task == task { title = nil }
      throw error
    }
  }

  /// Counts `event` as a change if it may be one, and follows the focused window it names.
  private func count(_ event: AeroSpaceEvent) {
    switch event {
    case .bindingTriggered, .modeChanged: return
    case .focusChanged(let windowId, _): focusedId = windowId
    default: break
    }
    changes += 1
  }

  /// Reads AeroSpace's focused window afresh: the events name it only when it changes.
  private func readFocused() async {
    changes += 1
    do {
      focusedId = UInt32(
        try await Self.output(of: ["list-windows", "--focused", "--format", "%{window-id}"]))
    } catch AeroSpaceError.noWindowFocused {
      focusedId = nil
    } catch {
      log.error("could not read the focused window: \(error, privacy: .public)")
      focusedId = nil
    }
  }

  private func readConfigFacts() async {
    do {
      let path = try await run(["config", "--config-path"])
        .trimmingCharacters(in: .whitespacesAndNewlines)
      configFacts = try AeroSpaceConfigFacts(
        toml: try String(contentsOfFile: path, encoding: .utf8))
    } catch {
      Problems.report("noren could not read AeroSpace's config: \(error)")
    }
  }

  /// AeroSpace's windows, workspaces and focused window, listed side by side so `focusedId` is
  /// never skewed against `windows`/`workspaces` when a fresh snapshot runs before `.focusChanged`.
  @concurrent
  private nonisolated static func list() async throws -> AeroSpaceSnapshot {
    async let windows = output(
      of: ["list-windows", "--all", "--json", "--format", ListedWindow.format])
    async let workspaces = output(
      of: ["list-workspaces", "--all", "--json", "--format", ListedWorkspace.format])
    async let focused: UInt32? = {
      do {
        return UInt32(
          try await output(of: ["list-windows", "--focused", "--format", "%{window-id}"]))
      } catch AeroSpaceError.noWindowFocused {
        return nil
      }
    }()
    let decoder = JSONDecoder()
    return AeroSpaceSnapshot(
      windows: try decoder.decode([ListedWindow].self, from: Data(try await windows.utf8)),
      workspaces: try decoder.decode([ListedWorkspace].self, from: Data(try await workspaces.utf8)),
      focusedId: try await focused)
  }

  @concurrent
  private nonisolated static func decoded<T: Decodable>(_ type: T.Type, from json: String)
    async throws
    -> T
  {
    try JSONDecoder().decode(type, from: Data(json.utf8))
  }

  /// The output of the query `args`, trimmed of the newline that ends it, off the main thread.
  @concurrent
  private nonisolated static func output(of args: [String]) async throws(AeroSpaceError) -> String {
    try AeroSpaceWire.output(ofAnswer: try await answerFrame(args))
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// The answer frame to the aerospace command `args`. Bounds the whole round-trip so a wedged
  /// AeroSpace server cannot hang Noren indefinitely; triggers a bundled-agent restart on timeout.
  @concurrent
  private nonisolated static func answerFrame(_ args: [String]) async throws(AeroSpaceError)
    -> Data
  {
    let timedOut = OSAllocatedUnfairLock(initialState: false)
    let markTimedOut: @Sendable () -> Void = { timedOut.withLock { $0 = true } }
    do throws(AeroSpaceError) {
      let socket = try await AeroSpaceSocket.open(timeout: .seconds(5), onTimeout: markTimedOut)
      let timer = AeroSpaceSocket.scheduleTimeout(
        .seconds(10), on: socket, onTimeout: markTimedOut)
      defer {
        timer.cancel()
        socket.close()
      }
      try await socket.send(try request(args))
      return try await AeroSpaceFrames(socket).next()
    } catch {
      if timedOut.withLock({ $0 }) {
        Task.detached { await BundledAeroSpace.restartIfWedged() }
        throw .unreachable("AeroSpace did not respond in time")
      }
      throw error
    }
  }

  // MARK: Events

  /// AeroSpace's events from now on, with `.connected` each time the connection to it opens. It
  /// connects again whenever AeroSpace goes away. An answer noren cannot follow (another protocol
  /// version, a refused subscription) is reported once and tried again, slower: it comes from
  /// another build of AeroSpace, as while an update has restarted noren but not yet AeroSpace.
  func events() -> AsyncStream<AeroSpaceEvent> {
    AsyncStream { continuation in
      let task = Task {
        await follow(continuation)
        continuation.finish()
      }
      continuation.onTermination = { _ in task.cancel() }
    }
  }

  private func follow(_ continuation: AsyncStream<AeroSpaceEvent>.Continuation) async {
    var waiting = false  // whether AeroSpace being away has been logged since it was last there
    var refused: String?  // the last answer noren could not follow, reported once
    while !Task.isCancelled {
      var delay = reconnectDelay
      do {
        let socket = try await AeroSpaceSocket.open(timeout: .seconds(5)) {
          Task.detached { await BundledAeroSpace.restartIfWedged() }
        }
        defer { socket.close() }
        try await socket.send(
          try Self.request(["subscribe", "--no-send-initial"] + AeroSpaceEvent.subscriptionNames))
        log.info("connected to AeroSpace")
        waiting = false
        refused = nil
        await readConfigFacts()
        await readFocused()
        continuation.yield(.connected)
        let frames = AeroSpaceFrames(socket)
        while true {
          let event = try event(in: try await frames.next())
          count(event)
          continuation.yield(event)
        }
      } catch .unreachable(let reason) {
        if !waiting { log.info("waiting for AeroSpace: \(reason, privacy: .public)") }
        waiting = true
      } catch .closed {
        log.info("AeroSpace closed the connection; connecting again")
      } catch {
        let reason = "\(error)"
        if reason != refused {
          Problems.report("noren cannot follow this AeroSpace yet, trying again: \(reason)")
        }
        refused = reason
        delay = .seconds(1)
      }
      try? await Task.sleep(for: delay)
    }
  }

  /// The event in the subscription's frame `json`. A frame that is an answer instead is AeroSpace
  /// refusing the subscription.
  private func event(in json: Data) throws(AeroSpaceError) -> AeroSpaceEvent {
    do {
      return try AeroSpaceEvent(json: json)
    } catch {
      _ = try AeroSpaceWire.output(ofAnswer: json)
      throw error
    }
  }

  private nonisolated static func request(_ args: [String]) throws(AeroSpaceError) -> Data {
    do {
      return try AeroSpaceWire.requestFrame(args: args)
    } catch {
      throw .malformed("a request noren could not encode: \(error)")
    }
  }
}
