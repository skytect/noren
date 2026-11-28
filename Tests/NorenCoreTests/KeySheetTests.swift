import NorenCore
import Testing

@Suite struct KeySheetTests {
  @Test func `a key is drawn with macOS's modifier symbols, in macOS's order`() {
    let sheet = KeySheet(modes: ["main": ["shift-ctrl-h": ["focus left"]]])

    #expect(sheet.modes[0].lines == [.init(keys: "⌃⇧H", action: "focus left")])
  }

  @Test func `digit keys doing the same for their number are one line, 0 counting as 10`() {
    let sheet = KeySheet(
      modes: [
        "main": [
          "ctrl-1": ["workspace 1"], "ctrl-2": ["workspace 2"], "ctrl-0": ["workspace 10"],
        ]
      ])

    #expect(sheet.modes[0].lines == [.init(keys: "⌃1…0", action: "workspace 1…10")])
  }

  @Test func `a run's number need not be its digit`() {
    let sheet = KeySheet(
      modes: [
        "main": [
          "ctrl-alt-shift-1": ["move-node-to-workspace 11", "workspace 11"],
          "ctrl-alt-shift-0": ["move-node-to-workspace 20", "workspace 20"],
        ]
      ])

    #expect(
      sheet.modes[0].lines == [
        .init(keys: "⌃⌥⇧1…0", action: "move-node-to-workspace 11…20; workspace 11…20")
      ])
  }

  @Test func `keys doing the same share a line`() {
    let sheet = KeySheet(
      modes: ["main": ["ctrl-alt-j": ["resize down"], "ctrl-alt-down": ["resize down"]]])

    #expect(sheet.modes[0].lines == [.init(keys: "⌃⌥J ⌃⌥↓", action: "resize down")])
  }

  @Test func `function keys are not runs`() {
    let sheet = KeySheet(modes: ["main": ["f13": ["grab"], "f18": ["toggle"]]])

    #expect(
      sheet.modes[0].lines == [
        .init(keys: "f13", action: "grab"), .init(keys: "f18", action: "toggle"),
      ])
  }

  @Test func `a shell command shows its program, not its path`() {
    let sheet = KeySheet(
      modes: ["main": ["ctrl-backtick": ["exec-and-forget /etc/profiles/bin/noren special"]]])

    #expect(sheet.modes[0].lines == [.init(keys: "⌃`", action: "noren special")])
  }

  @Test func `the main mode comes first, the others by name`() {
    let sheet = KeySheet(
      modes: ["service": ["esc": ["mode main"]], "main": [:], "passthrough": [:]])

    #expect(sheet.modes.map(\.name) == ["main", "passthrough", "service"])
  }

  @Test func `the text lines keys up in a column under their mode`() {
    let sheet = KeySheet(
      modes: ["main": ["ctrl-h": ["focus left"], "ctrl-alt-shift-l": ["move right"]]])

    #expect(
      sheet.text == """
        main
          ⌃H    focus left
          ⌃⌥⇧L  move right
        """)
  }
}
