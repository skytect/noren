// A cat's "mi-a-u", made from nothing: a buzzy voice whose pitch rises then falls, its harmonics
// weighted by the vowels' resonances as they slide from "i" through "a" to "u", the start
// muffled like an "m". Three in a row, as mono samples from -1 to 1.
import Foundation

public enum Meow {
  /// How many, how long each, and the gap between, in seconds
  static let count = 3
  static let length = 0.42
  static let gap = 0.1
  /// Pitch at the start, the top and the end, in hertz, and when the top comes (0 to 1)
  static let pitch = (start: 560.0, top: 880.0, end: 430.0, at: 0.35)
  /// The vowels' first two resonances, in hertz: "i", "a", "u"
  static let vowels: [(Double, Double)] = [(320, 2300), (850, 1350), (380, 850)]
  static let harmonics = 14

  /// The samples at `rate` per second
  public static func samples(rate: Double = 44_100) -> [Float] {
    let one = meow(rate: rate)
    let silence = [Float](repeating: 0, count: Int(gap * rate))
    var all: [Float] = []
    for index in 0..<count {
      if index > 0 { all += silence }
      // Each a little higher than the one before
      all += index == 0 ? one : meow(rate: rate, lift: 1 + 0.06 * Double(index))
    }
    // Loud, never clipping
    let peak = all.map(abs).max() ?? 0
    return peak > 0 ? all.map { $0 * 0.8 / peak } : all
  }

  /// The whole sound as a 16-bit mono WAV file
  public static func wav(rate: Double = 44_100) -> Data {
    let pcm = samples(rate: rate).map { Int16(max(-1, min(1, $0)) * Float(Int16.max)) }
    var data = Data()
    func append<T: FixedWidthInteger>(_ value: T) {
      withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }
    let bytes = UInt32(pcm.count * 2)
    data.append(contentsOf: Array("RIFF".utf8))
    append(36 + bytes)
    data.append(contentsOf: Array("WAVEfmt ".utf8))
    append(UInt32(16))
    append(UInt16(1))
    append(UInt16(1))
    append(UInt32(rate))
    append(UInt32(rate) * 2)
    append(UInt16(2))
    append(UInt16(16))
    data.append(contentsOf: Array("data".utf8))
    append(bytes)
    for sample in pcm { append(sample) }
    return data
  }

  private static func meow(rate: Double, lift: Double = 1) -> [Float] {
    let total = Int(length * rate)
    var phase = 0.0
    var out = [Float](repeating: 0, count: total)
    for index in 0..<total {
      let t = Double(index) / Double(total)
      let f0 = lift * contour(t)
      phase += 2 * .pi * f0 / rate
      let (f1, f2) = vowel(t)
      // "m": the upper harmonics come in over the first eighth
      let opening = min(1, t / 0.12)
      var value = 0.0
      for k in 1...harmonics {
        let frequency = Double(k) * f0
        let shape = resonance(frequency, f1, 90) + 0.7 * resonance(frequency, f2, 140)
        let muffle = k == 1 ? 1 : opening
        value += shape * muffle / Double(k) * sin(Double(k) * phase)
      }
      out[index] = Float(value * envelope(t))
    }
    return out
  }

  private static func contour(_ t: Double) -> Double {
    if t < pitch.at {
      return pitch.start + (pitch.top - pitch.start) * ease(t / pitch.at)
    }
    return pitch.top + (pitch.end - pitch.top) * ease((t - pitch.at) / (1 - pitch.at))
  }

  private static func vowel(_ t: Double) -> (Double, Double) {
    let position = t * Double(vowels.count - 1)
    let from = min(Int(position), vowels.count - 2)
    let blend = ease(position - Double(from))
    let (a, b) = (vowels[from], vowels[from + 1])
    return (a.0 + (b.0 - a.0) * blend, a.1 + (b.1 - a.1) * blend)
  }

  /// How strongly a resonance at `center`, `width` wide, passes `frequency`, 1 at its centre
  private static func resonance(_ frequency: Double, _ center: Double, _ width: Double) -> Double {
    let distance = (frequency - center) / width
    return 1 / (1 + distance * distance)
  }

  private static func envelope(_ t: Double) -> Double {
    min(1, t / 0.06) * min(1, (1 - t) / 0.2)
  }

  private static func ease(_ x: Double) -> Double { x * x * (3 - 2 * x) }
}
