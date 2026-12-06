import CoreGraphics
import Foundation
import NorenCore
import Testing

@Suite struct AeroSpaceListingTests {
  /// A window as `aerospace list-windows --all --json --format ListedWindow.format` prints it
  let window = """
    {
      "app-bundle-id" : "com.example.terminal",
      "app-name" : "Terminal",
      "app-pid" : 958,
      "window-id" : 16,
      "window-id-native" : 208,
      "window-is-fullscreen" : false,
      "window-parent-container-layout" : "h_tiles",
      "window-size-asked" : "496.0 1606.0",
      "window-size-taken" : "550.0 1606.0",
      "window-title" : "a | title",
      "window-tree-path" : "h_tiles 0.0 33.0 3008.0 1606.0 / v_tiles 1504.0 33.0 1504.0 1606.0 / window 1504.0 33.0 1504.0 800.5",
      "workspace" : "1",
      "workspace-is-visible" : true
    }
    """

  /// Two workspaces as `aerospace list-workspaces --monitor all --json --format
  /// ListedWorkspace.format` prints them
  let workspaces = """
    [
      {
        "monitor-appkit-nsscreen-screens-id" : 1,
        "workspace" : "1",
        "workspace-is-focused" : true,
        "workspace-is-visible" : true,
        "workspace-tiling-tree" : "{\\"children\\":[{\\"weight\\":2,\\"window\\":208}],\
    \\"layout\\":\\"h_tiles\\",\\"weight\\":1}"
      },
      {
        "monitor-appkit-nsscreen-screens-id" : 2,
        "workspace" : "2",
        "workspace-is-focused" : false,
        "workspace-is-visible" : true,
        "workspace-tiling-tree" : "{\\"children\\":[],\\"layout\\":\\"v_tiles\\",\\"weight\\":1}"
      }
    ]
    """

  /// The interpolation variables `format` asks AeroSpace for
  func variables(_ format: String) -> Set<String> {
    Set(format.matches(of: /%\{([a-z-]+)\}/).map { String($0.output.1) })
  }

  /// The keys of the JSON object `json`
  func keys(_ json: String) throws -> Set<String> {
    let object = try JSONSerialization.jsonObject(with: Data(json.utf8))
    return Set(try #require(object as? [String: Any]).keys)
  }

  func listed(_ json: String) throws -> [ListedWindow] {
    try JSONDecoder().decode([ListedWindow].self, from: Data("[\(json)]".utf8))
  }

  /// `window` with its bundle id's line replaced by `line`
  func window(bundleIdLine line: String) -> String {
    window.replacing(#""app-bundle-id" : "com.example.terminal","#, with: line)
  }

  @Test func `the window format asks for exactly the fields AeroSpace's listing gives`() throws {
    #expect(variables(ListedWindow.format) == (try keys(window)))
  }

  @Test func `the workspace format asks for exactly the fields AeroSpace's listing gives`() throws {
    let listed = try JSONSerialization.jsonObject(with: Data(workspaces.utf8))
    let first = try #require((listed as? [[String: Any]])?.first)

    #expect(variables(ListedWorkspace.format) == Set(first.keys))
  }

  @Test func `a window listing decodes`() throws {
    #expect(
      try listed(window) == [
        ListedWindow(
          id: 16, nativeId: 208, layout: "h_tiles", workspace: "1", pid: 958,
          bundleId: "com.example.terminal", appName: "Terminal", title: "a | title",
          treePath: [
            .init("h_tiles", CGRect(x: 0, y: 33, width: 3008, height: 1606)),
            .init("v_tiles", CGRect(x: 1504, y: 33, width: 1504, height: 1606)),
            .init("window", CGRect(x: 1504, y: 33, width: 1504, height: 800.5)),
          ],
          sizeSet: .init(
            asked: CGSize(width: 496, height: 1606), taken: CGSize(width: 550, height: 1606)))
      ])
  }

  @Test func `a window that is not tiled, its size not set yet, decodes with neither`() throws {
    let floating =
      window
      .replacing(/"window-tree-path" : "[^"]*"/, with: #""window-tree-path" : """#)
      .replacing(/"window-size-(asked|taken)" : "[^"]*"/) {
        #""window-size-\#($0.output.1)" : "NULL-SIZE""#
      }

    let listed = try #require(try listed(floating).first)

    #expect(listed.treePath.isEmpty && listed.sizeSet == nil)
  }

  @Test func `a tree path step that is not a layout and a rect does not decode`() {
    let broken = window.replacing(
      /"window-tree-path" : "[^"]*"/, with: #""window-tree-path" : "h_tiles 0 33""#)

    #expect(throws: DecodingError.self) { try listed(broken) }
  }

  @Test(arguments: [
    #""app-bundle-id" : "NULL-APP-BUNDLE-ID","#,
    #""app-bundle-id" : null,"#,
    "",
  ])
  func `an app without a bundle id decodes with none`(line: String) throws {
    #expect(try listed(window(bundleIdLine: line)).map(\.bundleId) == [nil])
  }

  @Test func `a window whose window server id AeroSpace lost decodes with none`() throws {
    let lost = window.replacing(
      #""window-id-native" : 208,"#, with: #""window-id-native" : "NULL-WINDOW-ID","#)

    #expect(try listed(lost).map(\.nativeId) == [nil])
  }

  @Test func `a window server id that is some other text does not decode`() {
    let other = window.replacing(
      #""window-id-native" : 208,"#, with: #""window-id-native" : "208","#)

    #expect(throws: DecodingError.self) { try listed(other) }
  }

  @Test func `a window listing without a field AeroSpace always gives does not decode`() {
    let withoutLayout = window.replacing(
      #""window-parent-container-layout" : "h_tiles","#, with: "")

    #expect(throws: DecodingError.self) { try listed(withoutLayout) }
  }

  @Test func `a workspace listing decodes`() throws {
    #expect(
      try JSONDecoder().decode([ListedWorkspace].self, from: Data(workspaces.utf8)) == [
        ListedWorkspace(
          name: "1", monitorId: 1, isVisible: true, isFocused: true,
          tilingTree: .container("h_tiles", [.window(208, weight: 2)])),
        ListedWorkspace(
          name: "2", monitorId: 2, isVisible: true, isFocused: false,
          tilingTree: .container("v_tiles", [])),
      ])
  }
}
