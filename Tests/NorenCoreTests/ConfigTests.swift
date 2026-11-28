import NorenCore
import Testing

@Suite struct ConfigTests {
  @Test func `an empty file runs every part with its defaults`() throws {
    let config = try Config(toml: "")

    #expect(config == Config())
    #expect(config.border.width == 2)
    #expect(config.bar.height == nil)
  }

  @Test func `kebab-case keys set their settings`() throws {
    let config = try Config(
      toml: """
        [bar]
        height = 54
        accent = "#89b4fa"
        notification-center-key = 80

        [border]
        width = 3
        color-end = "cba6f7"

        [stay]
        close-bindings = ["ctrl-q"]

        [strip]
        enable = false
        """)

    #expect(config.bar.height == 54)
    #expect(config.bar.accent == RGB(red: 0x89 / 255, green: 0xb4 / 255, blue: 0xfa / 255))
    #expect(config.bar.notificationCenterKey == 80)
    #expect(config.border.width == 3)
    #expect(config.border.colorEnd == RGB(red: 0xcb / 255, green: 0xa6 / 255, blue: 0xf7 / 255))
    #expect(config.stay.closeBindings == ["ctrl-q"])
    #expect(config.strip.enable == false)
  }

  @Test func `a drag moves windows with Alt unless another key is set`() throws {
    #expect(try Config(toml: "").drag.modifier == .alt)
    #expect(try Config(toml: "[drag]\nmodifier = \"ctrl\"").drag.modifier == .ctrl)
  }

  @Test func `a drag key noren does not know is refused, named`() {
    let error = #expect(throws: ConfigError.self) {
      try Config(toml: "[drag]\nmodifier = \"super\"")
    }

