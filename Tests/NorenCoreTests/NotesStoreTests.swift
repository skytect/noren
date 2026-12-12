import Foundation
import NorenCore
import Testing

@Suite struct NotesStoreTests {
  let directory = FileManager.default.temporaryDirectory.appending(
    path: "noren-notes-\(UUID().uuidString)", directoryHint: .isDirectory)
  /// Discarding removes the file outright here, so tests leave nothing in the Trash
  var store: NotesStore {
    NotesStore(directory: directory) { try FileManager.default.removeItem(at: $0) }
  }

  @Test func `the JSON listing carries each note's id, title, preview and time`() throws {
    let note = Note(
      id: "20261207-210512-0a1f", text: "standup\nship notes\n",
      modified: Date(timeIntervalSince1970: 1_796_677_512))

    let json = String(decoding: try Note.json([note]), as: UTF8.self)

    #expect(
      json
        == #"[{"id":"20261207-210512-0a1f","modified":"2026-12-07T21:05:12Z","preview":"ship notes","title":"standup"}]"#
    )
  }

  @Test func `a missing notes directory holds no notes`() throws {
    #expect(try store.notes().isEmpty)
  }

  @Test func `a saved note reads back with its text`() throws {
    try store.save("20261207-210512-0a1f", text: "groceries\neggs\n")

    #expect(try store.note("20261207-210512-0a1f").text == "groceries\neggs\n")
  }

  @Test func `a note's title is its first line that is not blank`() {
    let note = Note(
      id: "20261207-210512-0a1f", text: "\n\n  standup  \n\n- ship notes\n", modified: .now)

    #expect(note.title == "standup")
    #expect(note.preview == "- ship notes")
  }

  @Test func `notes list the most recently changed first`() throws {
    try store.save("20261201-090000-0001", text: "older")
    try store.save("20261202-090000-0002", text: "newer")
    try setModified("20261201-090000-0001", to: Date(timeIntervalSince1970: 1_000))
    try setModified("20261202-090000-0002", to: Date(timeIntervalSince1970: 2_000))

    #expect(try store.notes().map(\.text) == ["newer", "older"])
  }

  @Test func `pinned notes list first, in pinned order`() throws {
    try store.save("20261201-090000-0001", text: "a")
    try store.save("20261202-090000-0002", text: "b")
    try store.save("20261203-090000-0003", text: "c")
    try store.save(NotesState(pinned: ["20261201-090000-0001", "20261202-090000-0002"]))
    try setModified("20261201-090000-0001", to: Date(timeIntervalSince1970: 1_000))
    try setModified("20261202-090000-0002", to: Date(timeIntervalSince1970: 2_000))
    try setModified("20261203-090000-0003", to: Date(timeIntervalSince1970: 3_000))

    #expect(try store.notes().map(\.text) == ["a", "b", "c"])
  }

  @Test func `files that are not notes are not listed`() throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try Data("x".utf8).write(to: directory.appending(path: "readme.txt"))
    try store.save(NotesState(last: "20261201-090000-0001"))

    #expect(try store.notes().isEmpty)
  }

  @Test func `a discarded note is gone and no longer pinned or last`() throws {
    try store.save("20261201-090000-0001", text: "a")
    try store.save(NotesState(last: "20261201-090000-0001", pinned: ["20261201-090000-0001"]))

    try store.discard("20261201-090000-0001")

    #expect(try store.notes().isEmpty)
    #expect(store.state() == NotesState())
  }

  @Test func `opening a note that does not exist says so`() {
    #expect(throws: NotesStore.Failure.noSuchNote("20261201-090000-0001")) {
      try store.note("20261201-090000-0001")
    }
  }

  @Test func `an id that could reach another file is refused`() {
    #expect(throws: NotesStore.Failure.badID("../state")) {
      try store.save("../state", text: "x")
    }
  }

  @Test func `the panel's state survives a reload`() throws {
    let state = NotesState(
      last: "20261201-090000-0001", pinned: [], topLeft: [1200, 900], size: [340, 680])

    try store.save(state)

    #expect(store.state() == state)
  }

  @Test func `a new id is the UTC time it was made and four hex digits`() {
    var generator = FixedGenerator(value: 0x0a1f)

    let id = NotesStore.id(at: Date(timeIntervalSince1970: 1_796_677_512), using: &generator)

    #expect(id == "20261207-210512-0a1f")
    #expect(NotesStore.isID(id))
  }

  private func setModified(_ id: String, to date: Date) throws {
    try FileManager.default.setAttributes(
      [.modificationDate: date], ofItemAtPath: directory.appending(path: id + ".txt").path)
  }
}

/// Always draws the same number, so a new id is known in advance
private struct FixedGenerator: RandomNumberGenerator {
  let value: UInt64
  mutating func next() -> UInt64 { value }
}
