// A key with modifiers, written as AeroSpace writes it, so bindings carry over as they are:
// modifiers then the key, joined by hyphens ("ctrl-shift-h", "ctrl-leftSquareBracket", "f18").
// Keys are the physical keys of a US (ANSI) keyboard, by macOS's virtual key codes, as AeroSpace's
// qwerty preset has them. A turn of the mouse wheel is a key too, named as niri names it
// ("ctrl-wheelScrollDown", niri docs/wiki/Configuration:-Key-Bindings.md "Scroll Bindings").

/// One key, or a step of the mouse wheel, and the modifiers held with it.
public struct KeyChord: Hashable, Sendable, CustomStringConvertible {
  /// Modifiers, in macOS's drawing order ⌃⌥⇧⌘
  public struct Modifiers: OptionSet, Hashable, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
      self.rawValue = rawValue
    }

    public static let ctrl = Modifiers(rawValue: 1 << 0)
    public static let alt = Modifiers(rawValue: 1 << 1)
    public static let shift = Modifiers(rawValue: 1 << 2)
    public static let cmd = Modifiers(rawValue: 1 << 3)

    /// By name, in the order a chord is written
    static let named: [(name: String, modifier: Modifiers)] = [
      ("ctrl", .ctrl), ("alt", .alt), ("shift", .shift), ("cmd", .cmd),
    ]
  }

  /// A step of a mouse wheel, by the way it scrolls
  public enum Wheel: String, CaseIterable, Hashable, Sendable {
    case wheelScrollUp, wheelScrollDown, wheelScrollLeft, wheelScrollRight

    public var isVertical: Bool { self == .wheelScrollUp || self == .wheelScrollDown }
  }

  /// What sets the chord off
  public enum Trigger: Hashable, Sendable {
    /// A key, by macOS's virtual key code for it (kVK_*)
    case key(UInt16)
    case wheel(Wheel)
  }

  public let modifiers: Modifiers
  /// The key's name, as written ("h", "enter", "leftSquareBracket", "wheelScrollDown")
  public let key: String
  public let trigger: Trigger

  /// The chord `text` writes, nil when it names an unknown key or modifier, or a modifier twice.
  public init?(_ text: String) {
    var parts = text.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
    guard let key = parts.popLast(),
      let trigger = Self.keyCodes[key].map(Trigger.key) ?? Wheel(rawValue: key).map(Trigger.wheel)
    else { return nil }
    var modifiers: Modifiers = []
    for part in parts {
      guard let modifier = Modifiers.named.first(where: { $0.name == part })?.modifier,
        !modifiers.contains(modifier)
      else { return nil }
      modifiers.insert(modifier)
    }
    self.modifiers = modifiers
    self.key = key
    self.trigger = trigger
  }

  /// Written the one way: modifiers in a fixed order, so two spellings of a chord compare equal
  public var description: String {
    let held = Modifiers.named.filter { modifiers.contains($0.modifier) }.map(\.name)
    return (held + [key]).joined(separator: "-")
  }

  /// The key names and their virtual key codes (Carbon's kVK_ANSI_* and kVK_*)
  static let keyCodes: [String: UInt16] = [
    "a": 0x00, "s": 0x01, "d": 0x02, "f": 0x03, "h": 0x04, "g": 0x05, "z": 0x06, "x": 0x07,
    "c": 0x08, "v": 0x09, "b": 0x0b, "q": 0x0c, "w": 0x0d, "e": 0x0e, "r": 0x0f, "y": 0x10,
    "t": 0x11, "1": 0x12, "2": 0x13, "3": 0x14, "4": 0x15, "6": 0x16, "5": 0x17, "equal": 0x18,
    "9": 0x19, "7": 0x1a, "minus": 0x1b, "8": 0x1c, "0": 0x1d, "rightSquareBracket": 0x1e,
    "o": 0x1f, "u": 0x20, "leftSquareBracket": 0x21, "i": 0x22, "p": 0x23, "enter": 0x24,
    "l": 0x25, "j": 0x26, "quote": 0x27, "k": 0x28, "semicolon": 0x29, "backslash": 0x2a,
    "comma": 0x2b, "slash": 0x2c, "n": 0x2d, "m": 0x2e, "period": 0x2f, "tab": 0x30,
    "space": 0x31, "backtick": 0x32, "backspace": 0x33, "esc": 0x35, "f17": 0x40,
    "keypadEnter": 0x4c, "f18": 0x4f, "f19": 0x50, "f20": 0x5a, "f5": 0x60, "f6": 0x61,
    "f7": 0x62, "f3": 0x63, "f8": 0x64, "f9": 0x65, "f11": 0x67, "f13": 0x69, "f16": 0x6a,
    "f14": 0x6b, "f10": 0x6d, "f12": 0x6f, "f15": 0x71, "home": 0x73, "pageUp": 0x74,
    "forwardDelete": 0x75, "f4": 0x76, "end": 0x77, "f2": 0x78, "pageDown": 0x79, "f1": 0x7a,
    "left": 0x7b, "right": 0x7c, "down": 0x7d, "up": 0x7e,
  ]
}
