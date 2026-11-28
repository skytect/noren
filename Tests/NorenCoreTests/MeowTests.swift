import Foundation
import NorenCore
import Testing

@Suite struct MeowTests {
  @Test func `three meows last about a second and a half and never clip`() {
    let samples = Meow.samples(rate: 8_000)

    #expect((11_000...12_500).contains(samples.count))
    #expect(samples.allSatisfy { abs($0) <= 1 })
    #expect(samples.contains { abs($0) > 0.1 })
  }

  @Test func `the sound is a WAV file of 16-bit samples`() {
    let wav = Meow.wav(rate: 8_000)

    #expect(String(decoding: wav.prefix(4), as: UTF8.self) == "RIFF")
    #expect(String(decoding: wav[8..<12], as: UTF8.self) == "WAVE")
    #expect(wav.count == 44 + Meow.samples(rate: 8_000).count * 2)
  }
}
