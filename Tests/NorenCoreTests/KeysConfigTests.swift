import NorenCore
import Testing

@Suite struct KeysConfigTests {
  @Test func `a binding runs a noren command or a program`() throws {
    let config = try Config(
      toml: """
        [[keys.main]]
        key = "ctrl-h"
        command = "focus-column-left"

        [[keys.main]]
        key = "ctrl-1"
        command = "focus-workspace  1"

        [[keys.main]]
        key = "ctrl-enter"
        run = ["open", "-a", "Terminal"]

        [[keys.passthrough]]
        key = "f18"
        command = "mode main"
        """)

    #expect(
      config.keys.modes["main"] == [
        KeyBinding(chord: KeyChord("ctrl-h")!, action: .command(["focus-column-left"])),
        KeyBinding(chord: KeyChord("ctrl-1")!, action: .command(["focus-workspace", "1"])),
        KeyBinding(chord: KeyChord("ctrl-enter")!, action: .run(["open", "-a", "Terminal"])),
      ])
    #expect(
      config.keys.modes["passthrough"] == [
        KeyBinding(chord: KeyChord("f18")!, action: .command(["mode", "main"]))
      ])
  }

  @Test func `a held layout key repeats, one that closes or runs something does not`() {
    let chord = KeyChord("ctrl-h")!

    #expect(KeyBinding(chord: chord, action: .command(["focus-column-left"])).repeats)
    #expect(KeyBinding(chord: chord, action: .command(["set-column-width", "+10%"])).repeats)
    #expect(!KeyBinding(chord: chord, action: .command(["close-window"])).repeats)
    #expect(!KeyBinding(chord: chord, action: .command(["lock"])).repeats)
    #expect(!KeyBinding(chord: chord, action: .run(["open", "-a", "Terminal"])).repeats)
  }

  @Test func `a chord is the same chord whatever order its modifiers are written in`() {
    let chord = KeyChord("shift-ctrl-leftSquareBracket")

    #expect(chord == KeyChord("ctrl-shift-leftSquareBracket"))
    #expect(chord?.description == "ctrl-shift-leftSquareBracket")
    #expect(chord?.trigger == .key(0x21))
  }

  @Test func `a wheel step is bound like a key, with a cooldown in milliseconds`() throws {
    let config = try Config(
      toml: """
        [[keys.main]]
        key = "ctrl-wheelScrollDown"
        command = "focus-workspace-down"
        cooldown-ms = 150
        """)

    #expect(
      config.keys.modes["main"] == [
        KeyBinding(
          chord: KeyChord("ctrl-wheelScrollDown")!, action: .command(["focus-workspace-down"]),
          cooldown: 0.15)
      ])
    #expect(config.keys.modes["main"]?.first?.chord.trigger == .wheel(.wheelScrollDown))
  }

  @Test(arguments: ["super-h", "ctrl-ctrl-h", "ctrl-", "ctrl-hh", "", "ctrl-H"])
  func `a chord with an unknown key or modifier is no chord`(_ text: String) {
    #expect(KeyChord(text) == nil)
  }

  @Test func `a key bound twice in one mode is refused, named`() {
    let error = #expect(throws: ConfigError.self) {
      try Config(
        toml: """
          [[keys.main]]
          key = "ctrl-shift-h"
          command = "move-column-left"

          [[keys.main]]
          key = "shift-ctrl-h"
          command = "focus-monitor-left"
          """)
    }

    #expect(error?.description.contains("ctrl-shift-h is bound twice in mode main") == true)
  }

  @Test func `a binding with both a command and a program is refused`() {
    #expect(throws: ConfigError.self) {
      try Config(
        toml: """
          [[keys.main]]
          key = "ctrl-h"
          command = "focus-column-left"
          run = ["true"]
          """)
    }
  }

  @Test func `an unknown key name is refused with what a key looks like`() {
    let error = #expect(throws: ConfigError.self) {
      try Config(toml: "[[keys.main]]\nkey = \"hyper-h\"\ncommand = \"focus-column-left\"")
    }

    #expect(error?.description.contains("as ctrl-shift-h") == true)
  }

  @Test func `the cheat sheet shows a shell's script and a program by its name`() {
    let keys = KeysConfig(modes: [
      "main": [
        KeyBinding(
          chord: KeyChord("ctrl-enter")!,
          action: .run(["/bin/sh", "-c", "open -a Terminal"])),
        KeyBinding(
          chord: KeyChord("ctrl-backslash")!, action: .run(["/usr/local/bin/noren", "lock"])),
        KeyBinding(
          chord: KeyChord("ctrl-backtick")!,
          action: .run(["/bin/sh", "-c", "/usr/local/bin/noren special"])),
        KeyBinding(chord: KeyChord("ctrl-pageDown")!, action: .command(["focus-workspace-down"])),
      ]
    ])

    #expect(
      keys.sheet.text == """
        main
          ⌃⇟  focus-workspace-down
          ⌃\\  noren lock
          ⌃`  noren special
          ⌃↩  open -a Terminal
        """)
  }

  @Test func `windows rules name the apps that tile or float`() throws {
    let config = try Config(
      toml: """
        [windows]
        tile-apps = ["com.example.browser"]
        float-apps = ["com.example.calculator"]
        """)

    #expect(
      config.windows
        == WindowRules(tileApps: ["com.example.browser"], floatApps: ["com.example.calculator"]))
  }

  @Test func `an app both tiled and floated is refused`() {
    #expect(throws: ConfigError.self) {
      try Config(toml: "[windows]\ntile-apps = [\"a\"]\nfloat-apps = [\"a\"]")
    }
  }
}