    #expect(error?.description.hasPrefix("drag.modifier:") == true)
  }

  @Test func `the apps that quit with their last window are read from close`() throws {
    let config = try Config(toml: "[close]\nquit-apps = [\"com.example.chat\"]")

    #expect(config.close.quitApps == ["com.example.chat"])
  }

  @Test func `layout sets the World's gaps, widths and workspaces`() throws {
    let config = try Config(
      toml: """
        [layout]
        gaps = 8
        preset-widths = ["1/3", "50%", 1200]
        new-column-width = "2/3"
        workspaces = ["web", "code"]

        [[layout.display]]
        name = "Wide Display 4242"
        new-column-width = "1/2"
        """)

    let world = WorldConfig(config)

    #expect(world.layout.gaps == 8)
    #expect(world.layout.presetWidths == [.proportion(1.0 / 3), .proportion(0.5), .fixed(1200)])
    #expect(world.newColumnWidth == .proportion(2.0 / 3))
    #expect(world.newColumnWidths == ["Wide Display 4242": .proportion(0.5)])
    #expect(world.namedWorkspaces == ["web", "code"])
  }

  @Test func `a width that is no share or point count is refused`() {
    #expect(throws: ConfigError.self) {
      try Config(toml: "[layout]\nnew-column-width = \"3/2\"")
    }
    #expect(throws: ConfigError.self) {
      try Config(toml: "[layout]\nnew-column-width = \"half\"")
    }
    #expect(throws: ConfigError.self) {
      try Config(toml: "[layout]\npreset-widths = []")
    }
  }

  @Test func `a display given two widths is refused`() {
    #expect(throws: ConfigError.self) {
      try Config(
        toml: """
          [[layout.display]]
          name = "Wide Display 4242"
          new-column-width = "1/2"

          [[layout.display]]
          name = "Wide Display 4242"
          new-column-width = "2/3"
          """)
    }
  }

  @Test func `an unknown key is named with its table`() {
    #expect(throws: ConfigError("bar.colour: unknown key")) {
      try Config(toml: "[bar]\ncolour = \"ffffff\"")
    }
  }

  @Test func `an unknown table is named`() {
    #expect(throws: ConfigError("borders: unknown key")) {
      try Config(toml: "[borders]\nwidth = 3")
    }
  }

  @Test func `a malformed colour says what a colour looks like`() {
    #expect(throws: ConfigError("border.color: expected a colour as \"RRGGBB\"")) {
      try Config(toml: "[border]\ncolor = \"blue\"")
    }
  }

  @Test func `a value of the wrong type says what was expected`() {
    #expect(throws: ConfigError("border.width: expected a number")) {
      try Config(toml: "[border]\nwidth = \"wide\"")
    }
  }

  @Test func `a bar height of 0 is refused`() {
    #expect(throws: ConfigError("bar.height: must be more than 0")) {
      try Config(toml: "[bar]\nheight = 0")
    }
  }

  @Test func `a notification center key that is no key code is refused`() {
    #expect(throws: ConfigError("bar.notification-center-key: must be a key code, from 0 to 127")) {
      try Config(toml: "[bar]\nnotification-center-key = 128")
    }
  }

  @Test func `an opacity above 1 is refused`() {
    #expect(throws: ConfigError("border.opacity: must be from 0 to 1")) {
      try Config(toml: "[border]\nopacity = 1.5")
    }
  }

  @Test func `dimming is off unless turned on, and takes its opacity`() throws {
    #expect(try Config(toml: "").dim.enable == false)
    let dim = try Config(toml: "[dim]\nenable = true\nopacity = 0.3").dim
    #expect(dim.enable && dim.opacity == 0.3)
  }

  @Test func `the overview runs unless turned off`() throws {
    #expect(try Config(toml: "").overview.enable)
    #expect(try Config(toml: "[overview]\nenable = false").overview.enable == false)
  }

  @Test func `swallowing and placement are off unless asked for`() throws {
    let config = try Config(toml: "")
    #expect(config.swallow.terminals.isEmpty)
    #expect(config.placement.enable == false)
  }

  @Test func `swallowing takes the terminals it is given`() throws {
    let config = try Config(toml: "[swallow]\nterminals = [\"com.mitchellh.ghostty\"]")
    #expect(config.swallow.terminals == ["com.mitchellh.ghostty"])
  }

  @Test func `a dim opacity below 0 is refused`() {
    #expect(throws: ConfigError("dim.opacity: must be from 0 to 1")) {
      try Config(toml: "[dim]\nopacity = -0.1")
    }
  }

  @Test func `a TOML syntax error gives its line`() throws {
    let error = try #require(throws: ConfigError.self) {
      try Config(toml: "[bar]\nheight = = 3")
    }

    #expect(error.description.contains("2"))
  }

  @Test func `focus rules read their condition and commands`() throws {
    let config = try Config(
      toml: """
        [[focus-rule]]
        if = { app-id = "com.example.remote", title-regex = "^(alpha|beta)$" }
        enter = [["aerospace", "mode", "passthrough"]]
        leave = [["aerospace", "mode", "main"], ["/usr/bin/true"]]
        """)

    #expect(
      config.focusRules == [
        FocusRule(
          appId: "com.example.remote", titleRegex: "^(alpha|beta)$",
          enter: [["aerospace", "mode", "passthrough"]],
          leave: [["aerospace", "mode", "main"], ["/usr/bin/true"]])
      ])
  }

  @Test func `a focus rule without a condition is refused`() {
    #expect(throws: ConfigError("focus-rule[0].if: needs app-id, title-regex or both")) {
      try Config(toml: "[[focus-rule]]\nif = {}\nenter = [[\"true\"]]")
    }
  }

  @Test func `a focus rule's title expression must compile`() throws {
    let error = try #require(throws: ConfigError.self) {
      try Config(toml: "[[focus-rule]]\nif = { title-regex = \"(\" }")
    }

    #expect(error.description.hasPrefix("focus-rule[0].if.title-regex: not a regular expression"))
  }

  @Test func `display placements take a monitor or the iPad`() throws {
    let config = try Config(
      toml: """
        [[displays.place]]
        display = { vendor = 0x10ac, model = 41234, serial = 7 }
        position = "above"
        align = "left"

        [[displays.place]]
        display = "sidecar"
        position = "right"
        align = "top"
        """)

    #expect(
      config.displays.place == [
        DisplayPlacement(
          display: .monitor(vendor: 0x10ac, model: 41234, serial: 7), position: .above,
          align: .left),
        DisplayPlacement(display: .sidecar, position: .right, align: .top),
      ])
  }

  @Test func `an alignment that does not fit the position is refused`() {
    #expect(
      throws: ConfigError(
        "displays.place[0].align: must be one of [\"bottom\", \"center\", \"top\"] for right")
    ) {
      try Config(
        toml: "[[displays.place]]\ndisplay = \"sidecar\"\nposition = \"right\"\nalign = \"left\"")
    }
  }
}
