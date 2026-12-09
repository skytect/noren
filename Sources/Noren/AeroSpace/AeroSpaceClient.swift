import Foundation
import NorenCore
import os

/// noren's way to AeroSpace: its commands, and the events every part follows.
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

  /// Runs the aerospace command `args` and returns its output. Each command has a connection of
  /// its own, as with AeroSpace's command-line client, so commands from different parts do not
  /// wait for each other.
  nonisolated func run(_ args: [String]) async throws(AeroSpaceError) -> String {
    try AeroSpaceWire.output(ofAnswer: try await answerFrame(args))
  }

  /// Runs the aerospace commands `commands`, each its arguments, one after another as one command
  /// (`eval`): AeroSpace refreshes and lays out once for them all, not once each, so the screen
  /// changes in one step. Each runs whether or not the ones before it failed; throws with what
  /// AeroSpace said of those that did. Only that tells: the exit code is the last command's, and a
  /// command told `--fail-if-noop` fails without a word when there is nothing to do.
  nonisolated func run(all commands: [[String]]) async throws(AeroSpaceError) {
    guard let expression = AeroSpaceShell.sequence(commands) else {
      throw .malformed("a request noren could not encode: an argument with both quote characters")
    }
    let answer = try AeroSpaceWire.Answer(json: try await answerFrame(["eval", "--", expression]))
    guard answer.stderr.isEmpty else {
      throw .failed(exitCode: answer.exitCode, stderr: answer.stderr)
    }
  }

  /// The answer frame to the aerospace command `args`.
  private nonisolated func answerFrame(_ args: [String]) async throws(AeroSpaceError) -> Data {
    let socket = try await AeroSpaceSocket.open()
    defer { socket.close() }
    try await socket.send(try Self.request(args))
    return try await AeroSpaceFrames(socket).next()
  }

  /// Runs the aerospace command `args`, which prints JSON (`--json`), and decodes its output.
  nonisolated func run<T: Decodable>(_ args: [String], as type: T.Type) async throws -> T {
    try JSONDecoder().decode(type, from: Data(try await run(args).utf8))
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
        let socket = try await AeroSpaceSocket.open()
        defer { socket.close() }
        try await socket.send(
          try Self.request(["subscribe", "--no-send-initial"] + AeroSpaceEvent.subscriptionNames))
        log.info("connected to AeroSpace")
        waiting = false
        refused = nil
        await readConfigFacts()
        continuation.yield(.connected)
        let frames = AeroSpaceFrames(socket)
        while true {
          continuation.yield(try event(in: try await frames.next()))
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
