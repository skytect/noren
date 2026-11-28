import NorenCore
import Testing

@Suite struct TouchStreamTests {
  /// What reports every `interval` from `start` to `end` change, in turn
  func changes(
    _ stream: inout TouchStream, from start: Double, to end: Double, every interval: Double
  ) -> [TouchStream.Change] {
    stride(from: start, through: end, by: interval).compactMap { stream.report(at: $0) }
  }

  @Test func `an idle scan of the digitizer is no touch`() {
    var stream = TouchStream()
    // Measured: five reports over 45 ms, every second or two
    #expect(changes(&stream, from: 0, to: 0.045, every: 0.011).isEmpty)
    #expect(stream.look(at: 0.2) == nil)
    #expect(!stream.isDown)
  }

  @Test func `reports going on past an idle scan are a finger landing`() {
    var stream = TouchStream()
    #expect(changes(&stream, from: 0, to: 0.2, every: 0.005) == [.landed])
    #expect(stream.isDown)
  }

  @Test func `a finger held still stays down while reports come`() {
    var stream = TouchStream()
    _ = changes(&stream, from: 0, to: 2, every: 0.005)
    #expect(stream.look(at: 2.02) == nil)
    #expect(stream.isDown)
  }

  @Test func `the finger has lifted once reports stop`() {
    var stream = TouchStream()
    _ = changes(&stream, from: 0, to: 1, every: 0.005)
    #expect(stream.look(at: 1.1) == .lifted)
    #expect(!stream.isDown)
    #expect(stream.look(at: 1.2) == nil)
  }

  @Test func `a report after a gap not yet looked at lifts the finger and starts afresh`() {
    var stream = TouchStream()
    _ = changes(&stream, from: 0, to: 1, every: 0.005)
    #expect(stream.report(at: 3) == .lifted)
    #expect(changes(&stream, from: 3.005, to: 3.2, every: 0.005) == [.landed])
  }
}
